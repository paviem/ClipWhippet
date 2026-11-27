import AppKit
import ClipWhippetCore
import KeyboardShortcuts

@main
@MainActor
enum Main {
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

extension KeyboardShortcuts.Name {
    static let togglePanel = Self("togglePanel", default: .init(.v, modifiers: [.option, .command]))
    static let captureText = Self("captureText", default: .init(.o, modifiers: [.option, .command]))
    static let captureTable = Self("captureTable", default: .init(.t, modifiers: [.option, .command]))
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var model: AppModel?
    private var statusMenu: StatusMenuController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainMenu.install()

        let model: AppModel
        do {
            model = try AppModel()
        } catch {
            let alert = NSAlert()
            alert.messageText = "ClipWhippet couldn't open its history"
            alert.informativeText = "\(error.localizedDescription)\n\nLocation: \(Store.defaultDirectory.path)"
            alert.runModal()
            NSApp.terminate(nil)
            return
        }
        self.model = model
        statusMenu = StatusMenuController(model: model)

        KeyboardShortcuts.onKeyDown(for: .togglePanel) { [weak model] in
            MainActor.assumeIsolated { model?.togglePanel() }
        }
        KeyboardShortcuts.onKeyDown(for: .captureText) { [weak model] in
            MainActor.assumeIsolated { model?.beginCapture(.text) }
        }
        KeyboardShortcuts.onKeyDown(for: .captureTable) { [weak model] in
            MainActor.assumeIsolated { model?.beginCapture(.table) }
        }
        model.start()

        #if DEBUG
        // Lets scripts open the panel in debug builds:
        //   swift -e 'import Foundation; DistributedNotificationCenter.default().post(name: .init("com.clipwhippet.debug.showPanel"), object: nil)'
        DistributedNotificationCenter.default().addObserver(
            forName: .init("com.clipwhippet.debug.showPanel"), object: nil, queue: .main
        ) { [weak model] _ in
            MainActor.assumeIsolated { model?.showPanel() }
        }
        // Captures a fixed area without the overlay. userInfo: "rect" as an NSStringFromRect
        // string in AppKit screen coordinates, and optional "mode" = "table".
        DistributedNotificationCenter.default().addObserver(
            forName: .init("com.clipwhippet.debug.captureRect"), object: nil, queue: .main
        ) { [weak model] note in
            let rect = NSRectFromString(note.userInfo?["rect"] as? String ?? "")
            let mode: CaptureMode = note.userInfo?["mode"] as? String == "table" ? .table : .text
            MainActor.assumeIsolated { model?.debugCapture(rect: rect, mode: mode) }
        }
        // userInfo "command": "readFiles" (with "paths", newline-separated), "showSettings", "showWelcome", or "search" (with "query").
        DistributedNotificationCenter.default().addObserver(
            forName: .init("com.clipwhippet.debug.command"), object: nil, queue: .main
        ) { [weak model] note in
            let command = note.userInfo?["command"] as? String
            let paths = (note.userInfo?["paths"] as? String ?? "").split(separator: "\n").map { URL(fileURLWithPath: String($0)) }
            let query = note.userInfo?["query"] as? String ?? ""
            MainActor.assumeIsolated {
                switch command {
                case "readFiles": model?.readDroppedFiles(paths)
                case "showSettings": model?.showSettings(tab: paths.first.flatMap { SettingsTab(rawValue: $0.lastPathComponent) })
                case "showWelcome": model?.showWelcome()
                case "search": model?.debugShowPanel(query: query)
                default: break
                }
            }
        }
        #endif
    }
}
