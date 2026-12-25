#!/bin/sh
# Builds a signed, notarised EdgeNotes DMG that opens on any Mac without a warning,
# and attaches it to the GitHub release for that version.
#
#   VERSION=0.1.0 scripts/release-signed.sh
#
# Needs, once per Mac:
#   - a "Developer ID Application" certificate in the login keychain
#     (Xcode → Settings → Accounts → Manage Certificates → + → Developer ID Application)
#   - notarisation credentials saved under the profile name "edgenotes":
#     xcrun notarytool store-credentials edgenotes --apple-id <you@example.com> --team-id <TEAMID>
set -e
cd "$(dirname "$0")/.."

VERSION="${VERSION:?Set VERSION, e.g. VERSION=0.1.0}"
PROFILE="${NOTARY_PROFILE:-edgenotes}"
DMG="EdgeNotes-$VERSION.dmg"

IDENTITY=$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application:[^"]*\)".*/\1/p' | head -1)
[ -n "$IDENTITY" ] || { echo "No Developer ID Application certificate in the keychain." >&2; exit 1; }
xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null 2>&1 \
    || { echo "No notarisation credentials saved as \"$PROFILE\". See the top of this script." >&2; exit 1; }

echo "Signing as: $IDENTITY"
VERSION="$VERSION" UNIVERSAL=1 ./build.sh

# Hardened runtime and a secure timestamp are both required for notarisation.
# The share extension is signed first, with its own entitlements, then the app around it.
codesign --force --options runtime --entitlements Config/Share.entitlements --timestamp --sign "$IDENTITY" \
    EdgeNotes.app/Contents/PlugIns/EdgeNotesShare.appex
codesign --force --options runtime --entitlements Config/EdgeNotes.entitlements --timestamp --sign "$IDENTITY" EdgeNotes.app
codesign --verify --strict --deep --verbose=2 EdgeNotes.app

# Notarise and staple the app itself, so its first launch works offline
# once it has been copied out of the DMG.
ZIP="$(mktemp -d)/EdgeNotes.zip"
ditto -c -k --keepParent EdgeNotes.app "$ZIP"
echo "Sending the app to Apple for notarisation (usually a few minutes)..."
xcrun notarytool submit "$ZIP" --keychain-profile "$PROFILE" --wait
xcrun stapler staple EdgeNotes.app
rm -f "$ZIP"

VERSION="$VERSION" ./make-dmg.sh
codesign --force --timestamp --sign "$IDENTITY" "$DMG"

echo "Sending the DMG to Apple for notarisation (usually a few minutes)..."
xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait
xcrun stapler staple "$DMG"

# Gatekeeper's own verdict, as another Mac would see it.
spctl --assess --type open --context context:primary-signature -v "$DMG"

if gh release view "v$VERSION" >/dev/null 2>&1; then
    # The second copy keeps one name for every version, for the website's download button.
    STABLE="$(mktemp -d)/EdgeNotes.dmg"
    cp "$DMG" "$STABLE"
    gh release upload "v$VERSION" "$DMG" "$STABLE" --clobber
    echo "Replaced $DMG on release v$VERSION"
else
    echo "No release v$VERSION on GitHub yet; $DMG is ready here."
fi
