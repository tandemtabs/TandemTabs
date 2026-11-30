# TandemTabs QA Test Plan

Owner: QA & Compatibility (Agent 4). Source of truth for scope: `docs/PROJECT_PLAN.md` §4, §9–§12, §14.
Status: **draft for M1**. Most tests can't run until the engine (M2) and the UI (M3) land.
Test IDs are stable. Never renumber them; retire an ID by striking it through.

## 1. How to use this plan

- **Automation status** on each test:
  - `unit`: Swift Testing in `Packages/TandemKit/Tests`, using `FakeWindowEngine` or scripted event
    replays. Runs in CI.
  - `fixture`: real-AX integration test against [`Fixtures/FixtureApp`](../Fixtures/FixtureApp/README.md),
    in `IntegrationTests/`. Runs locally only, because it needs the Accessibility TCC grant.
  - `manual`: a human follows the steps. Third-party app runs also feed [COMPATIBILITY.md](COMPATIBILITY.md).
  - Some tests list two statuses (e.g. `unit + fixture`). Each layer covers part of the expected result.
- **Status today:** every test is `not run`. Track results per run in the run log (§7).
- **Common preconditions (unless the test says otherwise):**
  - **P-PERM:** TandemTabs is running with Accessibility granted. It's a Debug build signed with a stable
    Apple Development identity (§6.3), so the grant survives rebuilds.
  - **P-FIX(n):** `Fixtures/FixtureApp/scripts/make-app.sh` has been run and FixtureApp is launched with
    `--instance <test> --windows n --state-file …`. The `ready` line has been seen.
  - **P-GRP(k):** a group exists with `k` tabs from at least 2 different apps. Default: FixtureApp
    instance A (bundle FixtureApp) + TextEdit, or two FixtureApp instances when only geometry matters.
  - **P-CLEAN:** no other window managers are running (Rectangle, AeroSpace, Magnet, Stage Manager off),
    and there's a single display unless the test says otherwise.
- **Measuring "focus landed":** type a unique token and check it appears in the target window.
  FixtureApp has no text field, so a fixture test asserts `key == true` in `list` plus the AX
  `kAXFocusedWindow` of the frontmost app. A manual run uses TextEdit or Terminal.

## 2. Test cases

### 2.1 Onboarding and permissions (ONB)

#### ONB-01 First launch without Accessibility
- **Pre:** `tccutil reset Accessibility io.github.tandemtabs.TandemTabs.dev`; TandemTabs not running.
- **Steps:** 1. Launch TandemTabs. 2. Open the menu-bar item.
- **Expected:** a menu-bar icon appears with no Dock icon. Onboarding explains why Accessibility is needed
  and offers a button that deep-links to System Settings › Privacy & Security › Accessibility. No group
  actions are enabled. Nothing crashes, and there's no repeated system prompt spam.
- **Automation:** manual

#### ONB-02 Grant is detected live
- **Pre:** ONB-01 state.
- **Steps:** 1. Toggle TandemTabs on in System Settings. 2. Return to TandemTabs without relaunching it.
- **Expected:** within about 2 s (slow timer or activation check, §M2), onboarding shows "granted" and the group
  actions become enabled. `permissionChanged(granted: true)` is emitted once.
- **Automation:** unit (coordinator reacts to `permissionChanged`) + manual (real TCC)

#### ONB-03 Accessibility revoked mid-session
- **Pre:** P-PERM, P-GRP(3).
- **Steps:** 1. In System Settings, turn TandemTabs off (or remove it). 2. Click a tab. 3. Drag the tab bar.
- **Expected:** TandemTabs doesn't crash or hang. A clear "Accessibility permission was revoked"
  message appears, and operations fail with `permissionDenied` without pretending to succeed. Groups are kept
  in persisted state, not deleted. The tab bar either hides or shows a disabled state.
- **Automation:** unit (`permissionDenied` path) + manual

#### ONB-04 Permission re-granted after revocation
- **Pre:** ONB-03 end state.
- **Steps:** 1. Re-enable Accessibility. 2. Wait 2 s.
- **Expected:** windows rebind through re-resolution (§5.4) and the groups work again with no relaunch.
  Any ambiguous tabs are surfaced to the user.
- **Automation:** manual

#### ONB-05 Dev: ad-hoc rebuild loses TCC grant (environment check)
- **Pre:** an ad-hoc-signed build (no `Config/Local.xcconfig`).
- **Steps:** 1. Grant Accessibility. 2. Rebuild. 3. Relaunch.
- **Expected:** this is a known limitation: the grant is lost and onboarding reappears (ONB-01 behavior). It
  must never show "granted" while `AXIsProcessTrusted()` is false.
- **Automation:** manual

### 2.2 Discovery (DIS)

#### DIS-01 Discover fixture windows
- **Pre:** P-PERM, P-FIX(3).
- **Steps:** 1. Call `discoverWindows()` (or open the ⌃⌥A picker).
- **Expected:** exactly 3 FixtureApp windows. Titles match `list`, frames match within 1 pt, the subrole is
  `AXStandardWindow`, and the capabilities include move, resize, raise, and close.
- **Automation:** fixture

#### DIS-02 Non-standard windows are filtered
- **Pre:** P-PERM. Finder is running with the Desktop showing, plus an open sheet (e.g. TextEdit Save) and a palette panel.
- **Steps:** 1. Open the picker.
- **Expected:** the Desktop, sheets, panels, popovers, and TandemTabs' own tab bar panels are not listed.
- **Automation:** unit (descriptor filtering on recorded AX snapshots) + manual

#### DIS-03 Minimized and hidden windows
- **Pre:** P-FIX(2); `fixturectl minimize w2`; another app hidden with ⌘H.
- **Steps:** 1. Open the picker.
- **Expected:** the minimized window is listed with `isMinimized = true` and is visibly marked. Behavior for
  windows of hidden apps is documented in KNOWN_LIMITATIONS.
- **Automation:** fixture

#### DIS-04 Electron / Chromium windows are discoverable
- **Pre:** VS Code, Slack, and Chrome are running.
- **Steps:** 1. Open the picker.
- **Expected:** all of their standard windows are listed (with the `AXManualAccessibility` /
  `AXEnhancedUserInterface` quirk applied as needed, E10). Results go into COMPATIBILITY.md.
- **Automation:** manual

#### DIS-05 Fullscreen windows are excluded
- **Pre:** one Safari window in native fullscreen.
- **Steps:** 1. Open the picker. 2. Press ⌃⌥T while the fullscreen window is focused.
- **Expected:** the window is not offered, or is shown disabled with the reason "fullscreen windows can't be
  grouped". ⌃⌥T shows a specific message and doesn't create a group.
- **Automation:** unit (`isFullscreen` filter) + manual

### 2.3 Creating groups and adding tabs (GRP)

#### GRP-01 Create a group from the front window (hotkey)
- **Pre:** P-PERM, P-FIX(1), FixtureApp w1 frontmost.
- **Steps:** 1. Press ⌃⌥T.
- **Expected:** a group with 1 tab is created. The group content frame equals w1's frame, the tab bar is pinned
  to the top edge, and w1's pre-group frame is stored. Focus stays in w1.
- **Automation:** unit (GroupStore) + fixture

#### GRP-02 Create a group from the menu bar
- **Pre:** as GRP-01.
- **Steps:** 1. Menu bar › "New Group from Front Window".
- **Expected:** same as GRP-01. The menu action targets the window that was frontmost *before* the menu opened.
- **Automation:** manual

#### GRP-03 Add a window from another app with the ⌃⌥A picker
- **Pre:** a group from GRP-01; TextEdit has 1 window.
- **Steps:** 1. Press ⌃⌥A. 2. Pick the TextEdit window.
- **Expected:** a second tab appears. The TextEdit window is resized and moved to the group content rect and
  becomes the active tab. Its pre-group frame is stored.
- **Automation:** unit + fixture (second FixtureApp instance) + manual (TextEdit)

#### GRP-04 Add with the "+" button
- **Pre:** as GRP-03.
- **Steps:** 1. Click "+" on the tab bar. 2. Pick a window.
- **Expected:** same as GRP-03. Clicking "+" doesn't steal focus from the active member (non-activating panel).
- **Automation:** manual

#### GRP-05 A window can't be in two groups
- **Pre:** two groups exist.
- **Steps:** 1. Try to add a member of group 1 to group 2.
- **Expected:** the window is not offered, or is moved with an explicit message. It is never bound to two tabs.
- **Automation:** unit

#### GRP-06 Group with three or more apps
- **Pre:** Terminal, Safari, and FixtureApp windows.
- **Steps:** 1. Create a group with all 3.
- **Expected:** 3 tabs with the right app icons and titles, and all windows at the same content frame.
- **Automation:** fixture (3 instances) + manual

### 2.4 Switching tabs (SW)

#### SW-01 Click a tab to switch across apps
- **Pre:** P-GRP(3) (Terminal, TextEdit, FixtureApp).
- **Steps:** 1. Click each tab in turn. 2. Type into each app right after switching.
- **Expected:** the selected window is raised and its app is frontmost. Keystrokes go to the selected window,
  and the tab bar shows it as selected. No third app's window flashes.
- **Automation:** fixture (key state) + manual (typing)

#### SW-02 Keyboard: ⌃⌥← / ⌃⌥→
- **Pre:** P-GRP(3), a member focused.
- **Steps:** 1. Press ⌃⌥→ 3 times, then ⌃⌥← 3 times.
- **Expected:** selection cycles in display order (whether it wraps is defined by UI and must be consistent), and focus follows.
- **Automation:** unit (selection logic) + manual (Carbon hotkey)

#### SW-03 Keyboard: ⌃⌥1…9
- **Pre:** P-GRP(3).
- **Steps:** 1. Press ⌃⌥2, ⌃⌥1, ⌃⌥3. 2. Press ⌃⌥9.
- **Expected:** jumps to tab N. ⌃⌥9 either selects the last tab or does nothing, as specified by UI. Nothing crashes.
- **Automation:** unit + manual

#### SW-04 Focus correctness under repetition (E4 criterion)
- **Pre:** P-GRP(2) of two different apps.
- **Steps:** 1. Switch 100 times with ⌃⌥→, checking the key window after each switch.
- **Expected:** the target is key at least 99/100 times. When a switch fails, the UI must not show the tab as active.
- **Automation:** fixture (2 FixtureApp instances, assert `kAXFocusedWindow`) + manual (Chrome + Terminal)

#### SW-05 Switch latency
- **Pre:** as SW-04. Signposts are enabled.
- **Steps:** 1. Run 100 switches and record time from the hotkey to the target being key.
- **Expected:** p95 < 100 ms (§11).
- **Automation:** fixture (signpost timings) + manual (Instruments)

#### SW-06 Occlusion: no flash, no z-order drift (E5)
- **Pre:** P-GRP(2), plus an unrelated third app window positioned behind the group.
- **Steps:** 1. Toggle tabs 100 times while recording the screen.
- **Expected:** the third app never becomes visible through the group, and the z-order is stable at the end.
- **Automation:** manual (screen recording)

#### SW-07 Tab bar never steals focus
- **Pre:** P-GRP(2), typing into the active member.
- **Steps:** 1. Click the already-selected tab. 2. Click empty tab bar space. 3. Hover over and scroll the tabs.
- **Expected:** the active app stays frontmost and keeps typing focus. TandemTabs never becomes the active app.
- **Automation:** manual

#### SW-08 M1 demo: Chrome + Terminal, 20 switches, drag, resize, type
- **Pre:** Chrome + Terminal grouped.
- **Steps:** the M1 exit-gate script (PROJECT_PLAN §M1).
- **Expected:** everything works, recorded on video.
- **Automation:** manual

### 2.5 Geometry: move and resize (GEO)

#### GEO-01 Drag the tab bar moves the whole group
- **Pre:** P-GRP(3).
- **Steps:** 1. Drag the tab bar across the screen and release.
- **Expected:** every member ends at the new content rect (within 1 pt), including the hidden ones. Follower lag is
  ≤ 50 ms (≤ 16 ms ideal, §11).
- **Automation:** fixture (final frames from the `list` of every instance) + manual (lag)

#### GEO-02 Drag the active window's own title bar
- **Pre:** P-GRP(2).
- **Steps:** 1. Drag the active member by its title bar and release.
- **Expected:** the tab bar and the other members follow (with latency measured per E8). There's no oscillation or
  rubber-banding (echo suppression).
- **Automation:** unit (echo suppression) + fixture (`frame w1 …` simulates an app-initiated move) + manual

#### GEO-03 Resize the active window
- **Pre:** P-GRP(2).
- **Steps:** 1. Resize the active member from its bottom-right corner.
- **Expected:** the group content rect updates, the other members match it after the gesture (or live), and the tab bar
  width tracks.
- **Automation:** fixture + manual

#### GEO-04 App refuses a resize (min size)
- **Pre:** FixtureApp A with `--min-size 900x700`, FixtureApp B unconstrained, grouped at 900x700.
- **Steps:** 1. Resize the group to 600x400.
- **Expected:** `setFrame` returns the actual frame for A (≥ 900x700). The engine reports
  `rejected(requested:actual:)`. The group frame is clamped to the max of the members' minimums, *or* A falls back
  to the minimize strategy, as decided by ADR-0004. No inactive window visibly peeks out without the user
  being told. The UI shows a specific message naming the app.
- **Automation:** unit (clamp logic) + fixture

#### GEO-05 App refuses a resize (fixed size / max size)
- **Pre:** FixtureApp A with `resizable all off` (or `min-size == max-size`), grouped with B.
- **Steps:** 1. Resize the group larger and then smaller.
- **Expected:** same principle as GEO-04. A's capabilities lack `.resize` and the UI is honest about it.
- **Automation:** fixture

#### GEO-06 Echo suppression doesn't swallow real user moves
- **Pre:** P-GRP(2).
- **Steps:** 1. Engine moves the group. 2. Within 100 ms, the user (or `fixturectl frame`) moves the active window elsewhere.
- **Expected:** the second move is treated as user-initiated and the group follows it.
- **Automation:** unit + fixture

#### GEO-07 Group partly off-screen / across the menu bar
- **Pre:** P-GRP(2).
- **Steps:** 1. Drag the group so the tab bar would sit above the screen top or under the menu bar.
- **Expected:** the tab bar stays reachable, either clamped below the menu bar or with the content shifted. No window ends up
  unreachable.
- **Automation:** manual

### 2.6 Tab management (TAB)

#### TAB-01 Reorder by dragging a tab
- **Pre:** P-GRP(3).
- **Steps:** 1. Drag tab 3 to position 1.
- **Expected:** the order updates and persists after a restart. ⌃⌥1…9 follow the new order, and the active tab is unchanged.
- **Automation:** unit + manual

#### TAB-02 Detach by dragging a tab out
- **Pre:** P-GRP(3), with the pre-group frames recorded.
- **Steps:** 1. Drag tab 2 out of the bar.
- **Expected:** the window is restored to its pre-group frame offset by 30 pt and stays open and interactive. The group
  keeps 2 tabs. Detaching the last-but-one tab leaves a 1-tab group (or dissolves it, per UI spec).
- **Automation:** unit + fixture (frames) + manual (drag gesture)

#### TAB-03 Detach from the context menu
- **Pre:** P-GRP(3).
- **Steps:** 1. Right-click a tab › Detach.
- **Expected:** same as TAB-02.
- **Automation:** fixture + manual

#### TAB-04 Remove with ✕ never closes the window
- **Pre:** P-GRP(3) with an unsaved TextEdit document as one member.
- **Steps:** 1. Click ✕ on each tab.
- **Expected:** windows leave the group and are restored to their pre-group frames. **No window closes, no app quits, and
  no save prompt appears.**
- **Automation:** unit (no `close` call on the fake engine) + fixture (window count unchanged) + manual

#### TAB-05 "Close Window" asks for confirmation
- **Pre:** P-GRP(2) with an unsaved TextEdit member.
- **Steps:** 1. Context menu › Close Window › Cancel. 2. Repeat › Confirm. 3. TextEdit shows "Save changes?" › Cancel.
- **Expected:** step 1 does nothing. Step 2 presses the window's close button. In step 3 the window stays open and
  the tab stays (TandemTabs must not drop the tab until the window is actually gone).
- **Automation:** unit + fixture (`close`) + manual (save prompt)

#### TAB-06 Ungroup All restores the original frames
- **Pre:** P-GRP(3), with original frames recorded via `list` and AX before grouping.
- **Steps:** 1. Context menu › Ungroup All.
- **Expected:** every window returns to its exact original frame (±1 pt), the tab bar disappears, and the
  persisted group is removed.
- **Automation:** unit + fixture

#### TAB-07 Quitting TandemTabs restores the original frames
- **Pre:** as TAB-06.
- **Steps:** 1. Menu bar › Quit.
- **Expected:** frames are restored as in TAB-06. With the park/minimize strategies, every window is visible again. Groups are
  persisted for the next launch.
- **Automation:** fixture + manual

#### TAB-08 Overflow with many tabs
- **Pre:** a group with 15 FixtureApp windows (`--windows 15`).
- **Steps:** 1. Scroll the tab bar. 2. Use ⌃⌥→ to reach tab 15.
- **Expected:** overflow scrolling works and the selected tab scrolls into view. Titles truncate with an ellipsis.
- **Automation:** unit (view model) + manual

### 2.7 External changes to managed windows and apps (EXT)

#### EXT-01 Managed window closed externally
- **Pre:** P-GRP(3) including FixtureApp w1.
- **Steps:** 1. `fixturectl close w1` (or click the window's own close button).
- **Expected:** the tab is removed and a subtle notice is shown. If w1 was active, the neighboring tab becomes active and
  focused. Persisted state is updated.
- **Automation:** unit (`disappeared` event) + fixture

#### EXT-02 Managed app quits normally
- **Pre:** P-GRP(3) with 2 FixtureApp windows from instance A.
- **Steps:** 1. `fixturectl --instance A quit`.
- **Expected:** both of A's tabs go to "disconnected" (they're not deleted), and the remaining tab stays usable. Disconnected
  tabs can't be switched to, and the UI says why.
- **Automation:** unit + fixture

#### EXT-03 Managed app crashes and relaunches (rebinding)
- **Pre:** P-GRP(3), FixtureApp A with titles `Doc w1`, `Doc w2`.
- **Steps:** 1. `kill -9 <A pid>`. 2. Relaunch A with the same `--title-prefix Doc --windows 2`.
- **Expected:** the tabs go to disconnected, then automatically rebind to the new windows (exact title +4,
  frame overlap +2). The frames are reapplied, and no user action is needed.
- **Automation:** unit (re-resolution scoring) + fixture

#### EXT-04 New window opened in a managed app
- **Pre:** P-GRP(2) containing FixtureApp A w1.
- **Steps:** 1. `fixturectl --instance A open 1`.
- **Expected:** the new window is **not** auto-added. It opens normally, outside the group, and appears in the ⌃⌥A
  picker. The group's frames are unaffected.
- **Automation:** fixture

#### EXT-05 Browser title churn
- **Pre:** P-GRP(2) with FixtureApp w1.
- **Steps:** 1. Rename w1 50 times in 5 s (a loop of `fixturectl rename w1 "Loading… $i"`).
- **Expected:** the tab title updates (debounced is fine). CPU stays bounded, binding stays intact, and the persisted
  `lastKnownTitle` reflects the final title after the debounce.
- **Automation:** fixture; manual with Chrome (YouTube or a page with a ticking title)

#### EXT-06 Two windows with identical titles
- **Pre:** FixtureApp A: `open-titled Same`, `open-titled Same`; both grouped, at different original frames.
- **Steps:** 1. Switch between them. 2. Quit and relaunch TandemTabs (A keeps running). 3. Quit and relaunch A
  and reopen both windows.
- **Expected:** step 1: switching targets the correct window, by identity rather than title. Step 2: rebinding uses
  the CGWindowID / runtime identity, or the frame and index hints. Step 3: if the scores tie, the tabs are marked
  **ambiguous** and the user is asked. They are never silently swapped.
- **Automation:** unit (tie → `.ambiguous`) + fixture

#### EXT-07 Member minimized externally
- **Pre:** P-GRP(2).
- **Steps:** 1. `fixturectl minimize w1` while w1 is active.
- **Expected:** the behavior is defined and consistent: the tab is marked minimized, and selecting it restores the window into the group frame.
  The group doesn't break.
- **Automation:** fixture

#### EXT-08 Member enters native fullscreen
- **Pre:** P-GRP(2) with Safari as a member.
- **Steps:** 1. Make the Safari member fullscreen (green button). 2. Exit fullscreen.
- **Expected:** the member is detected as fullscreen and temporarily leaves the group (or the group pauses). The tab bar
  doesn't follow it into the fullscreen Space. On exit, the window is either re-coordinated or left detached, as documented.
  Nothing is lost.
- **Automation:** manual

#### EXT-09 Hung app: `kill -STOP` (E11)
- **Pre:** P-GRP(3) with FixtureApp A as one member.
- **Steps:** 1. `kill -STOP <A pid>`. 2. Switch tabs, drag the group, and use the menu-bar menu. 3. `kill -CONT <A pid>`.
- **Expected:** TandemTabs' UI and the other members stay responsive. A's AX calls time out (~0.25 s) and the tab
  shows "not responding". Other groups are unaffected. After `-CONT`, the state recovers without a relaunch.
- **Automation:** fixture + manual

#### EXT-10 Hung app: main thread blocked
- **Pre:** as EXT-09.
- **Steps:** 1. `fixturectl --instance A hang 10`. 2. Drag the group immediately.
- **Expected:** same as EXT-09. A's window catches up after `event hang-ended`.
- **Automation:** fixture

#### EXT-11 App refuses to raise or activate (cooperative activation)
- **Pre:** P-GRP(2), with TandemTabs in the background.
- **Steps:** 1. Switch tabs with the hotkey while another, unrelated app is frontmost.
- **Expected:** the AX path (`kAXFrontmostAttribute` + `kAXRaiseAction`) succeeds. If it fails, the UI is honest about it and doesn't
  mark the tab active.
- **Automation:** fixture + manual

### 2.8 Persistence and restart (PER)

#### PER-01 Restart TandemTabs restores groups
- **Pre:** 2 groups, 5 tabs across 3 apps, all of which keep running.
- **Steps:** 1. Quit TandemTabs. 2. Relaunch.
- **Expected:** both groups come back with the correct order, active tab, and frames in < 1 s (§11).
- **Automation:** unit (persistence round-trip) + fixture

#### PER-02 Restart with an app not running
- **Pre:** PER-01, but quit FixtureApp A before relaunching TandemTabs.
- **Steps:** 1. Relaunch TandemTabs. 2. Launch A.
- **Expected:** A's tabs are disconnected, then bind when A's windows appear.
- **Automation:** unit + fixture

#### PER-03 Ambiguous match after restart is surfaced
- **Pre:** EXT-06 setup.
- **Steps:** 1. Quit TandemTabs. 2. Move both "Same" windows so the frame hints don't help. 3. Relaunch.
- **Expected:** the tabs are marked ambiguous and the user picks from a list. No guess is made.
- **Automation:** unit + fixture

#### PER-04 TandemTabs crash and relaunch
- **Pre:** P-GRP(3). Ideally also a group using the park strategy (if implemented).
- **Steps:** 1. `kill -9 <TandemTabs pid>`. 2. Relaunch.
- **Expected:** the groups are restored. No window remains parked off-screen or minimized without a way back. The last
  persisted state is at most about 500 ms old (debounce).
- **Automation:** fixture + manual

#### PER-05 Corrupt state file
- **Pre:** write garbage to `~/Library/Application Support/TandemTabs/state.json`.
- **Steps:** 1. Launch.
- **Expected:** the file is renamed to `state.corrupt-<timestamp>.json` and the app starts empty with no crash. The user is told.
- **Automation:** unit

#### PER-06 Schema migration
- **Pre:** a `schemaVersion: N-1` fixture file.
- **Steps:** 1. Launch.
- **Expected:** the file is migrated losslessly and rewritten as version N.
- **Automation:** unit

#### PER-07 No PIDs or live handles are persisted
- **Pre:** any saved state.
- **Steps:** 1. Inspect `state.json`.
- **Expected:** no `pid`, `token`, or `cgWindowID` fields appear (§5.2).
- **Automation:** unit

### 2.9 Environment: Spaces, displays, power (ENV)

#### ENV-01 Switch Spaces
- **Pre:** P-GRP(2) on Space 1, and Space 2 exists.
- **Steps:** 1. Switch to Space 2. 2. Switch back.
- **Expected:** the tab bar is not visible on Space 2. On return, the group is intact and reconciliation runs.
- **Automation:** manual

#### ENV-02 Member moved to another Space
- **Pre:** P-GRP(2).
- **Steps:** 1. In Mission Control, drag a member to Space 2.
- **Expected:** the behavior is documented (groups are Space-local): either the tab goes to a "elsewhere" state or the member is
  detached with a notice. The group doesn't try to pull the window back.
- **Automation:** manual

#### ENV-03 Mission Control and App Exposé
- **Pre:** P-GRP(3).
- **Steps:** 1. Open Mission Control. 2. Close it. 3. Open App Exposé on a member app.
- **Expected:** stacked windows appear separately (a known cosmetic limitation). Afterwards the group and its z-order are
  intact and the tab bar is restacked correctly.
- **Automation:** manual

#### ENV-04 External display connected
- **Pre:** P-GRP(2) on the built-in display.
- **Steps:** 1. Connect an external display. 2. Move the group to it. 3. Change the arrangement in System Settings.
- **Expected:** reconciliation runs on the display change. The group stays coherent and the tab bar stays attached.
  `displayHint` updates.
- **Automation:** manual

#### ENV-05 External display disconnected while a group is on it
- **Pre:** a group on the external display.
- **Steps:** 1. Unplug the display.
- **Expected:** macOS moves the windows to the remaining display, and TandemTabs re-coordinates them into one visible group
  frame there. **No window is left off-screen** (P0 if one is).
- **Automation:** manual

#### ENV-06 Resolution or scaling change
- **Pre:** P-GRP(2).
- **Steps:** 1. Change the display scaling ("More Space").
- **Expected:** the group frame is clamped to the visible frame, and the tab bar stays attached.
- **Automation:** manual

#### ENV-07 Sleep / wake
- **Pre:** P-GRP(3), plus the ENV-04 setup if possible.
- **Steps:** 1. Sleep (Apple menu › Sleep) for at least 1 min. 2. Wake and unlock.
- **Expected:** reconciliation runs on wake. Frames, the active tab, and the tab bar position are correct, and it
  still works after the display reconnects.
- **Automation:** manual

#### ENV-08 Lock screen / fast user switching
- **Pre:** P-GRP(2).
- **Steps:** 1. Lock the screen, then unlock. 2. Switch to another user and back.
- **Expected:** same as ENV-07.
- **Automation:** manual

#### ENV-09 Stage Manager on
- **Pre:** Stage Manager enabled.
- **Steps:** 1. Create a group. 2. Switch tabs.
- **Expected:** the behavior is documented in COMPATIBILITY and KNOWN_LIMITATIONS. If it's unsupported, TandemTabs detects
  Stage Manager and warns the user.
- **Automation:** manual

#### ENV-10 macOS 15+ window tiling and other window managers
- **Pre:** Rectangle running (or macOS 15 tiling).
- **Steps:** 1. Tile a group member with the OS or Rectangle shortcut.
- **Expected:** the group follows (treated as a user move/resize) without oscillation. Conflicts are documented.
- **Automation:** manual

### 2.10 Native tabs (NAT)

#### NAT-01 Finder, Terminal, and Safari native tabs (E9)
- **Pre:** a Terminal window with 3 native tabs, grouped with FixtureApp.
- **Steps:** 1. Switch native Terminal tabs (⌘⇧]). 2. Switch TandemTabs tabs.
- **Expected:** the TandemTabs tab title follows the visible native tab, and the binding to the AX window stays stable.
  The observed behavior is recorded in COMPATIBILITY.md.
- **Automation:** manual

### 2.11 Errors and honesty (ERR)

#### ERR-01 Specific messages for failures
- **Pre:** the fake engine is scripted to throw each `WindowEngineError` case.
- **Steps:** 1. Trigger switch, move, and close against each error.
- **Expected:** each one shows a specific, human message that names the app and the operation. The group state does not change to
  "success" (e.g. the tab isn't marked active after a failed focus).
- **Automation:** unit

#### ERR-02 State never lies after a partial failure
- **Pre:** a group where one member is hung (EXT-10).
- **Steps:** 1. Move the group.
- **Expected:** the other members move. The hung member is flagged and its stored frame isn't claimed to be updated.
- **Automation:** unit + fixture

### 2.12 Performance (PERF)

| ID | Metric | Pre | Steps | Budget | Automation |
|---|---|---|---|---|---|
| PERF-01 | Idle CPU | 3 groups, 10 tabs | Idle 5 min, Activity Monitor or `top -pid` | < 0.5% avg | manual |
| PERF-02 | Memory | 10 groups, 50 tabs (FixtureApp `--windows 50`) | Check RSS after 10 min | < 80 MB | fixture + manual |
| PERF-03 | Tab switch → key | see SW-05 | | p95 < 100 ms | fixture |
| PERF-04 | Drag follower lag | see GEO-01 | | ≤ 50 ms | manual (Instruments) |
| PERF-05 | Launch → restored | see PER-01 | | < 1 s | fixture |
| PERF-06 | No polling | idle | Instruments Time Profiler, 60 s idle | no periodic wakeups from TandemTabs timers (except the untrusted-permission check) | manual |

### 2.13 UI quality (UI)

| ID | Check | Expected | Automation |
|---|---|---|---|
| UI-01 | Light and dark mode switch with groups open | The tab bar adapts live | manual |
| UI-02 | VoiceOver on the tab bar | Every tab announces app + title + selected state. "+" and ✕ are labelled | manual |
| UI-03 | Full keyboard navigation | All tab actions are reachable without a mouse | manual |
| UI-04 | Reduce Motion | No animated tab transitions | manual |
| UI-05 | Long titles, RTL titles, emoji titles (`fixturectl rename w1 …`) | Truncation is correct and there are no layout glitches | fixture + manual |

## 3. Traceability

### 3.1 MVP definition of done (§14)

| §14 item | Tests |
|---|---|
| Launch and grant Accessibility via onboarding | ONB-01, ONB-02 |
| Discover windows from supported apps | DIS-01…DIS-05, COMPATIBILITY.md |
| Group with ≥ 2 different apps | GRP-01…GRP-06 |
| Switch via the tab bar and shortcuts, focus correct | SW-01…SW-05, EXT-11 |
| Interact normally; no stolen focus or input lag | SW-07, SW-01 |
| Reorder, detach, remove; remove never closes | TAB-01…TAB-05 |
| Move and resize the group coherently | GEO-01…GEO-07 |
| Quit and relaunch restores groups; ambiguity surfaced | PER-01…PER-04, EXT-06 |
| Clear, specific message on failures | ERR-01, ERR-02, GEO-04, ONB-03 |
| Frames restored on Ungroup All and on quit | TAB-06, TAB-07 |

### 3.2 Scenario coverage (§10 and the original list)

| Scenario | Tests |
|---|---|
| Switch tabs across apps | SW-01, SW-08 |
| Move or resize the container | GEO-01, GEO-02, GEO-03 |
| Reorder | TAB-01 |
| Detach | TAB-02, TAB-03 |
| App closed externally | EXT-02 |
| Managed window closed externally | EXT-01 |
| New window in a managed app | EXT-04 |
| Restart the manager | PER-01, PER-02 |
| Accessibility revoked mid-session | ONB-03, ONB-04 |
| Spaces / Mission Control | ENV-01, ENV-02, ENV-03 |
| External display connect / disconnect | ENV-04, ENV-05 |
| Fullscreen (member enters fullscreen) | DIS-05, EXT-08 |
| Sleep / wake | ENV-07 |
| Hung app (`kill -STOP`) | EXT-09, EXT-10 |
| App refusing a resize | GEO-04, GEO-05 |
| Browser title churn | EXT-05 |
| Identical titles | EXT-06, PER-03 |
| TandemTabs crash and relaunch | PER-04 |
| App crash and relaunch | EXT-03 |

### 3.3 Spike experiments (§9) reused as regression tests

E3 → GEO-04, E4 → SW-04/SW-05, E5 → SW-06, E6 → SW-07/ENV-03, E7 → GEO-01, E8 → GEO-02/GEO-06,
E9 → NAT-01, E10 → DIS-04, E11 → EXT-09, E12 → ENV-01…ENV-10.

## 4. Bug classification

| Severity | Definition (PROJECT_PLAN §10) | Examples | Release rule |
|---|---|---|---|
| **P0** | Data loss, a window lost off-screen or unreachable, a crash or hang of TandemTabs, a window or app closed without the user asking | ENV-05 leaves a window off-screen; ✕ closes a window; corrupt state crashes the app | Blocks every merge to `main` for that area and blocks release |
| **P1** | Wrong window focused, group state lies, input goes to the wrong app, silent wrong rebind | SW-04 < 99/100; tab shown active after a failed focus; ambiguous tabs guessed | Blocks the M5 exit and release |
| **P2** | Cosmetic issues, lag within 2× budget, minor flicker, wording | Tab bar trails the drag by 40 ms; truncation glitch | Fix when practical |
| **Unsupported** | An OS or app limitation we document rather than fix | Cross-Space groups; fullscreen grouping; an app with no AX windows | Must be listed in KNOWN_LIMITATIONS.md and, if app-specific, in COMPATIBILITY.md |

Rules for triage:
- When unsure between two levels, pick the higher one until triage.
- A performance budget miss of more than 2× is P1.
- "Works on macOS 15, fails on 14 (or the reverse)" gets the same severity as a failure everywhere,
  plus the `macos-<n>` label.

## 5. Bug report template

The same template is available as a GitHub issue form ([.github/ISSUE_TEMPLATE/bug_report.yml](../.github/ISSUE_TEMPLATE/bug_report.yml)).

```markdown
**Title:** [P?] <short symptom> — <app(s)> on macOS <version>

**Severity:** P0 / P1 / P2 / Unsupported?
**Test ID:** e.g. EXT-06 (or "exploratory")
**TandemTabs version / commit:**
**macOS version (sw_vers):**
**Hardware / displays:** e.g. MBP M3, built-in + 1 external (arrangement)
**Apps involved (name + version):**
**Visibility strategy / settings:**

**Preconditions:**
**Steps to reproduce:**
1.
2.
**Expected:**
**Actual:**
**Reproducibility:** x / y attempts

**Evidence:** screen recording, `log show --predicate 'subsystem == "app.tandemtabs"' --last 10m --info`,
state.json (titles redacted if needed), FixtureApp `list` output.
**Workaround:**
```

## 6. Integration test harness conventions (for `IntegrationTests/`, M2+)

- Each test launches its own FixtureApp instance(s) with a unique `--instance` (e.g. the test name + UUID)
  and a `--state-file` in a temp dir. It waits for `ready`, and always sends `quit` (falling back to `kill -9`) in teardown.
- Assertions compare AX-observed state from TandemTabs' engine with FixtureApp's own `list` state, which
  is the ground truth from inside the app.
- Tests skip, rather than fail, when `AXIsProcessTrusted()` is false, and print how to grant it.
- Hang tests use `hang <s>` for a recoverable hang and `kill -STOP` for a hard one. They always resume or kill in teardown.
- The M2 exit gate requires the fixture suite to pass 10/10 consecutive runs.

## 7. Run log

| Date | Build | macOS | Tester | Scope | Result | Bugs |
|---|---|---|---|---|---|---|
| — | — | — | — | — | — | — |
