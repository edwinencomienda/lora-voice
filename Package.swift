// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "LightWhisper",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "LightWhisper", targets: ["LightWhisper"])
    ],
    targets: [
        .target(
            name: "LightWhisperCore",
            path: "Sources/LightWhisperCore",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .executableTarget(
            name: "LightWhisper",
            dependencies: [
                "LightWhisperCore"
            ],
            path: "Sources/LightWhisper",
            exclude: [
                "Resources/Info.plist",
                "Resources/LightWhisper.entitlements"
            ],
            resources: [
                .copy("Resources")
            ],
            // Keep the app code in Swift 5 language mode so the Swift 6 toolchain
            // doesn't force the whole codebase through strict-concurrency checking.
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .testTarget(
            name: "LightWhisperTests",
            dependencies: ["LightWhisperCore"],
            path: "Tests/LightWhisperTests"
        )
    ]
)
