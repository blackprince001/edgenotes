#!/bin/sh
# Xcode Cloud runs this after each build action. After a Developer ID archive it
# packs the signed app into a DMG and attaches it to the GitHub release for its version.
#
# Needs a secret environment variable in the Xcode Cloud workflow:
#   GITHUB_TOKEN  fine-grained token with "Contents: read and write" on this repo
# Optional:
#   GITHUB_REPOSITORY  owner/repo (default blackprince001/edgenotes)
set -e

REPO="${GITHUB_REPOSITORY:-blackprince001/edgenotes}"

if [ "$CI_XCODEBUILD_ACTION" != "archive" ] || [ -z "$CI_DEVELOPER_ID_SIGNED_APP_PATH" ]; then
    echo "Not a Developer ID archive; skipping the GitHub release."
    exit 0
fi
if [ -z "$GITHUB_TOKEN" ]; then
    echo "GITHUB_TOKEN is not set in the workflow; skipping the GitHub release."
    exit 0
fi

# The variable may point at the app or at the folder holding it.
APP="$CI_DEVELOPER_ID_SIGNED_APP_PATH"
case "$APP" in *.app) ;; *) APP=$(find "$APP" -maxdepth 2 -name "*.app" | head -1) ;; esac
[ -d "$APP" ] || { echo "No signed app found at $CI_DEVELOPER_ID_SIGNED_APP_PATH" >&2; exit 1; }

VERSION=$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")
TAG="${CI_TAG:-v$VERSION}"
DMG="$CI_DERIVED_DATA_PATH/EdgeNotes-${TAG#v}.dmg"
echo "Releasing $APP as $TAG"
codesign -dv "$APP" 2>&1 | grep -E "Authority=Developer ID|TeamIdentifier" || true

# Attach Apple's notarisation ticket if it's ready. If not, Macs still check with Apple online.
xcrun stapler staple "$APP" || echo "No notarisation ticket yet; leaving it unstapled."

STAGE=$(mktemp -d)
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname EdgeNotes -srcfolder "$STAGE" -format UDZO -ov "$DMG" >/dev/null

api() { curl -fsSL -H "Authorization: Bearer $GITHUB_TOKEN" -H "Accept: application/vnd.github+json" "$@"; }
json() { python3 -c "import json,sys; print(json.load(sys.stdin)$1)"; }

RELEASE=$(api "https://api.github.com/repos/$REPO/releases/tags/$TAG" 2>/dev/null || true)
if [ -z "$RELEASE" ]; then
    RELEASE=$(api -X POST "https://api.github.com/repos/$REPO/releases" \
        -d "{\"tag_name\":\"$TAG\",\"name\":\"EdgeNotes ${TAG#v}\",\"target_commitish\":\"${CI_COMMIT:-main}\",\"generate_release_notes\":true}")
fi
RELEASE_ID=$(echo "$RELEASE" | json "['id']")

# Upload it under its version, and as EdgeNotes.dmg for the website's download button.
# Either replaces an earlier DMG with the same name.
for NAME in "$(basename "$DMG")" EdgeNotes.dmg; do
    OLD=$(echo "$RELEASE" | python3 -c "import json,sys; print(next((str(a['id']) for a in json.load(sys.stdin)['assets'] if a['name']=='$NAME'), ''))")
    [ -n "$OLD" ] && api -X DELETE "https://api.github.com/repos/$REPO/releases/assets/$OLD"

    api -X POST -H "Content-Type: application/x-apple-diskimage" --data-binary "@$DMG" \
        "https://uploads.github.com/repos/$REPO/releases/$RELEASE_ID/assets?name=$NAME" >/dev/null
    echo "Uploaded $NAME to $TAG"
done
