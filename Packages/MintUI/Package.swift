// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MintUI",
    platforms: [.macOS("27.0")],
    products: [
        .library(name: "MintUI", targets: ["MintUI"]),
    ],
    dependencies: [
        .package(path: "../MintCore"),
        .package(path: "../MintReader"),
        .package(path: "../MintTerminal"),
        .package(path: "../MintSpeech"),
        .package(path: "../MintUpdates"),
        .package(path: "../MintPlugins"),
    ],
    targets: [
        .target(
            name: "MintUI",
            dependencies: [
                .product(name: "MintCore", package: "MintCore"),
                .product(name: "MintReader", package: "MintReader"),
                .product(name: "MintTerminal", package: "MintTerminal"),
                .product(name: "MintSpeech", package: "MintSpeech"),
                .product(name: "MintUpdates", package: "MintUpdates"),
                .product(name: "MintPlugins", package: "MintPlugins"),
            ]
        ),
        .testTarget(name: "MintUITests", dependencies: ["MintUI"]),
    ]
)
