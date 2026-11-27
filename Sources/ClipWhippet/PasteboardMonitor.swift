import AppKit
import ClipWhippetCore

/// Watches the general pasteboard. macOS has no change notification, so this checks
/// `changeCount` twice a second, which costs almost nothing.
@MainActor
final class PasteboardMonitor {
    var filter: PrivacyFilter
    var isPaused: () -> Bool = { false }
    var onCapture: (CapturedItem) -> Void = { _ in }

    private let pasteboard = NSPasteboard.general
    private var timer: Timer?
    private var lastChangeCount: Int
    private var ignoredChangeCount: Int?

    init(filter: PrivacyFilter) {
        self.filter = filter
        lastChangeCount = pasteboard.changeCount
    }

    func start() {
        lastChangeCount = pasteboard.changeCount
        let timer = Timer(timeInterval: 0.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = 0.2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    /// Skips a change ClipWhippet made itself when pasting.
    func ignore(changeCount: Int) {
        ignoredChangeCount = changeCount
    }

    private func tick() {
        let changeCount = pasteboard.changeCount
        guard changeCount != lastChangeCount else { return }
        lastChangeCount = changeCount
        guard changeCount != ignoredChangeCount, !isPaused() else { return }

        let front = NSWorkspace.shared.frontmostApplication
        let source = SourceApp(bundleID: front?.bundleIdentifier, name: front?.localizedName)
        guard filter.allows(sourceBundleID: source.bundleID),
              let item = PasteboardReader.read(pasteboard, source: source) else { return }
        onCapture(item)
    }
}
