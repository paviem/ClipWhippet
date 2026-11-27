import ClipWhippetCore
import Combine
import Foundation

/// User preferences, saved in UserDefaults.
@MainActor
final class AppSettings: ObservableObject {
    private let defaults: UserDefaults

    /// Read text in copied images in the background (F6).
    @Published var autoOCR: Bool {
        didSet { defaults.set(autoOCR, forKey: Keys.autoOCR) }
    }

    /// Show captured screen text in an editor before copying it (F5).
    @Published var reviewCapturedText: Bool {
        didSet { defaults.set(reviewCapturedText, forKey: Keys.reviewCapturedText) }
    }

    /// Languages for text recognition, most preferred first. Empty means automatic.
    @Published var ocrLanguages: [String] {
        didSet { defaults.set(ocrLanguages, forKey: Keys.ocrLanguages) }
    }

    /// Days to keep unpinned items. 0 keeps them forever.
    @Published var retentionDays: Int {
        didSet { defaults.set(retentionDays, forKey: Keys.retentionDays) }
    }

    /// Most unpinned items to keep. 0 means no limit.
    @Published var maxItems: Int {
        didSet { defaults.set(maxItems, forKey: Keys.maxItems) }
    }

    /// Apps whose copies are never saved, by bundle ID.
    @Published var excludedBundleIDs: [String] {
        didSet { defaults.set(excludedBundleIDs, forKey: Keys.excludedBundleIDs) }
    }

    static let retentionChoices = [1, 7, 30, 90, 0]
    static let maxItemChoices = [500, 1_000, 5_000, 10_000, 0]

    private enum Keys {
        static let autoOCR = "autoOCR"
        static let reviewCapturedText = "reviewCapturedText"
        static let ocrLanguages = "ocrLanguages"
        static let retentionDays = "retentionDays"
        static let maxItems = "maxItems"
        static let excludedBundleIDs = "excludedBundleIDs"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.register(defaults: [
            Keys.autoOCR: true,
            Keys.reviewCapturedText: true,
            Keys.ocrLanguages: [String](),
            Keys.retentionDays: 30,
            Keys.maxItems: 5_000,
            Keys.excludedBundleIDs: PrivacyFilter.defaultExcludedBundleIDs.sorted(),
        ])
        autoOCR = defaults.bool(forKey: Keys.autoOCR)
        reviewCapturedText = defaults.bool(forKey: Keys.reviewCapturedText)
        ocrLanguages = defaults.stringArray(forKey: Keys.ocrLanguages) ?? []
        retentionDays = defaults.integer(forKey: Keys.retentionDays)
        maxItems = defaults.integer(forKey: Keys.maxItems)
        excludedBundleIDs = defaults.stringArray(forKey: Keys.excludedBundleIDs) ?? []
    }

    var retention: RetentionPolicy {
        RetentionPolicy(
            maxAge: retentionDays > 0 ? TimeInterval(retentionDays) * 24 * 3600 : nil,
            maxCount: maxItems > 0 ? maxItems : nil
        )
    }

    var privacyFilter: PrivacyFilter {
        PrivacyFilter(excludedBundleIDs: Set(excludedBundleIDs))
    }

    func resetExcludedApps() {
        excludedBundleIDs = PrivacyFilter.defaultExcludedBundleIDs.sorted()
    }
}
