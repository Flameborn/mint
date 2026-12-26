// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MintUpdates",
    platforms: [.macOS("27.0")],
    products: [
        .library(name: "MintUpdates", targets: ["MintUpdates"]),
    ],
    targets: [
        .target(name: "MintUpdates"),
        .testTarget(name: "MintUpdatesTests", dependencies: ["MintUpdates"]),
    ]
)
