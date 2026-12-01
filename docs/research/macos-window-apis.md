# macOS window APIs: spike findings (M1)

Owner: Window Platform. Source of the measurements: `Spikes/WindowSpike` (`tt-spike`) and
`Spikes/SpikeAgent` (`SpikeAgent.app`, a real `LSUIElement` agent).
Round 1 measured E1–E5 and E10. Round 2 (this revision) measured E6, E7, E8, E9, E11, the
non-disruptive part of E12, the FixtureApp key-window check for E4, and E4's `activate` path from
the agent app. **Still open:** E4's AX path from the agent app (needs the owner to grant
Accessibility to `SpikeAgent.app`, see "Owner actions"), a human flicker check for E5, a human
title-bar drag for E8, and the E12 items marked "needs owner manual test".

## Environment

| Item | Value |
|---|---|
| macOS | 15.7.5 (24G624), Apple Silicon, one 1440×900 display, Dock visible |
| Toolchain | Xcode 26.3, Swift 6.2.4 |
| Host process | `tt-spike` (unsigned CLI) launched from VS Code's integrated terminal. AX trust is inherited from VS Code, which has the Accessibility grant. Round 2 also uses `SpikeAgent.app` (`LSUIElement=YES`, ad-hoc signed, launched with `open -W -n` so it is its own TCC "responsible process"; **not** AX-trusted during round 2) |
| Test windows (round 2) | Only windows the spike opened: a TextEdit document, a Terminal window (+2 native tabs), a Finder window (+1 native tab), FixtureApp instances A (2 windows) and B (1 window). TextEdit and Terminal were not running before and were quit afterwards; the Finder window was closed. The owner was actively using Chrome, VS Code and Finder during the runs, which shows up as noise in E6 |
| Apps | Finder 15.5, TextEdit 1.20, Terminal 2.14, Google Chrome 158.0.8127.38, VS Code 1.146.0, Warp 0.2026.11.18, System Settings |
| Date | 2026-11-30 |

Not tested yet: Safari, Slack, macOS 14, macOS 26, multi-display, Stage Manager, fullscreen, other Spaces.
Stage Manager is off on the test machine (`com.apple.WindowManager GloballyEnabled` unset); Sequoia
edge-drag tiling keys are unset (system default: on).

## Method

```sh
swift build --package-path Spikes/WindowSpike
S=Spikes/WindowSpike/.build/debug/tt-spike
$S trust                                    # AX trust + PrivateBridge status
$S list                                     # E1/E2
$S frame <pid> <idx> <x> <y> <w> <h> --restore [--eui-off]    # E3/E10
$S eui <pid> [on|off]                       # E10 helper (always set it back afterwards)
$S switch <win> <win> --method activate|ax|both --count 100 --delay 100 [--stack] [--fixture-state a.json,b.json]  # E4/E5
$S group-move <win> <win> <win> --steps 60 --dx 5 --delay 16 [--concurrent]   # E7
$S follow <leader> <win> <win> --drives 60 --interval 16 --dx 5 [--no-suppress] [--manual s]  # E8
$S tabs <win>                               # E9 (select each native tab, report identity)
$S timeout <pid> --timeout 0.25 --calls 8   # E11 (run while the app hangs)
$S windows|focus|click|minimize|hide|close|menu …   # helpers, see `tt-spike` usage

# Agent app (E4 from an LSUIElement app, E6)
Spikes/SpikeAgent/scripts/make-app.sh       # → Spikes/SpikeAgent/.build/SpikeAgent.app
Spikes/SpikeAgent/scripts/run.sh trust      # prints the JSON result
Spikes/SpikeAgent/scripts/run.sh activate-only <pid> <pid> --count 40 --delay 200 [--fixture-state …]
Spikes/SpikeAgent/scripts/run.sh switch <win> <win> --method ax --count 100 --delay 100 [--fixture-state …]
Spikes/SpikeAgent/scripts/run.sh panel <cgWindowID> --duration 26 [--reorder-on-activate] [--reorder-on-click] [--float-while-active]
```

`<win>` is `pid:index` or `AppName:index` (index in the app's `AXWindows`, as printed by `list`).

- **Focus success** (E4) = within 1 s of the action, the system-wide `AXFocusedApplication` has the
  target pid *and* its `AXFocusedWindow` is the target window (by `CFEqual`, or the same
  `CGWindowID` through the PrivateBridge). Latency is measured from just before the action to the
  first matching poll (1 ms poll interval, so add up to ~1 ms of resolution error).
- **Z-order success** (E5) = within 1 s, the target window is above the other window in the
  on-screen `CGWindowListCopyWindowInfo` list (front-to-back). Measured from the same start time.
- `ax` method = `AXFrontmost=true` on the app element, `AXMain=true` on the window, then `AXRaise`.
  `activate` = `NSRunningApplication.activate(options: [])` only. `both` = `ax` then `activate`.
- Frames are read back right after the set and then polled for 1 s to catch animations or
  deferred applies. Every frame changed during the spike was restored (`--restore`).

**Keystroke proxy (round 2):** with `--fixture-state`, a switch also waits until the target
FixtureApp reports the target `NSWindow` as key (`isKeyWindow`, written to its state file on
become/resign key). Keyboard events go to the key window of the active app, so this is the
app's own view of "typing goes here", without injecting keystrokes (which could land in the
user's windows if a switch failed while they were working).

## Capability matrix (PROJECT_PLAN §2, with measurements)

| Capability | Public API path | Expected | Measured (macOS 15.7) |
|---|---|---|---|
| List an app's windows | `kAXWindowsAttribute` | ✅ | ✅ All visible windows of Finder, TextEdit, Terminal, Chrome, VS Code, Warp, System Settings found. Per-app snapshot 16–50 ms, all apps ~200–330 ms (sequential). Finder also returns the **Desktop as an `AXScrollArea`** in `AXWindows`; it has no `CGWindowID`. Filter on role `AXWindow` + subrole `AXStandardWindow`. No `AXManualAccessibility` needed for Chrome 158 or VS Code 1.146 |
| Window title | `kAXTitleAttribute` | ✅ | ✅ Works without Screen Recording for every app tested. Churn not yet measured |
| Read/set position and size | `kAXPosition/SizeAttribute` | ✅ mostly | ✅ with caveats: Terminal snaps size to its character grid (700×450 → 703×455); TextEdit enforces a min size (20×20 → 101×42); the system clamps height to the visible frame, so a window the user had at 1440×799 came back as 1440×798 (cannot be restored exactly through AX). Set calls take 0.1–51 ms each (Chrome slowest). No animation seen with `AXEnhancedUserInterface` off. **With it on, position sets are silently ignored** (see E10) |
| Raise a window | `kAXRaiseAction` | ✅ | ✅ Combined with `AXFrontmost` + `AXMain` it selects a specific non-main window of the app 20/20 |
| Activate an app | `NSRunningApplication.activate` | ⚠️ | ⚠️ Activates the app, not a window: a non-main target fails (CLI round 2: 50/100, every switch *to* the non-main window failed). **From the background, never-active, untrusted `LSUIElement` agent `activate(options: [])` was honored 80/80** (two FixtureApps: 40/40, key window p95 34.5 ms; TextEdit ↔ Terminal: 40/40, front window p95 46.8 ms). macOS 15.7 did not refuse it |
| Hide **one** window | — | ❌ | No public API (confirmed nothing found; occlusion stays the strategy) |
| Hide an entire app | `NSRunningApplication.hide()` | ✅ | ✅ Works, but **`hide()` and `unhide()` returned `false` while doing it** (TextEdit). Verify with `isHidden`. A hidden app's windows stay in `AXWindows`, readable, but report subrole **`AXDialog`** and are off-screen in CG. The AX focus path on such a window unhides the app |
| Minimize/restore | `kAXMinimizedAttribute` | ✅ | ✅ Set returns in <1 ms but **read-back right after is still `false`** (the animation is asynchronous). A minimized window reports subrole **`AXDialog`**, not `AXStandardWindow`, and is off-screen in CG. The AX focus path (`AXMain` + `AXRaise`) on a minimized window de-minimizes it |
| Close a window | press `kAXCloseButtonAttribute` | ✅ | Close button present on every standard window tested (capability only; not exercised) |
| Window ↔ `CGWindowID` | `_AXUIElementGetWindow` (private) | ⚠️ | ✅ Symbol resolves via `dlsym(RTLD_DEFAULT)`; returned an ID for every `AXWindow` (8/8 at peak) and every ID existed in CGWindowList with the same pid. Public pid+frame matcher agreed 8/8 (100%), but no same-frame collisions were in the set; stacked windows (E5) are exactly the case the public matcher cannot resolve |
| Order *our* panel relative to a foreign window | `NSWindow.order(_:relativeTo:)` | ❓ | ⚠️ Works without AX from the never-active agent, but it is **one-shot**: the next raise of the target (AX raise, click, app activation) puts the target above the panel. Holding it needs re-ordering after every raise, or the float-while-active fallback (see E6) |
| Detect move/resize/close/focus | `AXObserver` | ✅ | ✅ `kAXMovedNotification` arrives 0.6–1.9 ms (p50) after a programmatic move, one per move, none coalesced at 4–100 ms intervals (E8). Resize/close/focus notifications not yet measured |
| Which Space a window is on | — | ❌ | Not measured (no other Space was used). `list` marks windows not in the on-screen CG list as `screen=off`; minimized and hidden-app windows are also `off`, so "off-screen" alone does not mean "other Space" |
| Move a window between Spaces | — | ❌ | Out of scope |
| Fullscreen windows | `AXFullScreen` (read) | ⚠️ | Attribute readable (all tested windows `false`); a fullscreen window not yet tested |
| Native window tabs | — | ⚠️ | ⚠️ Finder and Terminal: **every native tab is its own window** (own `AXUIElement`, own `CGWindowID`). `AXWindows` lists only the selected tab's window; the others are off-screen in CG but their AX elements stay valid and readable. Switching tabs therefore swaps the AX window identity (E9) |
| Messaging timeout | `AXUIElementSetMessagingTimeout` | ✅ | ✅ 0.25 s bounds calls to a hung app at 251–275 ms with `kAXErrorCannotComplete` (-25204); same for `kill -STOP`. Without a per-element timeout calls failed after ~1.5 s (not the documented ~6 s) (E11) |

## Experiments

| ID | Status | Result |
|---|---|---|
| E1 Enumerate windows | **Pass (partial set)** | All standard windows of 7 running apps found; Finder Desktop correctly excluded by role/subrole filter. Safari and Slack not installed/running; sheets and panels not present in the test set |
| E2 AX ↔ CGWindowID | **Pass (partial set)** | Private: 100% (8/8 windows got an ID; all valid). Public matcher: 100% agreement (8/8) but the set had no same-frame windows. Known weakness: two windows of one app with identical frames → `.ambiguous`, by design |
| E3 Read/set frame | **Pass** for Finder, TextEdit, Terminal, Chrome, VS Code, Warp | Min-size rejection detected (TextEdit 20×20 → 101×42); grid snapping detected (Terminal). One transient: Warp's frame read returned an error/nil ~270 ms after a resize, not reproduced on a second run |
| E4 Focus switching | **Pass from the CLI (AX focus + key window); agent-app AX run pending owner grant** | Round 2, CLI, FixtureA non-main window ↔ FixtureB, `ax`: AX focus 100/100 p50 12.5 / p95 15.1 / max 19.9 ms; **FixtureApp key window 100/100 p50 12.7 / p95 15.4 / max 20.5 ms**. `activate`: 50/100 (all failures are switches to the non-main window). From `SpikeAgent.app` (untrusted, `accessory`, never active): `activate` honored 80/80 (see matrix). The AX path from the agent could not run: `AXIsProcessTrusted()` is false in the new bundle. Round 1: `ax`: 100/100, p50 13.8 ms, p95 21.9 ms, max 60.5 ms (Terminal ↔ TextEdit non-main window, stacked). `both`: 100/100, p50 17.7, p95 25.4, max 79.6. `activate` (main-window target): 100/100, p50 13.9, p95 22.4, max 36.6. `activate` (non-main target): 10/20. Cross-app `ax` Finder ↔ Chrome 20/20 p95 46.4 ms; Finder ↔ VS Code 20/20 p95 31.1 ms. All p95 < 100 ms budget |
| E5 Occlusion (stacked toggle) | **Pass (z-order); visual flash not judged** | Round 2 note: the AX path activates the whole app, so the target app's *other* windows come forward too (a second TextEdit window ended up between the stacked pair; it is behind the active member, so not visible there, but it does rise above other apps' windows). Owner visual check: see "Visual check for the owner". Round 1: Terminal + TextEdit at the same frame, 100 toggles per method: z-order correct 100/100 for `ax`, `both` and `activate`. Time to correct z-order p50 23.7–27.9 ms, p95 31.7–39.2 ms, max 47–81 ms. No third window between the pair at the end. A human has not yet watched for flashes |
| E6 Panel ordering vs. foreign window | **Works, but one-shot; fallback validated** | Details in "E6 detail". `TabBarPanel` (`.normal`, non-activating) ordered `.above` a TextEdit window from the untrusted agent: directly above until the target is raised, then below for good. Re-ordering on app activation **with delayed retries** (0/50/150/300 ms) plus on global mouse-up kept it directly above in 491/520 samples; the remaining gap is a raise with no trigger (AX raise inside an already-active app). Float-while-active (`.floating` while the target's app is active, `.normal` + re-order otherwise): **519/520 directly above**, including after a real click on the target |
| E7 Group drag (3 windows) | **Pass** | TextEdit + Terminal + FixtureApp, 60 steps of 5 pt every 16 ms. Per `AXPosition` set: p50 2.1–2.4 ms, p95 3.7–5.3 ms, max 8.4 ms. Per step (all 3): sequential p50 7.7 / p95 9.7 / max 13.6 ms; **concurrent (one thread per window) p50 2.7 / p95 5.6 / max 8.4 ms**. The window server lists all three at the new origin p50 29 / p95 37 ms after the step starts, and a single window alone takes p50 15.6 / p95 28.8 ms, so that part is compositor/CG latency, not AX cost. All frames restored exactly |
| E8 Observer follow | **Pass (programmatic drive); human drag pending** | AXObserver per app on a dedicated run-loop thread, `kAXMovedNotification` on all 3 members, leader driven 60× (dx 5 pt). Notification latency (set → callback) p50 0.6–1.9 ms, p95 1.4–3.2 ms, max 5.9 ms; 0 coalesced at 4, 16 and 100 ms intervals. Follow cost (callback → 2 follower sets done) p50 2.8–6.5 ms; **end-to-end leader move → followers moved p50 3.6–8.6 ms, p95 5.2–13.8 ms**. Every follower set produced exactly one echo notification (120/120); with suppression all were dropped and group offsets never drifted. Without suppression there was still no oscillation here (echoes arrive in order and match the model, so they compute a zero delta); suppression matters for wasted work and for races with real user drags, which this test does not create |
| E9 Native tabs | **Measured (Finder, Terminal)** | Each native tab is a separate window: own AX element and own `CGWindowID` (Terminal tabs 4196/4475/4477, Finder 4491/4506). `AXWindows` contains only the selected tab's window. After switching tabs the previous element **stays valid** (title, frame and CGWindowID readable) but is off-screen and absent from `AXWindows`; the newly shown tab is a different element. The frame is shared (Terminal grew 28 pt for the tab bar when the 2nd tab appeared). The window's `AXTabGroup` lists tabs as `AXRadioButton`s (selected via `AXValue`); `AXPress` on one switches tabs. The close button closes only the current tab. Terminal's tab button title differs from its window title (no "— 80×24" suffix) |
| E10 Electron/Chrome AX flags | **Measured (simulated)** | `AXEnhancedUserInterface` was `false` in every app (no assistive tech running). Forcing it on (TextEdit, Terminal, Chrome): size applies, **position is silently ignored** (no error, window stays put; a Chrome "restore" landed at the wrong origin). With `--eui-off` the move works. Setting the attribute **returns `kAXErrorNotImplemented` (-25208) but does apply** (verified by read-back), so the engine must verify by reading, not by error code |
| E11 Hung app | **Pass** | FixtureApp `hang`: with `AXUIElementSetMessagingTimeout(app, 0.25)` every `AXWindows` read failed in **251–275 ms with `kAXErrorCannotComplete` (-25204)** (n=8). Timeout 1 s → 1002–1024 ms. No timeout set → failed after ~1.5 s (1502–1525 ms), not the ~6 s often quoted. `kill -STOP` behaves the same (252–275 ms, -25204). After the hang ends the first call succeeds (47–57 ms, then 0.2 ms). The TandemTabs-side "tab shows unresponsive" part needs the M2 engine |
| E12 Spaces / multi-display / fullscreen / Stage Manager / tiling | **Partial (non-disruptive only)** | Measured with the spike's own windows: minimize and app hide (matrix rows above: subrole flips to `AXDialog`, CG off-screen, the AX focus path restores them). Stage Manager is off and was not toggled. Fullscreen, other Spaces, Stage Manager, tiling and multi-display: **needs owner manual test** (steps in "E12: owner manual tests"). The 1 pt height clamp in E3 is likely related to Sequoia's fill/tiling layout |

## E6 detail

Target: a TextEdit window (the spike's own). A driver (`tt-spike`, VS Code host) applied one stimulus
every ~3 s while `SpikeAgent.app` sampled the on-screen window list every 50 ms. "Directly above"
means the panel is the next window above the target in the front-to-back list. Counts are samples
(about 63 per phase). Clicks are only posted if the window under the point belongs to the target
app; some were refused because the owner's own windows were in front at that moment.

| Phase (stimulus) | No re-order | Re-order on activation (+0/50/150/300 ms) | + global mouse-up | Float while active |
|---|---|---|---|---|
| right after `order(.above, relativeTo:)` | 54/54 | 47/47 | 46/46 | 57/57 |
| AX focus TextEdit (`AXFrontmost`+`AXMain`+`AXRaise`) | 2/63 | 62/63 | 35/62 ¹ | 62/62 |
| click inside TextEdit (already active) | 0/64 | 3/65 ² | 63/63 ³ | 65/65 |
| Terminal raised over it | 0/63 | 0/64 ⁴ | 63/63 | 63/63 |
| another app (FixtureApp) | 0/63 | 0/63 ⁴ | 62/62 | 62/62 |
| `open -a TextEdit` (app activation) | 0/64 | 64/66 | 62/63 | 63/64 |
| click, Terminal, TextEdit again | 0, 0, 0 | 63/63, 63/63, 24/26 | 63/63, 63/63, 34/35 | 64/64, 62/62, 20/20 |

¹ TextEdit was already active, so the AX raise produced no activation notification.
² A click raises the window with no activation notification when the app is already active.
³ The click was refused (owner's window in front), so this cell only shows nothing else broke it.
⁴ Still below from the preceding click.
A first re-order run that re-ordered only once, right on the activation notification, stayed below
in every phase: **the activation notification arrives before the activation's own raise.**

Conclusions: (1) ordering relative to a foreign window works without Accessibility and without
activating TandemTabs; (2) it must be re-asserted after every raise of a group member, *after* the
raise has landed (after focus is confirmed, as ADR-0007 already says, plus a short retry);
(3) user clicks on a member of an already-active app need a trigger: a global `leftMouseUp` monitor
works without AX, an AX observer on `kAXMainWindowChanged` / `kAXFocusedWindowChanged` is the trusted
alternative; (4) float-while-active was the most robust option measured, at the cost of floating
above the active app's *other* windows.

## E12: owner manual tests

Not run by the agent, because each step changes the owner's Spaces or global window settings.
Use two spike windows (e.g. `open -e /tmp/a.txt` after creating it, and `open -a Terminal /tmp`),
then run `Spikes/WindowSpike/.build/debug/tt-spike list` before and after each step and note
`AXWindows` presence, subrole, frame, `screen=on/off`, and whether `tt-spike focus TextEdit:0` works:

1. **Fullscreen:** green button on the TextEdit window → `list` (is `AXFullScreen` true? frame?
   still in `AXWindows`?) → `tt-spike frame <pid> 0 100 100 600 400 --restore` (expect refusal) →
   from the desktop Space, `tt-spike focus TextEdit:0` (does it switch Spaces?) → exit fullscreen.
2. **Other Space:** Mission Control → add a Space → drag the Terminal window there → on the first
   Space run `list` (is it in `AXWindows`? CG off-screen?) and `tt-spike focus Terminal:0`
   (does macOS switch Spaces?) → drag it back.
3. **Stage Manager:** Control Center → Stage Manager on → `list` with the two windows in
   different stages → `tt-spike switch TextEdit:0 Terminal:0 --method ax --count 10 --delay 500`
   → note whether stages swap and frames change → Stage Manager off.
4. **Sequoia tiling:** drag the TextEdit window to the left screen edge to tile it → `list` →
   `tt-spike frame <pid> 0 200 200 600 400 --restore` (does it untile? does the 1 pt clamp change?).
5. **Multi-display** (if available): move a window to the second display, `list`, then
   `tt-spike group-move` with windows on both displays.

## Findings that affect the engine design (M2)

1. **Use the AX focus path (`AXFrontmost` + `AXMain` + `AXRaise`), optionally followed by `activate`.**
   `activate` alone cannot target a specific window of a multi-window app.
2. **Never trust AX error codes alone, in either direction.** `AXEnhancedUserInterface` sets report
   failure but succeed; position sets under EUI report success but do nothing. Every engine mutation
   must re-read the result (`setFrame` already returns the actual frame in the contract).
3. **Toggle `AXEnhancedUserInterface` off around frame changes** when it is on (VoiceOver users,
   or apps another tool flipped). Restore it afterwards and verify by read-back.
4. Frame sets cost 0.1–50 ms per call and vary by app; group moves (E7) should be issued
   concurrently per app, not sequentially.
5. Filter `AXWindows` by `AXWindow`/`AXStandardWindow`; Finder exposes the Desktop there.
6. The 1pt clamp means "restore original frame" must compare within tolerance and accept the
   system-clamped frame rather than reporting failure.
7. Z-order follows focus within ~10 ms; the tab bar should be restacked after focus is confirmed,
   not immediately after the action.
8. **Restack the tab bar after every member raise, not once (E6).** `order(.above, relativeTo:)`
   is one-shot. Triggers: our own focus confirmation, app activation (re-order after a short delay:
   the notification precedes the raise), and user clicks on an already-active member (global
   mouse-up monitor or AX main/focused-window observer). Keep float-while-active as the fallback.
9. **Discovery must not drop minimized or hidden windows (E12).** They report subrole `AXDialog`.
   Filter on role `AXWindow` minus the Desktop, and use `AXMinimized` / the app's `isHidden` to
   classify them; otherwise a minimized member looks "gone".
10. **Native tabs swap the AX window (E9).** A Finder/Terminal member with native tabs disappears
    from `AXWindows` when the user selects another native tab, while its element stays valid.
    Treat "valid element, absent from `AXWindows`, off-screen" as *hidden native tab*, not *closed*.
    The newly shown tab is a different window and is not a group member.
11. **Group moves: one thread per app (E7).** Concurrent per-window sets cut a 3-window step from
    p50 7.7 ms to 2.7 ms. Even sequential stays under one 60 Hz frame for 3 windows.
12. **Observer-driven follow is fast enough (E8):** leader move → followers moved p95 ≤ 14 ms.
    Echo suppression by expected position worked 120/120; keep it, and expire expectations.
13. **The 0.25 s messaging timeout works (E11)**; without one, calls to a hung app took ~1.5 s on
    15.7. Every element (app and window) must get the timeout; map `-25204` to `.timeout(pid)`.
14. **Don't trust `NSRunningApplication.hide()`/`unhide()` return values** (returned `false`, worked).
15. **`activate()` from a background agent was honored on macOS 15.7 (E4)**, so cooperative
    activation was not the blocker it was feared to be; it still cannot pick a non-main window.

## Caveats on these numbers

- Round 1 and most of round 2 ran in a CLI child of VS Code, not the `LSUIElement` agent app.
  Round 2 ran E4's `activate` path and E6 from `SpikeAgent.app`; **E4's AX path from the agent is
  still pending the owner's Accessibility grant** (see "Owner actions").
- E7/E8 drive moves programmatically. A human title-bar drag may produce a different notification
  rate; run `tt-spike follow <leader> <win> <win> --drives 0 --manual 15` and drag the leader.
- During round 2 the owner was using Chrome, VS Code and Finder; that is visible in E6 (front app
  changes) and caused some refused clicks, but no measured run failed because of it.
- The user was using the machine during the runs (some failures in the non-main `activate` run
  report Chrome as focused).
- n = 100 per method, one machine, one display.

## Visual check for the owner

E5 measures z-order, not what the eye sees. Run this once from the repo root, watch the stacked
pair, and note any flash of a third window, flicker, or position drift. It opens a TextEdit
document and a Terminal window, stacks them, switches 20 times 700 ms apart with the AX focus path,
then restores Terminal's frame. Close both windows afterwards.

```sh
Spikes/WindowSpike/scripts/visual-check.sh 20 700 ax
```

Optional comparison: `Spikes/WindowSpike/scripts/visual-check.sh 20 700 both`.

## Owner actions

**E4 from the agent app (AX path).** `SpikeAgent.app` needs its own Accessibility grant (a new bundle
does not inherit VS Code's). It is ad-hoc signed, so the grant is tied to this exact build: do not
rebuild between granting and running, or build with `SIGN_IDENTITY="Apple Development: …"` to keep
the grant across rebuilds.

1. Build it once from the repo root: `Spikes/SpikeAgent/scripts/make-app.sh`
2. System Settings → Privacy & Security → Accessibility → `+` → add
   `<repo>/Spikes/SpikeAgent/.build/SpikeAgent.app` and switch it on.
3. Check: `Spikes/SpikeAgent/scripts/run.sh trust` must print `"axTrusted" : true`.
4. Run the benchmark (two FixtureApps; A has 2 windows, so `A:1` is a non-main window):

```sh
F=Fixtures/FixtureApp; $F/scripts/make-app.sh >/dev/null
open -n $F/.build/FixtureApp.app --args --instance A --windows 2 --no-stdin --state-file /tmp/fixA.json
open -n $F/.build/FixtureApp.app --args --instance B --windows 1 --no-stdin --state-file /tmp/fixB.json
sleep 2; A=$(pgrep -f 'instance A'); B=$(pgrep -f 'instance B')
OUT=/tmp/e4-agent-ax.json Spikes/SpikeAgent/scripts/run.sh switch $A:1 $B:0 --method ax --count 100 --delay 100 --fixture-state /tmp/fixA.json,/tmp/fixB.json
OUT=/tmp/e4-agent-both.json Spikes/SpikeAgent/scripts/run.sh switch $A:1 $B:0 --method both --count 100 --delay 100 --fixture-state /tmp/fixA.json,/tmp/fixB.json
$F/.build/debug/fixturectl --instance A quit; $F/.build/debug/fixturectl --instance B quit
```

Pass = `focusOK` and `keyOK` ≥ 99/100 and `focusLatency.p95` < 100 ms.

## E4 re-run from the real agent app (2026-11-30, owner-granted SpikeAgent.app)

SpikeAgent.app (LSUIElement, accessory policy, never active, Accessibility granted, signed with Apple Development),
switching between a non-main FixtureApp window (A:1) and another FixtureApp instance (B:0), 100 switches, 100 ms delay:

| Method | AX focus OK | Key window OK | Focus p50 / p95 / max | Key p50 / p95 / max |
|---|---|---|---|---|
| `ax` | 100/100 | 100/100 | 14.7 / 18.5 / 19.9 ms | 14.9 / 18.8 / 20.2 ms |
| `both` | 100/100 | 100/100 | 15.6 / 18.5 / 23.3 ms | 15.8 / 18.6 / 23.5 ms |

**E4 passes the M1 criterion (≥ 99/100, p95 < 100 ms) from a background agent app.** ADR-0007 is confirmed.

## Engine notes (M2, 2026-12-01)

- **Locked screen degrades AX.** With the screen locked (`CGSSessionScreenIsLocked = 1`), `AXWindows` of
  Warp, VS Code, Chrome and FixtureApp returned one element per window whose role read as `AXApplication`
  (title = app name, no frame, no subrole, no `CGWindowID`); Finder returned only its Desktop scroll area;
  `AXIsProcessTrusted()` stayed `true` and no AX error was reported. CGWindowList still listed the real
  windows. The engine therefore skips reconciliation while locked (`ScreenSession.isLocked`) and reconciles on
  `com.apple.screenIsUnlocked`; the classifier also excludes non-`AXWindow` roles, so placeholders are never
  reported as windows. The integration suite skips itself while the screen is locked.
- **`NSWorkspace.runningApplications` / notifications** are only fresh when the main run loop runs. The
  engine uses a process-exit `DispatchSource` per app as the authoritative termination signal (no run loop
  needed) and NSWorkspace for launch/activation.
- Engine architecture and behavior contract: [docs/agents/window-platform.md](../agents/window-platform.md).
