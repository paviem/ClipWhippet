import AppKit
import ClipWhippetCore
import Combine
import SwiftUI

/// A borderless panel that takes keyboard focus without activating ClipWhippet, so the app
/// you were using stays in front and receives the paste.
final class QuickPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class PanelController: NSObject, NSWindowDelegate {
    static let size = NSSize(width: 460, height: 520)

    private let panel: QuickPanel
    private let state: PanelState
    private weak var model: AppModel?
    private var keyMonitor: Any?
    private var targetApp: NSRunningApplication?
    private var revisionSink: AnyCancellable?

    init(model: AppModel) {
        self.model = model
        state = PanelState(store: model.store)
        panel = QuickPanel(
            contentRect: NSRect(origin: .zero, size: Self.size),
            styleMask: [.borderless, .nonactivatingPanel, .resizable],
            backing: .buffered,
            defer: true
        )
        super.init()

        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.minSize = NSSize(width: 360, height: 300)
        panel.delegate = self

        let root = PanelView(
            state: state, blobs: model.store.blobs,
            onAction: { [weak self] action, index in self?.perform(action, at: index) },
            onDropFiles: { [weak model] urls in model?.readDroppedFiles(urls) }
        )
        let hosting = NSHostingView(rootView: root)
        hosting.sizingOptions = []
        panel.contentView = hosting

        revisionSink = model.$revision.sink { [weak self] _ in
            // Refresh after the change has been published.
            DispatchQueue.main.async { self?.refreshIfVisible() }
        }
    }

    var isVisible: Bool { panel.isVisible }

    func toggle() {
        isVisible ? close() : show()
    }

    #if DEBUG
    func debugSearch(_ query: String) {
        state.query = query
    }
    #endif

    func show() {
        let front = NSWorkspace.shared.frontmostApplication
        targetApp = front == NSRunningApplication.current ? nil : front

        state.reset()
        positionNearMouse()
        panel.makeKeyAndOrderFront(nil)
        panel.invalidateShadow()
        installKeyMonitor()
        state.focusSearch()
    }

    func close() {
        removeKeyMonitor()
        panel.orderOut(nil)
    }

    func windowDidResignKey(_ notification: Notification) {
        close()
    }

    private func refreshIfVisible() {
        if panel.isVisible { state.refresh(keepSelection: true) }
    }

    private func positionNearMouse() {
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        var size = panel.frame.size
        size.width = min(size.width, visible.width - 16)
        size.height = min(size.height, visible.height - 16)

        // Open just below and to the right of the pointer, kept fully on screen.
        var origin = NSPoint(x: mouse.x - 24, y: mouse.y - size.height + 24)
        origin.x = min(max(origin.x, visible.minX + 8), visible.maxX - size.width - 8)
        origin.y = min(max(origin.y, visible.minY + 8), visible.maxY - size.height - 8)
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
    }

    // MARK: Keyboard

    private func installKeyMonitor() {
        removeKeyMonitor()
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let handled = MainActor.assumeIsolated { () -> Bool in
                guard let self, self.panel.isKeyWindow else { return false }
                return self.handle(event)
            }
            return handled ? nil : event
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    /// Returns true when the key was used by the panel.
    private func handle(_ event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let command = mods.contains(.command)
        let shift = mods.contains(.shift)

        switch event.keyCode {
        case 53: // Esc
            close()
            return true
        case 125: // ↓
            state.moveSelection(by: 1)
            return true
        case 126: // ↑
            state.moveSelection(by: -1)
            return true
        case 36, 76: // Return, Enter
            activate(index: state.selection, plainText: shift)
            return true
        case 48: // Tab cycles the filter chips
            state.cycleFilter(forward: !shift)
            return true
        case 51 where command: // ⌘⌫
            perform(.delete, at: state.selection)
            return true
        default:
            break
        }

        guard command, let key = event.charactersIgnoringModifiers?.lowercased() else { return false }
        if key == "p" {
            perform(.togglePin, at: state.selection)
            return true
        }
        if let digit = Int(key), (1...9).contains(digit) {
            activate(index: digit - 1, plainText: shift)
            return true
        }
        return false
    }

    private func activate(index: Int, plainText: Bool) {
        perform(plainText ? .pastePlain : .paste, at: index)
    }

    private func perform(_ action: PanelAction, at index: Int) {
        guard state.results.indices.contains(index), let model else { return }
        let entry = state.results[index]
        switch action {
        case .paste, .pastePlain:
            let target = targetApp
            close()
            model.paste(entry, plainText: action == .pastePlain, into: target)
        case .togglePin:
            model.setPinned(!entry.pinned, entry: entry)
        case .delete:
            model.delete(entry)
        case .copyMarkdown:
            close()
            model.copyText(TableFormatter.markdown(entry.tableRows), message: "Copied table as Markdown")
        case .copyCSV:
            close()
            model.copyText(TableFormatter.csv(entry.tableRows), message: "Copied table as CSV")
        }
    }
}

enum PanelAction {
    case paste, pastePlain, togglePin, delete, copyMarkdown, copyCSV
}

/// What the panel shows: the query, the active filter, results and selection.
@MainActor
final class PanelState: ObservableObject {
    @Published var query = "" {
        didSet { if query != oldValue { refresh(keepSelection: false) } }
    }
    @Published var filter: EntryFilter = .all {
        didSet { if filter != oldValue { refresh(keepSelection: false) } }
    }
    @Published private(set) var results: [Entry] = []
    @Published var selection = 0
    /// Changes whenever the search field should take focus.
    @Published private(set) var focusRequest = 0

    private let store: Store

    init(store: Store) {
        self.store = store
    }

    var selectedEntry: Entry? {
        results.indices.contains(selection) ? results[selection] : nil
    }

    func reset() {
        query = ""
        filter = .all
        refresh(keepSelection: false)
    }

    func refresh(keepSelection: Bool) {
        let selectedID = keepSelection ? selectedEntry?.id : nil
        results = (try? store.entries(matching: query, filter: filter)) ?? []
        if let selectedID, let index = results.firstIndex(where: { $0.id == selectedID }) {
            selection = index
        } else {
            selection = keepSelection ? min(selection, max(results.count - 1, 0)) : 0
        }
    }

    func moveSelection(by delta: Int) {
        guard !results.isEmpty else { return }
        selection = min(max(selection + delta, 0), results.count - 1)
    }

    func cycleFilter(forward: Bool) {
        let all = EntryFilter.allCases
        let index = all.firstIndex(of: filter) ?? 0
        filter = all[(index + (forward ? 1 : all.count - 1)) % all.count]
    }

    func focusSearch() {
        focusRequest += 1
    }
}
