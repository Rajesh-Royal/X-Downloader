#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app="build/SplitFetch.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" build/AppIcon.iconset
plutil -lint Info.plist
cp Info.plist "$app/Contents/Info.plist"
swift Scripts/Icon.swift build/AppIcon.iconset
iconutil -c icns build/AppIcon.iconset -o "$app/Contents/Resources/AppIcon.icns"
for arch in arm64 x86_64; do
    swiftc -swift-version 5 -warnings-as-errors -O -whole-module-optimization \
        -target "$arch-apple-macosx14.0" Sources/*.swift -o "build/$arch"
done
lipo -create build/arm64 build/x86_64 -output "$app/Contents/MacOS/SplitFetch"
codesign --force --sign "${SIGN_IDENTITY:--}" --options runtime "$app"
codesign --verify --strict --verbose "$app"
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Info.plist)
cd build
archive="SplitFetch-$version-macOS-universal.zip"
ditto -c -k --norsrc --noextattr --keepParent SplitFetch.app "$archive"
shasum -a 256 "$archive" > SHA256SUMS.txt
cat SHA256SUMS.txt
