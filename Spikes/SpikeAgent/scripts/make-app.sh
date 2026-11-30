#!/bin/sh
# Builds SpikeAgent and wraps it in SpikeAgent.app (LSUIElement agent, own bundle ID, own TCC identity).
# Usage: scripts/make-app.sh [debug|release]   → .build/SpikeAgent.app
#
# Signing: ad-hoc by default. An ad-hoc app's Accessibility grant is tied to its exact binary,
# so every rebuild needs a new grant. Set SIGN_IDENTITY to an "Apple Development: …" identity
# (`security find-identity -v -p codesigning`) to keep the grant across rebuilds.
set -eu
CONFIG="${1:-debug}"
PKG="$(cd "$(dirname "$0")/.." && pwd)"
swift build --package-path "$PKG" -c "$CONFIG" --product SpikeAgent
BIN="$(swift build --package-path "$PKG" -c "$CONFIG" --show-bin-path)"
APP="$PKG/.build/SpikeAgent.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN/SpikeAgent" "$APP/Contents/MacOS/SpikeAgent"
cp "$PKG/Resources/Info.plist" "$APP/Contents/Info.plist"
codesign --force --sign "${SIGN_IDENTITY:--}" "$APP" >/dev/null 2>&1 || true
echo "$APP"
