#!/bin/sh
# Builds the vendored terminal engine (libghostty-vt). Run once after cloning, before opening the
# project in Xcode or running swift test: SwiftPM needs its xcframework when it resolves packages.
# Running it again is quick (it is only rebuilt when it changed). Needs Zig: brew install zig.
set -eu
root="$(cd "$(dirname "$0")/.." && pwd)"

echo "Building libghostty-vt"
"$root/Vendor/ghostty/build.sh"
echo "Done"
