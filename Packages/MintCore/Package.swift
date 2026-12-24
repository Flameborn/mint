// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MintCore",
    platforms: [.macOS("27.0")],
    products: [
        .library(name: "MintCore", targets: ["MintCore"]),
    ],
    dependencies: [
    ],
    targets: [
        .target(
            name: "MintCore",
            dependencies: [
            ]
        ),
        .testTarget(name: "MintCoreTests", dependencies: ["MintCore"]),
    ]
)
