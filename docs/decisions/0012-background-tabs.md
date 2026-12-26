# ADR-0012: Background tabs and Mission Control

- Status: accepted
- Date: 2026-12-01
- Changes `TandemCore` (`WindowGroup.minimizesInactiveTabs`, optional).

## Context
Owner screenshot: in Mission Control, grouped windows appear as separate windows and the tab bar as
a loose strip; the owner wants grouped windows "all under TandemTabs". One combined thumbnail is
impossible: Mission Control draws every real window, there is no public API to embed another
process's window, and mirroring them would need Screen Recording, which TandemTabs does not use.
Background tabs stay stacked behind the selected one (ADR-0004 occlusion), so they show in Mission
Control.

## Decision
1. The tab bar panel is `.transient`, so Mission Control and Exposé hide it.
2. A per-group setting, **Minimize Background Tabs** (the bar's context menu; the owner chose this
   over a global switch). On: every background tab is minimized and only the selected one is on
   screen; each switch plays the minimize/restore animation. Off (default): stacked, as before.
   Stored as an optional `WindowGroup.minimizesInactiveTabs`; older state decodes as off.
3. In stacked groups, a background tab left unselected for **5 minutes** is minimized (owner
   request). Selecting it restores it. One sleeping task per background tab, cancelled on select,
   so there is no polling and no idle CPU. Deliberately minimized tabs are not flagged as problems in
   the bar.
- Removing or detaching a tab always shows its window again.

## Consequences
- Quick switching stays instant; old background windows leave the screen and Mission Control.
- Both are optional: the per-group switch is off by default, and the auto-minimize delay is set
  in the menu bar under "Auto-Minimize Background Tabs" (Off / 1 / 5 / 15 / 30 minutes; default 5;
  stored in UserDefaults `TTBackgroundMinimizeMinutes`, 0 = off). Turning it off cancels all
  timers at once.

## Amendment (2026-12-26): one window per group in Mission Control
Owner, after seeing a group of 7 windows scattered across Mission Control: "seven windows disappear".
Public APIs can't group or hide windows in Mission Control alone, and apps can't tell when it
opens. Only minimized windows leave it.
- A new app-wide setting, on by default: Settings → Groups → "Show one window per group in
  Mission Control". Background tabs are minimized as soon as they are left, and existing groups
  get it when it is turned on or at launch. Mission Control and App Exposé then show only each
  group's current tab.
- A group's own choice wins. `WindowGroup.minimizesInactiveTabs` is now tri-state in practice:
  nil follows the app setting, and true/false is stored only when it differs from it. The bar's
  toggle shows the effective value.
- Split panes and picture-in-picture windows are never minimized (ADR-0016/0017).
- Cost: switching to a background tab plays the restore animation.
- Not possible with public APIs: hiding the active window only during Mission Control, or showing
  the tab bar as a Mission Control card. A floating panel is either hidden there (`.transient`)
  or painted over the overview (`.stationary`), which the owner's screen check showed looks
  broken.

## Amendment 2 (2026-12-26): hide instead of minimize where possible
Owner: "can we hide them without minimize?" Public APIs can't hide one window; they can hide a
whole app (⌘H). That is instant, adds nothing to the Dock, and keeps the app out of Mission Control.
- A background tab is put away by hiding its app when every window TandemTabs sees for that app
  is a background tab: grouped, not selected, not focused, not a split pane, not in picture in
  picture. Otherwise the window is minimized, for example a second VS Code window while another
  one is in use.
- Showing a tab unhides its app first. Unhiding shows all of the app's windows, so after each
  switch the group's other background tabs are put away again (`tidyBackgroundTabs`).
- An app the user unhides (⌘-Tab, the Dock) is no longer tracked as hidden once it is focused.
  Apps hidden by an earlier run are detected with `NSRunningApplication.isHidden`.
- Engine: the `.hideApp` strategy no longer refuses apps with several windows. The caller
  guarantees that nothing in use gets hidden. Only the `TandemCore` doc comment changed.

## Amendment 3 (2026-12-26): the app-wide setting never minimizes
Owner: "stop this minimize". With "one window per group" on, a background window whose app can't
be hidden (the app has a window in use) now stays behind the selected tab (occlusion, ADR-0004)
instead of being minimized. It is hidden later, once all of that app's windows are background
tabs. Minimizing remains only where it is asked for explicitly: a group's own "Minimize Background
Tabs", the "minimize after N minutes" timer, and the ADR-0004 fit fallback.
