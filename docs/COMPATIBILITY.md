# App Compatibility

How well each app works with TandemTabs, per macOS version. Results come from the manual
script in §3. Report new results with the
[compatibility issue form](../.github/ISSUE_TEMPLATE/compatibility_report.yml).
The six **bold** apps are the MVP targets (PROJECT_PLAN §M5). Everything else is best-effort.

> **Status: nothing has been tested yet.** Every cell is `?` until a tester fills it in. The expected
> behaviour (hypotheses) lives in PROJECT_PLAN §2 and isn't repeated here.

## 1. Legend

| Mark | Meaning |
|---|---|
| `?` | Untested |
| ✅ | Works: passes the step in §3 with no visible issue |
| ⚠️ | Works with caveats: describe them in Notes (e.g. "min width 800", "resize animates", "needs AXManualAccessibility") |
| ❌ | Fails: link the bug (`#123`) or the limitation in KNOWN_LIMITATIONS.md |
| ➖ | Not applicable (e.g. the app has no native tabs) |

**Capabilities**

| Column | What is checked | QA tests |
|---|---|---|
| Discover | The window appears in the ⌃⌥A picker with the right title and isn't duplicated; panels, sheets, and the Desktop are excluded | DIS-01, DIS-02, DIS-04 |
| Move | The window follows a group drag through the tab bar and through its own title bar, without oscillation | GEO-01, GEO-02 |
| Resize | The window accepts the group content size. Record its min size (or fixed size) in Notes | GEO-03, GEO-04, GEO-05 |
| Focus | Switching to its tab makes it key, and typing lands in it (≥ 19/20 tries) | SW-01, SW-04 |
| Close | "Close Window" works (including the app's save prompt), and closing it externally removes the tab | TAB-05, EXT-01 |
| Native tabs | The tab title and binding stay correct while switching the app's own tabs | NAT-01 |

## 2. Matrix

### macOS 14 Sonoma

Tested build: — · TandemTabs commit: — · Tester: —

| App | Version | Discover | Move | Resize | Focus | Close | Native tabs | Notes |
|---|---|---|---|---|---|---|---|---|
| **Finder** | — | ? | ? | ? | ? | ? | ? | |
| **Terminal** | — | ? | ? | ? | ? | ? | ? | |
| **Safari** | — | ? | ? | ? | ? | ? | ? | |
| **Google Chrome** | — | ? | ? | ? | ? | ? | ? | |
| **VS Code** | — | ? | ? | ? | ? | ? | ? | |
| **Slack** | — | ? | ? | ? | ? | ? | ? | |
| Firefox | — | ? | ? | ? | ? | ? | ? | |
| Arc | — | ? | ? | ? | ? | ? | ? | |
| iTerm2 | — | ? | ? | ? | ? | ? | ? | |
| Xcode | — | ? | ? | ? | ? | ? | ? | |
| TextEdit | — | ? | ? | ? | ? | ? | ? | |
| Notion | — | ? | ? | ? | ? | ? | ? | |
| Discord | — | ? | ? | ? | ? | ? | ? | |
| Microsoft Teams | — | ? | ? | ? | ? | ? | ? | |
| Spotify | — | ? | ? | ? | ? | ? | ? | |
| Microsoft Word | — | ? | ? | ? | ? | ? | ? | |
| IntelliJ IDEA | — | ? | ? | ? | ? | ? | ? | |
| Messages | — | ? | ? | ? | ? | ? | ? | |
| System Settings | — | ? | ? | ? | ? | ? | ? | |
| FixtureApp (reference) | — | ? | ? | ? | ? | ? | ➖ | |

### macOS 15 Sequoia

Tested build: — · TandemTabs commit: — · Tester: —

| App | Version | Discover | Move | Resize | Focus | Close | Native tabs | Notes |
|---|---|---|---|---|---|---|---|---|
| **Finder** | — | ? | ? | ? | ? | ? | ? | |
| **Terminal** | — | ? | ? | ? | ? | ? | ? | |
| **Safari** | — | ? | ? | ? | ? | ? | ? | |
| **Google Chrome** | — | ? | ? | ? | ? | ? | ? | |
| **VS Code** | — | ? | ? | ? | ? | ? | ? | |
| **Slack** | — | ? | ? | ? | ? | ? | ? | |
| Firefox | — | ? | ? | ? | ? | ? | ? | |
| Arc | — | ? | ? | ? | ? | ? | ? | |
| iTerm2 | — | ? | ? | ? | ? | ? | ? | |
| Xcode | — | ? | ? | ? | ? | ? | ? | |
| TextEdit | — | ? | ? | ? | ? | ? | ? | |
| Notion | — | ? | ? | ? | ? | ? | ? | |
| Discord | — | ? | ? | ? | ? | ? | ? | |
| Microsoft Teams | — | ? | ? | ? | ? | ? | ? | |
| Spotify | — | ? | ? | ? | ? | ? | ? | |
| Microsoft Word | — | ? | ? | ? | ? | ? | ? | |
| IntelliJ IDEA | — | ? | ? | ? | ? | ? | ? | |
| Messages | — | ? | ? | ? | ? | ? | ? | |
| System Settings | — | ? | ? | ? | ? | ? | ? | |
| FixtureApp (reference) | — | ? | ? | ? | ? | ? | ➖ | |

### macOS 26 Tahoe

Tested build: — · TandemTabs commit: — · Tester: —

| App | Version | Discover | Move | Resize | Focus | Close | Native tabs | Notes |
|---|---|---|---|---|---|---|---|---|
| **Finder** | — | ? | ? | ? | ? | ? | ? | |
| **Terminal** | — | ? | ? | ? | ? | ? | ? | |
| **Safari** | — | ? | ? | ? | ? | ? | ? | |
| **Google Chrome** | — | ? | ? | ? | ? | ? | ? | |
| **VS Code** | — | ? | ? | ? | ? | ? | ? | |
| **Slack** | — | ? | ? | ? | ? | ? | ? | |
| Firefox | — | ? | ? | ? | ? | ? | ? | |
| Arc | — | ? | ? | ? | ? | ? | ? | |
| iTerm2 | — | ? | ? | ? | ? | ? | ? | |
| Xcode | — | ? | ? | ? | ? | ? | ? | |
| TextEdit | — | ? | ? | ? | ? | ? | ? | |
| Notion | — | ? | ? | ? | ? | ? | ? | |
| Discord | — | ? | ? | ? | ? | ? | ? | |
| Microsoft Teams | — | ? | ? | ? | ? | ? | ? | |
| Spotify | — | ? | ? | ? | ? | ? | ? | |
| Microsoft Word | — | ? | ? | ? | ? | ? | ? | |
| IntelliJ IDEA | — | ? | ? | ? | ? | ? | ? | |
| Messages | — | ? | ? | ? | ? | ? | ? | |
| System Settings | — | ? | ? | ? | ? | ? | ? | |
| FixtureApp (reference) | — | ? | ? | ? | ? | ? | ➖ | |

## 3. Manual test script (per app × macOS)

1. Record `sw_vers`, the app version (About box), the TandemTabs commit, and whether Stage Manager or other window managers are on (they should be off).
2. Open 2 windows of the app plus 1 FixtureApp window (`--windows 1`).
3. **Discover:** press ⌃⌥A and check both app windows are listed with the correct titles and nothing extra.
4. Group the FixtureApp window with one app window (⌃⌥T on FixtureApp, then ⌃⌥A).
5. **Resize:** resize the group to 600×400, then to 1400×900. Note any refusal or minimum size.
6. **Move:** drag the tab bar, then drag the app window by its own title bar. Note lag or oscillation.
7. **Focus:** switch tabs 20 times with ⌃⌥→ and type a character into the app each time. Count the misses.
8. **Native tabs** (if the app has them): open 3 native tabs and switch between them. Check the TandemTabs tab title and that switching still targets the window.
9. **Close:** use Close Window from the tab context menu (with unsaved changes if the app has documents), then close the second window externally after adding it.
10. Fill in the row, and file bugs for ❌ (and ⚠️ caveats that look like our bug).

## 4. App notes

| App | Bundle ID | Why it's interesting |
|---|---|---|
| **Finder** | `com.apple.finder` | AppKit; native tabs; Desktop window must be filtered |
| **Terminal** | `com.apple.Terminal` | AppKit; native tabs; resize snaps to character grid |
| **Safari** | `com.apple.Safari` | AppKit/WebKit; native tabs; title churn |
| **Google Chrome** | `com.google.Chrome` | Chromium; may need `AXEnhancedUserInterface` toggled off during moves (E10) |
| **VS Code** | `com.microsoft.VSCode` | Electron; may need `AXManualAccessibility` |
| **Slack** | `com.tinyspeck.slackmacgap` | Electron; min window size |
| Firefox | `org.mozilla.firefox` | Gecko; own AX tree |
| Arc | `company.thebrowser.Browser` | Chromium-based, custom chrome |
| iTerm2 | `com.googlecode.iterm2` | AppKit; native-like tabs; grid resize |
| Xcode | `com.apple.dt.Xcode` | AppKit; large min size; many auxiliary panels |
| TextEdit | `com.apple.TextEdit` | AppKit document app; save prompts (TAB-05) |
| Notion | `notion.id` | Electron |
| Discord | `com.hnc.Discord` | Electron; min window size |
| Microsoft Teams | `com.microsoft.teams2` | WebView2/Edge-based |
| Spotify | `com.spotify.client` | CEF; non-standard title bar |
| Microsoft Word | `com.microsoft.Word` | Office; document windows + palettes |
| IntelliJ IDEA | `com.jetbrains.intellij` | Java/JBR; AX support differs from AppKit |
| Messages | `com.apple.MobileSMS` | Catalyst |
| System Settings | `com.apple.systempreferences` | SwiftUI; fixed width (resize refusal) |
| FixtureApp (reference) | `io.github.tandemtabs.TandemTabs.FixtureApp` | Our fixture; native tabs disabled by design |
