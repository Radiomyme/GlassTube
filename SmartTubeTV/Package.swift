// swift-tools-version:6.0
import PackageDescription

// The SwiftUI views of SmartTube for Apple TV, over the shared app layer (SmartTubeKit).
let package = Package(
    name: "SmartTubeTV",
    defaultLocalization: "en",
    platforms: [
        .tvOS("26.0")  // not the app's 26.6: CI tests on the newest simulator GitHub has (26.5); .v26 needs swift-tools-version 6.2
    ],
    products: [
        .library(name: "SmartTubeTV", targets: ["SmartTubeTV"])
    ],
    dependencies: [
        .package(path: "../SmartTubeCore"),
        .package(path: "../SmartTubeKit"),
    ],
    targets: [
        .target(
            name: "SmartTubeTV",
            dependencies: [
                .product(name: "SmartTubeCore", package: "SmartTubeCore"),
                .product(name: "SmartTubeKit", package: "SmartTubeKit"),
            ],
            path: "Sources/SmartTubeTV",
            swiftSettings: [.swiftLanguageMode(.v6)],
            linkerSettings: [
                // The app uses AVKit only through its UIWindow category (`avDisplayManager`), which
                // references no AVKit symbol, so auto-linking drops AVKit and the call crashes
                // with "unrecognized selector". Link it explicitly.
                .linkedFramework("AVKit")
            ]
        ),
        .testTarget(
            name: "SmartTubeTVTests",
            dependencies: [
                "SmartTubeTV",
                .product(name: "SmartTubeCore", package: "SmartTubeCore"),
                .product(name: "SmartTubeKit", package: "SmartTubeKit"),
            ],
            path: "Tests/SmartTubeTVTests",
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
