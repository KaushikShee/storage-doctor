#!/bin/bash
# Builds Storage Doctor for Apple silicon and Intel and packs it into build/Storage-Doctor.dmg.
set -euo pipefail
cd "$(dirname "$0")/.."

out=build/dist
app="$out/Build/Products/Release/Storage Doctor.app"
xcodebuild -quiet -project DevStorage.xcodeproj -scheme DevStorage -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath "$out" \
  ARCHS="arm64 x86_64" ONLY_ACTIVE_ARCH=NO build

# Debug symbols hold the paths of the Mac that built the app. Removing them needs a new signature.
strip -S -x "$app/Contents/MacOS/Storage Doctor" 2>/dev/null
codesign --force -s - "$app"
codesign --verify --deep --strict "$app"

stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
ditto "$app" "$stage/Storage Doctor.app"
ln -s /Applications "$stage/Applications"
hdiutil create -quiet -volname "Storage Doctor" -srcfolder "$stage" -fs HFS+ -format UDZO -ov build/Storage-Doctor.dmg
shasum -a 256 build/Storage-Doctor.dmg
