# Agent brief: Window Platform

Role 1 in PROJECT_PLAN §7. Owns everything that talks to other apps' windows.

## Owns
- `Packages/TandemKit/Sources/WindowEngine` (AX, discovery, later the `AppSession` actors, observers, echo suppression)
- `Packages/TandemKit/Sources/PrivateBridge` (the only place private symbols may appear)
- `Packages/TandemKit/Tests/WindowEngineTests`
- `Spikes/WindowSpike` (`tt-spike` CLI, M1 throwaway)
- `docs/research/macos-window-apis.md` (capability matrix and experiment results)

## Does not own
- `TandemCore` contracts (Tech Lead; changes need an ADR). Implement `WindowManaging`, do not change it.
- `docs/STATUS.md` (the lead appends reports).

## Read first
`CLAUDE.md`, `docs/PROJECT_PLAN.md` §2, §3, §5, §9, `docs/decisions/0002-private-axuielementgetwindow.md`,
`docs/research/macos-window-apis.md`.

## Current state (M2 engine, PR `feat/window-engine`)
- M1 helpers stay: `AXElement`, `AXFailure`, `AccessibilityPermission`, `CGWindowList` + `CGWindowMatcher`,
  `AXWindowInspector` (spike-grade, used by `tt-spike`), `PrivateBridge.windowID(for:)`.
- The production engine lives in `Sources/WindowEngine/Engine/` (architecture below).
- Unit tests: `Tests/WindowEngineTests/EngineLogicTests.swift`. Integration tests against FixtureApp:
  `IntegrationTests/` (separate SwiftPM package, needs Accessibility, never in CI):
  `IntegrationTests/run.sh`. The suite skips itself while the screen is locked.

## Engine architecture (M2)

```
NSWorkspace (launch/terminate/activate/wake/Space)   process-exit DispatchSource   screen params / unlock
                         │                                    │                          │
                         └───────────── Signal stream (ordered) ──────────────────────────┘
                                                │
                               AXWindowEngine (actor, WindowManaging)
                        routes by pid · permission monitor · reconcile triggers
                                                │
              ┌─────────────────────────────────┼──────────────────────────────┐
         AppSession (actor, own serial queue = custom executor) …one per regular app
           app AXElement (0.25 s timeout) · WindowRegistry (CFEqual → token) · EchoSuppressor
           AXObserverBridge: AXObserver on a dedicated CFRunLoop thread → AsyncStream → session
                                                │
                                   EventSink (one AsyncStream<WindowEvent>)
```

| File | Role |
|---|---|
| `AXWindowEngine.swift` | Public actor. `start()`/`stop()`, `discoverWindows` (sessions reconciled concurrently in a task group; a hung app returns its last known windows), operation routing, lifecycle signals, permission monitoring (`AXIsProcessTrusted` on activation, on AX `apiDisabled`, and every 2 s while untrusted) |
| `AppSession.swift` | Per-app actor on its own `DispatchSerialQueue` executor, so blocking AX IPC never runs on the main thread or the cooperative pool. Owns the app element, the observer, tracked windows, echo state, responsiveness. Implements reconcile, notification handling and all operations |
| `AXObserverBridge.swift` | `AXObserver` + `RunLoopThread` (one thread per app). Callbacks only yield into an `AsyncStream`; the session consumes it in order |
| `WindowStateReader.swift` | Fail-fast attribute reads: the first timeout / invalid element / `apiDisabled` aborts, so a hung app costs one 0.25 s timeout per operation, not one per attribute |
| `WindowClassifier.swift` | ADR-0009 classification (state before subrole; Finder desktop and `AXApplication` placeholders excluded). State-masked windows are reported with subrole `AXStandardWindow` |
| `WindowRegistry.swift` | `TokenAllocator` (session-wide, monotonic, never reused), `WindowRegistry` (element ↔ token), `WindowChangeMapper` (AX notification → meaning, descriptor diff → `WindowChangeKind`) |
| `EchoSuppressor.swift` | Expected frames + 250 ms deadline per window. Moved compares origins, resized compares sizes (±1 pt), so intermediate size→position→size frames also match. Not consumed on match; expires |
| `FrameMath.swift` | ADR-0007 tolerance, write plan (skip unchanged parts; same display: position → size; other display or unknown: size → position → size), display geometry via `CGDisplayBounds` (no AppKit), park geometry |
| `EventSink.swift` | Single continuation; tracks the active pid so `.focused` is only reported for the frontmost app, deduped |
| `ScreenSession.swift` | Lock detection; reconciliation is skipped while locked |

### Behavior contract details
- **Events.** `appeared` when a groupable window is first seen (discovery, `kAXWindowCreated` with retries at
  100/300/1000 ms because new windows report `AXUnknown` briefly, reconciliation, or as a focused window).
  `disappeared` only when the element answers `kAXErrorInvalidUIElement`. When an app terminates the engine
  emits **only** `appTerminated(pid)`, which stands for all of that app's windows (coordinator contract).
  The first successful `discoverWindows()` is followed by `.focused(front window or nil)` (startup state). A tracked window missing from `AXWindows` with a valid
  element is a hidden native tab and stays tracked silently. `changed` for user/app changes only; engine-initiated
  frame and minimize changes are swallowed. `appUnresponsive` once per episode (first timeout).
- **Reconciliation** (re-read + diff against the last descriptor) runs on discovery, app activation (plus focus
  re-read at +50/+150 ms, E6), app launch (+0.3/1/3 s), wake, Space change, screen-parameter change, unlock,
  and permission grant.
- **setFrame.** Capability check → EUI off if on → planned writes (errors other than timeout/gone/permission are
  ignored, E10) → read back, polling up to 120 ms → ±1 pt = success, else `.rejected(actual)` (or `.unsupported`
  if a write said so). EUI is restored. Target and actual frames are registered as echoes.
- **focus.** `AXFrontmost` + `AXMain` + `AXRaise`; confirmed when the system-wide focused app is the pid and its
  `AXFocusedWindow` is the element (polled 400 ms). Fallback: `NSRunningApplication.activate` + raise, 400 ms
  more. Not confirmed → `.axFailure(code: kAXErrorFailure, "focus not confirmed …")`.
- **setVisibility.** occlusion: no-op (validity check only). park: bottom-right corner of the window's display
  with a 1 pt sliver, verified with `FrameMath.isParked`, `.visible` restores the remembered frame through
  `setFrame`. minimize: `AXMinimized` + poll (≤ 1.5 s, animation is async). hideApp: only with exactly one
  window in `AXWindows`; `AXHidden` on the app, fallback `NSRunningApplication.hide/unhide`, verified by read.
- **close.** Presses `AXCloseButton`. Success means the press was delivered (save prompts may keep the window).

### Proposed TandemCore changes (need the Tech Lead + ADR)
- `WindowChangeKind.hiddenNativeTab` / `.shownNativeTab` so the UI can dim tabs per ADR-0009 §2 (today it is silent).
- `WindowEvent.appResponsive(pid_t)` to clear the "not responding" state (today: the next successful change).
- `WindowEngineError.focusNotConfirmed(WindowIdentifier)` instead of the generic `.axFailure`.

## Rules specific to this role
- Every OS mutation is verified by reading back. AX error codes lie in both directions (see research doc, E10).
- AX calls are blocking IPC: never on the main actor in product code; always set a messaging timeout.
- Never close or quit user windows/apps during experiments; restore every frame you change
  (`tt-spike frame ... --restore`), and restore any `AXEnhancedUserInterface` you flip.

## Running the spike
```sh
swift build --package-path Spikes/WindowSpike
Spikes/WindowSpike/.build/debug/tt-spike trust
```
If it prints `AX trusted: false`, grant Accessibility to the app that hosts the shell (Terminal,
iTerm or VS Code) in System Settings → Privacy & Security → Accessibility, then **restart that app**.
`tt-spike trust --prompt` triggers the system dialog. `tccutil reset Accessibility <bundle-id>`
clears a stuck grant.
