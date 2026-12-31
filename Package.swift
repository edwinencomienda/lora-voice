// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "LoraVoice",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "LoraVoice", targets: ["LoraVoice"])
    ],
    targets: [
        .target(
            name: "LoraVoiceCore",
            path: "Sources/LoraVoiceCore",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        // Offline mode. Run scripts/build-tinyasr.sh first; it builds the static library.
        .target(
            name: "CTinyASR",
            path: "Sources/CTinyASR",
            linkerSettings: [
                .unsafeFlags(["-L\(Context.packageDirectory)/vendor/tinyasr/lib"]),
                .linkedLibrary("tinyasr")
            ]
        ),
        .target(
            name: "LoraVoiceTinyASR",
            dependencies: ["CTinyASR", "LoraVoiceCore"],
            path: "Sources/LoraVoiceTinyASR",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
        .executableTarget(
            name: "LoraVoice",
            dependencies: [
                "LoraVoiceCore",
                "LoraVoiceTinyASR"
            ],
            path: "Sources/LoraVoice",
            exclude: [
                "Resources/Info.plist",
                "Resources/LoraVoice.entitlements"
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
            name: "LoraVoiceTests",
            dependencies: ["LoraVoiceCore", "LoraVoiceTinyASR"],
            path: "Tests/LoraVoiceTests"
        )
    ]
)
