#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

mkdir -p .build/module-cache
swiftc -module-cache-path "$PWD/.build/module-cache" \
    Sources/TrackpadProbe/Pad.swift Sources/TrackpadProbe/EdgeSlider.swift \
    Sources/TrackpadProbe/InputFilter.swift Tests/EdgeSliderChecks.swift \
    -o .build/EdgeSliderChecks
.build/EdgeSliderChecks
