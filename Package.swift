// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "HueToolbar",
    platforms: [
        .macOS(.v13)
    ],
    targets: [
        .executableTarget(
            name: "HueToolbar",
            path: "Sources/HueToolbar"
        )
    ]
)
