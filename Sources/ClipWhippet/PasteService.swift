import AppKit
import ApplicationServices
import ClipWhippetCore

/// Writes entries back to the pasteboard and sends ⌘V to the target app.
@MainActor
final class PasteService {
    private var askedForAccessibility = false

    /// Writes an entry to the general pasteboard. Returns the new change count.
    func write(_ entry: Entry, plainText: Bool, blobs: BlobStore) -> Int {
        let pb = NSPasteboard.general
        pb.clearContents()
        let text = entry.text ?? ""

        switch entry.kind {
        case .text:
            pb.setString(text, forType: .string)
        case .url:
            pb.setString(text, forType: .string)
            if !plainText { pb.setString(text, forType: .URL) }
        case .richText:
            if !plainText, let path = entry.blobPath, let data = blobs.data(at: path), let type = entry.blobType {
                pb.setData(data, forType: NSPasteboard.PasteboardType(type))
            }
            pb.setString(text, forType: .string)
        case .image:
            // "Plain text" for an image pastes its recognized text, when there is some.
            if plainText, let ocr = entry.ocrText, !ocr.isEmpty {
                pb.setString(ocr, forType: .string)
            } else if let path = entry.blobPath, let data = blobs.data(at: path) {
                pb.setData(data, forType: .png)
            }
        case .table:
            // HTML pastes as a real table in Numbers, Excel, Pages and Mail; TSV covers the rest.
            if !plainText, let path = entry.blobPath, let data = blobs.data(at: path) {
                pb.setData(data, forType: .html)
            }
            pb.setString(text, forType: .string)
        case .file:
            let paths = text.split(separator: "\n").map(String.init)
            if plainText {
                pb.setString(text, forType: .string)
            } else {
                pb.writeObjects(paths.map { URL(fileURLWithPath: $0) as NSURL })
            }
        }
        return pb.changeCount
    }

    /// Sends ⌘V to `target`. Without Accessibility access, the item is left on the clipboard
    /// and a HUD tells the user to paste it themselves.
    func paste(into target: NSRunningApplication?) {
        guard AXIsProcessTrusted() else {
            if !askedForAccessibility {
                askedForAccessibility = true
                let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
                _ = AXIsProcessTrustedWithOptions(options)
            }
            HUD.shared.show("Copied — press ⌘V", symbol: "doc.on.clipboard")
            return
        }

        if let target, target != NSRunningApplication.current {
            target.activate()
        }
        // Give the target app a moment to become active and take key focus.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
            Self.sendCommandV()
        }
    }

    private static func sendCommandV() {
        let source = CGEventSource(stateID: .combinedSessionState)
        let vKey: CGKeyCode = 9 // kVK_ANSI_V
        let down = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: true)
        let up = CGEvent(keyboardEventSource: source, virtualKey: vKey, keyDown: false)
        down?.flags = .maskCommand
        up?.flags = .maskCommand
        down?.post(tap: .cghidEventTap)
        up?.post(tap: .cghidEventTap)
    }
}
