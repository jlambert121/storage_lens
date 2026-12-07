// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "StorageLens",
    platforms: [.macOS(.v15)],
    targets: [
        .target(name: "StorageLensCore"),
        .executableTarget(name: "StorageLens", dependencies: ["StorageLensCore"]),
        .testTarget(name: "StorageLensCoreTests", dependencies: ["StorageLensCore"]),
    ]
)
