# Contributing to TandemTabs

Thanks for your interest! TandemTabs is a free, MIT-licensed macOS app, and contributions of all
sizes are welcome: bug reports, docs, tests and code.

By participating you agree to follow the [Code of Conduct](CODE_OF_CONDUCT.md).

## Before you start

- For bugs, open an issue with your macOS version, the apps involved, steps to reproduce,
  and what you expected to happen.
- For features or larger changes, open an issue first so we can agree on the approach.
  Architecture decisions are recorded in [`docs/decisions/`](docs/decisions/).
- Security problems: **do not open a public issue.** See [SECURITY.md](SECURITY.md).

## Development setup

Requirements: macOS 14+, a recent Xcode (Swift 6), and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
brew install xcodegen
cp Config/Local.xcconfig.example Config/Local.xcconfig   # optional: your DEVELOPMENT_TEAM for stable signing
xcodegen generate
open TandemTabs.xcodeproj
```

- `TandemTabs.xcodeproj` is generated. Edit `project.yml`, never the project, and do not commit it.
- Most logic lives in the Swift package `Packages/TandemKit`. Run its tests with:
  ```sh
  swift test --package-path Packages/TandemKit
  ```
- Build a release DMG locally (ad-hoc signed): `scripts/build-release.sh 0.0.0-dev`.
- Accessibility permission: grant it to the Debug build (bundle ID `io.github.tandemtabs.TandemTabs.dev`)
  in System Settings → Privacy & Security → Accessibility.

## Guidelines

- Swift 6 with strict concurrency, macOS 14+, AppKit-first UI.
- Private APIs only inside the `PrivateBridge` module, each behind an ADR with a public fallback.
- Never report success for an OS operation that failed.
- Add or update tests for logic changes in `TandemKit`.
- Keep commits small and use [Conventional Commits](https://www.conventionalcommits.org/):
  `feat:`, `fix:`, `docs:`, `test:`, `ci:`, `chore:`, `refactor:`.
- Add user-facing changes to `CHANGELOG.md` under `## [Unreleased]`.

## Pull requests

1. Fork and branch from `main`.
2. Make sure `swift test --package-path Packages/TandemKit` passes and the app builds.
3. Open a PR and fill in the template. CI must be green before review.
4. A maintainer reviews and merges. Releases are cut separately (see [docs/RELEASING.md](docs/RELEASING.md)).

By contributing, you agree that your contributions are licensed under the [MIT License](LICENSE).
