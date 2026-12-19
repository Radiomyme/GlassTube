// swift-tools-version:6.0
import PackageDescription

// The SwiftUI views of GlassTube for Apple TV, over the shared app layer (GlassTubeKit).
let package = Package(
    name: "GlassTubeTV",
    defaultLocalization: "en",
    platforms: [
        .tvOS("26.0")  // not the app's 26.6: CI tests on the newest simulator GitHub has (26.5); .v26 needs swift-tools-version 6.2
    ],
    products: [
        .library(name: "GlassTubeTV", targets: ["GlassTubeTV"])
    ],
    dependencies: [
        .package(path: "../GlassTubeCore"),
        .package(path: "../GlassTubeKit"),
    ],
    targets: [
        .target(
            name: "GlassTubeTV",
            dependencies: [
                .product(name: "GlassTubeCore", package: "GlassTubeCore"),
                .product(name: "GlassTubeKit", package: "GlassTubeKit"),
            ],
            path: "Sources/GlassTubeTV",
            swiftSettings: [.swiftLanguageMode(.v6)],
            linkerSettings: [
                // The app uses AVKit only through its UIWindow category (`avDisplayManager`), which
                // references no AVKit symbol, so auto-linking drops AVKit and the call crashes
                // with "unrecognized selector". Link it explicitly.
                .linkedFramework("AVKit")
            ]
        ),
        .testTarget(
            name: "GlassTubeTVTests",
            dependencies: [
                "GlassTubeTV",
                .product(name: "GlassTubeCore", package: "GlassTubeCore"),
                .product(name: "GlassTubeKit", package: "GlassTubeKit"),
            ],
            path: "Tests/GlassTubeTVTests",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
