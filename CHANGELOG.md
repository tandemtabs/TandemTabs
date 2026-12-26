# Changelog

All notable changes to TandemTabs are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).
Release steps: [docs/RELEASING.md](docs/RELEASING.md).

## [Unreleased]

## [0.1.0] - 2026-12-26

### Added

- Tab groups for windows from any app: one tab bar per group, pinned above it. Every window in a group shares one frame, so moving or resizing one moves them all. Selecting a tab brings its window forward.
- Drag tabs to reorder them, or drag one out of the bar to take it out of the group. Right-click a tab for more actions.
- Side by side: show two tabs of a group at once (⌃⌥S, the tab menu or the menu bar). Resizing a pane moves the divider.
- Picture in picture for whole windows (⌃⌥P): a live view of a window in a small panel inside its group, shown while you work in another tab. Click it to go there; resize it from any edge. Uses Screen Recording; nothing is recorded or saved.
- Fill Screen (⌃⌥F). The green full-screen button on a grouped window fills the screen with the group instead of leaving it.
- One window per group in Mission Control (on by default): apps whose windows are all background tabs are hidden, so Mission Control shows the window you're using.
- Groups are saved and restored after quitting, logging out or restarting, including windows that look identical.
- Quitting an app or closing a window removes its tab right away, and the tab bar hands over to the next tab without blinking.
- Keyboard shortcuts: ⌃⌥T new group, ⌃⌥A add window, ⌃⌥←/→ previous/next tab, ⌃⌥1–9 go to a tab, ⌃⌥B move focus to the tab bar (arrows, Return, Delete, Esc).
- Settings: tab bar size, tab width, accent color and tinting, full-screen behavior, background tabs, automation.
- Automation (off by default): a local control socket, the `tandemctl` command-line tool and the `tandemtabs-mcp` MCP server, so scripts and AI assistants such as Claude can list windows and create, split, move and switch groups.
- Optional diagnostics recording for bug reports (local only, never window titles).
- VoiceOver labels and actions for every tab.
- App icon.

### Fixed

- Dragging a group across displays follows the mouse without pushing back.
- No false "not responding" warnings for apps that are only briefly busy.

[Unreleased]: https://github.com/tandemtabs/TandemTabs/compare/v0.1.0...HEAD
[0.1.0]: https://github.com/tandemtabs/TandemTabs/releases/tag/v0.1.0
