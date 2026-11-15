#!/bin/sh
# Packs EdgeNotes.app into EdgeNotes-<version>.dmg, with an Applications shortcut
# to drag it onto. Run ./build.sh first.
set -e
cd "$(dirname "$0")"

VERSION="${VERSION:-0.1.0}"
DMG="EdgeNotes-$VERSION.dmg"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

[ -d EdgeNotes.app ] || { echo "EdgeNotes.app not found. Run ./build.sh first." >&2; exit 1; }

cp -R EdgeNotes.app "$STAGE/"
ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
hdiutil create -volname "EdgeNotes" -srcfolder "$STAGE" -format UDZO -ov "$DMG" >/dev/null
echo "Made $DMG"
