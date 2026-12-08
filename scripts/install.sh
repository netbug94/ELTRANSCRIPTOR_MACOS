#!/bin/zsh
# Build El Transcriptor.app and install it into /Applications.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release
APP="build/El Transcriptor.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
touch build/.metadata_never_index
cp "$(swift build -c release --show-bin-path)/ElTranscriptor" "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
codesign --force --sign - --identifier app.eltranscriptor.ElTranscriptor --options runtime \
  --entitlements Resources/ElTranscriptor.entitlements "$APP"
osascript -e 'tell application id "app.eltranscriptor.ElTranscriptor" to quit' >/dev/null 2>&1 || true
rm -rf "/Applications/El Transcriptor.app"
cp -R "$APP" /Applications/
echo "Installed /Applications/El Transcriptor.app"
