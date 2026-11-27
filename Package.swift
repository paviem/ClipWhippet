// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "ClipWhippet",
    platforms: [.macOS(.v26)],
    products: [
        .executable(name: "ClipWhippet", targets: ["ClipWhippet"]),
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.0.0"),
        .package(url: "https://github.com/sindresorhus/KeyboardShortcuts.git", from: "2.0.0"),
        .package(url: "https://github.com/sparkle-project/Sparkle.git", from: "2.6.0"),
    ],
    targets: [
        // Storage, search, pasteboard parsing and privacy rules. No UI, fully testable.
        .target(
            name: "ClipWhippetCore",
            dependencies: [.product(name: "GRDB", package: "GRDB.swift")]
        ),
        // The menu bar app: status item, quick panel, paste, settings.
        .executableTarget(
            name: "ClipWhippet",
            dependencies: [
                "ClipWhippetCore",
                .product(name: "KeyboardShortcuts", package: "KeyboardShortcuts"),
                .product(name: "Sparkle", package: "Sparkle"),
            ]
        ),
        .testTarget(
            name: "ClipWhippetCoreTests",
            dependencies: ["ClipWhippetCore"]
        ),
    ]
)
