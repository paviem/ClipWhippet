import Foundation

/// Decides which apps' copies are never saved.
public struct PrivacyFilter: Sendable, Equatable {
    public var excludedBundleIDs: Set<String>

    public init(excludedBundleIDs: Set<String> = PrivacyFilter.defaultExcludedBundleIDs) {
        self.excludedBundleIDs = excludedBundleIDs
    }

    /// Common password managers. Most also mark their copies as concealed, which is checked
    /// separately; this list catches the ones that don't.
    public static let defaultExcludedBundleIDs: Set<String> = [
        "com.apple.Passwords",
        "com.apple.keychainaccess",
        "com.1password.1password",
        "com.agilebits.onepassword7",
        "com.bitwarden.desktop",
        "org.keepassxc.keepassxc",
        "com.lastpass.LastPass",
        "com.dashlane.dashlanephonefinal",
        "in.sinew.Enpass-Desktop",
        "me.proton.pass.electron",
    ]

    public func allows(sourceBundleID: String?) -> Bool {
        guard let sourceBundleID else { return true }
        return !excludedBundleIDs.contains(sourceBundleID)
    }
}

/// How long history is kept. Pinned items are exempt.
public struct RetentionPolicy: Sendable, Equatable {
    public var maxAge: TimeInterval?
    public var maxCount: Int?

    public init(maxAge: TimeInterval? = 30 * 24 * 3600, maxCount: Int? = 5_000) {
        self.maxAge = maxAge
        self.maxCount = maxCount
    }

    public static let `default` = RetentionPolicy()
}
