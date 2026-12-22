// swift-tools-version: 5.9
import PackageDescription

// Identical sources run in the application, extensions and portable tests.
let package = Package(
    name: "MilkCore",
    platforms: [.iOS(.v17), .macOS(.v13)],
    targets: [
        .target(name: "MilkCore", path: "Core"),
        .testTarget(name: "MilkCoreTests", dependencies: ["MilkCore"], path: "CoreTests")
    ]
)
