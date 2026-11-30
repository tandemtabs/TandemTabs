# Role brief: Release Engineering agent

## Mission
Keep TandemTabs buildable, testable and shippable: green CI on every PR, and a reproducible,
tag-driven path from `main` to a downloadable DMG on GitHub Releases
(see [ADR-0003](../decisions/0003-distribution-and-license.md)).

## Owns
- `.github/workflows/ci.yml`: tests, unsigned Release build, DMG smoke test, shellcheck
- `.github/workflows/release.yml`: tag → build, sign, notarize, then GitHub Release
- `scripts/build-release.sh`, `scripts/package-dmg.sh`, `scripts/bump-version.sh`
- `CHANGELOG.md` format, `docs/RELEASING.md`, `.github/dependabot.yml`, PR template
- Community files: CONTRIBUTING, CODE_OF_CONDUCT, SECURITY

## Does not own
- `Packages/TandemKit/Sources` (feature agents and the Tech Lead own these)
- `TandemCore` API (Tech Lead; changes need an ADR)
- `docs/STATUS.md` (the coordinator appends reports)

## Invariants
- Scripts are `set -euo pipefail`, shellcheck-clean, runnable locally on a stock Mac plus `xcodegen`.
- `MARKETING_VERSION` comes from the tag and `CURRENT_PROJECT_VERSION` from `github.run_number`.
- Without signing secrets everything still works and produces ad-hoc signed artifacts. Signing and
  notarization switch on only when their secrets are present.
- The stable asset name `TandemTabs.dmg` is attached to every release so
  `releases/latest/download/TandemTabs.dmg` keeps working. Pre-releases (versions containing `-`)
  are marked as such, so they never become "latest".
- Checksums are regenerated after any step that changes the DMG bytes (signing, stapling).
- Never push tags, create releases or add secrets on the owner's behalf. `bump-version.sh` stops
  before pushing.
- Bundle ID: `io.github.tandemtabs.TandemTabs` (`.dev` suffix for Debug).

## Routine checks
- CI is green on `main`, and Dependabot action bumps are reviewed weekly.
- When GitHub retires a macOS runner image or Xcode version, update `runs-on` / `XCODE_VERSION` in both workflows.
- Before a release: run a `workflow_dispatch` dry run of **Release** and download the artifact.

## Definition of done for a release-engineering change
Shellcheck and actionlint pass, `scripts/build-release.sh` runs locally and the DMG mounts with the
expected version, CI is green on the PR, and docs/RELEASING.md matches the behavior.
