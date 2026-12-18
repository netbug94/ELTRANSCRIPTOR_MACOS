#!/bin/zsh
# Build "build/El Transcriptor.app", signed locally.
set -euo pipefail
cd "$(dirname "$0")/.."
# Everything downloaded is public; don't ask for GitHub logins from the Keychain.
swift build -c release --disable-keychain
APP="build/El Transcriptor.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
# Keep Spotlight from listing this build copy next to the installed app.
touch build/.metadata_never_index
cp "$(swift build -c release --disable-keychain --show-bin-path)/ElTranscriptor" "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"
cp Resources/AppIcon.icns LICENSE.md "$APP/Contents/Resources/"
FLUID=.build/checkouts/FluidAudio
cp $FLUID/LICENSE "$APP/Contents/Resources/FluidAudio-LICENSE.txt"
# Parts of FluidAudio that end up in the app.
cp $FLUID/ThirdPartyLicenses/{fastcluster,vbx}-LICENSE.md "$APP/Contents/Resources/"
codesign --force --sign - --identifier app.eltranscriptor.ElTranscriptor --options runtime \
  --entitlements Resources/ElTranscriptor.entitlements "$APP"
