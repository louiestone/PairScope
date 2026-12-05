#!/bin/zsh
set -euo pipefail
cd "${0:A:h}"
app=build/PairScope.app
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
for arch in arm64 x86_64; do
  xcrun swiftc -O -whole-module-optimization -swift-version 5 -target "${arch}-apple-macos14.0" -Xfrontend -file-prefix-map -Xfrontend "$PWD=." Sources/*.swift Tools/FeedChecks.swift -o "build/PairScope-$arch" -framework AppKit -framework SwiftUI -framework Charts -framework Vision -framework ServiceManagement
done
lipo -create build/PairScope-{arm64,x86_64} -output "$app/Contents/MacOS/PairScope"
cp Info.plist "$app/Contents/Info.plist"
swift Tools/Icon.swift build/AppIcon.iconset
iconutil -c icns build/AppIcon.iconset -o "$app/Contents/Resources/AppIcon.icns"
if [[ -n "${DEVELOPER_ID_APPLICATION:-}" ]]; then
  codesign --force --options runtime --timestamp --sign "$DEVELOPER_ID_APPLICATION" "$app"
else
  codesign --force --sign - "$app"
fi
codesign --verify --deep --strict "$app"
