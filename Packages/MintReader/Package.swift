// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MintReader",
    platforms: [.macOS("27.0")],
    products: [
        .library(name: "MintReader", targets: ["MintReader"]),
    ],
    dependencies: [
        .package(path: "../MintCore"),
        .package(path: "../MintTerminal"),
    ],
    targets: [
        .target(
            name: "MintReader",
            dependencies: [
                .product(name: "MintCore", package: "MintCore"),
                .product(name: "MintTerminal", package: "MintTerminal"),
            ]
        ),
        .testTarget(name: "MintReaderTests", dependencies: ["MintReader"]),
    ]
)
