#!/bin/sh
# Builds MirrorSpike and wraps it in MirrorSpike.app (LSUIElement agent with its own Screen Recording identity).
# Usage: scripts/make-app.sh [debug|release]   → .build/MirrorSpike.app
#
# Signing: ad-hoc by default. An ad-hoc app's Screen Recording grant is tied to its exact binary,
# so every rebuild needs a new grant. Set SIGN_IDENTITY to an "Apple Development: …" identity
# (`security find-identity -v -p codesigning`) to keep the grant across rebuilds.
set -eu
CONFIG="${1:-debug}"
PKG="$(cd "$(dirname "$0")/.." && pwd)"
swift build --package-path "$PKG" -c "$CONFIG" --product MirrorSpike
BIN="$(swift build --package-path "$PKG" -c "$CONFIG" --show-bin-path)"
APP="$PKG/.build/MirrorSpike.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN/MirrorSpike" "$APP/Contents/MacOS/MirrorSpike"
cp "$PKG/Resources/Info.plist" "$APP/Contents/Info.plist"
codesign --force --sign "${SIGN_IDENTITY:--}" "$APP" >/dev/null 2>&1 || true
echo "$APP"
