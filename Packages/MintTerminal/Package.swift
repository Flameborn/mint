// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MintTerminal",
    platforms: [.macOS("27.0")],
    products: [
        .library(name: "MintTerminal", targets: ["MintTerminal"]),
    ],
    dependencies: [
        .package(path: "../MintCore"),
        .package(path: "../../Vendor/ghostty"),
    ],
    targets: [
        .target(name: "CPseudoTerminal"),
        .target(
            name: "MintTerminal",
            dependencies: [
                "CPseudoTerminal",
                .product(name: "MintCore", package: "MintCore"),
                .product(name: "CGhosttyVT", package: "ghostty"),
            ],
            // Copied as is: .zshenv is a hidden file.
            resources: [.copy("Resources/shell")]
        ),
        .testTarget(name: "MintTerminalTests", dependencies: ["MintTerminal"]),
    ]
)
