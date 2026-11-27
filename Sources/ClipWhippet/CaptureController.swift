import AppKit
import ClipWhippetCore
import CoreGraphics
import ImageIO
import ScreenCaptureKit
import UniformTypeIdentifiers

/// Runs a screen capture: select an area, grab it with ScreenCaptureKit, recognize text,
/// barcodes or a table with Vision, then copy the result and save it to history.
@MainActor
final class CaptureController {
    private unowned let model: AppModel
    private let overlay = SelectionOverlay()
    private let review = CaptureReviewController()
    private var previousApp: NSRunningApplication?
    private var isWorking = false

    init(model: AppModel) {
        self.model = model
    }

    func begin(mode: CaptureMode) {
        guard !overlay.isActive, !isWorking else { return }
        guard ensureScreenRecordingAccess() else { return }

        let front = NSWorkspace.shared.frontmostApplication
        previousApp = front == NSRunningApplication.current ? nil : front
        overlay.begin(mode: mode) { [weak self] rect, mode in
            self?.selectionFinished(rect: rect, mode: mode)
        }
    }

    #if DEBUG
    /// Captures `rect` directly, skipping the selection overlay. For scripted testing.
    func captureWithoutSelection(rect: NSRect, mode: CaptureMode) {
        Self.log("debug capture requested: \(rect), working=\(isWorking), access=\(CGPreflightScreenCaptureAccess())")
        guard !isWorking, ensureScreenRecordingAccess() else { return }
        previousApp = nil
        selectionFinished(rect: rect, mode: mode)
    }
    #endif

    private func selectionFinished(rect: NSRect?, mode: CaptureMode) {
        // Hand focus back to the app the user was in, unless the text editor may open:
        // then ClipWhippet keeps focus so the editor can take it, and returns it on close.
        let keepFocus = rect != nil && model.settings.reviewCapturedText
        if !keepFocus { previousApp?.activate() }
        guard let rect else { return }
        isWorking = true
        Task {
            defer {
                isWorking = false
                if keepFocus, !review.isShowing { previousApp?.activate() }
            }
            do {
                // Let the overlay leave the screen before grabbing it.
                try await Task.sleep(for: .milliseconds(80))
                let started = ContinuousClock.now
                let image = try await SCScreenshotManager.captureImage(in: Self.displayRect(fromScreenRect: rect))
                Self.log("grabbed \(image.width)×\(image.height) px after \(ContinuousClock.now - started)")
                #if DEBUG
                try? Self.pngData(image).write(to: Store.defaultDirectory.appendingPathComponent("debug-last-capture.png"))
                #endif
                try await process(image, mode: mode, rect: rect)
                Self.log("capture \(mode) of \(Int(rect.width))×\(Int(rect.height)) took \(ContinuousClock.now - started)")
            } catch {
                Self.log("capture failed: \(error)")
                HUD.shared.show("Capture failed: \(error.localizedDescription)", symbol: "exclamationmark.triangle")
            }
        }
    }

    static func log(_ message: String) {
        #if DEBUG
        // Debug builds also append to debug.log in the data folder, for scripted testing.
        let line = "\(Date().formatted(.iso8601)) \(message)\n"
        let url = Store.defaultDirectory.appendingPathComponent("debug.log")
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            try? handle.close()
        } else {
            try? Data(line.utf8).write(to: url)
        }
        #endif
    }

    // MARK: Recognition

    private func process(_ image: CGImage, mode: CaptureMode, rect: NSRect) async throws {
        let png = try Self.pngData(image)
        let source = SourceApp(bundleID: Bundle.main.bundleIdentifier, name: "Screen Capture")

        if mode == .table {
            let document = try await OCRService.recognizeDocument(in: image, languages: model.settings.ocrLanguages)
            if let rows = document.tables.first {
                let entry = try await save(CapturedItem(.table(rows: rows, image: png), source: source))
                model.copyToClipboard(entry)
                let size = TableFormatter.dimensions(rows)
                HUD.shared.show("Copied table (\(size.rows) × \(size.columns))", symbol: "tablecells")
                return
            }
            // No table: fall back to plain text below.
        }

        async let textResult = OCRService.recognizeText(in: image, languages: model.settings.ocrLanguages)
        async let codesResult = OCRService.detectBarcodes(in: image)
        let text = try await textResult.trimmingCharacters(in: .whitespacesAndNewlines)
        let codes = (try? await codesResult) ?? []
        Self.log("recognized \(text.count) characters, \(codes.count) codes")

        // Each barcode payload becomes its own history entry.
        var codeEntries: [Entry] = []
        for payload in codes {
            let payloadItem: CapturedItem.Payload = PasteboardReader.isWebURL(payload) ? .url(payload) : .text(payload)
            codeEntries.append(try await save(CapturedItem(payloadItem, source: source)))
        }

        let prefix = mode == .table ? "No table found. " : ""
        let codesNote = codes.isEmpty ? nil : "\(codes.count) code\(codes.count == 1 ? "" : "s") saved"
        if !text.isEmpty, model.settings.reviewCapturedText {
            // Let the user correct the text first; nothing is copied or saved until they do.
            let note = [mode == .table ? "No table found." : nil, codesNote].compactMap { $0 }.joined(separator: " · ")
            review.show(text: text, image: image, near: rect, note: note.isEmpty ? nil : note, returnTo: previousApp) { [weak self] edited in
                Task { await self?.copyCapturedText(edited, image: png, source: source, prefix: "") }
            }
        } else if !text.isEmpty {
            await copyCapturedText(text, image: png, source: source, prefix: prefix, codesNote: codesNote)
        } else if let first = codeEntries.first {
            model.copyToClipboard(first)
            HUD.shared.show("Copied code: \(Self.shortened(first.text ?? ""))", symbol: "qrcode.viewfinder")
        } else {
            HUD.shared.show(mode == .table ? "No table or text found" : "No text found", symbol: "text.viewfinder")
        }
    }

    /// Saves captured text (with the captured image) to history and copies it.
    private func copyCapturedText(_ text: String, image png: Data, source: SourceApp, prefix: String, codesNote: String? = nil) async {
        do {
            let entry = try await save(CapturedItem(.capture(text: text, image: png), source: source))
            model.copyToClipboard(entry)
            let words = text.split(whereSeparator: \.isWhitespace).count
            var message = "\(prefix)Copied \(words) word\(words == 1 ? "" : "s")"
            if let codesNote { message += " · \(codesNote)" }
            HUD.shared.show(message, symbol: "text.viewfinder")
        } catch {
            HUD.shared.show("Couldn't save the text: \(error.localizedDescription)", symbol: "exclamationmark.triangle")
        }
    }

    private func save(_ item: CapturedItem) async throws -> Entry {
        let store = model.store
        return try await Task.detached(priority: .userInitiated) { try store.save(item) }.value
    }

    // MARK: Permission

    private func ensureScreenRecordingAccess() -> Bool {
        if CGPreflightScreenCaptureAccess() { return true }
        // Adds ClipWhippet to the Screen Recording list and, the first time, shows the system prompt.
        CGRequestScreenCaptureAccess()

        let alert = NSAlert()
        alert.messageText = "ClipWhippet needs Screen Recording access"
        alert.informativeText = """
        To read text on your screen, turn on ClipWhippet in System Settings → Privacy & Security → \
        Screen & System Audio Recording. Captures are processed on this Mac and never uploaded.

        macOS may ask you to quit and reopen ClipWhippet afterwards.
        """
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
        return false
    }

    // MARK: Helpers

    /// Converts an AppKit screen rect (origin at the bottom left of the main display) to the
    /// display space ScreenCaptureKit expects (origin at the top left of the main display).
    static func displayRect(fromScreenRect rect: NSRect) -> CGRect {
        let mainHeight = NSScreen.screens.first?.frame.height ?? 0
        return CGRect(x: rect.minX, y: mainHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    static func pngData(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else {
            throw BlobError.writeFailed
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { throw BlobError.writeFailed }
        return data as Data
    }

    static func shortened(_ text: String, limit: Int = 40) -> String {
        text.count > limit ? String(text.prefix(limit)) + "…" : text
    }
}
