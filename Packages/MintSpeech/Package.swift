// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MintSpeech",
    platforms: [.macOS("27.0")],
    products: [
        .library(name: "MintSpeech", targets: ["MintSpeech"]),
    ],
    dependencies: [
        .package(path: "../MintCore"),
    ],
    targets: [
        .target(
            name: "MintSpeech",
            dependencies: [
                .product(name: "MintCore", package: "MintCore"),
            ]
        ),
        .testTarget(name: "MintSpeechTests", dependencies: ["MintSpeech"]),
    ]
)
