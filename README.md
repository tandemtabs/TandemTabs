<p align="center"><img src="assets/brand/wordmark.png" alt="TandemTabs" width="440"></p>

# TandemTabs

![Lines of code and Claude tokens in this repo](.repo-stats/card.svg)

[![CI](https://github.com/tandemtabs/TandemTabs/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/tandemtabs/TandemTabs/actions/workflows/ci.yml) [![Downloads](https://img.shields.io/github/downloads/tandemtabs/TandemTabs/total?label=downloads&color=FF6B00)](https://github.com/tandemtabs/TandemTabs/releases)

**Tab together windows from any Mac app.** TandemTabs groups real windows from different
applications (Chrome, Terminal, VS Code, Finder, Slack…) behind one tab bar, so they move,
resize and switch as one workspace.

> Status: **early development (pre-alpha).** See [docs/PROJECT_PLAN.md](docs/PROJECT_PLAN.md) and [docs/STATUS.md](docs/STATUS.md).

- Free and open source ([MIT](LICENSE))
- Native Swift/AppKit, menu-bar app, macOS 14+
- Uses only the Accessibility permission. It never reads window contents or records the screen.

## Download

**[Download the latest TandemTabs.dmg](https://github.com/tandemtabs/TandemTabs/releases/latest/download/TandemTabs.dmg)**
(macOS 14 or later, Apple silicon and Intel). All versions and checksums are on the
[Releases page](https://github.com/tandemtabs/TandemTabs/releases).

Open the DMG and drag **TandemTabs** to **Applications**.

> **First launch of builds that are not notarized:** macOS blocks the app the first time.
> Open **System Settings → Privacy & Security**, click **Open Anyway** next to the TandemTabs
> message, then open the app again. Details: [docs/RELEASING.md](docs/RELEASING.md#opening-an-unsigned-build-gatekeeper).

## Building

```sh
brew install xcodegen
cp Config/Local.xcconfig.example Config/Local.xcconfig   # optional: set your team ID for stable signing
xcodegen generate
open TandemTabs.xcodeproj
```

Run unit tests: `swift test --package-path Packages/TandemKit`

Build a release DMG locally: `scripts/build-release.sh 0.1.0` (output in `build/`).

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md), the [Code of Conduct](CODE_OF_CONDUCT.md) and the [security policy](SECURITY.md).
Releases follow [docs/RELEASING.md](docs/RELEASING.md); changes are in [CHANGELOG.md](CHANGELOG.md).

## How it works

macOS has no public API for embedding another app's window. Instead, TandemTabs keeps
the member windows at the same frame, raises the selected one, and pins a non-activating tab bar to
the group. Details: [docs/PROJECT_PLAN.md §3](docs/PROJECT_PLAN.md#3-core-architecture).

## Similar apps

See [docs/research/prior-art.md](docs/research/prior-art.md).

## License

MIT © TandemTabs contributors
