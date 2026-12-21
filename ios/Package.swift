// swift-tools-version: 5.9
import PackageDescription

// App and widget compile Core/ directly. This package runs those same sources
// and the app's network transport independently of Xcode and Apple signing.
let package = Package(
    name: "MilkCore",
    platforms: [.iOS(.v17), .macOS(.v13)],
    targets: [
        .target(
            name: "MilkCore", path: ".",
            exclude: [
                "App/Account/AccountView.swift", "App/Account/SessionVault.swift", "App/Account/CloudAccount.swift",
                "App/Assets.xcassets", "App/DemoHistory.swift", "App/MilkTapApp.swift", "App/SettingsView.swift",
                "App/TrackerModel.swift", "App/Views",
                "AppTests", "Config", "CoreTests", "Shared", "UITests", "Widget", "scripts"
            ],
            sources: ["Core", "App/Account/Transport"]
        ),
        .testTarget(name: "MilkCoreTests", dependencies: ["MilkCore"], path: "CoreTests")
    ]
)
