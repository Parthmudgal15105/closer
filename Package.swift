// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Closer",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "Closer", targets: ["Closer"])],
    targets: [
        .target(name: "CloserCore"),
        .target(name: "CloserPlatform", dependencies: ["CloserCore"]),
        .executableTarget(name: "Closer", dependencies: ["CloserCore", "CloserPlatform"]),
        .executableTarget(name: "CloserSmoke", dependencies: ["CloserCore", "CloserPlatform"]),
        .executableTarget(name: "CloserFixture"),
        .testTarget(name: "CloserCoreTests", dependencies: ["CloserCore"]),
        .testTarget(name: "CloserAppTests", dependencies: ["Closer", "CloserPlatform", "CloserFixture"])
    ]
)
