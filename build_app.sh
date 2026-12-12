#!/bin/zsh
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release
bin_path=$(swift build -c release --show-bin-path)
app=build/"Storage Lens.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp "$bin_path/StorageLens" "$app/Contents/MacOS/StorageLens"
cp Resources/Info.plist "$app/Contents/Info.plist"
mkdir -p "$app/Contents/Resources"
cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$app"
echo "Built $app"
