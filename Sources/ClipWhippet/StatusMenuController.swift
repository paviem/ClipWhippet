import AppKit
import ClipWhippetCore
import Combine

/// The menu bar icon and its menu. The menu is rebuilt each time it opens.
@MainActor
final class StatusMenuController: NSObject, NSMenuDelegate, NSWindowDelegate, NSDraggingDestination {
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private unowned let model: AppModel
    private var pauseSink: AnyCancellable?

    init(model: AppModel) {
        self.model = model
        super.init()
        menu.delegate = self
        menu.autoenablesItems = false
        statusItem.menu = menu
        updateIcon(paused: false)
        pauseSink = model.$pausedUntil.sink { [weak self] until in
            self?.updateIcon(paused: until != nil)
        }

        // Drop images or PDFs on the icon to read their text. The status item's window
        // passes drag messages to its delegate.
        if let window = statusItem.button?.window {
            window.registerForDraggedTypes([.fileURL])
            window.delegate = self
        }
    }

    // MARK: Drop to OCR

    private func droppedURLs(_ sender: NSDraggingInfo) -> [URL] {
        let urls = sender.draggingPasteboard.readObjects(
            forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]
        ) as? [URL] ?? []
        return urls.filter(DocumentReader.canRead)
    }

    func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard !droppedURLs(sender).isEmpty else { return [] }
        statusItem.button?.highlight(true)
        return .copy
    }

    func draggingExited(_ sender: NSDraggingInfo?) {
        statusItem.button?.highlight(false)
    }

    func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        statusItem.button?.highlight(false)
        let urls = droppedURLs(sender)
        guard !urls.isEmpty else { return false }
        model.readDroppedFiles(urls)
        return true
    }

    private func updateIcon(paused: Bool) {
        let name = paused ? "pause.circle" : "list.clipboard"
        let image = NSImage(systemSymbolName: name, accessibilityDescription: paused ? "ClipWhippet (paused)" : "ClipWhippet")
        image?.isTemplate = true
        statusItem.button?.image = image
        statusItem.button?.toolTip = paused ? "ClipWhippet — capture paused" : "ClipWhippet"
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        // The app that was in front before the menu opened receives the paste.
        let target = NSWorkspace.shared.frontmostApplication

        menu.addItem(ActionMenuItem(title: "Open Clipboard Panel") { [unowned model] in model.showPanel() })
        menu.addItem(ActionMenuItem(title: "Capture Text") { [unowned model] in model.beginCapture(.text) })
        menu.addItem(ActionMenuItem(title: "Capture Table") { [unowned model] in model.beginCapture(.table) })
        menu.addItem(ActionMenuItem(title: "Read Text from File…") { [unowned model] in model.chooseFilesToRead() })
        menu.addItem(.separator())

        let recent = model.recent(limit: 10)
        if recent.isEmpty {
            let empty = NSMenuItem(title: "No items yet", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        } else {
            menu.addItem(NSMenuItem.sectionHeader(title: "Recent"))
            for entry in recent {
                let item = ActionMenuItem(title: Self.menuTitle(for: entry)) { [unowned model] in
                    // Let the menu finish closing before pasting.
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                        model.paste(entry, plainText: false, into: target)
                    }
                }
                item.image = Self.menuImage(for: entry, blobs: model.store.blobs)
                item.toolTip = entry.text.map { String($0.prefix(500)) }
                menu.addItem(item)
            }
        }

        menu.addItem(.separator())
        if model.isPaused {
            let until = model.pausedUntil ?? .distantFuture
            let title = until == .distantFuture
                ? "Resume Capture"
                : "Resume Capture (paused until \(until.formatted(date: .omitted, time: .shortened)))"
            menu.addItem(ActionMenuItem(title: title) { [unowned model] in model.resume() })
        } else {
            let pause = NSMenuItem(title: "Pause Capture", action: nil, keyEquivalent: "")
            let submenu = NSMenu()
            submenu.addItem(ActionMenuItem(title: "For 15 Minutes") { [unowned model] in model.pause(for: 15 * 60) })
            submenu.addItem(ActionMenuItem(title: "For 1 Hour") { [unowned model] in model.pause(for: 3600) })
            submenu.addItem(ActionMenuItem(title: "Until I Resume") { [unowned model] in model.pause(for: nil) })
            pause.submenu = submenu
            menu.addItem(pause)
        }
        menu.addItem(ActionMenuItem(title: "Clear History…") { [unowned model] in model.clearHistory() })

        menu.addItem(.separator())
        menu.addItem(ActionMenuItem(title: "Settings…", key: ",") { [unowned model] in model.showSettings() })
        if let updater = model.updater {
            let item = ActionMenuItem(title: "Check for Updates…") { updater.checkForUpdates() }
            item.isEnabled = updater.canCheckForUpdates
            menu.addItem(item)
        }
        menu.addItem(ActionMenuItem(title: "Quit ClipWhippet", key: "q") { NSApp.terminate(nil) })
    }

    static func menuTitle(for entry: Entry) -> String {
        let text = entry.previewText
        return text.count > 50 ? String(text.prefix(50)) + "…" : text
    }

    static func menuImage(for entry: Entry, blobs: BlobStore) -> NSImage? {
        if entry.kind == .image, let thumb = entry.thumbPath,
           let image = ThumbnailCache.shared.image(at: blobs.url(for: thumb))?.copy() as? NSImage {
            image.size = NSSize(width: 18, height: 18 * image.size.height / max(image.size.width, 1))
            return image
        }
        let symbol = NSImage(systemSymbolName: entry.kind.symbolName, accessibilityDescription: nil)
        symbol?.isTemplate = true
        return symbol
    }
}

/// A menu item that runs a closure.
final class ActionMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, key: String = "", handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: key)
        target = self
    }

    required init(coder: NSCoder) {
        fatalError("not used")
    }

    @objc private func fire() {
        handler()
    }
}
