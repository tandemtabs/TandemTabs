# Agent 2: UI/UX

You own the tab bar, onboarding, the menu bar UI and the debug UI Playground.
Read `CLAUDE.md`, `docs/PROJECT_PLAN.md` §3.1, §3.3, §4, §5 and §8 (M3), and
`Packages/TandemKit/Sources/TandemCore/` first.

## Scope
| Module | Owns |
|---|---|
| `TandemUI` | `TabBarPanel`, `TabStripView` (SwiftUI), `TabBarViewModel`, `TabBarController`, `TabStripLayout`/`TabBarGeometry`, `AppIconProvider`, window picker (`WindowPickerItem`, `WindowPickerMenu`), onboarding (`OnboardingWindowController`, `AccessibilityPermissionMonitor`) |
| `TandemTesting` | `FakeWindowEngine` (shared with the Groups and QA agents) |
| `App/` | Menu bar items, onboarding at launch, `App/Debug/UIPlaygroundController.swift` (DEBUG only) |

Not yours: `TandemCore` (Tech Lead; propose changes, ADR required), `WindowEngine`, `GroupManager`
(use its `Workspace` operations; don't duplicate group logic), `Persistence`.

## Architecture
- **Panel** (`TabBarPanel.make()`): borderless + `.nonactivatingPanel`, `becomesKeyOnlyIfNeeded`,
  level `.normal`, `hidesOnDeactivate = false`, never main. `canBecomeKey` is false unless
  `allowsKeyboardFocus` is set, so clicking a tab never takes the keyboard from the managed app.
  Don't add designated inits (Swift 6 + NSPanel); use the factory.
- **View model** (`@MainActor @Observable`): holds a local `WindowGroup` plus `[Tab.ID: TabStatus]`.
  Selection, reorder and removal run through `Workspace` operations from `GroupManager` on that
  local copy, so the bar updates instantly. Each change is then reported through `TabBarIntents`
  (closures). The coordinator stays authoritative and pushes state back with `apply(group:statuses:)`.
- **Intents**: `select`, `reorder([Tab.ID])` (once per finished drag), `remove` (✕; never closes the
  window), `detach(id, point?)` (top-left global coords), `closeWindow` (only after confirmation),
  `ungroupAll`, `rename(String?)`, `windowPickerItems()` (provider for the "+" picker), `addWindow(WindowIdentifier)`
  (a picked window), `moveGroup`, `endKeyboardNavigation`.
- **Prompts** are injectable closures on the view model (`confirmCloseWindow`, `promptForGroupName`).
  `TabBarController` installs NSAlert versions; tests install stubs. The default refuses to close.
- **TabStatus** comes from `BindingState` plus the engine's facts: `bound`, `searching`,
  `disconnected`, `ambiguous(n)`, `unresponsive`, `minimized` (dimmed; selecting it should
  de-minimize), `fullscreenUnsupported`. Use `TabStatus(binding:isUnresponsive:window:)`.
- **Drag**: SwiftUI `DragGesture` (min 5 pt). Live reorder via `beginDrag`/`dragMoved`/`endDrag`.
  Pulling the tab more than ~1.4× the bar height vertically marks it detaching; releasing calls `detach`.
- **Overflow**: `TabStripLayout` shrinks tabs from 220 to 110 pt, then scrolls. The active or focused
  tab is scrolled into view.

## Window picker ("+")
- "+" (button or the "+" key while navigating) calls `TabBarViewModel.addTab()`, which asks
  `intents.windowPickerItems()` for fresh candidates and hands them to `presentWindowPicker`.
  `TabBarController` installs a native `NSMenu` (`WindowPickerMenu`) popped up under the "+" button
  (`addButtonFrame`, reported by the view with `onGeometryChange`). Picking an item calls
  `addWindow(item)` → `intents.addWindow(id)`.
- `WindowPickerItem` (Sendable): window ID, app name, bundle ID, title, `isMinimized`. TandemUI never
  sees the engine or the coordinator; it only gets items through the provider closure.
- Menu layout: per app, a disabled header (16 pt app icon + bold name), then its windows indented.
  Titles over 60 characters are middle-truncated, with the full title as the tooltip. Untitled windows
  read "<App> window". Minimized windows get a secondary "minimized" suffix (adding restores them).
  Empty: one disabled item, "No other windows to add". NSMenu gives arrows, type-select, Return, Esc.
  Each window item's AX label is "App, Title[, minimized]".
- The coordinator supplies candidates (`GroupCoordinator.windowPickerItems()`, `+Picker.swift`):
  standard windows with a bundle ID from its `windows` list, excluding windows bound to any tab,
  hidden native tabs, fullscreen windows and TandemTabs' own process (`CoordinatorEnvironment.ownProcessID`).
  Order: apps by recency (focus events + `noteApplicationActivated`), then app name; within an app the
  focused window, then non-minimized, then the AX window index, then title.
- `addWindowFromPicker(_:to:)` de-minimizes a minimized window first, then runs the normal
  `addWindow(_:to:)` (sync frame → select). Every failure is a notice.
- Menu bar: "Add Window to Group…" is a submenu with the same picker for `recentGroupID` (the ⌃⌥A
  target); disabled when there is no group. ⌃⌥A itself still adds the front window.
- Debug UI Playground: "+" shows a fixed fake list; any choice opens the next fake window.

## UI decisions (lead, 2026-11-30)
- A minimized member's tab is dimmed, and selecting it de-minimizes it (coordinator work).
- A fullscreen member's tab is marked unsupported.
- A 1-tab group stays a group. Removing the last tab leaves the view model empty. `Workspace`
  operations delete the group, and the coordinator decides what happens to the bar.

## Accessibility and appearance
- System colors only (`windowBackgroundColor`, `controlBackgroundColor`, `separatorColor`, accent).
- Each tab is one AX element (button, `isSelected` when active) with label "App, Title", value
  "Tab n of m[, status]" and named actions: Remove from Group, Detach, Move Left/Right, Close Window….
  The bar has the tab-bar trait.
- Keyboard (after `TabBarController.beginKeyboardNavigation()`): ←/→ move focus, ⌥←/⌥→ move the tab,
  Home/End (or ↑/↓) go to the first/last tab, Return/Space select, Delete removes, + adds, Esc exits.
- Animations are 0.12–0.15 s ease-out, or nil when Reduce Motion is on.

## Debug UI Playground
In a Debug build, use menu bar → "UI Playground (Debug)…". It drives a real `TabBarPanel` from
`FakeWindowEngine` and has buttons to simulate disconnect, ambiguous, searching, hang, minimize,
fullscreen, retitle, external close and overflow. A log shows every intent and engine call.
- Launch flags: `-TTOpenPlayground YES`, `-TTAppearance light|dark`.
- `-TTSnapshotPath /abs/out.png` writes the bar in three states to a PNG, then quits. It needs no
  Screen Recording permission, unlike `screencapture`, which captures only the wallpaper without it.

## Build & test
- `swift test --package-path Packages/TandemKit` (view model, layout, panel config, icon cache,
  permission monitor and FakeWindowEngine tests).
- `xcodegen generate && xcodebuild -project TandemTabs.xcodeproj -scheme TandemTabs -configuration Debug -derivedDataPath build/DerivedData build`
- `TandemCore.Tab` collides with `SwiftUI.Tab` (macOS 15 SDK): qualify it as `TandemCore.Tab` in files that import SwiftUI.

## Known gaps / next steps
- Window picker: the popup's keyboard handling inside the non-activating panel while another app is
  active needs checking on real windows. Windows on other Spaces only appear if the engine lists them.
- Dragging the bar's empty area does not move the group yet (needs a coordinator intent; §3.3).
- Drag-out detach only uses vertical distance; there is no drag image across other apps' windows.
- Hover and first click in an inactive non-activating panel need checking on real windows (M5).
- The panel's ordering relative to foreign windows depends on spike E6 / ADR-0005.
