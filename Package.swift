// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Amapoani",
    platforms: [
        .macOS(.v15),
    ],
    products: [
        .library(name: "AmapoaniCore", targets: ["AmapoaniCore"]),
        .library(name: "AmapoaniSpeech", targets: ["AmapoaniSpeech"]),
        .library(name: "AmapoaniDesktop", targets: ["AmapoaniDesktop"]),
        .library(name: "AmapoaniUI", targets: ["AmapoaniUI"]),
        .library(name: "AmapoaniFeatures", targets: ["AmapoaniFeatures"]),
        .executable(name: "AHAMPO", targets: ["AHAMPO"]),
        .executable(name: "ahampo-speech", targets: ["ahampo-speech"]),
    ],
    dependencies: [
        .package(
            url: "https://github.com/FluidInference/FluidAudio.git",
            exact: "0.18.8",
            traits: ["TTS", "NemoTextProcessing"]
        ),
    ],
    targets: [
        .target(name: "AmapoaniCore"),
        .target(
            name: "AmapoaniSpeech",
            dependencies: [
                .product(name: "FluidAudio", package: "FluidAudio"),
            ]
        ),
        .target(
            name: "AmapoaniDesktop",
            dependencies: ["AmapoaniCore"]
        ),
        .target(
            name: "AmapoaniUI",
            dependencies: ["AmapoaniCore"],
            resources: [.process("Resources")]
        ),
        .target(
            name: "AmapoaniFeatures",
            dependencies: ["AmapoaniCore", "AmapoaniSpeech", "AmapoaniDesktop"]
        ),
        .executableTarget(
            name: "AHAMPO",
            dependencies: [
                "AmapoaniCore",
                "AmapoaniSpeech",
                "AmapoaniDesktop",
                "AmapoaniUI",
                "AmapoaniFeatures",
            ]
        ),
        .executableTarget(
            name: "ahampo-speech",
            dependencies: ["AmapoaniSpeech"]
        ),
        .testTarget(
            name: "AmapoaniCoreTests",
            dependencies: ["AmapoaniCore"],
            path: "tests/AmapoaniCoreTests"
        ),
        .testTarget(
            name: "AmapoaniSpeechTests",
            dependencies: ["AmapoaniSpeech"],
            path: "tests/AmapoaniSpeechTests"
        ),
        .testTarget(
            name: "AudioEngineTests",
            dependencies: ["AmapoaniSpeech"],
            path: "tests/AudioEngineTests"
        ),
        .testTarget(
            name: "ModelLibraryTests",
            dependencies: ["AmapoaniSpeech"],
            path: "tests/ModelLibraryTests"
        ),
        .testTarget(
            name: "SpeechWorkerTests",
            dependencies: ["AmapoaniSpeech"],
            path: "tests/SpeechWorkerTests"
        ),
        .testTarget(
            name: "AmapoaniDesktopTests",
            dependencies: ["AmapoaniDesktop"],
            path: "tests/AmapoaniDesktopTests"
        ),
        .testTarget(
            name: "CapsuleLayoutTests",
            dependencies: ["AmapoaniUI"],
            path: "tests/CapsuleLayoutTests"
        ),
        .testTarget(
            name: "SettingsTests",
            dependencies: ["AmapoaniUI"],
            path: "tests/SettingsTests"
        ),
        .testTarget(
            name: "ReadingTests",
            dependencies: ["AmapoaniFeatures"],
            path: "tests/ReadingTests"
        ),
        .testTarget(
            name: "DictationTests",
            dependencies: ["AmapoaniFeatures"],
            path: "tests/DictationTests"
        ),
        .testTarget(
            name: "AppShellTests",
            dependencies: ["AmapoaniFeatures"],
            path: "tests/AppShellTests"
        ),
    ],
    swiftLanguageModes: [.v6]
)
