// swift-tools-version:6.0
import PackageDescription

// Foundation-only models, InnerTube/SponsorBlock services and stores for GlassTube.
let package = Package(
    name: "GlassTubeCore",
    platforms: [
        .macOS(.v14),  // only so the unit tests run on the Mac with `swift test`
        .tvOS("26.0"),  // not the app's 26.6: CI tests on the newest simulator GitHub has (26.5); .v26 needs swift-tools-version 6.2
        .iOS("26.0"),
    ],
    products: [
        .library(name: "GlassTubeCore", targets: ["GlassTubeCore"])
    ],
    targets: [
        .target(
            name: "GlassTubeCore",
            path: "Sources/GlassTubeCore",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
        .testTarget(
            name: "GlassTubeCoreTests",
            dependencies: ["GlassTubeCore"],
            path: "Tests/GlassTubeCoreTests",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
