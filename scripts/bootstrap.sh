#!/bin/sh
# Builds the vendored terminal engine (libghostty-vt) and LuaJIT for plugins. Run once after cloning, before opening the
# project in Xcode or running swift test: SwiftPM needs their xcframeworks when it resolves packages.
# Running it again is quick (only what changed is rebuilt). Needs Zig: brew install zig.
set -eu
root="$(cd "$(dirname "$0")/.." && pwd)"

echo "Building libghostty-vt"
"$root/Vendor/ghostty/build.sh"
echo "Building LuaJIT"
"$root/Vendor/luajit/build.sh"
echo "Done"
