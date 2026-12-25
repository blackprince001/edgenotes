#!/bin/sh
# Builds EdgeNotes.app in this folder. Run ./build.sh, then open EdgeNotes.app.
#
#   VERSION=1.2.0 ./build.sh   sets the version shown in Finder (default 0.1.0)
#   UNIVERSAL=1 ./build.sh     builds for both Apple silicon and Intel Macs
set -e
cd "$(dirname "$0")"

VERSION="${VERSION:-0.1.0}"

if [ -n "$UNIVERSAL" ]; then
    ARCHS="--arch arm64 --arch x86_64"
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

codesign --force --sign - "$APP"
echo "Built $APP $VERSION"
