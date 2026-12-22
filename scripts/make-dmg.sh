#!/bin/sh
# Builds the app and packs it into build/MediaKit-<version>.dmg, with a
# shortcut to Applications so it installs by drag and drop.
set -eu
cd "$(dirname "$0")/.."

VERSION="${VERSION:-0.1.0}"
export VERSION
./scripts/build-app.sh

DMG="build/MediaKit-${VERSION}.dmg"
STAGE="build/dmg"
rm -rf "$STAGE" "$DMG"
mkdir -p "$STAGE"
cp -R "build/Media Kit.app" "$STAGE/"
ln -s /Applications "$STAGE/Applications"

hdiutil create -quiet -volname "Media Kit" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG"
rm -rf "$STAGE"
shasum -a 256 "$DMG" | sed 's#build/##' > "$DMG.sha256"
echo "Built: $DMG"
cat "$DMG.sha256"
