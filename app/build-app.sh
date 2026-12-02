#!/bin/sh
# Builds app/build/FreeVelo.app. macOS grants Bluetooth access to an app bundle with a usage
# description, so run the bundle rather than `swift run`.
set -eu
cd "$(dirname "$0")"

swift build -c release
bin="$(swift build -c release --show-bin-path)/FreeVeloApp"

app=build/FreeVelo.app
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin" "$app/Contents/MacOS/"
cp Support/Info.plist "$app/Contents/"
cp Support/AppIcon.icns "$app/Contents/Resources/"
codesign --force --sign - "$app"

echo "Built app/$app"
