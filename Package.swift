// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MeinNotch",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "MeinNotch",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
