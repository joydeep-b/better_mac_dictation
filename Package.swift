// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "BetterMacDictation",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "BetterMacDictation", targets: ["BetterMacDictation"])
    ],
    targets: [
        .executableTarget(
            name: "BetterMacDictation",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Carbon"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("Security")
            ]
        ),
        .testTarget(
            name: "BetterMacDictationTests",
            dependencies: ["BetterMacDictation"]
        )
    ]
)
