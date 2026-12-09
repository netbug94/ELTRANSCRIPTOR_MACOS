#!/bin/zsh
# Build "build/El Transcriptor.app", signed locally.
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release
APP="build/El Transcriptor.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# Keep Spotlight from listing this build copy next to the installed app.
touch build/.metadata_never_index
cp "$(swift build -c release --show-bin-path)/ElTranscriptor" "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"
cp Resources/AppIcon.icns LICENSE.md "$APP/Contents/Resources/"
codesign --force --sign - --identifier app.eltranscriptor.ElTranscriptor --options runtime \
  --entitlements Resources/ElTranscriptor.entitlements "$APP"
