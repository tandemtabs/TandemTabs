#!/usr/bin/env bash
# Build a Release TandemTabs.app, sign it, package it as a DMG and (optionally) notarize it.
#
# Usage: scripts/build-release.sh <marketing-version> [build-number]
#   e.g. scripts/build-release.sh 0.1.0 42
#
# Signing (optional, via environment):
#   DEVELOPER_ID_APPLICATION  Signing identity, e.g. "Developer ID Application: Jane Doe (TEAMID1234)".
#                             If unset, the app is ad-hoc signed (users must use "Open Anyway").
#   KEYCHAIN_PATH             Optional keychain that holds the identity (CI uses a temporary one).
# Notarization (optional; requires DEVELOPER_ID_APPLICATION):
#   NOTARY_APPLE_ID, NOTARY_TEAM_ID, NOTARY_PASSWORD (app-specific password)
#
# Outputs (in ./build): TandemTabs-<version>.dmg and TandemTabs-<version>.dmg.sha256
set -euo pipefail

usage() {
  echo "Usage: $0 <marketing-version> [build-number]" >&2
  exit 64
}

[[ $# -ge 1 && $# -le 2 ]] || usage

version="${1#v}"
build_number="${2:-1}"

semver_re='^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$'
if [[ ! "$version" =~ $semver_re ]]; then
  echo "error: version '$version' is not SemVer (x.y.z or x.y.z-prerelease)" >&2
  exit 65
fi
if [[ ! "$build_number" =~ ^[0-9]+$ ]]; then
  echo "error: build number '$build_number' must be a positive integer" >&2
  exit 65
fi

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

build_dir="${repo_root}/build"
derived_data="${build_dir}/DerivedData"
products_dir="${derived_data}/Build/Products/Release"
app_path="${build_dir}/release/TandemTabs.app"
entitlements="${repo_root}/App/TandemTabs.entitlements"
dmg_path="${build_dir}/TandemTabs-${version}.dmg"

identity="${DEVELOPER_ID_APPLICATION:-}"
keychain_args=()
if [[ -n "${KEYCHAIN_PATH:-}" ]]; then
  keychain_args=(--keychain "$KEYCHAIN_PATH")
fi

log() { printf '\n==> %s\n' "$*"; }

if ! command -v xcodegen >/dev/null; then
  echo "error: xcodegen not found (brew install xcodegen)" >&2
  exit 69
fi

mkdir -p "$build_dir"

log "Generating Xcode project"
xcodegen generate --quiet

log "Building TandemTabs ${version} (${build_number}), Release"
# Build unsigned, then sign explicitly below, so local and CI builds behave the same.
xcodebuild \
  -project TandemTabs.xcodeproj \
  -scheme TandemTabs \
  -configuration Release \
  -derivedDataPath "$derived_data" \
  -destination 'generic/platform=macOS' \
  MARKETING_VERSION="$version" \
  CURRENT_PROJECT_VERSION="$build_number" \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  clean build > "${build_dir}/xcodebuild.log" 2>&1 || {
    echo "error: xcodebuild failed; last 80 lines of ${build_dir}/xcodebuild.log:" >&2
    tail -n 80 "${build_dir}/xcodebuild.log" >&2
    exit 1
  }
grep -E 'warning:' "${build_dir}/xcodebuild.log" | sort -u || true

rm -rf "${build_dir}/release"
mkdir -p "${build_dir}/release"
ditto "${products_dir}/TandemTabs.app" "$app_path"

plist="${app_path}/Contents/Info.plist"
built_version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist")"
built_number="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$plist")"
if [[ "$built_version" != "$version" || "$built_number" != "$build_number" ]]; then
  echo "error: Info.plist has ${built_version} (${built_number}), expected ${version} (${build_number})" >&2
  exit 70
fi

if [[ -n "$identity" ]]; then
  log "Signing with Developer ID: ${identity}"
  # Sign nested code inside-out (no --deep for Developer ID), then the app itself.
  while IFS= read -r -d '' nested; do
    codesign --force --timestamp --options runtime ${keychain_args[@]+"${keychain_args[@]}"} \
      -s "$identity" "$nested"
  done < <(find "${app_path}/Contents" -depth \
             \( -name '*.framework' -o -name '*.dylib' -o -name '*.appex' -o -name '*.xpc' \) -print0)
  codesign --force --timestamp --options runtime ${keychain_args[@]+"${keychain_args[@]}"} \
    --entitlements "$entitlements" -s "$identity" "$app_path"
else
  log "DEVELOPER_ID_APPLICATION not set: ad-hoc signing"
  codesign --force --deep --options runtime --entitlements "$entitlements" -s - "$app_path"
fi

codesign --verify --deep --strict --verbose=2 "$app_path"

log "Packaging DMG"
"${repo_root}/scripts/package-dmg.sh" "$app_path" "$version" "$build_dir"

if [[ -n "$identity" ]]; then
  log "Signing DMG"
  codesign --force --timestamp ${keychain_args[@]+"${keychain_args[@]}"} -s "$identity" "$dmg_path"
  codesign --verify --verbose=2 "$dmg_path"

  if [[ -n "${NOTARY_APPLE_ID:-}" && -n "${NOTARY_TEAM_ID:-}" && -n "${NOTARY_PASSWORD:-}" ]]; then
    log "Notarizing (this can take several minutes)"
    notary_json="$(xcrun notarytool submit "$dmg_path" \
      --apple-id "$NOTARY_APPLE_ID" \
      --team-id "$NOTARY_TEAM_ID" \
      --password "$NOTARY_PASSWORD" \
      --wait --output-format json)"
    echo "$notary_json"
    submission_id="$(sed -n 's/.*"id"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' <<<"$notary_json")"
    if ! grep -q '"status"[[:space:]]*:[[:space:]]*"Accepted"' <<<"$notary_json"; then
      echo "error: notarization was not accepted" >&2
      if [[ -n "$submission_id" ]]; then
        xcrun notarytool log "$submission_id" \
          --apple-id "$NOTARY_APPLE_ID" --team-id "$NOTARY_TEAM_ID" --password "$NOTARY_PASSWORD" >&2 || true
      fi
      exit 1
    fi
    log "Stapling notarization ticket"
    xcrun stapler staple "$dmg_path"
    xcrun stapler validate "$dmg_path"
    spctl --assess --type open --context context:primary-signature --verbose=2 "$dmg_path"
  else
    log "Notary credentials not set: skipping notarization"
  fi

  # Signing and stapling changed the DMG bytes, so regenerate the checksum.
  dmg_name="$(basename "$dmg_path")"
  (cd "$build_dir" && shasum -a 256 "$dmg_name" > "${dmg_name}.sha256")
else
  log "Ad-hoc build: the DMG is not signed or notarized"
fi

if [[ -n "${GITHUB_OUTPUT:-}" ]]; then
  {
    echo "dmg_path=${dmg_path}"
    echo "sha256_path=${dmg_path}.sha256"
    if [[ -n "$identity" ]]; then echo "signed=true"; else echo "signed=false"; fi
  } >> "$GITHUB_OUTPUT"
fi

log "Done"
echo "App: ${app_path}"
echo "DMG: ${dmg_path}"
cat "${dmg_path}.sha256"
