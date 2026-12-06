#!/bin/sh
set -eu
cd "$(dirname "$0")"
output=${1:-"$PWD/dist"}
case "$output" in /*) ;; *) output="$PWD/$output" ;; esac
mkdir -p "$output"
scratch=$(mktemp -d)
trap 'rm -rf "$scratch"' EXIT HUP INT TERM

./GoRuntime/build.sh
xcodebuild -project 'Agent Republique.xcodeproj' -scheme 'Agent Republique' \
    -configuration Release -destination 'generic/platform=macOS' \
    -derivedDataPath "$scratch/derived" ARCHS='arm64 x86_64' ONLY_ACTIVE_ARCH=NO \
    CODE_SIGN_IDENTITY=- build
app="$scratch/derived/Build/Products/Release/Agent Republique.app"
if [ -n "${DEVELOPER_ID_APPLICATION:-}" ]; then
    codesign --force --timestamp --options runtime --sign "$DEVELOPER_ID_APPLICATION" "$app/Contents/MacOS/republic-core"
    codesign --force --timestamp --options runtime --sign "$DEVELOPER_ID_APPLICATION" "$app"
fi
codesign --verify --deep --strict "$app"
zip="$scratch/Agent-Republique-macOS-universal.zip"
ditto -c -k --sequesterRsrc --keepParent "$app" "$zip"
if [ -n "${NOTARY_PROFILE:-}" ]; then
    : "${DEVELOPER_ID_APPLICATION:?Developer ID is required for notarization}"
    xcrun notarytool submit "$zip" --keychain-profile "$NOTARY_PROFILE" --wait
    xcrun stapler staple "$app"
    rm "$zip"
    ditto -c -k --sequesterRsrc --keepParent "$app" "$zip"
fi
cp "$zip" "$output/"
(cd "$output" && shasum -a 256 Agent-Republique-macOS-universal.zip > SHA256SUMS)
