#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

./scripts/build-app.sh
app="$PWD/.build/Trackpad Probe.app"
version="$(plutil -extract CFBundleShortVersionString raw "$app/Contents/Info.plist")"
arch="$(lipo -archs "$app/Contents/MacOS/TrackpadProbe" | tr ' ' '-')"
dist="$PWD/.build/dist"
zip="Trackpad-Probe-$version-$arch.zip"

rm -rf "$dist"
mkdir -p "$dist"
ditto -c -k --keepParent "$app" "$dist/$zip"

# Unpack the zip and check that the signature survived, since that copy is what people run.
check="$(mktemp -d)"
trap 'rm -rf "$check"' EXIT
ditto -x -k "$dist/$zip" "$check"
codesign --verify --strict "$check/Trackpad Probe.app"

(cd "$dist" && shasum -a 256 "$zip" > "$zip.sha256")
printf '%s\n' "$dist/$zip"
