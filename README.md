<p align="center"><img src="assets/brand/wordmark.png" alt="TandemTabs" width="440"></p>

<p align="center"><b>Tabs for your windows, from any app.</b><br>
A free Mac app that puts your browser, terminal, editor and anything else behind one tab bar.</p>

<p align="center">
  <a href="https://github.com/tandemtabs/TandemTabs/releases/latest/download/TandemTabs.dmg"><b>Download</b></a> ·
  <a href="https://tandemtabs.github.io/TandemTabs-site/">Website and demo video</a> ·
  <a href="CHANGELOG.md">Changelog</a>
</p>

<p align="center">
  <a href="https://github.com/tandemtabs/TandemTabs/releases/latest"><img alt="Latest release" src="https://img.shields.io/github/v/release/tandemtabs/TandemTabs?color=FF6B00"></a>
  <a href="https://github.com/tandemtabs/TandemTabs/releases"><img alt="Downloads" src="https://img.shields.io/github/downloads/tandemtabs/TandemTabs/total?label=downloads&color=FF6B00"></a>
  <img alt="macOS 14 or later" src="https://img.shields.io/badge/macOS-14%2B-121214">
  <a href="LICENSE"><img alt="MIT license" src="https://img.shields.io/badge/license-MIT-121214"></a>
  <a href="https://github.com/tandemtabs/TandemTabs/actions/workflows/ci.yml"><img alt="CI" src="https://github.com/tandemtabs/TandemTabs/actions/workflows/ci.yml/badge.svg?branch=main"></a>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/tab-bar-dark.png">
    <img src="docs/images/tab-bar-light.png" width="760" alt="The TandemTabs tab bar with tabs from Chrome, Terminal, VS Code and Finder.">
  </picture>
</p>

macOS only lets windows of the same app share tabs. TandemTabs groups real windows from different apps
(Chrome, Terminal, VS Code, Finder, Slack…) behind one tab bar. Move or resize one and the rest go with it.

## Features

- **Group windows from any app.** <kbd>⌃⌥T</kbd> starts a group, <kbd>⌃⌥A</kbd> adds the front window. Drag tabs to reorder, or out of the bar to remove them.
- **Side by side.** <kbd>⌃⌥S</kbd> splits the group between the current tab and the previous one.
- **Picture in picture for any window.** <kbd>⌃⌥P</kbd> keeps a live view of a background tab, such as a test run, in a small panel. Pinch or ⌥-scroll to zoom in.
- **Full screen with the tab bar.** The green button fills the screen with the whole group, bar included.
- **Quieter Mission Control.** Apps whose windows are all background tabs are hidden.
- **Groups come back** after a restart.
- **Automation.** A local `tandemctl` command and an MCP server, so scripts and AI assistants such as Claude can arrange your windows. Off by default.
- Native Swift and AppKit, menu-bar app, macOS 14+. Free and open source ([MIT](LICENSE)). No analytics and no network access.
- Needs the Accessibility permission. Screen Recording is only used for picture in picture, to draw the live panel, and nothing is recorded or saved.

> Status: **early (0.1).** Expect rough edges and please [report them](https://github.com/tandemtabs/TandemTabs/issues).
> Plans and progress: [docs/PROJECT_PLAN.md](docs/PROJECT_PLAN.md), [docs/STATUS.md](docs/STATUS.md).

## Download

**[Download the latest TandemTabs.dmg](https://github.com/tandemtabs/TandemTabs/releases/latest/download/TandemTabs.dmg)**
(macOS 14 or later, Apple silicon and Intel). All versions and checksums are on the
[Releases page](https://github.com/tandemtabs/TandemTabs/releases).

Open the DMG and drag **TandemTabs** to **Applications**.

> **First launch of builds that are not notarized:** macOS blocks the app the first time.
> Open **System Settings → Privacy & Security**, click **Open Anyway** next to the TandemTabs
> message, then open the app again. Details: [docs/RELEASING.md](docs/RELEASING.md#opening-an-unsigned-build-gatekeeper).

## Automation

Turn on **Settings → Automation**. Then, from the shell:

```sh
tandemctl windows.list
tandemctl groups.create windows=4512:1,4630:2
tandemctl groups.split tab=3f2a
```

Or let Claude Code drive it through the bundled MCP server (Settings shows this line for you):

```sh
claude mcp add tandemtabs -- /Applications/TandemTabs.app/Contents/Helpers/tandemtabs-mcp
```

Only your user account can connect, and nothing goes over the network. Design: [ADR-0015](docs/decisions/0015-control-interface-and-mcp.md).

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

## Project stats

![Lines of code and Claude tokens in this repo](.repo-stats/card.svg)

## License

MIT © TandemTabs contributors
