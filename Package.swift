// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MemPulse",
    defaultLocalization: "zh-Hans",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "MemPulseCore",
            targets: ["MemPulseCore"]
        ),
        .executable(
            name: "MemPulse",
            targets: ["MemPulseApp"]
        )
    ],
    targets: [
        .target(
            name: "MemPulseCore",
            path: "Sources/MemPulseCore",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .executableTarget(
            name: "MemPulseApp",
            dependencies: ["MemPulseCore"],
            path: "Sources/MemPulseApp",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .testTarget(
            name: "MemPulseCoreTests",
            dependencies: ["MemPulseCore"],
            path: "Tests/MemPulseCoreTests",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
