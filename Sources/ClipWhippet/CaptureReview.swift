import AppKit
import SwiftUI

/// Shows text recognized from a screen capture in an editor, so it can be corrected before
/// it is copied and saved. Copy (⌘↩) hands back the edited text; Cancel (Esc) or closing
/// the window drops it. Either way, focus goes back to the app the user was in.
@MainActor
final class CaptureReviewController: NSObject, NSWindowDelegate {
    private var window: NSPanel?
    private var previousApp: NSRunningApplication?
    private var onCopy: ((String) -> Void)?

    var isShowing: Bool { window?.isVisible ?? false }

    /// - Parameters:
    ///   - near: the captured area in screen coordinates; the editor opens just below it.
    ///   - note: an extra line such as "2 QR codes saved".
    ///   - returnTo: the app to give focus back to when the editor closes.
    func show(text: String, image: CGImage, near rect: NSRect?, note: String?,
              returnTo app: NSRunningApplication?, onCopy: @escaping (String) -> Void) {
        close()  // A newer capture replaces an unfinished review.
        self.onCopy = onCopy
        previousApp = app

        let view = CaptureReviewView(
            text: text,
            image: NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height)),
            note: note,
            copy: { [weak self] edited in self?.finish(copying: edited) },
            cancel: { [weak self] in self?.finish(copying: nil) }
        )
        let panel = NSPanel(contentViewController: NSHostingController(rootView: view))
        panel.title = "Captured Text"
        panel.styleMask = [.titled, .closable, .resizable]
        panel.level = .floating
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.delegate = self
        panel.setContentSize(NSSize(width: 520, height: 400))
        panel.contentMinSize = NSSize(width: 380, height: 260)
        position(panel, near: rect)
        window = panel

        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
    }

    func close() {
        guard let window else { return }
        onCopy = nil
        window.delegate = nil
        window.close()
        self.window = nil
    }

    private func finish(copying text: String?) {
        let onCopy = onCopy
        close()
        previousApp?.activate()
        previousApp = nil
        if let text { onCopy?(text) }
    }

    func windowWillClose(_ notification: Notification) {
        // The close button counts as Cancel.
        window?.delegate = nil
        window = nil
        onCopy = nil
        previousApp?.activate()
        previousApp = nil
    }

    /// Below the captured area when there's room, otherwise above it, otherwise centered.
    private func position(_ panel: NSPanel, near rect: NSRect?) {
        guard let rect,
              let screen = NSScreen.screens.first(where: { $0.frame.intersects(rect) }) ?? NSScreen.main else {
            panel.center()
            return
        }
        let visible = screen.visibleFrame
        let size = panel.frame.size
        let gap: CGFloat = 12
        var origin = NSPoint(x: rect.midX - size.width / 2, y: rect.minY - gap - size.height)
        if origin.y < visible.minY { origin.y = rect.maxY + gap }
        if origin.y + size.height > visible.maxY {
            origin.y = visible.midY - size.height / 2
        }
        origin.x = min(max(origin.x, visible.minX + gap), visible.maxX - size.width - gap)
        panel.setFrameOrigin(origin)
    }
}

private struct CaptureReviewView: View {
    @State var text: String
    let image: NSImage
    let note: String?
    let copy: (String) -> Void
    let cancel: () -> Void
    @FocusState private var editorFocused: Bool

    private var trimmed: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var wordCount: Int { trimmed.split(whereSeparator: \.isWhitespace).count }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .scaledToFit()
                .frame(maxWidth: .infinity, maxHeight: 90)
                .background(.white)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))
                .accessibilityLabel("Captured area")

            TextEditor(text: $text)
                .font(.system(size: 14))
                .focused($editorFocused)
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))
                .accessibilityLabel("Recognized text")

            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(wordCount) word\(wordCount == 1 ? "" : "s")")
                    if let note { Text(note) }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                Spacer()
                Button("Cancel", action: cancel)
                    .keyboardShortcut(.cancelAction)
                Button("Copy") { copy(trimmed) }
                    .keyboardShortcut(.return, modifiers: .command)
                    .buttonStyle(.borderedProminent)
                    .disabled(trimmed.isEmpty)
                    .help("Copy the text and save it to history (⌘↩)")
            }
        }
        .padding(14)
        .frame(minWidth: 380, minHeight: 260)
        .onAppear { editorFocused = true }
    }
}
