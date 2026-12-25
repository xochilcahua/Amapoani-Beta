// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "bench",
    platforms: [.macOS(.v15)],
    dependencies: [
        .package(name: "Amapoani", path: "../.."),
    ],
    targets: [
        .executableTarget(
            name: "bench",
            dependencies: [.product(name: "AmapoaniSpeech", package: "Amapoani")],
            swiftSettings: [.swiftLanguageMode(.v6)]
        ),
    ]
)
