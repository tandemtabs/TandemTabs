# Known Limitations

What TandemTabs can't do, or does only partly, and why. The list is seeded from PROJECT_PLAN §2
(expected capabilities), §12 (risks), and §14 (out of scope). Entries marked *hypothesis* haven't been
verified yet by the M1 spike (E1–E12) or QA. Update each one with evidence (spike result, QA test ID,
or issue) as it's confirmed, fixed, or disproved.

A bug classified **Unsupported** (QA_TEST_PLAN §4) must be listed here.
App-specific limitations belong in [COMPATIBILITY.md](COMPATIBILITY.md) and are linked from here.

Owner: Tech Lead (PROJECT_PLAN §7). QA proposes entries.

## 1. Platform limitations (macOS)

| # | Limitation | Why | User-visible effect | Status / evidence |
|---|---|---|---|---|
| L-01 | **No real embedding.** Other apps' windows can't be put inside a TandemTabs window | No public API to reparent another process's window | Tabs are coordinated real windows (the "container illusion"), not one window | By design (ADR-0001) |
| L-02 | **Can't hide a single window of another app** | No public API. Only minimize (animated) or hiding the whole app | Inactive tabs are hidden by *occlusion* behind the active one. They can peek out if an app refuses the group size, and they show up in Mission Control and App Exposé | Confirmed: no per-window hide API found. Hiding the whole app works (`NSRunningApplication.hide`) but its return value is unreliable; occlusion z-order verified 100/100 (E5, [research doc](research/macos-window-apis.md)). Visual check pending owner; SW-06, ENV-03 |
| L-03 | **Groups are Space-local** | No public API to read or set a window's Space | A member moved to another Space leaves the group's coordination. Cross-Space groups aren't supported | Out of scope; ENV-01, ENV-02 |
| L-04 | **Fullscreen windows can't be grouped** | A fullscreen window lives in its own Space | Fullscreen windows aren't offered. A member that enters fullscreen leaves the group | Out of scope; DIS-05, EXT-08 |
| L-05 | **Focus switching may be refused by macOS** | Cooperative app activation (macOS 14+) can ignore `activate()` from a background app | TandemTabs uses an AX fallback. If that fails too, it reports the failure and doesn't pretend | Not observed on macOS 15.7: `activate()` from the background, never-active `LSUIElement` agent was honored 80/80 (E4). It still can't target a non-main window, so the AX path stays primary (ADR-0007). AX path from the agent app pending owner grant; [research doc](research/macos-window-apis.md); SW-04, EXT-11 |
| L-06 | **Raising a window is per-app** | `kAXRaiseAction` orders within the app's own windows unless the app is also activated | Switching tabs also activates the target app (its other windows come forward too) | Confirmed (E5 round 2): another TextEdit window rose between the stacked pair after an AX switch; [research doc](research/macos-window-apis.md) |
| L-07 | **Tab bar ordering relative to foreign windows is one-shot** | `order(.above, relativeTo:)` works (no AX needed), but any later raise of the member window puts it above the bar | TandemTabs re-stacks the bar after every member raise. A raise it has no trigger for (e.g. an app raising its own window) can briefly hide the bar under the member until the next trigger. Fallback: float the bar while the member's app is active | Measured (E6): re-stack strategy 491/520 samples correct, float-while-active 519/520; [research doc](research/macos-window-apis.md) |
| L-08 | **Event delivery isn't guaranteed** | AX notifications are async and may be coalesced or dropped | Short visual lag. TandemTabs reconciles on activation, wake, display change, and Space change | By design; GEO-02 |
| L-09 | **Minimize fallback is slow and visible** | `kAXMinimized` animates to the Dock | Used only for apps that refuse the group size | By design |
| L-10 | **Accessibility permission is required**; Screen Recording isn't used | AX is the only public control path | Without the grant, TandemTabs can't do anything. Window titles come from AX, not from screen capture | By design; ONB-01 |
| L-11 | **Not available on the Mac App Store** | The App Sandbox forbids controlling other apps through AX | Distributed directly (Developer ID + notarization) | ADR-0003 |
| L-12 | **Uses one private API** (`_AXUIElementGetWindow`) | Needed for stable window identity | A future macOS may break it. A public fallback (pid + frame + z-order matching) is less reliable with identical windows | ADR-0002 |

## 2. App-dependent limitations

| # | Limitation | Why | Effect | Status / evidence |
|---|---|---|---|---|
| L-20 | **Apps enforce min, max, or fixed sizes** | The app rejects `kAXSize` values outside its limits | The group frame may be clamped to the largest member minimum, or that app's window is minimized while inactive. The UI names the app | Hypothesis; E3, GEO-04, GEO-05 |
| L-21 | **Electron and Chromium AX quirks** | AX tree off until `AXManualAccessibility`/`AXEnhancedUserInterface` is set; frame changes may animate or fail with the flag on | Possible slower or animated moves for VS Code, Slack, Chrome, etc. | Hypothesis; E10, DIS-04 |
| L-22 | **Native tabs (Finder, Terminal, Safari)** | The AX window represents the *visible* native tab | A grouped window is really *one native tab*: each native tab is its own window, and only the selected one is listed by AX. When you switch native tabs, the grouped one is hidden and the newly shown tab isn't part of the group. You can't group a whole tabbed window as one unit | Measured for Finder and Terminal (E9, [research doc](research/macos-window-apis.md)); Safari untested; NAT-01 |
| L-23 | **Title churn** (browsers, terminals, media apps) | Titles change constantly | Tab titles update (debounced). Restoring after a restart relies more on frame and index hints | Hypothesis; EXT-05 |
| L-24 | **Identical window titles** | Titles can't tell the windows apart | After a restart or app relaunch, matching may be **ambiguous** and TandemTabs asks the user rather than guessing | By design (§5.4); EXT-06, PER-03 |
| L-25 | **Hung apps** | AX calls block until a timeout | A hung app's tab shows "not responding" and its window stops following the group until it recovers. Each call waits up to ~0.25 s | Timeout verified (E11): 251–275 ms, error `kAXErrorCannotComplete` (-25204), same for `kill -STOP`. M2 engine: reads fail fast, so one operation costs ~one timeout; `.appUnresponsive` is emitted once per episode, and discovery returns the app's last known windows; [research doc](research/macos-window-apis.md); EXT-09 |
| L-26 | **Closing a window can be blocked by the app** | Save prompts, or apps that ignore the close button | "Close Window" may leave the window open. The tab stays until the window is actually gone | By design; TAB-05 |
| L-27 | **Apps without AX windows** (some games, some Java or cross-platform toolkits) | No or partial AX tree | They can't be discovered or grouped | Unknown; see COMPATIBILITY.md |

## 3. Environment and interop

| # | Limitation | Effect | Status / evidence |
|---|---|---|---|
| L-30 | Other window managers (Rectangle, AeroSpace, Magnet, yabai) and macOS 15+ tiling may fight over frames | Possible jitter. TandemTabs treats their moves as user moves. Running them together isn't recommended | Risk §12; ENV-10 |
| L-31 | Stage Manager | Behavior unknown. Possibly unsupported | Not tested (needs owner manual test, steps in the research doc's "E12: owner manual tests"); ENV-09 |
| L-37 | Minimized windows and windows of hidden apps | Discovery must not filter by `AXStandardWindow`: macOS reports these windows with subrole `AXDialog`. Focusing such a member de-minimizes it or unhides its app | Measured (E12 partial, research doc) |
| L-38 | Screen locked | While the screen is locked, AX returns placeholder elements (role `AXApplication`, no frame/title) for every app's `AXWindows`. The engine keeps the last known state while locked and reconciles on unlock (`com.apple.screenIsUnlocked`) and wake. Changes made while locked show up after unlock | Measured 2026-12-01 on macOS 15.7 (M2 engine work, `ScreenSession`) |
| L-32 | Display unplugged or rearranged | Windows are re-coordinated after macOS relocates them. There's brief incorrect placement | ENV-04, ENV-05 |
| L-33 | Sleep, wake, and screen lock | State is reconciled on wake. There's a brief stale tab bar position | ENV-07, ENV-08 |
| L-34 | Mission Control and Exposé show every stacked member separately | Cosmetic | ENV-03 |
| L-35 | TandemTabs crash | Frames are persisted (debounced ~500 ms). The last half-second of changes may be lost | PER-04 |
| L-36 | Debug builds that are ad-hoc signed lose the Accessibility grant on every rebuild | Dev-only. Sign with a stable Apple Development identity | PROJECT_PLAN §6.3; ONB-05 |

## 4. Out of scope for the MVP (PROJECT_PLAN §14)

Not planned for the MVP. Reports asking for these are closed as **Unsupported** or turned into feature requests:

- Literal embedding of other apps' windows (L-01)
- Guaranteed support for every app
- Grouping fullscreen windows (L-04)
- Cross-Space groups (L-03)
- Live previews or thumbnails of inactive tabs (they would need Screen Recording)
- Cloud sync of groups
- Collaboration or sharing
- Plugins
- Mac App Store distribution (L-11)
- Moving windows between Spaces (private APIs only)
- Adding a window by dragging its title bar onto a tab bar (planned for v1.1)
