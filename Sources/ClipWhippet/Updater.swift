import AppKit
import Combine
import Sparkle

/// Checks for and installs updates with Sparkle. Updates are EdDSA-signed and listed in
/// the appcast at `SUFeedURL`; checks run daily unless turned off in Settings.
@MainActor
final class Updater: NSObject, ObservableObject, SPUStandardUserDriverDelegate {
    private var controller: SPUStandardUpdaterController!

    @Published var automaticallyChecks = false {
        didSet {
            if controller.updater.automaticallyChecksForUpdates != automaticallyChecks {
                controller.updater.automaticallyChecksForUpdates = automaticallyChecks
            }
        }
    }
    @Published private(set) var canCheckForUpdates = false
    private var canCheckSink: AnyCancellable?

    override init() {
        super.init()
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: self)
        automaticallyChecks = controller.updater.automaticallyChecksForUpdates
        canCheckSink = controller.updater.publisher(for: \.canCheckForUpdates)
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.canCheckForUpdates = $0 }
    }

    func checkForUpdates() {
        // A menu bar app is usually in the background; bring its windows forward.
        NSApp.activate()
        controller.checkForUpdates(nil)
    }

    var currentVersion: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
    }

    // MARK: SPUStandardUserDriverDelegate

    /// Menu bar apps have no Dock icon, so scheduled update alerts can go unnoticed.
    /// Opting in lets Sparkle show gentler reminders instead of stealing focus.
    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }
}
