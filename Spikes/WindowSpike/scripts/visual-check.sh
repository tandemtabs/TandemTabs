#!/bin/sh
# E5 visual check for the owner: stacks a new TextEdit window and a new Terminal window at the
# same frame and switches between them slowly so a human can watch for flashes of a third
# window, flicker or drift. Restores the Terminal window's frame afterwards. Close the two
# windows yourself when done.
# Usage: Spikes/WindowSpike/scripts/visual-check.sh [count] [delay-ms] [method]
set -eu
COUNT="${1:-20}"
DELAY="${2:-700}"
METHOD="${3:-ax}"
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
swift build --package-path "$ROOT/Spikes/WindowSpike" >/dev/null
S="$ROOT/Spikes/WindowSpike/.build/debug/tt-spike"
DIR="${TMPDIR:-/tmp}/tandemtabs-visual-check"
mkdir -p "$DIR"
echo "TandemTabs E5 visual check" > "$DIR/visual-check.txt"
open -e "$DIR/visual-check.txt"
open -a Terminal "$DIR"
sleep 2
# Index 0 is each app's front-most window, i.e. the one just opened.
"$S" switch TextEdit:0 Terminal:0 --method "$METHOD" --count "$COUNT" --delay "$DELAY" --stack
