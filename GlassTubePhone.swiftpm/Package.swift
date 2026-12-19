// swift-tools-version: 6.0
import AppleProductTypes
import PackageDescription

// GlassTube for iPhone and iPad: SwiftUI screens over the same app layer as the Apple TV app
// (GlassTubeKit). An app package, so it builds with `xcodebuild` and opens in Xcode without
// a project file. On iPad the window can take any size (Split View, Slide Over, Stage Manager)
// and several windows can be open: the package's default scene manifest allows them.
let package = Package(
    name: "GlassTubePhone",
    defaultLocalization: "en",
    platforms: [
        .iOS("26.0")
    ],
    products: [
        .iOSApplication(
            name: "GlassTube",
            targets: ["GlassTubePhone"],
            bundleIdentifier: "com.radiomyme.glasstube.iphone",
            displayVersion: "1.0",
            bundleVersion: "1",
            // The Apple TV app's icon, its layers put together on a square.
            appIcon: .asset("AppIcon"),
            accentColor: .presetColor(.red),
            supportedDeviceFamilies: [.pad, .phone],
            // Upside down only on iPad: an iPhone has no use for it.
            supportedInterfaceOrientations: [
                .portrait,
                .landscapeLeft,
                .landscapeRight,
                .portraitUpsideDown(.when(deviceFamilies: [.pad])),
            ],
            appCategory: .entertainment,
            // The background audio mode: a video goes on playing, sound only, in the background.
            additionalInfoPlistContentFilePath: "AdditionalInfo.plist"
        )
    ],
    dependencies: [
        .package(path: "../GlassTubeKit")
    ],
    targets: [
        .executableTarget(
            name: "GlassTubePhone",
            dependencies: [.product(name: "GlassTubeKit", package: "GlassTubeKit")],
            path: "Sources",
            swiftSettings: [.swiftLanguageMode(.v6)]
        )
    ]
)
