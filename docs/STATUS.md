# TandemTabs: status log

Agents append a report here after each task. The lead keeps the "Now" section current.
The auto-resume job reads this file to decide what to do next.

## Now
- M0 workspace setup: **done** (lead)
- M1 feasibility gate: **PASSED** 2026-11-30 (owner reviewed; E4 100/100 from the agent app; E5 visually clean)
- M2 window engine + coordinator: **DONE** 2026-12-01 (owner hands-on test passed)
- M3 container UI: **done** 2026-12-01 (owner tests passed: Fill Screen, ⌃⌥B, VoiceOver fixes, background tabs).
- M4 groups & persistence: **done** 2026-12-01 (owner restart check passed; identical-window fix ADR-0011).
- M5 integration & reliability: **in progress** (owner said start 2026-12-01). Keep idle CPU ~0 and memory low on every change.

## Tracks
| Track | Owner | Branch | State |
|---|---|---|---|
| Window Platform spike (E1–E12 tooling + research doc) | agent: window-platform | `feat/window-spike` | merged (PR #4) |
| Groups & Persistence (model ops, resolver, JSON store) | agent: groups | `feat/groups-persistence` | merged (PR #3) |
| UI (tab bar on FakeWindowEngine) | agent: ui | `feat/tab-bar-ui` | merged (PR #5) |
| QA (test plan, FixtureApp, compat matrix) | agent: qa | `feat/qa-fixture` | merged (PR #2) |
| Release engineering (CI, DMG, versioning, releases) | agent: release | `ci/release-pipeline` | merged (PR #1), CI blocked by Actions startup_failure |
| Website (separate repo `TandemTabs-site`) | agent: website | `main` of site repo | done (private repo TandemTabs-site) |

## Reports
### 2026-11-30, lead: M0
Done: git repo, XcodeGen project, TandemKit package with TandemCore contracts (PROJECT_PLAN §5), app shell
(menu bar + permission check), ADRs 0001–0003, prior-art research, CLAUDE.md. `swift test` passes and the app builds.
Open: none.

### 2026-11-30, website agent: landing page
Done: repo tandemtabs/TandemTabs-site (private). Static index.html: hero + DMG download (releases/latest/download/TandemTabs.dmg),
16:9 demo video slot (assets/demo.mp4, YouTube alternative commented out, "coming soon" overlay), features, how it works, install, FAQ,
light/dark, OG tags, and a Pages workflow. Tested locally at desktop width and 360px.
Open: go-live requires both repos public, a release with a `TandemTabs.dmg` asset, Pages source = GitHub Actions.
Before launch, verify the site's claims (restore after restart, no fullscreen support) against the built app.

### 2026-11-30, lead: merged PR #2 (QA) and PR #3 (Groups & Persistence)
Verified: FixtureApp builds and its 7 tests pass; TandemKit has 100 tests passing after merging with main. Neither PR touches TandemCore.
Lead decisions on open questions:
- Resolver: exact and normalized title points don't stack (accepted). Equal claims → ambiguous, never pick by order (accepted).
  Ambiguous lists all same-app candidates, best first (accepted; the user can pick, matching "never guess silently").
- Persistence: a migrated file is rewritten on the next save, not on load (accepted).
- `WindowDescriptor.windowIndex` added (ADR-0006).
- Groups: a 1-tab group stays a group; it dissolves only when empty. ⌃⌥←/→ wraps around.
- Minimized member: its tab is shown dimmed, and selecting it de-minimizes. Fullscreen member: its tab is marked unsupported and is never resized.
- Min-size conflicts: the group content frame clamps to the largest member minimum. Minimizing a window that refuses is a fallback (ADR-0004 is pending spike data).
- FixtureApp focus tests must drive focus through AX/TandemTabs, not the fixture's own activation.
Follow-ups: COMPATIBILITY bundle IDs to be verified in M5; IntegrationTests in M2.

### 2026-11-30, lead: merged PR #1 (release pipeline) and PR #4 (window spike)
- PR #1: I ran build-release.sh locally on the code merged with main; it produced TandemTabs-0.1.0.dmg plus a checksum. GitHub Actions runs fail with
  `startup_failure` before any job starts (account/billing level, private repo). Owner decision (2026-11-30): repos stay private and are not moved; CI is verified locally with scripts/build-release.sh until billing is changed.
- PR #4: E1–E5 and E10 measured (see docs/research/macos-window-apis.md). AX focus succeeded 100/100 with p95 about 22 ms, and stacked z-order was correct 100/100.
  ADR-0007 records the focus path and frame tolerance. 119 tests pass on main.
- Still needed before the M1 gate: re-run E4 from the real menu-bar app, the owner visually checks E5 for flicker, and E6–E9, E11, E12.

### 2026-11-30, lead: merged PR #5 (Tab bar UI), org move, ADR-0008
- PR #5 verified locally merged with main: 180 tests pass, the app builds, screenshots in docs/images/.
- Repos moved to the `tandemtabs` org (private). All links updated.
- ADR-0008: `Tab` renamed to `GroupTab` (avoids the SwiftUI.Tab clash); `Workspace.renameGroup` added; TabStatus stays in the UI.
- CI is manual-only (owner request: conserve Actions minutes). Releases run only on tags.
- Open from PR #5: dragging the bar background to move the group needs a coordinator intent (M5); TandemTesting is linked in Release builds (make it Debug-only later).

### 2026-11-30, lead: merged PR #6 (spike round 2); M1 gate status
- Measured: E4 (AX key-window switching 100/100, p95 15 ms), E6 (tab bar ordering), E7 (3-window move p95 5.6 ms parallel),
  E8 (observer follow p95 5–14 ms, echo suppression 120/120), E9 (native tabs), E11 (0.25 s timeout → -25204 in about 260 ms).
- Decisions: ADR-0005 (tab bar re-order strategy), ADR-0009 (window classification, hidden native tabs).
- **Owner actions before the M1 gate review:**
  1. Grant Accessibility to `Spikes/SpikeAgent/.build/SpikeAgent.app`, then
     `Spikes/SpikeAgent/scripts/run.sh trust` (expect axTrusted true). Don't rebuild between granting and running.
  2. Visual flicker check: `Spikes/WindowSpike/scripts/visual-check.sh 20 700 ax`.
  3. Optional: E12 manual steps (fullscreen, Spaces, Stage Manager, multi-display) in docs/research/macos-window-apis.md.
- M2 (the real WindowEngine) starts only after the owner reviews these.

### 2026-11-30, lead: E4 confirmed from the real agent app
SpikeAgent.app (owner granted Accessibility; now signed with Apple Development so the grant survives rebuilds):
AX switching 100/100, key window 100/100, p95 18.5 ms (`both`: also 100/100). Remaining for the M1 gate: the owner's visual flicker check (E5).

### 2026-11-30, lead: M1 gate PASSED
Owner visual check of E5 (20 switches at 700 ms, TextEdit/Terminal stacked) looked clean. Automated run: focus 20/20 p95 22.6 ms,
z-order 20/20, no windows in between, original frame restored. ADR-0004 accepted (occlusion default + frame negotiation).
Not yet covered (owner manual, deferred to M5): E12 fullscreen, Spaces, Stage Manager, multi-display.
Next: M2 (real AXWindowEngine) and GroupCoordinator wiring, in parallel.

### 2026-12-01, lead: merged PR #8 (GroupCoordinator, tab bars, hotkeys, app wiring)
Verified locally merged with main: 231 tests pass, the app builds, TandemCore unchanged. Both M2 agents hit the usage limit at about midnight and were resumed at 3:45.
Lead decisions on open questions:
1. Frontmost window: the engine must emit `.focused(current)` right after the initial discovery (sent to the engine agent). No protocol change.
2. Hidden native tabs: keep detection in `reconcile()` for now. A live `WindowChangeKind` is deferred to an ADR after real-app testing.
3. Closed vs quit: the engine emits `.appTerminated` and does NOT emit per-window `.disappeared` for a terminating app (sent to the engine agent). Keep the 750 ms grace period as a fallback.
4. Menu "Ungroup All" dissolves every group; the bar's version dissolves one group. Confirmed.
5. Creating a group keeps the window's outer frame, and the top 34 pt becomes the tab bar. Confirmed (no window jumps; nothing goes off-screen).
Skipped (later): the ⌃⌥A window picker, notice pop-ups, playground on the coordinator.

### 2026-12-01, lead: merged PR #7 (AXWindowEngine). M2 ready for owner hands-on test
- Verified merged with main: TandemKit has 262 tests, 5/5 consecutive runs pass; the IntegrationTests package builds; the app builds with the real engine (`makeWindowEngine()` → `AXWindowEngine()`).
- Fixed on main: an intermittent test-process crash in CoordinatorTests (the harness captured `unowned self` while coordinator tasks outlived the test). Now `weak`; 10/10 runs pass.
- New engine finding: **a locked screen makes AX return placeholder windows**. The engine pauses reconciliation while locked and reconciles on unlock (L-38). Integration tests skip themselves while locked; they have **not yet run against real windows**.
- Lead decisions on open questions:
  1. TandemCore additions (`hiddenNativeTab`/`shownNativeTab` change kinds, `appResponsive`, `focusNotConfirmed`): deferred to one ADR after the hands-on test, so we change the contract once, with real data.
  2. FakeWindowEngine `simulateAppTerminated` should match the real engine (no per-window `disappeared`). Follow-up for the next coordinator/QA task.
  3. Engine-initiated minimize/deminimize events are suppressed. The coordinator only reacts to user-initiated ones, and its own minimize updates its state directly. OK.
  4. Park is untested on real windows. It stays opt-in; occlusion is the default.

#### Owner hands-on test (M2 exit)
1. **Unlock the Mac**, then run the engine integration suite (it only touches its own FixtureApp windows):
   `IntegrationTests/run.sh` (the exit criterion is 10 runs in a row: `for i in $(seq 10); do IntegrationTests/run.sh || break; done`)
2. Build and launch the dev app:
   `xcodegen generate && xcodebuild -project TandemTabs.xcodeproj -scheme TandemTabs -configuration Debug -derivedDataPath build/DerivedData build && open build/DerivedData/Build/Products/Debug/TandemTabs.app`
3. Grant Accessibility once to `build/DerivedData/Build/Products/Debug/TandemTabs.app` (bundle `io.github.tandemtabs.TandemTabs.dev`; it's signed with your Apple Development identity, so the grant survives rebuilds). Then quit and relaunch the app.
4. Try it with throwaway windows (e.g. a TextEdit doc, a Terminal window, a Finder window):
   - Focus TextEdit → **⌃⌥T** (new group; the tab bar appears in the top strip of the window)
   - Focus Terminal → **⌃⌥A** (adds it to the group; it moves behind TextEdit at the same frame)
   - Focus Finder → **⌃⌥A**
   - Switch with tab clicks, **⌃⌥←/→**, **⌃⌥1–3**; type in each to confirm focus
   - Drag the tab bar to move the group; resize the active window and check the others follow
   - Drag a tab to reorder; drag a tab down out of the bar to detach; ✕ removes a tab without closing the window
   - Quit TandemTabs and relaunch: the group should come back
   - Menu bar icon → **Ungroup All** restores the original frames
5. Report anything odd (flicker, wrong window focused, bar in the wrong place, a window that won't move). Known gaps: no ⌃⌥A picker yet, no notice pop-ups (see menu → Recent Issues), fullscreen/Spaces/Stage Manager untested.

### 2026-12-01, lead: first real-window integration runs (owner present, screen unlocked)
- First run: 9/10. `minimizeAndParkVisibilityStrategies` failed every time with `timeout`: the (de)minimize animation
  blocks the app's main thread past the 0.25 s AX timeout. Fixed in AppSession (a timeout inside the 1.5 s confirmation
  window means "not yet" and no longer marks the app unresponsive).
- After the fix: 3/3, then 9/10 while xcodebuild was compiling the app concurrently (failing test not captured), then **10/10** on a quiet machine.
  Under heavy CPU load, AX timing tests can still be marginal; watch for this in M5.
- Unit tests: 262 pass.

### 2026-12-01, lead: M2 exit, owner hands-on test passed
- The owner tested grouping, switching, moving, detaching and restore with real windows: "overall acceptable".
- Flicker on tab switch: the bar hid during the cross-app focus gap and re-appeared behind the raised window. Fixed
  (the bar stays shown and floating during a switch, then returns to the normal level); the owner re-tested: LGTM.
- Known gaps: the "+" button has no window picker (it adds the already-active window), fullscreen is unsupported (MVP scope).

### 2026-12-01, lead: merged PR #9 ("+" window picker)
Verified merged with main: 280 tests, 3/3 runs pass; app builds; TandemCore unchanged.
- "+" opens a native menu of ungrouped standard windows by app (icons, truncated titles, minimized hint); the menu-bar
  "Add Window to Group" submenu shows the same list (lead removed the ellipsis per the HIG). ⌃⌥A unchanged.
- Open: keyboard tracking when the menu pops from the non-activating panel needs the owner's check; windows on other Spaces
  are not listed (L-entry later).
Owner test: relaunch TandemTabs → click "+" on a group's bar → pick a window; try arrows/Return/Esc; menu-bar icon → Add Window to Group.

## 2026-12-01: fix: unused tabs no longer minimized for off-screen overhang
- Done: the peek check counts only on-screen overhang (ADR-0004 revision); the engine retries a snap-back resize (undershoot, then target).
- Tests: unit 282/282 ×3; integration 10/10. `memberThatWouldPeekOutGetsMinimizeFallback` was replaced by `offscreenOverhangIsNotMinimized`.
- Owner re-test 2026-12-01: passed (no minimizing, windows sized correctly, no bar overlap, no click flicker).

## 2026-12-01: M3 started; feat: Fill Screen (ADR-0010)
- Baseline at idle: 0.0 % CPU, 18 MB physical footprint (`footprint`), 14 threads.
- Done: Fill Screen toggle (⌃⌥F, bar menu, menu bar). Native fullscreen for a whole group is not possible with public APIs (ADR-0010).
- Tests: unit 286/286 ×3 (new FillScreenTests: fill/restore, hotkey, bar drag ends the filled state, no-group notice).
- Owner test 1: "no effect". The group already filled the screen, so the toggle did nothing. Fixed: an already-full group shrinks to 80 % centered (test alreadyFilledGroupShrinksThenFillsAgain). Unit 287/287 ×3.
- Open: owner re-test; re-fill on screen changes (M5).
- Owner accepted Fill Screen in place of native fullscreen ("filling only is available, nwp").

## 2026-12-01: M3: keyboard navigation reachable (⌃⌥B)
- Gap found: the bar's keyboard navigation (TabBarController.beginKeyboardNavigation) was only reachable from the debug playground.
- Done: ⌃⌥B "Focus Tab Bar" hotkey → coordinator.focusTabBar() → bar becomes key (non-activating). Keys: ←/→ move, ⌥←/→ reorder, Return select, Delete remove, + picker, Esc back to the app.
- Tests: unit 289/289 ×3 (KeyboardNavigationTests).
- Owner test: ⌃⌥B passed ("lgtm").
- VoiceOver pass (AX tree dump of the live bar): every tab is a labelled button ("App, Title"), value "Tab n of N", hint, and actions Detach / Remove / Move Left/Right / Close Window…; the "+" button is labelled.
- Fixed: the panel exposed subrole AXSystemDialog (VoiceOver says "system dialog"); now AXWindow/AXFloatingWindow. The active tab now says "selected" in its value (the SwiftUI trait is not reliably exposed).
- Open: owner listen-through with VoiceOver (optional).

## 2026-12-01: M4 restart check; fix: identical windows rebind correctly (ADR-0011)
- Owner restart test: both groups restored with tabs in order; "terminals have issues".
- Cause: two Terminal windows with the same title and frame, one in each group, so the saved references were identical and the resolver (correctly) left both ambiguous.
- Done: session-scoped window-number hint in WindowReference (TandemCore change, ADR-0011); resolver +8 for a same-session number match.
- Tests: unit 294/294 ×3 (SessionWindowHintTests, identicalWindowsRebindByWindowNumberAfterRestart); integration 10/10.
- Open: the current state.json has no hints yet. Pick the right Terminal window once per tab; from then on restarts keep them apart. Owner re-test of the restart.

## 2026-12-01: Mission Control (owner screenshot)
- Owner: in Mission Control, grouped windows show separately and the bar is a loose strip; wants them "all under TandemTabs".
- One combined thumbnail is impossible with public APIs (no embedding of foreign windows; mirroring needs Screen Recording, which we promise not to use).
- Done: the bar panel is `.transient`, so Mission Control/Exposé hide it. Unit 294/294 ×3.
- Open: owner decision on hiding inactive tabs from Mission Control (minimize-based option, trade-offs in the chat).
- Owner chose a per-group setting. Done (ADR-0012): bar menu "Minimize Background Tabs" (per group, persisted, optional field); plus, at the owner's request, background tabs unselected for 5 minutes are minimized (one sleeping task per tab, no polling). Unit 303/303 ×3; integration 10/10.
- Open: owner hands-on test of both.
- Owner: both must be optional. Done: menu bar "Auto-Minimize Background Tabs" submenu (Off / 1 / 5 / 15 / 30 min, default 5, remembered); the per-group switch was already opt-in. Unit 305/305 ×3.

## 2026-12-01: perf: CPU and memory pass (owner: "optimize memory and CPU to the max")
- Audit: no polling outside the missing-permission and onboarding windows; engine does one AX read per notification and drops echoes; per-tab background timers sleep.
- Done:
  - Bars: an unchanged state push no longer invalidates SwiftUI (every engine event used to redraw every bar).
  - Window title changes no longer schedule their own state.json write; they ride along with the next real save or the quit flush.
  - App icons are cached as one 32 px bitmap (16 pt @2x) instead of the full icns (up to 1024 px); the fallback icon is computed once.
- Tests: unit 308/308 ×3 (PerformanceGuardTests, titleChangesDoNotWriteStateOnTheirOwn); integration 10/10.

## 2026-12-01: M5 started: screen changes, sleep, budget test
- Done:
  - `screenParametersChanged()` (app observes didChangeScreenParameters): a group that filled its screen fills the new area (Dock, resolution, display), a group partly off its screen is pulled back in, bars are re-placed. Windows macOS moves itself already arrive as engine move events.
  - Screen lookup: a rect on no screen (unplugged display) maps to the main display instead of an arbitrary one.
  - Coordinator sleeps on the suspending clock: time asleep does not count toward the 5-minute background timer, so tabs don't all minimize on wake.
  - New integration test `BudgetTests`: 10 groups × 5 tabs from 50 FixtureApp windows through the real engine, coordinator and AppKit bars; checks §11 memory, idle CPU, switch p95.
- Tests: unit 312/312 ×3 (ScreenChangeTests). BudgetTests skipped: screen locked at run time.
- Open: owner manual ENV cases (displays, Spaces, sleep/wake, Stage Manager).

## 2026-12-01: feat: app icon and tab bar customization (owner request)
- App icon: option B (white tab strip + window on orange), chosen by the owner from three renders. `assets/brand/render-icon.swift` generates `App/Assets.xcassets/AppIcon.appiconset` (`swift assets/brand/render-icon.swift App/Assets.xcassets/AppIcon.appiconset appiconset`); master at `assets/brand/app-icon.png`.
- Settings window (menu bar → Settings…, ⌘,) with live preview:
  - Tab bar size S/M/L (bar 28/34/40 pt, font, icon size); groups re-fit when it changes (coordinator.barHeight + screenParametersChanged).
  - Tab width Narrow/Normal/Wide (max 150/220/320 pt).
  - Accent color: System, Orange, Blue, Purple, Pink, Green, Graphite, or custom.
  - Tint the bar with the accent color.
  - Background tabs: auto-minimize delay (same setting as the menu bar submenu).
- Saved in UserDefaults (`TTTabBar*`). No TandemCore change.
- Tests: unit 317/317 ×3 (TabBarAppearanceTests, biggerBarRefitsAFilledGroupBelowIt).
- Open: owner hands-on check of the Settings window and icon (screen was locked; app not restarted).

## 2026-12-01: M5 performance budget (§11) measured: PASS
- BudgetTests (10 groups × 5 tabs, 50 real FixtureApp windows, real engine + coordinator + AppKit bars):
  footprint 31.0 MB (budget < 80), idle CPU 0.12 % (< 0.5), tab switch p50 24 ms / p95 46 ms (< 100), building all 10 groups 1.7 s, 0 warnings.
- Live app after relaunch with the new build: 16 MB footprint.
- Owner test: Settings window opened off-center; icon "not showing". Fixed: the window is sized to its SwiftUI content before centering (on the screen with the pointer). The menu bar now uses a template glyph of the app icon (`App/StatusIcon.swift`) instead of the SF Symbol. The Debug app was re-registered with LaunchServices (`lsregister -f`) so Finder/Spotlight drop the cached generic icon. Unit 317/317 ×3.
- Owner: menu bar glyph too bold. Done: a thin-stroke tabs glyph matching SF Symbol weight, plus Settings → Menu Bar → "Menu bar icon: Tabs / Classic" (classic = the original `rectangle.stack`; UserDefaults `TTMenuBarIconStyle`). Unit 317/317 ×3.
- Owner: icon too small and odd-looking. Done: the menu bar glyph is the "Solid" variant chosen by the owner from two mock-ups (22 × 17 pt, filled window with cut-out lines, selected tab joined, side tabs at 45 %).
- Owner screenshot: the app icon showed tiny inside its square in Finder. Cause: render-icon.swift scaled every size below 1024 twice (bitmap size set to the 1024 canvas *and* a pixels/canvas scale). Fixed (72 dpi, one scale) and the AppIcon set regenerated; verified with NSWorkspace.icon(forFile:).

## 2026-12-04: M5 manual checks passed; release signing decision; Settings memory fix
- Owner ran the M5 manual environment checks (multiple displays, Spaces, sleep/wake, Stage Manager): passed.
- Decision (owner): v0.1 ships without an Apple Developer ID. Builds are ad-hoc signed and not notarized; first launch needs System Settings → Privacy & Security → "Open Anyway". `scripts/build-release.sh` already ad-hoc signs when `DEVELOPER_ID_APPLICATION` is unset.
- fix: the Settings window kept its window and SwiftUI tree alive after closing (live app at 36–37 MB, against 16 MB before opening it). `SettingsWindowController` is now the window delegate and drops the window and its content on close; the next open rebuilds them.
- Tests: unit 318/318 ×3 (new `SettingsWindowReleaseTests`).
- Live re-measure (owner opened and closed Settings): footprint 16 MB at launch → 34 MB after closing; idle CPU 0.0 %.
  `heap` shows no Settings window, hosting view or SettingsView left (only the 32-byte controller). Live malloc is ~10 MB, mostly process-wide system caches warmed by the first open (Swift metadata, ObjC method caches, CoreUI renditions, SF Symbol SVG data, font caches). `malloc_zone_pressure_relief` frees 0 bytes. These caches are loaded once per process and are not app objects; 34 MB is within the §11 budget (< 80 MB). Not pursued further (a separate Settings process would be needed to avoid them).

## 2026-12-06: feat: closed apps lose their tabs; tab bar hands over without blinking (owner request)
- ADR-0013. The owner chose "remove, with a grace period after launch".
  - An app quitting removes its tabs at once (before: they stayed "disconnected").
  - A closed window's tab is removed at once; the 750 ms close grace period is gone.
  - 30 s after launch, tabs still unbound whose app is not running are removed. Tabs of a running app wait for their window as before.
- Bar blink fix: closing the active window or quitting its app hands over to the group's next tab with the bar held up. A bar that lost the focus to an ungrouped window hides after 250 ms, not at once. This covers macOS moving the focus before the window is reported gone.
- PROJECT_PLAN §4 updated.
- Tests: unit 323/323 ×3. New: appQuitRemovesItsTabs, quittingTheActiveTabsAppHandsOverWithoutHidingTheBar, tabRebindsWhenItsWindowOpensAfterLaunch, launchSweepRemovesTabsOfAppsThatDidNotReopen, userClosingWindowRemovesTabImmediately, closingTheActiveWindowKeepsTheBarUp, focusLeavingTheGroupHidesTheBarAfterTheDelay. The ambiguous-relaunch and unbound-tab tests now restart TandemTabs instead of quitting the app.
- Settings memory, second open/close (subagent): 34 → 44 MB footprint. `leaks`: 0 leaks. No Settings objects left. The typed heap is unchanged; untyped (non-object) allocations grew ~0.6 MB, and malloc fragmentation went from 48 % to 57 %. Open: check whether it levels off over more cycles.
- Open: owner hands-on check: close a window and quit an app inside a group, and watch the bar.

## 2026-12-06: Settings memory, measured: keep the window (reverts the release-on-close fix)
- Probe (12 open/close cycles of the real SettingsWindowController in a test process, phys_footprint):
  - Release on close: 6.9 → 24.9 after the first open → 31.1 MB after 12 cycles (still creeping).
  - Keep and reuse: 6.9 → 26.7 after the first open → 27.6 MB after 12 cycles (flat).
- First-open cost by content: empty NSWindow +3.8 MB; SwiftUI Text +5.9; SwiftUI grouped Form (2 pickers + toggle) +12.0; ColorPicker form +8.7; SettingsView +18.6. The cost is mostly SwiftUI form controls, and releasing the window does not return it.
- Done: `SettingsWindowController` keeps the window again (no delegate); test `SettingsWindowReuseTests`. Unit 323/323 ×3.
- Option not taken: an AppKit-native Settings (NSStackView, NSSegmentedControl, NSPopUpButton, NSColorWell) could likely cut the first-open cost. That is an estimate, not measured.

## 2026-12-26: v0.1.x stability: live drags, full screen fills the group (owner: "clunky")
- Owner decision: v0.1 stays as it is and the repos stay private. Stability comes first, then LLM window control and split view (saved to memory).
- ADR-0014:
  - **Live drag.** While the mouse is down, the group follows the dragged window without clamping and never sets the dragged window, so nothing pushes back mid-drag (most visible across displays). One clamped sync runs on release.
  - **Full screen → Fill Screen.** On by default, with a switch in Settings → Groups. The green button on a grouped window takes the window out of full screen (retrying while it animates) and fills the screen with the group.
  - **Bar hide delay.** The bar drops to the normal level at once, so it no longer floats over the next app for 250 ms (a regression from ADR-0013).
- TandemCore: `WindowManaging.setFullscreen`. Implemented in AXWindowEngine/AppSession, FakeWindowEngine (`simulateEnterFullscreen`, `setIgnoredFullscreenExits`) and the stub engine.
- Tests: unit 326/326 ×3. New: LiveDragAndFullscreenTests (3); focusLeavingTheGroupHidesTheBarAfterTheDelay checks lowerLevel.
- Not run: a real-app check of the green button. It needs a real full screen transition, which moves the owner's screen between Spaces, so the owner tests it.
- fix: SIGTERM (`kill`, logout scripts) now quits the normal way (groups saved), handed over through the run loop. Calling `terminate` from a main-queue signal source deadlocked: `.terminateLater` waited for a shutdown task that could not run on the busy main queue. The shutdown is capped at 3 s, so a hung app cannot block quitting. Verified on the real app: SIGTERM quits cleanly, and so does the AppleEvent quit. (The earlier "quit ignored" was my mistake: the Debug build's bundle id is `io.github.tandemtabs.TandemTabs.dev`.)
- Live app after relaunch: 18 MB footprint, 0.0 % idle CPU.

## 2026-12-26: feat: opt-in diagnostics recorder
- Menu bar → "Record Diagnostics" (off by default; the setting persists) and "Show Diagnostics Log in Finder".
- `DiagnosticsRecorder` (Coordinator). Writes JSONL to `~/Library/Logs/TandemTabs/diagnostics.jsonl` (mode 0600, rotated at 5 MB) and keeps a 2000-entry ring buffer for the control interface. It records every engine event, tab selection (ms), frame sync (ms), bar show/hide (with the reason), live drags, full screen conversion steps, screen changes and notices.
- Privacy: no window titles, only bundle ids, pid:token window ids, frames and flags. Local only. Writes are buffered on an actor, flushed every 1 s and on quit. No cost when off.
- Tests: unit 329/329 ×3 (DiagnosticsTests: flows recorded, no titles leak, JSONL with 0600, off by default).

## 2026-12-26: feat: local control interface, tandemctl, MCP server (owner request: LLMs can drive TandemTabs)
- ADR-0015. Settings → Automation (off by default) opens a user-only Unix socket (dir 0700, socket 0600, getpeereid). Newline JSON.
  - 16 methods: status, displays/windows/groups listing, create/add/rename/setFrame/moveToDisplay/fillScreen/ungroup, tabs select/remove, windows.focus, diagnostics tail/set, help.
- `tandemctl` (CLI) and `tandemtabs-mcp` (MCP stdio server; tools `windows_list`, `groups_create`, …) are built into `TandemTabs.app/Contents/Helpers` by a build phase and signed. Settings shows a copyable `claude mcp add tandemtabs -- …`.
- Verified on the real app: socket 0600; status / displays.list / windows.list / diagnostics via tandemctl. The MCP server answered initialize, tools/list (16 tools) and tools/call over stdio.
- fix (engine): one window failing to read during a reconcile no longer aborts the pass. Found with diagnostics through tandemctl: 2 of 3 fixture windows were missing until the app was activated. Not reproduced a second time; the abort-on-first-error path was the likely cause.
- fix: the socket server briefly changed the process-wide umask, which broke concurrent file creation (it failed tests in parallel). Replaced with chmod after bind.
- Tests: unit 335/335 ×3 (ControlTests: handler against FakeWindowEngine, socket round trip, 0600 mode, malformed lines).
- Open:
  - Integration tests could not be completed: the screen locked mid-run (BudgetTests skipped "screen is locked"; engine discovery returns cached state while locked).
  - The first run aborted with "freed pointer was not the last allocation" (Swift async allocator) during `focusSelectsTheRequestedWindow`. Re-run when unlocked, and compare against 1dca5b1 to see whether it predates tonight's changes.

## 2026-12-26: feat: split view, two tabs side by side (owner request)
- ADR-0016. `WindowGroup.split` (TandemCore, optional). Start it from the tab menu ("Show Side by Side…"), with ⌃⌥S (current + previous tab), from the menu bar, or over control with `groups.split` / `groups.unsplit`.
- While split, both panes are visible and highlighted in the bar, and switching between them moves nothing. Panes are never minimized as background tabs.
- Resizing and moving:
  - Resizing a pane moves the divider.
  - Moving a pane moves the group.
  - Live drags follow (ADR-0014).
- Selecting a third tab, closing or removing a pane, or End Side by Side returns the group to one window at a time.
- Tests: unit 346/346 ×3. New: SplitViewTests (10) and ControlTests.splitsAndUnsplitsAGroup. The hotkey count is now 16.
- Not run on the real app yet. The owner should try it: right-click a tab → Show Side by Side with Current Tab.

## 2026-12-26: docs: picture-in-picture design (whole app window)
- `docs/research/pip-whole-window.md`: a live ScreenCaptureKit mirror of one window, covered or not, in a floating non-activating panel on every Space.
  - Click brings the real window forward. 5 fps by default, paused when it can't be seen.
  - Screen Recording is asked only on first use. PiP tabs are exempt from minimize.
- Not built. Next is a one-day spike that needs the owner present (Screen Recording prompt), then ADR-0017.
- Cleanup: quit 18 leftover FixtureApp instances from the interrupted integration runs. Automation is set back to off for the next launch (`TTAutomationEnabled` NO); the running app keeps its socket until it restarts.
- Integration tests are still not re-run: the screen is locked.

## 2026-12-26: fix: Settings fits the screen (owner screenshot)
- With the Groups and Automation sections added, the single Settings form grew taller than a 1440×900 screen: the title bar sat above the top and the bottom was under the Dock, so the window could not be moved or closed.
- Settings is now a standard toolbar window with General (look, menu bar icon), Groups (full screen, background tabs, shortcuts) and Automation panes. It resizes to each pane and is clamped to the visible screen.
- Also fixed:
  - Footers were right-aligned; they are now left-aligned.
  - "System" accent looked identical to Blue; it is now a multicolor swatch, as in System Settings.
  - The custom color well is dimmed unless it is the chosen accent.
  - Toggles now redraw reliably: they use local state that writes through to the app.
- Opening TandemTabs again while it runs (Finder, Spotlight, `open`) shows Settings.
- Tests: unit 347/347 ×2. New: settingsFitOnTheScreenInToolbarPanes. Checked on the real app with a screenshot.

## 2026-12-26: feat: picture in picture of whole windows (ADR-0017)
- Spike first (`Spikes/MirrorSpike`, results in docs/research/pip-whole-window.md):
  - Covered windows capture live (Chrome and VS Code included).
  - Under 5 % CPU at 30 fps, about 10 MB.
  - Minimized windows give no frames.
  - The panel stays on all Spaces and next to full screen apps (owner checked).
- Opening PiP: right-click a tab → Picture in Picture, ⌃⌥P for the focused window, the menu bar item, or control `windows.pip`. `windows.list` reports `pictureInPicture`.
- New `WindowMirror` module (ScreenCaptureKit, a renderer with no CPU copy) and `PictureInPictureHosting` in Coordinator.
- Panel behaviour:
  - 5 fps, 15 fps on hover. Hidden and capture stopped while its window is focused.
  - Click selects the tab. Drag snaps to edges; resizing keeps the aspect ratio.
  - Closes with its window.
  - PiP windows are never minimized. A tab badge shows which tabs are in PiP.
- Screen Recording is asked on first use. If denied, a notice explains where to allow it.
- Tests: unit 356/356 ×3. New: PictureInPictureTests (9) with a fake host. The hotkey count is now 17.
- Verified on the real app (screenshot):
  - `windows.pip` on a covered Chrome background tab opened a live panel in the bottom-right corner, and the tab shows the PiP badge.
  - macOS 15 immediately showed its "requesting to bypass the system private window picker" alert, on top of the Screen Recording grant. This is the re-confirmation the ADR expected, on first use as well as monthly. If it proves annoying, the fallback is `SCContentSharingPicker`.
- Found: macOS "Quit & Reopen" launched a stale TandemTabs build from an old agent worktree (same bundle id). Unregistered the 3 worktree copies from LaunchServices (`lsregister -u`).

## 2026-12-26: fix: PiP panels live inside their group (owner request)
- A panel shows only while its group is in use (same rule as the bar), inside the group's area, and never over other apps or groups. It keeps its spot when the group moves, and is capped at 90 % of the group. Only grouped windows can go into PiP. Removing, detaching or ungrouping the tab closes its panel.
- Resizable from every edge and corner (resize cursors). The aspect ratio is kept, the capture resolution follows, and the panel stays inside the group. Dragging snaps to the group's edges.
- Tests: unit 360/360 ×3. New: panelShowsOnlyWhileItsGroupIsInUse, panelStaysInsideTheGroupWhenItMoves, onlyGroupedWindowsGoIntoPictureInPicture, detachingTheTabClosesItsPanel. Checked on the real app with a screenshot: the panel sits in the group's bottom-right corner.

## 2026-12-26: fix: no false "not responding" warnings; Mission Control findings
- Diagnostics showed 23 `appUnresponsive` events today, for Chrome, Claude, ChatGPT and System Settings, while those apps were fine. A single Accessibility reply slower than 0.25 s marked the app as hung and posted a warning. The engine now checks the app again after 1.5 s and reports it only if it still does not answer. Any successful reply in between cancels the check. The integration test for a hang now waits up to 4 s (fixture hangs 4 s).
- Tab switch timing from the same log: 50–350 ms. The time is the target app taking focus (the engine waits up to 400 ms for confirmation), not TandemTabs. Left as is.
- Mission Control was opened once on the owner's screen (screenshot):
  - The group shows as 7 separate windows mixed with other apps, and the bar is hidden (`.transient`).
  - No events fired. Choosing a background tab's window works (it becomes the active tab).
  - Public APIs can't group windows in Mission Control. Only minimized windows leave it.
- Tests: unit 360/360 ×3. Integration tests not run.

## 2026-12-26: feat: one window per group in Mission Control; fix PiP close button
- The owner chose "one window per group". The new setting (on by default) minimizes background tabs as soon as they are left, so Mission Control shows each group's current tab only. Per-group opt-out stays in the bar menu. ADR-0012 amendment.
- Verified on the real app after relaunch: of the owner's 7-tab group, only the focused VS Code window is on screen; 6 are minimized.
- Owner also wanted the group's bar to show as a card with the group name in Mission Control. Not possible with public APIs (see the amendment). Tested on the owner's screen: `.stationary` paints the strip over the overview.
- fix: the PiP close button did nothing. The panel never becomes key, and NSButton ignores a click that would only activate its window. The button now accepts the first click.
- fix: Settings → Groups → the auto-minimize delay is disabled while one window per group is on (it is redundant then).
- Tests: unit 363/363 ×3. New: MissionControlTests (3).

## 2026-12-26: feat: background tabs hidden instead of minimized where possible
- An app whose windows are all background tabs is hidden (⌘H): no minimize animation, nothing added to the Dock. A window whose app is also in use (a second VS Code window) is still minimized. Selecting a tab unhides its app first, and the other background tabs are put away again. ADR-0012 amendment 2.
- Verified on the real app: after switching to the Claude tab and back to VS Code, Claude, Chrome and OrbStack were hidden and not minimized, and the second VS Code window was minimized.
- Tests: unit 365/365 ×3. New: turningTheSettingOffShowsHiddenAppsAgain, anAppIsNeverHiddenWhileItHasAWindowInUse. FakeWindowEngine models `.hideApp` (`hiddenPIDs`; focusing unhides).

## 2026-12-26: fix: "one window per group" never minimizes (owner)
- A background window whose app is in use elsewhere (a second VS Code window) stays behind the current tab instead of being minimized. Its app is hidden once all of the app's windows are background tabs. A group's own "Minimize Background Tabs", the minutes timer and the fit fallback still minimize. ADR-0012 amendment 3.
- Tests: unit 365/365 ×3 (MissionControlTests updated: the default leaves windows that can't be hidden alone, and the explicit per-group choice still minimizes).

## 2026-12-26: fix: PiP close button left the panel on screen (owner)
- Cause: the close path tore the session down through a weak reference, after removing it from the table. Removing it dropped the last strong reference, so teardown was skipped. The coordinator recorded the panel as closed, but the panel stayed on screen and its capture kept running. Clicking close again did nothing because the panel no longer belonged to anything. The session taken out of the table is now torn down directly.
- Also: a second open of the same window while the first is still starting is ignored, so it can't leave an orphaned panel. Hiding and showing a panel now queues capture stop/start instead of overlapping them. Capture stops are logged with NSLog ("TandemTabs PiP: …").
- Verified on the real app: reproduced first (a synthetic click on the close button left the panel and the coordinator had no PiP). After the fix, the owner opened and closed the panel twice and it went away each time.
- Tests: unit 365/365. Not unit-tested: MirrorSession needs a live SCWindow.

## 2026-12-26: research: PiP source of a hidden app gets no frames
- Spike: a hidden app's window delivers 0 frames to ScreenCaptureKit (`MirrorSpike ticker --hide`). A PiP source must stay visible, so it stays in Mission Control. Details in docs/research/pip-whole-window.md.
- Owner decision: keep "one window per group" as it is (hide apps, never minimize). No code change.

## 2026-12-26: docs: downloads badge; PiP help text
- README: shields.io badge with total GitHub release downloads, next to the CI badge (shows none until the first release).
- `windows.pip` help text: the panel shows inside the window's group while that group is in use, not "on every desktop".
- CLAUDE.md: commits and PR descriptions carry no Claude attribution.
- Tests: unit 365/365.

## 2026-12-26: tab bar shape, sharper PiP with zoom, PiP in side by side (owner, demo video)
- Done: the tab bar is drawn as a pill. All four corners use the macOS window radius (10 pt), there is a 1 pt transparent gap above the window (clicks go through), and a thin inner border is brighter at the top. Panel geometry and window frames are unchanged.
- Done: PiP is sharper and bigger. It captures at 2× the panel's pixels (capped at what the window really has), and the default size is 36% of the group width (240–640 pt) instead of 28% (200–480 pt).
- Done: zoom inside a PiP panel: pinch or ⌥-scroll to zoom (up to 4×), scroll to pan. The zoom crops the capture (`sourceRect`), so zoomed text is captured at full detail. Math in `MirrorZoom`; new `WindowMirrorTests` target.
- Fixed: PiP of a hidden third tab while two tabs are side by side (seen when Claude did it through MCP):
  - The brought-back window covered one pane. Only the focused pane was raised again; now both panes are.
  - The panel stayed black. Focus was restored before the window counted as a PiP window, so the background tidy-up hid its app again, and a hidden app draws nothing. Focus is now restored after the panel opens.
- Verified on the real app: the demo recording shows Claude Code calling the MCP tools, the lesson and notes side by side, and the terminal live in PiP.
- Tests: unit 371/371. New: MirrorZoomTests (5) and bringingBackAWindowForPictureInPictureKeepsBothSplitPanesOnTop. The new test fails on the old code for both bugs.
- Not unit-tested: tab bar drawing (SwiftUI) and the live capture configuration (needs a real SCWindow).
