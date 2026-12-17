// swift-tools-version:6.0
import PackageDescription

// The app layer shared by the Apple TV and iPhone apps: playback (PlaybackViewModel and its
// stream cascade, the HLS proxy, the WebM remuxer), sign-in, settings and the other services
// behind the screens. No views: SmartTubeTV draws the tvOS ones.
let package = Package(
    name: "SmartTubeKit",
    defaultLocalization: "en",
    platforms: [
        .tvOS("26.0"),  // not the app's 26.6: CI tests on the newest simulator GitHub has (26.5); .v26 needs swift-tools-version 6.2
        .iOS("26.0"),
    ],
    products: [
        .library(name: "SmartTubeKit", targets: ["SmartTubeKit"])
    ],
    dependencies: [
        .package(path: "../SmartTubeCore")
    ],
    targets: [
        .target(
            name: "SmartTubeKit",
            dependencies: [.product(name: "SmartTubeCore", package: "SmartTubeCore")],
            path: "Sources/SmartTubeKit",
            resources: [
                .copy("Resources/yt.solver.lib.min.js"),
                .copy("Resources/yt.solver.core.min.js"),
            ],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "SmartTubeKitTests",
            dependencies: [
                "SmartTubeKit",
                .product(name: "SmartTubeCore", package: "SmartTubeCore"),
            ],
            path: "Tests/SmartTubeKitTests",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
