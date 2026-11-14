#!/bin/bash
set -euo pipefail

usage() {
    printf '%s\n' 'Usage: Scripts/package.sh --local' \
        '       Scripts/package.sh "Developer ID Application: NAME (TEAMID)" NOTARY_KEYCHAIN_PROFILE' >&2
    exit 2
}

if [[ $# -eq 1 && $1 == --local ]]; then
    identity=''
    profile=''
elif [[ $# -eq 2 && $1 == 'Developer ID Application: '* && -n $2 ]]; then
    identity=$1
    profile=$2
else
    usage
fi

repo="$(cd "$(dirname "$0")/.." && pwd)"
output="$repo/build/distribution"
stage="$(mktemp -d)"
trap 'rm -rf "$stage"' EXIT
mkdir -p "$output"

xcodebuild -project "$repo/Uninstaller.xcodeproj" -scheme Uninstaller \
    -configuration Release -destination 'generic/platform=macOS' \
    -derivedDataPath "$output/DerivedData" CODE_SIGNING_ALLOWED=NO -quiet build

app="$stage/Uninstaller.app"
helper="$app/Contents/MacOS/com.uninstallerapp.Uninstaller.Helper"
ditto "$output/DerivedData/Build/Products/Release/Uninstaller.app" "$app"

suffix='-local'
if [[ -n $identity ]]; then
    suffix=''
    codesign --force --sign "$identity" --timestamp --options runtime \
        --identifier com.uninstallerapp.Uninstaller.Helper "$helper"
    codesign --force --sign "$identity" --timestamp --options runtime "$app"
else
    codesign --force --sign - --identifier com.uninstallerapp.Uninstaller.Helper "$helper"
    codesign --force --sign - "$app"
fi
codesign --verify --deep --strict "$app"

ln -s /Applications "$stage/Applications"
image="$output/Uninstaller$suffix.dmg"
hdiutil create -ov -fs HFS+ -format UDZO -volname Uninstaller -srcfolder "$stage" "$image"
if [[ -n $identity ]]; then
    codesign --force --sign "$identity" --timestamp --identifier com.uninstallerapp.Uninstaller.dmg "$image"
    xcrun notarytool submit "$image" --keychain-profile "$profile" --wait
    xcrun stapler staple "$image"
    xcrun stapler validate "$image"
fi
hdiutil verify "$image"
printf '%s\n' "$image"
