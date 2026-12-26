// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MintPlugins",
    platforms: [.macOS("27.0")],
    products: [
        .library(name: "MintPlugins", targets: ["MintPlugins"]),
    ],
    dependencies: [
        .package(path: "../MintCore"),
        .package(path: "../../Vendor/luajit"),
    ],
    targets: [
        // Stops running Lua code: raising a Lua error jumps over frames, which only C code may let happen.
        .target(name: "CLuaInterrupt", dependencies: [.product(name: "CLuaJIT", package: "luajit")]),
        .target(
            name: "MintPlugins",
            dependencies: [
                "CLuaInterrupt",
                .product(name: "MintCore", package: "MintCore"),
                .product(name: "CLuaJIT", package: "luajit"),
            ]
        ),
        .testTarget(name: "MintPluginsTests", dependencies: ["MintPlugins"]),
    ]
)
