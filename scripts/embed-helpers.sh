#!/bin/bash
# Xcode build phase: builds tandemctl and tandemtabs-mcp (ADR-0015) and embeds them in
# TandemTabs.app/Contents/Helpers, signed with the app's identity.
set -euo pipefail

PKG="$SRCROOT/Packages/TandemKit"
DEST="$TARGET_BUILD_DIR/$CONTENTS_FOLDER_PATH/Helpers"
mkdir -p "$DEST"

# A clean environment: Xcode's build settings (SDKROOT, ARCHS…) confuse a nested `swift build`.
run_swift() {
    /usr/bin/env -i HOME="$HOME" PATH="/usr/bin:/bin:/usr/sbin:/sbin" DEVELOPER_DIR="${DEVELOPER_DIR:-}" \
        /usr/bin/xcrun swift build --package-path "$PKG" "$@"
}

if [ "${CONFIGURATION:-Debug}" = "Release" ]; then
    run_swift -c release --arch arm64 --arch x86_64 --product tandemctl
    run_swift -c release --arch arm64 --arch x86_64 --product tandemtabs-mcp
    BIN="$PKG/.build/apple/Products/Release"
else
    run_swift -c debug --product tandemctl
    run_swift -c debug --product tandemtabs-mcp
    BIN="$PKG/.build/debug"
fi

for tool in tandemctl tandemtabs-mcp; do
    cp -f "$BIN/$tool" "$DEST/$tool"
    IDENTITY="${EXPANDED_CODE_SIGN_IDENTITY:--}"
    [ -z "$IDENTITY" ] && IDENTITY="-"
    if [ "${CONFIGURATION:-Debug}" = "Release" ]; then
        codesign --force --options runtime --timestamp=none --sign "$IDENTITY" "$DEST/$tool"
    else
        codesign --force --timestamp=none --sign "$IDENTITY" "$DEST/$tool"
    fi
done
