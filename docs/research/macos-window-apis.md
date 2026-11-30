# macOS window APIs: spike findings (M1)

Owner: Window Platform. Source of the measurements: `Spikes/WindowSpike` (`tt-spike`).
This is a partial M1 report: E1–E5 and E10 have first measurements; the rest are not yet measured.

## Environment

| Item | Value |
|---|---|
| macOS | 15.7.5 (24G624), Apple Silicon, one 1440×900 display, Dock visible |
| Toolchain | Xcode 26.3, Swift 6.2.4 |
| Host process | `tt-spike` (unsigned CLI) launched from VS Code's integrated terminal. AX trust is inherited from VS Code, which has the Accessibility grant |
| Apps | Finder 15.5, TextEdit 1.20, Terminal 2.14, Google Chrome 158.0.8127.38, VS Code 1.146.0, Warp 0.2026.11.18, System Settings |
| Date | 2026-11-30 |

Not tested yet: Safari, Slack, macOS 14, macOS 26, multi-display, Stage Manager.

## Method

```sh
swift build --package-path Spikes/WindowSpike
S=Spikes/WindowSpike/.build/debug/tt-spike
$S trust                                    # AX trust + PrivateBridge status
$S list                                     # E1/E2
$S frame <pid> <idx> <x> <y> <w> <h> --restore [--eui-off]    # E3/E10
$S eui <pid> [on|off]                       # E10 helper (always set it back afterwards)
$S switch <pid:idx> <pid:idx> --method activate|ax|both --count 100 --delay 100 [--stack]  # E4/E5
```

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

**What is not measured:** whether *keystrokes* go to the target (E4's real criterion). AX focus
is a strong proxy but not proof. That needs the FixtureApp (records key events) in M2.

## Capability matrix (PROJECT_PLAN §2, with measurements)

| Capability | Public API path | Expected | Measured (macOS 15.7) |
|---|---|---|---|
| List an app's windows | `kAXWindowsAttribute` | ✅ | ✅ All visible windows of Finder, TextEdit, Terminal, Chrome, VS Code, Warp, System Settings found. Per-app snapshot 16–50 ms, all apps ~200–330 ms (sequential). Finder also returns the **Desktop as an `AXScrollArea`** in `AXWindows`; it has no `CGWindowID`. Filter on role `AXWindow` + subrole `AXStandardWindow`. No `AXManualAccessibility` needed for Chrome 158 or VS Code 1.146 |
| Window title | `kAXTitleAttribute` | ✅ | ✅ Works without Screen Recording for every app tested. Churn not yet measured |
| Read/set position and size | `kAXPosition/SizeAttribute` | ✅ mostly | ✅ with caveats: Terminal snaps size to its character grid (700×450 → 703×455); TextEdit enforces a min size (20×20 → 101×42); the system clamps height to the visible frame, so a window the user had at 1440×799 came back as 1440×798 (cannot be restored exactly through AX). Set calls take 0.1–51 ms each (Chrome slowest). No animation seen with `AXEnhancedUserInterface` off. **With it on, position sets are silently ignored** (see E10) |
| Raise a window | `kAXRaiseAction` | ✅ | ✅ Combined with `AXFrontmost` + `AXMain` it selects a specific non-main window of the app 20/20 |
| Activate an app | `NSRunningApplication.activate` | ⚠️ | ⚠️ Worked 100/100 from the CLI host, but it only activates the app: when the target window is **not** the app's main window, focus lands on the wrong window (10/20 failures). Cooperative activation not yet tested from a real background `LSUIElement` agent |
| Hide **one** window | — | ❌ | Not yet measured (no public API expected) |
| Hide an entire app | `NSRunningApplication.hide()` | ✅ | Not yet measured |
| Minimize/restore | `kAXMinimizedAttribute` | ✅ | Settable on every standard window tested (capability only; not exercised) |
| Close a window | press `kAXCloseButtonAttribute` | ✅ | Close button present on every standard window tested (capability only; not exercised) |
| Window ↔ `CGWindowID` | `_AXUIElementGetWindow` (private) | ⚠️ | ✅ Symbol resolves via `dlsym(RTLD_DEFAULT)`; returned an ID for every `AXWindow` (8/8 at peak) and every ID existed in CGWindowList with the same pid. Public pid+frame matcher agreed 8/8 (100%), but no same-frame collisions were in the set; stacked windows (E5) are exactly the case the public matcher cannot resolve |
| Order *our* panel relative to a foreign window | `NSWindow.order(_:relativeTo:)` | ❓ | Not yet measured (E6) |
| Detect move/resize/close/focus | `AXObserver` | ✅ | Not yet measured (E8) |
| Which Space a window is on | — | ❌ | Not yet measured. `list` marks windows not in the on-screen CG list as `screen=off` |
| Move a window between Spaces | — | ❌ | Out of scope |
| Fullscreen windows | `AXFullScreen` (read) | ⚠️ | Attribute readable (all tested windows `false`); a fullscreen window not yet tested |
| Native window tabs | — | ⚠️ | Not yet measured (E9) |

## Experiments

| ID | Status | Result |
|---|---|---|
| E1 Enumerate windows | **Pass (partial set)** | All standard windows of 7 running apps found; Finder Desktop correctly excluded by role/subrole filter. Safari and Slack not installed/running; sheets and panels not present in the test set |
| E2 AX ↔ CGWindowID | **Pass (partial set)** | Private: 100% (8/8 windows got an ID; all valid). Public matcher: 100% agreement (8/8) but the set had no same-frame windows. Known weakness: two windows of one app with identical frames → `.ambiguous`, by design |
| E3 Read/set frame | **Pass** for Finder, TextEdit, Terminal, Chrome, VS Code, Warp | Min-size rejection detected (TextEdit 20×20 → 101×42); grid snapping detected (Terminal). One transient: Warp's frame read returned an error/nil ~270 ms after a resize, not reproduced on a second run |
| E4 Focus switching | **Pass on AX focus; keystroke check pending** | `ax`: 100/100, p50 13.8 ms, p95 21.9 ms, max 60.5 ms (Terminal ↔ TextEdit non-main window, stacked). `both`: 100/100, p50 17.7, p95 25.4, max 79.6. `activate` (main-window target): 100/100, p50 13.9, p95 22.4, max 36.6. `activate` (non-main target): 10/20. Cross-app `ax` Finder ↔ Chrome 20/20 p95 46.4 ms; Finder ↔ VS Code 20/20 p95 31.1 ms. All p95 < 100 ms budget |
| E5 Occlusion (stacked toggle) | **Pass (z-order); visual flash not judged** | Terminal + TextEdit at the same frame, 100 toggles per method: z-order correct 100/100 for `ax`, `both` and `activate`. Time to correct z-order p50 23.7–27.9 ms, p95 31.7–39.2 ms, max 47–81 ms. No third window between the pair at the end. A human has not yet watched for flashes |
| E6 Panel ordering vs. foreign window | Not yet measured | |
| E7 Group drag (3 windows) | Not yet measured | E3 set timings suggest 1–25 ms per window, Chrome up to ~70 ms for a full size/pos/size cycle |
| E8 Title-bar drag → follow | Not yet measured | |
| E9 Native tabs | Not yet measured | |
| E10 Electron/Chrome AX flags | **Measured (simulated)** | `AXEnhancedUserInterface` was `false` in every app (no assistive tech running). Forcing it on (TextEdit, Terminal, Chrome): size applies, **position is silently ignored** (no error, window stays put; a Chrome "restore" landed at the wrong origin). With `--eui-off` the move works. Setting the attribute **returns `kAXErrorNotImplemented` (-25208) but does apply** (verified by read-back), so the engine must verify by reading, not by error code |
| E11 Hung app | Not yet measured | |
| E12 Spaces / multi-display / fullscreen / Stage Manager / tiling | Not yet measured | The 1pt height clamp in E3 is likely related to Sequoia's fill/tiling layout |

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

## Caveats on these numbers

- The host was a CLI child of VS Code, not the `LSUIElement` agent app. macOS 14+ cooperative
  activation rules depend on the caller; **E4 must be re-run from the real app** before the M1 gate.
- The user was using the machine during the runs (some failures in the non-main `activate` run
  report Chrome as focused).
- n = 100 per method, one machine, one display.
