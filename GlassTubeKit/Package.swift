// swift-tools-version:6.0
import PackageDescription

// The app layer shared by the Apple TV and iPhone apps: playback (PlaybackViewModel and its
// stream cascade, the HLS proxy, the WebM remuxer), sign-in, settings and the other services
// behind the screens. No views: GlassTubeTV draws the tvOS ones.
let package = Package(
    name: "GlassTubeKit",
    defaultLocalization: "en",
    platforms: [
        .tvOS("26.0"),  // not the app's 26.6: CI tests on the newest simulator GitHub has (26.5); .v26 needs swift-tools-version 6.2
        .iOS("26.0"),
    ],
    products: [
        .library(name: "GlassTubeKit", targets: ["GlassTubeKit"])
    ],
    dependencies: [
        .package(path: "../GlassTubeCore")
    ],
    targets: [
        .target(
            name: "GlassTubeKit",
            dependencies: [.product(name: "GlassTubeCore", package: "GlassTubeCore")],
            path: "Sources/GlassTubeKit",
            resources: [
                .copy("Resources/yt.solver.lib.min.js"),
                .copy("Resources/yt.solver.core.min.js"),
            ],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "GlassTubeKitTests",
            dependencies: [
                "GlassTubeKit",
                .product(name: "GlassTubeCore", package: "GlassTubeCore"),
            ],
            path: "Tests/GlassTubeKitTests",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
