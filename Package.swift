// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ReelSort",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "ReelSortCore", swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "ReelSort", dependencies: ["ReelSortCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "reelsort-cli", dependencies: ["ReelSortCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "ReelSortCoreTests", dependencies: ["ReelSortCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
