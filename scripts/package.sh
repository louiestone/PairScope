#!/bin/zsh
set -euo pipefail
cd "${0:A:h:h}"
./build.sh
app=build/PairScope.app
binary="$app/Contents/MacOS/PairScope"
"$binary" --self-test
version=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' Info.plist)
mkdir -p dist
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
ditto "$app" "$stage/PairScope.app"
ln -s /Applications "$stage/Applications"
dmg="dist/PairScope-$version.dmg"
hdiutil create -quiet -ov -fs HFS+ -format UDZO -volname "PairScope" -srcfolder "$stage" "$dmg"
if [[ -n "${DEVELOPER_ID_APPLICATION:-}" && -n "${NOTARY_PROFILE:-}" ]]; then
  codesign --force --timestamp --sign "$DEVELOPER_ID_APPLICATION" "$dmg"
  xcrun notarytool submit "$dmg" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$dmg"
fi
hdiutil verify "$dmg" >/dev/null
(cd dist && shasum -a 256 "${dmg:t}" > SHA256SUMS)
