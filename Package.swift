// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MediaKit",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "MediaKit",
            path: "Sources/MediaKit",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
