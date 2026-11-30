#!/usr/bin/env bash
# Prepare a release: set MARKETING_VERSION in project.yml, turn the CHANGELOG's
# [Unreleased] entries into a dated [X.Y.Z] section, commit "chore(release): vX.Y.Z"
# and create an annotated tag vX.Y.Z. Nothing is pushed: the push command is printed.
#
# Usage: scripts/bump-version.sh <x.y.z[-prerelease]>
set -euo pipefail

usage() {
  echo "Usage: $0 <x.y.z[-prerelease]>" >&2
  exit 64
}

[[ $# -eq 1 ]] || usage

version="${1#v}"
tag="v${version}"
semver_re='^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.-]+)?$'
if [[ ! "$version" =~ $semver_re ]]; then
  echo "error: '$1' is not SemVer (x.y.z or x.y.z-prerelease)" >&2
  exit 65
fi

repo_root="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$repo_root"

project_yml="project.yml"
changelog="CHANGELOG.md"
repo_url="https://github.com/OMAR-AHMED-SAAD/TandemTabs"

if [[ -n "$(git status --porcelain)" ]]; then
  echo "error: working tree is not clean; commit or stash your changes first" >&2
  exit 1
fi
if git rev-parse -q --verify "refs/tags/${tag}" >/dev/null; then
  echo "error: tag ${tag} already exists" >&2
  exit 1
fi
if ! grep -q '^## \[Unreleased\]' "$changelog"; then
  echo "error: ${changelog} has no '## [Unreleased]' section" >&2
  exit 1
fi
if grep -q "^## \[${version}\] - [0-9]" "$changelog"; then
  echo "error: ${changelog} already has a dated section for ${version}" >&2
  exit 1
fi
if ! grep -qE '^[[:space:]]+MARKETING_VERSION:' "$project_yml"; then
  echo "error: MARKETING_VERSION not found in ${project_yml}" >&2
  exit 1
fi

branch="$(git rev-parse --abbrev-ref HEAD)"
if [[ "$branch" != "main" ]]; then
  echo "warning: releasing from branch '${branch}', not main" >&2
fi

today="$(date -u +%Y-%m-%d)"
tmp="$(mktemp)"
trap 'rm -f "$tmp"' EXIT

# 1. project.yml
sed -E "s/^([[:space:]]+MARKETING_VERSION:).*/\1 ${version}/" "$project_yml" > "$tmp"
cat "$tmp" > "$project_yml"

# 2. CHANGELOG.md: move the [Unreleased] body under a new dated heading. If the next
#    section is an undated placeholder for the same version (e.g. "## [0.1.0] - In development"),
#    its body is merged in and its heading dropped. Link references are updated too.
awk -v ver="$version" -v date="$today" -v url="$repo_url" -v tag="$tag" '
  # Collected entries are grouped by "### Subsection" so merged bodies do not repeat headings.
  function flush_unreleased(   i, line, cur, k, emitted) {
    cur = ""; nsec = 0; emitted = 0
    for (i = 1; i <= n; i++) {
      line = body[i]
      if (line ~ /^[[:space:]]*$/) continue
      if (line ~ /^### /) {
        cur = line
        if (!(cur in seen)) { seen[cur] = 1; order[++nsec] = cur; txt[cur] = "" }
        continue
      }
      if (cur == "") { pre = pre line "\n" } else { txt[cur] = txt[cur] line "\n" }
    }
    print "## [Unreleased]"
    print ""
    print "## [" ver "] - " date
    print ""
    if (pre != "") { printf "%s\n", pre; emitted = 1 }
    for (k = 1; k <= nsec; k++) {
      if (txt[order[k]] == "") continue
      print order[k]; print ""; printf "%s\n", txt[order[k]]; emitted = 1
    }
    if (!emitted) { print "_No notable changes._"; print "" }
  }
  BEGIN { state = "before"; n = 0; have_ver_link = 0; pre = "" }
  state == "before" && /^## \[Unreleased\]/ { state = "unreleased"; next }
  state == "unreleased" {
    if ($0 ~ /^## \[/) {
      if (index($0, "## [" ver "]") == 1) { state = "placeholder"; next }
      flush_unreleased(); print ""; state = "after"; print; next
    }
    if ($0 ~ /^\[Unreleased\]:/) { flush_unreleased(); print ""; state = "after" } else { body[++n] = $0; next }
  }
  state == "placeholder" {
    if ($0 ~ /^## \[/ || $0 ~ /^\[Unreleased\]:/) { flush_unreleased(); print ""; state = "after" } else { body[++n] = $0; next }
  }
  state == "after" && /^\[Unreleased\]:/ {
    print "[Unreleased]: " url "/compare/" tag "...HEAD"
    if (!have_ver_link) print "[" ver "]: " url "/releases/tag/" tag
    have_ver_link = 1
    next
  }
  state == "after" && index($0, "[" ver "]:") == 1 { next }
  { print }
  END {
    if (state == "unreleased" || state == "placeholder") flush_unreleased()
    if (!have_ver_link) {
      print ""
      print "[Unreleased]: " url "/compare/" tag "...HEAD"
      print "[" ver "]: " url "/releases/tag/" tag
    }
  }
' "$changelog" | cat -s > "$tmp"
cat "$tmp" > "$changelog"

git add "$project_yml" "$changelog"
git commit -q -m "chore(release): ${tag}"
git tag -a "$tag" -m "TandemTabs ${tag}"

echo "Prepared ${tag} (commit $(git rev-parse --short HEAD)). Review with:"
echo "  git show --stat HEAD"
echo "Then publish (CI builds the DMG and creates the GitHub Release):"
echo "  git push origin ${branch} && git push origin ${tag}"
