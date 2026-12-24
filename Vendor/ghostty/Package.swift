// swift-tools-version: 6.0
// libghostty-vt, Ghostty's terminal engine, vendored. build.sh compiles it into
// build/GhosttyVT.xcframework; run it once after cloning, before SwiftPM or Xcode resolve
// packages (scripts/bootstrap.sh). See VERSION.
import PackageDescription

let package = Package(
    name: "GhosttyVT",
    platforms: [.macOS("27.0")],
    products: [.library(name: "CGhosttyVT", targets: ["CGhosttyVT"])],
    targets: [.binaryTarget(name: "CGhosttyVT", path: "build/GhosttyVT.xcframework")]
)
