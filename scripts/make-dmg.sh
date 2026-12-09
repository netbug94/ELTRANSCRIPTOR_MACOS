#!/bin/zsh
# Build the download: a disk image with the app, an Applications shortcut and a drag arrow.
# The first run, macOS asks to let your terminal control Finder (it arranges the window).
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/build-app.sh
NAME="El Transcriptor"
VERSION=$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Resources/Info.plist)
DMG="build/El-Transcriptor-$VERSION.dmg"
[[ -d "/Volumes/$NAME" ]] && { echo "Eject the \"$NAME\" disk first."; exit 1; }

WORK=$(mktemp -d)
mkdir "$WORK/files" "$WORK/files/.background"
cp -R "build/$NAME.app" "$WORK/files/"
ln -s /Applications "$WORK/files/Applications"
swift scripts/dmg-background.swift "$WORK/files/.background/background.tiff"
cp Resources/AppIcon.icns "$WORK/files/.VolumeIcon.icns"

hdiutil create -quiet -volname "$NAME" -srcfolder "$WORK/files" -fs HFS+ -format UDRW "$WORK/rw.dmg"
hdiutil attach -quiet -readwrite -noautoopen "$WORK/rw.dmg"
trap 'hdiutil detach -quiet "/Volumes/$NAME" 2>/dev/null || true; rm -rf "$WORK"' EXIT
SetFile -a C "/Volumes/$NAME"   # use the volume icon

osascript <<APPLESCRIPT
tell application "Finder"
  tell disk "$NAME"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set bounds of container window to {200, 150, 800, 578}
    set viewOptions to icon view options of container window
    set arrangement of viewOptions to not arranged
    set icon size of viewOptions to 112
    set background picture of viewOptions to file ".background:background.tiff"
    set position of item "$NAME.app" of container window to {150, 190}
    set position of item "Applications" of container window to {450, 190}
    close
    open
    delay 1
    close
  end tell
end tell
APPLESCRIPT

sync
hdiutil detach -quiet "/Volumes/$NAME"
rm -f "$DMG"
hdiutil convert -quiet "$WORK/rw.dmg" -format UDZO -o "$DMG"
echo "Made $DMG"
