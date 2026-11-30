#!/bin/sh
# Runs one SpikeAgent command through LaunchServices (so the app is its own "responsible
# process" for TCC, not the terminal), waits for it to quit, and prints the JSON result.
# Does NOT rebuild an existing app: rebuilding an ad-hoc signed app invalidates its AX grant.
# Usage: scripts/run.sh <command> [args…]      e.g. scripts/run.sh trust
#        OUT=/path/result.json scripts/run.sh switch TextEdit:0 Terminal:0 --method ax --count 100 --delay 100
set -eu
PKG="$(cd "$(dirname "$0")/.." && pwd)"
APP="$PKG/.build/SpikeAgent.app"
[ -d "$APP" ] || "$PKG/scripts/make-app.sh" >/dev/null
OUT="${OUT:-$PKG/.build/result-$1.json}"
rm -f "$OUT"
open -W -n "$APP" --args --out "$OUT" "$@"
cat "$OUT"
echo
