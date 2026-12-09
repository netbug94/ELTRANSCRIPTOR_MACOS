#!/bin/zsh
# Build El Transcriptor.app and install it into /Applications.
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/build-app.sh
osascript -e 'tell application id "app.eltranscriptor.ElTranscriptor" to quit' >/dev/null 2>&1 || true
rm -rf "/Applications/El Transcriptor.app"
cp -R "build/El Transcriptor.app" /Applications/
echo "Installed /Applications/El Transcriptor.app"
