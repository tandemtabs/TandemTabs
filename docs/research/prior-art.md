# Prior art: cross-app window tabbing on macOS

Researched 2026-11-30 from public listings. Prices are as listed and some sources conflict, so verify
them before quoting.

| App | What it does | Price / license | Notes for TandemTabs |
|---|---|---|---|
| **Tack (Window Tabs)** | Finder/Safari-style tabs for any app. Join windows by dragging one onto another or picking from a menu; folder-style tab strip above the group | Paid, one-time ~$40 (3 Macs) | Our main inspiration. Uses Accessibility only. Drag-to-group is the UX to match in v1.1 |
| **GroupShelf** | Groups windows from any app into browser-style tabs. Shift-drag a window onto another; drag a tab out to split; colored, named groups; ⌘T tabs join the group | Paid, one-time ~$7.49–$10 (3 Macs), 30-day trial | Uses ⌃⌥ + arrows to cycle tabs (same family as ours). Direct download because the sandbox blocks AX, which confirms ADR-0003. Fullscreen not supported |
| **Contain** (Setapp) | Tabbed window manager across apps, one tab per window | Setapp subscription / from ~$4.99 | One tab per window, the same model as ours |
| **TabWM** | Windows from different apps grouped and switched like browser tabs | Free, open source (MIT), Apple Silicon | Closest open-source peer. Study it for AX quirks; differentiate on polish, restoration, and reliability |
| **yabai** (stack layout) | Tiling WM; windows in a stack share one frame | Free, OSS | Uses private SkyLight APIs and some features need SIP partially disabled. We avoid that path |
| **stackline** | Visual stack indicators for yabai (Hammerspoon) | Free, OSS (MIT) | Inactive since 2021 |
| **AeroSpace** | i3-like tiling WM with accordion layout; hides windows by parking them in a screen corner | Free, OSS | The source of our "Park" strategy. No SIP changes needed |
| **AltTab** | Windows-style window switcher | Free, OSS (GPL) | A good reference for AX window enumeration and Electron quirks |
| macOS native tabs | Merge windows of *one* app (Window → Merge All Windows) | Built-in | Same app only, which is the gap all of the above fill |

## Positioning
TandemTabs is the **free, open-source, native** alternative to Tack and GroupShelf, with a focus on
reliability (honest errors, solid restoration) and low overhead.

## Sources
- https://alternativeto.net/software/tack-window-tabs/about/
- https://alternativeto.net/software/groupshelf/about/
- https://toolradar.com/tools/groupshelf
- https://setapp.com/apps/contain
- https://alternativeto.net/software/tabwm/about/
- https://github.com/koekeishiya/yabai/wiki
- https://github.com/AdamWagner/stackline/blob/main/README.md
- https://dev.to/nek12/i-switched-to-a-tiling-window-manager-on-macos-full-breakdown-aerospace-amethyst-and-yabai-1c88
