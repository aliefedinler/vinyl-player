#!/bin/bash
# Builds Vinyl.app into ./build. Needs the Xcode command line tools.
set -euo pipefail
cd "$(dirname "$0")"
APP="build/Vinyl.app"
rm -rf "$APP" build/AppIcon.iconset
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/web"
# One binary for both Apple silicon and Intel Macs.
swiftc -O -target arm64-apple-macos13.0 -o build/Vinyl-arm64 Sources/*.swift
swiftc -O -target x86_64-apple-macos13.0 -o build/Vinyl-x86_64 Sources/*.swift
lipo -create -output "$APP/Contents/MacOS/Vinyl" build/Vinyl-arm64 build/Vinyl-x86_64
rm build/Vinyl-arm64 build/Vinyl-x86_64
cp Info.plist "$APP/Contents/Info.plist"
cp web/index.html "$APP/Contents/Resources/web/"
mkdir -p "$APP/Contents/Resources/web/fonts"
cp web/fonts/PixelifySans.ttf web/fonts/OFL.txt "$APP/Contents/Resources/web/fonts/"
swift tools/make_icon.swift build/AppIcon.iconset
iconutil -c icns build/AppIcon.iconset -o "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$APP"
echo "Built $APP"
