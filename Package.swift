// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "DevDeck",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "DevDeckCore", swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "DevDeck", dependencies: ["DevDeckCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "DevDeckCoreTests", dependencies: ["DevDeckCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
