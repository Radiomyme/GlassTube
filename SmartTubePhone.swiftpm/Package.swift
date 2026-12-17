// swift-tools-version: 6.0
import AppleProductTypes
import PackageDescription

// GlassTube for iPhone: SwiftUI screens over the same app layer as the Apple TV app
// (SmartTubeKit). An app package, so it builds with `xcodebuild` and opens in Xcode without
// a project file.
let package = Package(
    name: "SmartTubePhone",
    defaultLocalization: "en",
    platforms: [
        .iOS("26.0")
    ],
    products: [
        .iOSApplication(
            name: "GlassTube",
            targets: ["SmartTubePhone"],
            bundleIdentifier: "com.radiomyme.glasstube.iphone",
            displayVersion: "1.0",
            bundleVersion: "1",
            // The Apple TV app's icon, its layers put together on a square.
            appIcon: .asset("AppIcon"),
            accentColor: .presetColor(.red),
            supportedDeviceFamilies: [.phone],
            supportedInterfaceOrientations: [.portrait, .landscapeLeft, .landscapeRight],
            appCategory: .entertainment,
            // The background audio mode: a video goes on playing, sound only, in the background.
            additionalInfoPlistContentFilePath: "AdditionalInfo.plist"
        )
    ],
    dependencies: [
        .package(path: "../SmartTubeKit")
    ],
    targets: [
        .executableTarget(
            name: "SmartTubePhone",
            dependencies: [.product(name: "SmartTubeKit", package: "SmartTubeKit")],
            path: "Sources",
            swiftSettings: [.swiftLanguageMode(.v6)]
        )
    ]
)
