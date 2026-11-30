#!/bin/sh
# Builds FixtureApp and wraps it in FixtureApp.app so it has a real bundle identifier
# (TandemTabs keys persisted tabs on bundle ID; a bare SwiftPM executable has none).
# Usage: scripts/make-app.sh [debug|release]   → .build/FixtureApp.app
set -eu
CONFIG="${1:-debug}"
PKG="$(cd "$(dirname "$0")/.." && pwd)"
swift build --package-path "$PKG" -c "$CONFIG" --product FixtureApp
swift build --package-path "$PKG" -c "$CONFIG" --product fixturectl
BIN="$(swift build --package-path "$PKG" -c "$CONFIG" --show-bin-path)"
APP="$PKG/.build/FixtureApp.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN/FixtureApp" "$APP/Contents/MacOS/FixtureApp"
cp "$PKG/Resources/Info.plist" "$APP/Contents/Info.plist"
codesign --force --sign - "$APP" >/dev/null 2>&1 || true
echo "$APP"
