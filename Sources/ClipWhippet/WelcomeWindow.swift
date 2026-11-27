import AppKit
import ApplicationServices
import KeyboardShortcuts
import SwiftUI

/// Permission checks and the System Settings panes that grant them.
@MainActor
enum Permissions {
    static var accessibility: Bool { AXIsProcessTrusted() }
    static var screenRecording: Bool { CGPreflightScreenCaptureAccess() }

    static func requestAccessibility() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        open("Privacy_Accessibility")
    }

    static func requestScreenRecording() {
        CGRequestScreenCaptureAccess()
        open("Privacy_ScreenCapture")
    }

    private static func open(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }
}

/// Shown once, on first launch: what the hotkeys do and which permissions to grant.
/// A menu bar app has no window of its own, so without this a new user sees nothing.
@MainActor
final class WelcomeWindowController {
    private static let shownKey = "welcomeShown"
    private var window: NSWindow?

    func showIfFirstLaunch() {
        guard !UserDefaults.standard.bool(forKey: Self.shownKey) else { return }
        UserDefaults.standard.set(true, forKey: Self.shownKey)
        show()
    }

    func show() {
        if window == nil {
            let view = WelcomeView { [weak self] in self?.window?.close() }
            let window = NSWindow(contentViewController: NSHostingController(rootView: view))
            window.title = "Welcome to ClipWhippet"
            window.styleMask = [.titled, .closable, .fullSizeContentView]
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.isReleasedWhenClosed = false
            window.center()
            self.window = window
        }
        NSApp.activate()
        window?.makeKeyAndOrderFront(nil)
    }
}

private struct WelcomeView: View {
    let done: () -> Void
    @State private var accessibility = Permissions.accessibility
    @State private var screenRecording = Permissions.screenRecording

    var body: some View {
        VStack(spacing: 18) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 80, height: 80)
            VStack(spacing: 4) {
                Text("Welcome to ClipWhippet").font(.title2.bold())
                Text("Your clipboard history and screen text reader live in the menu bar.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }

            VStack(alignment: .leading, spacing: 10) {
                shortcut(.togglePanel, symbol: "list.clipboard", "Open your clipboard history")
                shortcut(.captureText, symbol: "text.viewfinder", "Copy text from anywhere on screen")
                shortcut(.captureTable, symbol: "tablecells", "Copy a table from the screen")
                row(symbol: "arrow.down.doc", "Drop images or PDFs on the menu bar icon")
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))

            VStack(spacing: 8) {
                permission("Accessibility", detail: "to paste into other apps", granted: accessibility,
                           action: Permissions.requestAccessibility)
                permission("Screen Recording", detail: "to read text on screen", granted: screenRecording,
                           action: Permissions.requestScreenRecording)
                Text("Everything stays on this Mac. You can change these later in Settings.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Button("Get Started", action: done)
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .controlSize(.large)
        }
        .padding(.horizontal, 28)
        .padding(.top, 20)
        .padding(.bottom, 22)
        .frame(width: 460)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            accessibility = Permissions.accessibility
            screenRecording = Permissions.screenRecording
        }
    }

    private func shortcut(_ name: KeyboardShortcuts.Name, symbol: String, _ text: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).frame(width: 20).foregroundStyle(.tint)
            Text(text)
            Spacer(minLength: 8)
            Text(name.shortcut?.description ?? "Not set")
                .font(.body.monospaced())
                .foregroundStyle(.secondary)
        }
    }

    private func row(symbol: String, _ text: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).frame(width: 20).foregroundStyle(.tint)
            Text(text)
        }
    }

    private func permission(_ title: String, detail: String, granted: Bool, action: @escaping () -> Void) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if granted {
                Label("Granted", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            } else {
                Button("Allow…", action: action)
            }
        }
    }
}
