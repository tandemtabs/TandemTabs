# TandemTabs

**Tab together windows from any Mac app.** TandemTabs groups real windows from different
applications (Chrome, Terminal, VS Code, Finder, Slack…) behind one tab bar, so they move,
resize and switch as one workspace.

> Status: **early development (pre-alpha).** See [docs/PROJECT_PLAN.md](docs/PROJECT_PLAN.md) and [docs/STATUS.md](docs/STATUS.md).

- Free and open source ([MIT](LICENSE))
- Native Swift/AppKit, menu-bar app, macOS 14+
- Uses only the Accessibility permission. It never reads window contents or records the screen.

## Building

```sh
brew install xcodegen
cp Config/Local.xcconfig.example Config/Local.xcconfig   # optional: set your team ID for stable signing
xcodegen generate
open TandemTabs.xcodeproj
```

Run unit tests: `swift test --package-path Packages/TandemKit`

## How it works

macOS has no public API for embedding another app's window. Instead, TandemTabs keeps
the member windows at the same frame, raises the selected one, and pins a non-activating tab bar to
the group. Details: [docs/PROJECT_PLAN.md §3](docs/PROJECT_PLAN.md#3-core-architecture).

## Similar apps

See [docs/research/prior-art.md](docs/research/prior-art.md).

## License

MIT © TandemTabs contributors
