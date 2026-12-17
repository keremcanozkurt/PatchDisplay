#!/bin/bash
# Builds build/PatchDisplay.app (arm64, macOS 13+), ad-hoc signed.
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release --arch arm64
BIN="$(swift build -c release --arch arm64 --show-bin-path)/PatchDisplay"

APP=build/PatchDisplay.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN" "$APP/Contents/MacOS/PatchDisplay"
cp Resources/Info.plist "$APP/Contents/Info.plist"
# Ad-hoc signature with a fixed designated requirement: macOS ties the Screen Recording
# permission to this requirement, so it survives rebuilds instead of being reset each time.
codesign --force --sign - -r='designated => identifier "local.patchdisplay"' "$APP"

echo "Hazır: $APP"
