#!/bin/sh
# Builds EdgeNotes.app in this folder. Run ./build.sh, then open EdgeNotes.app.
#
#   VERSION=1.2.0 ./build.sh   sets the version shown in Finder (default 0.1.0)
#   UNIVERSAL=1 ./build.sh     builds for both Apple silicon and Intel Macs
set -e
cd "$(dirname "$0")"

VERSION="${VERSION:-0.1.0}"

SLICES="$(uname -m)"
if [ -n "$UNIVERSAL" ]; then
    ARCHS="--arch arm64 --arch x86_64"
    SLICES="arm64 x86_64"
fi
# Ask SwiftPM where it put the binary; the folder differs between Swift versions.
swift build -c release $ARCHS
BINARY="$(swift build -c release $ARCHS --show-bin-path)/EdgeNotes"

APP=EdgeNotes.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BINARY" "$APP/Contents/MacOS/EdgeNotes"
cp Resources/* "$APP/Contents/Resources/"

cat > "$APP/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key><string>EdgeNotes</string>
    <key>CFBundleIdentifier</key><string>work.pkab.edgenotes</string>
    <key>CFBundleExecutable</key><string>EdgeNotes</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleShortVersionString</key><string>$VERSION</string>
    <key>CFBundleVersion</key><string>$VERSION</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSUIElement</key><true/>
    <key>NSMicrophoneUsageDescription</key><string>EdgeNotes records while you hold the voice note shortcut.</string>
    <key>NSSpeechRecognitionUsageDescription</key><string>EdgeNotes turns your voice notes into text on this Mac.</string>
    <key>CFBundleURLTypes</key>
    <array><dict>
        <key>CFBundleURLName</key><string>work.pkab.edgenotes</string>
        <key>CFBundleURLSchemes</key><array><string>edgenotes</string></array>
    </dict></array>
</dict>
</plist>
EOF

# "Share → EdgeNotes": an app extension, which SwiftPM can't build, so swiftc does.
APPEX="$APP/Contents/PlugIns/EdgeNotesShare.appex"
mkdir -p "$APPEX/Contents/MacOS"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
for arch in $SLICES; do
    xcrun --sdk macosx swiftc -O -swift-version 5 -target "$arch-apple-macos14.0" \
        -parse-as-library -application-extension -module-name EdgeNotesShare \
        -Xlinker -e -Xlinker _NSExtensionMain \
        -o "$TMP/$arch" ShareExtension/*.swift Sources/Handoff.swift
done
lipo -create "$TMP"/* -output "$APPEX/Contents/MacOS/EdgeNotesShare"

# The same Info.plist Xcode uses, with its variables filled in.
PLIST="$APPEX/Contents/Info.plist"
cp Config/Share-Info.plist "$PLIST"
for pair in CFBundleDevelopmentRegion=en CFBundleExecutable=EdgeNotesShare \
    CFBundleIdentifier=work.pkab.edgenotes.share CFBundleShortVersionString="$VERSION" \
    CFBundleVersion="$VERSION" LSMinimumSystemVersion=14.0; do
    plutil -replace "${pair%%=*}" -string "${pair#*=}" "$PLIST"
done

# Inside out: the extension with its own sandbox first, then the app. Never --deep.
codesign --force --options runtime --entitlements Config/Share.entitlements --sign - "$APPEX"
codesign --force --options runtime --entitlements Config/EdgeNotes.entitlements --sign - "$APP"
echo "Built $APP $VERSION"
