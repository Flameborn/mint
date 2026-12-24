#!/bin/sh
# Builds libghostty-vt from the sources in ghostty/ and the Zig packages in packages/ into
# build/GhosttyVT.xcframework: one static library (arm64, macOS 27) with its headers and a module
# map for the CGhosttyVT module. Package.swift wraps it. Nothing is downloaded: Zig checks each
# package against the hash in ghostty/build.zig.zon.
#
# The xcframework has to exist before SwiftPM or Xcode resolve the packages, so run this once
# after cloning (scripts/bootstrap.sh does). Later runs end at once while nothing changed.
set -eu

here="$(cd "$(dirname "$0")" && pwd)"
out="$here/build"
framework="$out/GhosttyVT.xcframework"
mkdir -p "$out/gcache/p"

command -v zig >/dev/null || { echo "error: Zig 0.17 is needed to build libghostty-vt: brew install zig" >&2; exit 1; }

# Everything that goes into the library: our script, the versions, the sources, the compiler.
stamp="$({ cat "$here/build.sh" "$here/VERSION"; zig version
    cd "$here" && find ghostty packages -type f -not -path 'ghostty/zig-pkg/*' -print0 | sort -z | xargs -0 shasum -a 256
} | shasum -a 256 | cut -d' ' -f1)"
if [ -d "$framework" ] && [ "$(cat "$out/.stamp" 2>/dev/null || true)" = "$stamp" ]; then exit 0; fi

# Xcode's environment must not leak into the build.
unset MACOSX_DEPLOYMENT_TARGET SDKROOT CC CXX CFLAGS CXXFLAGS LDFLAGS CPATH LIBRARY_PATH 2>/dev/null || true
cp -f "$here"/packages/*.tar.gz "$out/gcache/p/"
log="$out/build.log"
if ! (cd "$here/ghostty" && ZIG_GLOBAL_CACHE_DIR="$out/gcache" ZIG_LOCAL_CACHE_DIR="$out/cache" \
        zig build -Demit-lib-vt -Doptimize=ReleaseSafe -Dtarget=aarch64-macos.27.0 -p "$out/out") >"$log" 2>&1; then
    tail -20 "$log" >&2
    echo "error: libghostty-vt did not build, full log in $log" >&2
    exit 1
fi

stage="$out/stage"
rm -rf "$stage" "$out/new"
mkdir -p "$stage/include"
cp -R "$out/out/include/ghostty" "$stage/include/ghostty"
cat > "$stage/include/module.modulemap" <<'EOF'
module CGhosttyVT {
    umbrella header "ghostty/vt.h"
    link "c++"
    export *
}
EOF
xcodebuild -create-xcframework -library "$out/out/lib/libghostty-vt.a" -headers "$stage/include" \
    -output "$out/new/GhosttyVT.xcframework" >/dev/null
rm -rf "$framework"
mv "$out/new/GhosttyVT.xcframework" "$framework"
rmdir "$out/new"
echo "$stamp" > "$out/.stamp"
