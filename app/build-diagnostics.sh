#!/bin/sh
# Builds "app/build/Trainer Diagnostics.app". As with build-app.sh, run the bundle rather than
# `swift run`: macOS grants Bluetooth access to an app bundle with a usage description.
set -eu
cd "$(dirname "$0")"

swift build -c release --product TrainerDiagnostics
bin="$(swift build -c release --show-bin-path)/TrainerDiagnostics"

app="build/Trainer Diagnostics.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp "$bin" "$app/Contents/MacOS/"
cp Support/Diagnostics-Info.plist "$app/Contents/Info.plist"
codesign --force --sign - "$app"

echo "Built app/$app"
