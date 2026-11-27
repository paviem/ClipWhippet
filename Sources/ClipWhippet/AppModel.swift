import AppKit
import ClipWhippetCore
import Combine

/// Owns the store and wires the monitor, panel, paste and settings together.
@MainActor
final class AppModel: ObservableObject {
    let store: Store
    let settings = AppSettings()
    private let monitor: PasteboardMonitor
    private let paster = PasteService()
    private lazy var panel = PanelController(model: self)
    private lazy var settingsWindow = SettingsWindowController(model: self)
    private lazy var capture = CaptureController(model: self)
    private lazy var autoOCR = AutoOCRQueue(model: self)
    private lazy var welcome = WelcomeWindowController()
    /// Sparkle needs a real app bundle; `swift run` builds get no updater.
    let updater: Updater? = Bundle.main.bundleURL.pathExtension == "app" ? Updater() : nil
    private var pruneTimer: Timer?
    private var settingsSinks: Set<AnyCancellable> = []

    /// Bumped after every change to history, so open views can refresh.
    @Published private(set) var revision = 0
    @Published private(set) var pausedUntil: Date?
    @Published var lastError: String?

    init() throws {
        #if DEBUG
        // Lets debug builds run against a separate history, e.g. for demo screenshots.
        let directory = ProcessInfo.processInfo.environment["CLIPWHIPPET_DATA_DIR"]
            .map { URL(fileURLWithPath: $0, isDirectory: true) } ?? Store.defaultDirectory
        #else
        let directory = Store.defaultDirectory
        #endif
        store = try Store(directory: directory)
        monitor = PasteboardMonitor(filter: settings.privacyFilter)
        monitor.isPaused = { [weak self] in self?.isPaused ?? false }
        monitor.onCapture = { [weak self] item in self?.save(item) }
    }

    func start() {
        prune()
        monitor.start()
        OCRWarmup.runIfNeeded()
        welcome.showIfFirstLaunch()
        autoOCR.start()
        pruneTimer = Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.prune() }
        }

        // Apply settings as they change. @Published fires before the new value is stored,
        // so read the value passed in rather than the property.
        settings.$excludedBundleIDs.dropFirst().sink { [weak self] ids in
            self?.monitor.filter = PrivacyFilter(excludedBundleIDs: Set(ids))
        }.store(in: &settingsSinks)
        settings.$retentionDays.combineLatest(settings.$maxItems).dropFirst()
            .debounce(for: .milliseconds(300), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.prune() }
            .store(in: &settingsSinks)
        settings.$autoOCR.dropFirst().sink { [weak self] enabled in
            if enabled { DispatchQueue.main.async { self?.autoOCR.start() } }
        }.store(in: &settingsSinks)
    }

    // MARK: History

    private func save(_ item: CapturedItem) {
        let store = store
        Task.detached(priority: .utility) {
            do {
                let entry = try store.save(item)
                await MainActor.run {
                    self.didChange()
                    if entry.kind == .image, entry.ocrText == nil { self.autoOCR.start() }
                }
            } catch {
                await MainActor.run { self.lastError = "Couldn't save a copied item: \(error.localizedDescription)" }
            }
        }
    }

    private func prune() {
        let retention = settings.retention
        let cutoff = retention.maxAge.map { Date().addingTimeInterval(-$0) }
        if (try? store.prune(olderThan: cutoff, keepingAtMost: retention.maxCount)) ?? 0 > 0 {
            didChange()
        }
    }

    // MARK: Drop to OCR

    /// Lets the user pick images or PDFs to read, for when dragging isn't handy.
    func chooseFilesToRead() {
        let open = NSOpenPanel()
        open.title = "Read Text from Files"
        open.prompt = "Read Text"
        open.allowsMultipleSelection = true
        open.canChooseDirectories = false
        open.allowedContentTypes = [.image, .pdf]
        NSApp.activate()
        guard open.runModal() == .OK else { return }
        readDroppedFiles(open.urls)
    }

    /// Reads the text in dropped images and PDFs, saves each to history and copies the text.
    func readDroppedFiles(_ urls: [URL]) {
        let readable = urls.filter(DocumentReader.canRead)
        guard !readable.isEmpty else {
            HUD.shared.show("Drop images or PDFs to read their text", symbol: "doc.text.magnifyingglass")
            return
        }
        panel.close()
        HUD.shared.show(readable.count == 1 ? "Reading \(readable[0].lastPathComponent)…" : "Reading \(readable.count) files…",
                        symbol: "doc.text.magnifyingglass", duration: 30)

        let store = store
        let languages = settings.ocrLanguages
        let bundleID = Bundle.main.bundleIdentifier
        Task {
            var texts: [String] = []
            var lastEntry: Entry?
            var skippedPages = 0
            var failures: [String] = []
            for url in readable {
                do {
                    let result = try await DocumentReader.read(url, languages: languages)
                    skippedPages += result.skippedPages
                    let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { continue }
                    let item = CapturedItem(.capture(text: text, image: result.preview),
                                            source: SourceApp(bundleID: bundleID, name: url.lastPathComponent))
                    lastEntry = try await Task.detached(priority: .userInitiated) { try store.save(item) }.value
                    texts.append(text)
                } catch {
                    failures.append(url.lastPathComponent)
                }
            }

            if texts.count == 1, let lastEntry {
                copyToClipboard(lastEntry)
            } else if texts.count > 1 {
                copyText(texts.joined(separator: "\n\n"), message: "")
                didChange()
            }

            let words = texts.joined(separator: " ").split(whereSeparator: \.isWhitespace).count
            var message: String
            if texts.isEmpty {
                message = readable.count == 1 ? "No text found in \(readable[0].lastPathComponent)" : "No text found"
            } else if readable.count == 1 {
                message = "Copied \(words) words from \(readable[0].lastPathComponent)"
            } else {
                message = "Copied \(words) words from \(texts.count) files"
            }
            if skippedPages > 0 { message += " · read the first \(DocumentReader.maxPDFPages) pages" }
            if !failures.isEmpty { message += " · couldn't open \(failures.count)" }
            HUD.shared.show(message, symbol: texts.isEmpty ? "exclamationmark.triangle" : "doc.text.magnifyingglass")
        }
    }

    func didChange() {
        revision += 1
    }

    func recent(limit: Int) -> [Entry] {
        (try? store.recent(limit: limit)) ?? []
    }

    func setPinned(_ pinned: Bool, entry: Entry) {
        guard let id = entry.id else { return }
        try? store.setPinned(pinned, id: id)
        didChange()
    }

    func delete(_ entry: Entry) {
        guard let id = entry.id else { return }
        try? store.delete(id: id)
        didChange()
    }

    func clearHistory() {
        let alert = NSAlert()
        alert.messageText = "Clear clipboard history?"
        alert.informativeText = "This deletes every item except pinned ones. It can't be undone."
        alert.addButton(withTitle: "Clear History")
        alert.addButton(withTitle: "Cancel")
        alert.buttons[0].hasDestructiveAction = true
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        try? store.clearUnpinned()
        didChange()
    }

    // MARK: Pause

    var isPaused: Bool {
        guard let pausedUntil else { return false }
        if pausedUntil > Date() { return true }
        self.pausedUntil = nil
        return false
    }

    /// Pauses capture for `duration` seconds, or until resumed when nil.
    func pause(for duration: TimeInterval?) {
        pausedUntil = duration.map { Date().addingTimeInterval($0) } ?? .distantFuture
    }

    func resume() {
        pausedUntil = nil
    }

    // MARK: Panel, paste, settings

    func togglePanel() {
        panel.toggle()
    }

    func showPanel() {
        panel.show()
    }

    #if DEBUG
    func debugShowPanel(query: String) {
        panel.show()
        panel.debugSearch(query)
    }
    #endif

    /// Puts an entry on the clipboard and pastes it into `target` (the app that was in front).
    func paste(_ entry: Entry, plainText: Bool, into target: NSRunningApplication?) {
        let changeCount = paster.write(entry, plainText: plainText, blobs: store.blobs)
        monitor.ignore(changeCount: changeCount)
        if let id = entry.id { try? store.markUsed(id: id) }
        didChange()
        paster.paste(into: target)
    }

    /// Puts an entry on the clipboard without pasting it.
    func copyToClipboard(_ entry: Entry) {
        let changeCount = paster.write(entry, plainText: false, blobs: store.blobs)
        monitor.ignore(changeCount: changeCount)
        didChange()
    }

    /// Copies a derived string (such as a table as Markdown) without adding it to history.
    func copyText(_ text: String, message: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        monitor.ignore(changeCount: pb.changeCount)
        if !message.isEmpty { HUD.shared.show(message, symbol: "doc.on.clipboard") }
    }

    func beginCapture(_ mode: CaptureMode) {
        panel.close()
        capture.begin(mode: mode)
    }

    #if DEBUG
    func debugCapture(rect: NSRect, mode: CaptureMode) {
        capture.captureWithoutSelection(rect: rect, mode: mode)
    }
    #endif

    func showSettings(tab: SettingsTab? = nil) {
        settingsWindow.show(tab: tab)
    }

    func showWelcome() {
        welcome.show()
    }
}
