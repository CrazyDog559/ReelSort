#!/bin/bash
# Builds ReelSort.app in the project folder, plus dist/ReelSort.zip for sharing.
set -euo pipefail
cd "$(dirname "$0")/.."
unset SDKROOT

swift build -c release --product ReelSort
BIN="$(swift build -c release --show-bin-path)/ReelSort"

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
APP="$STAGE/ReelSort.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/ReelSort"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$APP"
codesign --verify --strict "$APP"

rm -rf ReelSort.app
ditto "$APP" ReelSort.app
mkdir -p dist
ditto -c -k --keepParent "$APP" dist/ReelSort.zip
echo "Built $(pwd)/ReelSort.app"
