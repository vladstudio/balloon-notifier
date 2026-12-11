// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "balloon-notifier",
    platforms: [.macOS(.v15)],
    targets: [
        .target(
            name: "BalloonCore",
            path: "Sources/BalloonCore"
        ),
        .executableTarget(
            name: "balloon-notifier",
            dependencies: ["BalloonCore"],
            path: "Sources/BalloonNotifier"
        ),
        .testTarget(
            name: "BalloonCoreTests",
            dependencies: ["BalloonCore"],
            path: "Tests/BalloonCoreTests"
        ),
    ]
)
