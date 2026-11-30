# Changelog

All notable changes to TandemTabs are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).
Release steps: [docs/RELEASING.md](docs/RELEASING.md).

## [Unreleased]

### Added

- CI workflow: TandemKit unit tests and an unsigned Release app build on every push and pull request.
- Release pipeline: `v*.*.*` tags build a DMG (Developer ID signed and notarized once secrets are configured) and publish a GitHub Release.
- `scripts/build-release.sh`, `scripts/package-dmg.sh` and `scripts/bump-version.sh`.
- Contributor docs: CONTRIBUTING, Code of Conduct, Security policy, releasing guide.

## [0.1.0] - In development

### Added

- Project skeleton: menu-bar app target (XcodeGen) and the `TandemKit` Swift package.
- Architecture decisions: coordinated windows (ADR-0001), `_AXUIElementGetWindow` bridge (ADR-0002), distribution and license (ADR-0003).

[Unreleased]: https://github.com/OMAR-AHMED-SAAD/TandemTabs/commits/main
