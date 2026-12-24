#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

mkdir -p .build/module-cache .build/cache
export CLANG_MODULE_CACHE_PATH="$PWD/.build/module-cache"
export SWIFTPM_MODULECACHE_OVERRIDE="$CLANG_MODULE_CACHE_PATH"
swift build --disable-sandbox --cache-path "$PWD/.build/cache" -c release
binary_dir="$(swift build --disable-sandbox --cache-path "$PWD/.build/cache" -c release --show-bin-path)"
app="$PWD/.build/Trackpad Probe.app"
mkdir -p "$app/Contents/MacOS"
install -m 755 "$binary_dir/TrackpadProbe" "$app/Contents/MacOS/TrackpadProbe"
install -m 644 scripts/Info.plist "$app/Contents/Info.plist"
codesign --force --sign "${TRACKPAD_SIGNING_IDENTITY:--}" "$app"
codesign --verify --strict "$app"
printf '%s\n' "$app"
