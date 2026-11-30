#!/usr/bin/env bash
# Package a built TandemTabs.app into a compressed (UDZO) DMG with an /Applications
# symlink, plus a SHA-256 checksum file. Uses only hdiutil, ditto and shasum (all ship with macOS).
#
# Usage: scripts/package-dmg.sh <path/to/TandemTabs.app> <version> [output-dir]
#   Produces <output-dir>/TandemTabs-<version>.dmg and TandemTabs-<version>.dmg.sha256
#   output-dir defaults to ./build
set -euo pipefail

usage() {
  echo "Usage: $0 <path/to/TandemTabs.app> <version> [output-dir]" >&2
  exit 64
}

[[ $# -ge 2 && $# -le 3 ]] || usage

app_path="${1%/}"
version="$2"
out_dir="${3:-build}"
app_name="TandemTabs"

if [[ ! -d "$app_path" || "$app_path" != *.app ]]; then
  echo "error: '$app_path' is not an .app bundle" >&2
  exit 66
fi

mkdir -p "$out_dir"
out_dir="$(cd "$out_dir" && pwd)"
dmg_name="${app_name}-${version}.dmg"
dmg_path="${out_dir}/${dmg_name}"
volume_name="${app_name} ${version}"

staging="$(mktemp -d "${TMPDIR:-/tmp}/tandemtabs-dmg.XXXXXX")"
cleanup() { rm -rf "$staging"; }
trap cleanup EXIT

# ditto preserves code signatures, extended attributes and symlinks.
ditto "$app_path" "${staging}/${app_name}.app"
ln -s /Applications "${staging}/Applications"

rm -f "$dmg_path" "${dmg_path}.sha256"
hdiutil create \
  -volname "$volume_name" \
  -srcfolder "$staging" \
  -fs HFS+ \
  -format UDZO \
  -imagekey zlib-level=9 \
  -ov \
  -quiet \
  "$dmg_path"

hdiutil verify -quiet "$dmg_path"

# The checksum file uses the bare file name, so `shasum -a 256 -c` works next to the DMG.
(cd "$out_dir" && shasum -a 256 "$dmg_name" > "${dmg_name}.sha256")

echo "Created ${dmg_path}"
cat "${dmg_path}.sha256"
