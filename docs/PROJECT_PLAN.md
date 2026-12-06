# TandemTabs — Project Plan (v2)

> Native macOS app that groups windows from different applications into one
> tabbed workspace. Revised from the original v1 plan; see §0 for what changed and why.

---

## 0. Review summary: what changed from v1

The v1 plan was strong on process and API discipline. Its main gaps were in
the technical approach to the container illusion, and those gaps would have
surfaced late. The changes:

| # | v1 gap | v2 change |
|---|--------|-----------|
| 1 | "Hide inactive windows" is treated as a single open question | macOS has **no public API to hide one window of another app** (only minimize, or hide the *whole* app). v2 makes the visibility strategy pluggable and names the default: **stacked occlusion** (all tabs share one frame, raise the selected one), with corner-parking and minimize as fallbacks (§3.2) |
| 2 | Tab bar is a plain `NSWindow` | Clicking a normal window activates TandemTabs and **steals focus** from the managed app. The tab bar must be a **non-activating `NSPanel`** (§3.3) |
| 3 | No mention of AX ↔ CGWindow mapping | Mapping an `AXUIElement` to a `CGWindowID` needs the private `_AXUIElementGetWindow`, which nearly every macOS window manager uses. v2 makes this an explicit early ADR instead of a surprise (§3.5) |
| 4 | Focus switching is assumed to work | macOS 14+ uses **cooperative app activation**, so a background app's `activate()` can be ignored. The spike has to prove an AX-based focus path (`kAXRaiseAction` + `kAXFrontmostAttribute`) (§9, E4) |
| 5 | Screen Recording permission is "if needed" | Other apps' window **titles from `CGWindowList` require Screen Recording**, but AX titles don't. v2 targets the MVP to need **only Accessibility** |
| 6 | Mac App Store left open until Milestone 6 | Controlling other apps via AX isn't possible from the App Sandbox, so the **Mac App Store is effectively ruled out**. v2 decides on Developer ID + notarization on day 1 (§13) |
| 7 | No threading model | AX calls are synchronous IPC and **block when an app hangs**. v2 specifies per-app actors, messaging timeouts, and observer run loops under Swift 6 strict concurrency (§3.4) |
| 8 | No feedback-loop handling | Our own `setFrame` fires `kAXMoved/Resized` notifications, which would re-trigger the sync. v2 adds an echo-suppression rule (§3.4) |
| 9 | The way a user creates a group isn't defined | v2 defines the interaction model (§4) |
| 10 | `WindowReference.processID` is persisted | A PID is meaningless after relaunch. v2 separates **persisted intent** (`GroupTab` + `WindowReference`) from **runtime binding** (`TabBinding`) and adds a scored re-resolution algorithm (§5) |
| 11 | SQLite / SwiftData | That's overkill for a few KB of data. v2 uses **versioned Codable JSON** in Application Support (§5.3) |
| 12 | Single Xcode project, six agents editing it | `.pbxproj` merge conflicts would cripple parallel agents. v2 puts code in a **local Swift package** with an XcodeGen-generated app shell (§6) |
| 13 | Six agents start at once | Research and Window Engine are **merged** into one "Window Platform" role (the same deep knowledge, so a handoff would lose context), and agents are activated in phases (§7) |
| 14 | Exit gates are qualitative ("short demo") | Every spike experiment has measurable pass/fail criteria and there are explicit performance budgets (§9, §11) |
| 15 | Integration tests depend on Chrome, Slack, etc. | v2 adds a **controllable fixture app** for deterministic integration tests. Real apps are used only for the compatibility matrix (§10) |
| 16 | No risk register or dev-environment notes | Both added (§12, §6.3). This includes the TCC permission reset caused by ad-hoc signing |

---

## 1. Objective

TandemTabs makes separate native windows from apps such as Finder, Chrome,
Terminal, VS Code, Safari, and Slack **appear and behave** as one tabbed
container. It does this by coordinating the geometry, ordering, and focus of
real windows next to a TandemTabs-owned tab bar.

**Architectural constraint:** there is no public API to embed another
process's window inside our `NSWindow`. Literal embedding stays out of scope
unless it's proven. We never show screenshots or remote-desktop streams.

### Product principles
- Native macOS look, feel, and keyboard behavior.
- Low overhead: idle CPU close to zero, and event-driven with no polling.
- Real, fully interactive application windows.
- Public APIs first. Any private API sits behind a replaceable adapter, is recorded in an ADR, and has a public fallback.
- Honest UI. TandemTabs never claims a window is grouped, moved, or focused when the OS operation failed.
- Degrade gracefully per app and per macOS version.

### Technology choices

| Area | Choice | Notes |
|------|--------|-------|
| Language | Swift 6 (strict concurrency) | Toolchain: Xcode 26.x / Swift 6.2 |
| UI | AppKit for windows and panels; SwiftUI inside panels where it helps | The tab bar needs `NSPanel` control |
| Window control | Accessibility (`AXUIElement`, `AXObserver`) | Primary engine |
| Window enumeration | AX per app; `CGWindowListCopyWindowInfo` for z-order and on-screen checks only | Avoid CG titles, which need Screen Recording |
| App/process info | `NSWorkspace`, `NSRunningApplication` | Launch and terminate notifications |
| Global shortcuts | Carbon `RegisterEventHotKey` | No extra permission; avoid event taps, which need Input Monitoring |
| Persistence | Versioned Codable JSON | `~/Library/Application Support/TandemTabs/` |
| Project generation | XcodeGen (`project.yml`) | Avoids `.pbxproj` conflicts |
| Tests | Swift Testing + XCTest (UI/integration) | Fake engine for unit tests |
| App type | Menu-bar agent (`LSUIElement = YES`) | No Dock icon; a Dock icon can be a later setting |
| Minimum OS | **macOS 14** (to validate); test on 15 and the current release | The dev machine runs 15.7 |

---

## 2. Expected capability matrix (hypotheses to be verified by the spike)

| Capability | Public API path | Expected | Known caveats |
|---|---|---|---|
| List an app's windows | `kAXWindowsAttribute` on the app element | ✅ | Electron/Chrome may need `AXManualAccessibility` / `AXEnhancedUserInterface` set |
| Window title | `kAXTitleAttribute` | ✅ | Browsers change titles constantly |
| Read/set position and size | `kAXPosition/SizeAttribute` | ✅ mostly | Apps enforce min/max sizes; some windows are fixed-size. With `AXEnhancedUserInterface` on, frame changes animate or fail, so toggle it off during moves (known Rectangle workaround) |
| Raise a window | `kAXRaiseAction` | ✅ | Only within its app's z-order unless the app is also activated |
| Activate an app | `NSRunningApplication.activate` | ⚠️ | Cooperative activation on macOS 14+ may ignore requests from a background app. Fallback: set `kAXFrontmostAttribute` on the app element |
| Hide **one** window | — | ❌ | No public API. Options: occlusion, minimize (animates to Dock), corner-park |
| Hide an entire app | `NSRunningApplication.hide()` | ✅ | Affects all of the app's windows |
| Minimize/restore | `kAXMinimizedAttribute` | ✅ | Slow and visible animation |
| Close a window | press `kAXCloseButtonAttribute` | ✅ | The app may prompt ("Save changes?") |
| Window ↔ `CGWindowID` | `_AXUIElementGetWindow` (private) | ⚠️ | Public fallback: match by pid + frame + z-order |
| Order *our* panel relative to a foreign window | `NSWindow.order(_:relativeTo:)` with a foreign window number | ❓ | **Spike E6.** If it fails, show the bar only while the group is frontmost |
| Detect move/resize/close/focus | `AXObserver` notifications | ✅ | Notifications are asynchronous and sometimes coalesced or dropped. Reconcile periodically on the relevant triggers |
| Which Space a window is on | — | ❌ | No public API. Treat groups as Space-local |
| Move a window between Spaces | — | ❌ | Private only. Out of scope |
| Fullscreen windows | `AXFullScreen` attribute (read) | ⚠️ | Out of scope for grouping; detect and exclude |
| Native window tabs (Finder, Terminal, Safari) | — | ⚠️ | An AX window is the *visible tab's* window. Spike E9 |

---

## 3. Core architecture

### 3.1 The container illusion

```
 ┌─────────────────────────────────────────────┐  ← TandemTabs tab bar (NSPanel, non-activating)
 │ [◉ Chrome — Docs] [ Terminal ] [ VS Code ] + │     pinned to the group frame's top edge
 ├─────────────────────────────────────────────┤
 │                                             │  ← The selected app's REAL window,
 │        frontmost managed window             │     sized to the group content rect
 │                                             │
 │  (the other tabs' windows sit directly      │  ← Inactive windows share the same frame
 │   behind, same frame → fully occluded)      │     and are hidden by occlusion
 └─────────────────────────────────────────────┘
```

**Group frame** = tab bar rect + content rect. Every member window is kept at
the content rect, which the user owns. Switching a tab works like this:
1. Sync the frame of the incoming window *before* raising it. This prevents a size flash.
2. Raise the window and make its app frontmost (the AX path proven in E4).
3. Restack the tab bar above it.

### 3.2 Visibility strategies (pluggable `VisibilityStrategy`)

| Strategy | How | Pros | Cons | Use |
|---|---|---|---|---|
| **Occlusion** (default) | Same frame; raise the selected one | Instant, no animation, public API | Inactive windows peek out if an app refuses the size; they show in Mission Control | MVP default |
| **Park** | Move inactive windows to a screen corner, leaving only a sliver visible (AeroSpace's technique) | Fully out of the way | Stray sliver on screen; apps may "remember" the parked frame | Opt-in or per-app |
| **Minimize** | `kAXMinimized` | Truly hidden | Dock animation, slow | Fallback for windows that refuse resizing |
| **Hide app** | `NSRunningApplication.hide()` | Instant | Hides all of the app's windows | Only when the app has exactly one window and it's in this group |

### 3.3 Tab bar window
- An `NSPanel` with `.nonactivatingPanel`, `becomesKeyOnlyIfNeeded = true`, so clicking a tab never deactivates the managed app.
- Window level stays `.normal`. We never use `.floating`, because the bar would then sit above unrelated apps. Ordering depends on spike E6:
  - If ordering relative to a foreign window works, keep the bar just above the group's active window.
  - Otherwise, show the bar only while a member of the group is the focused window, and hide it the moment focus leaves the group.
- `collectionBehavior`: `.managed`, `.participatesInCycle` off, follows its Space.
- Dragging the tab bar drags the group, so we own the move and there's no lag. Dragging the app's own title bar makes the group follow through `kAXMovedNotification`, with some latency that the spike measures.

### 3.4 Engine runtime model (Swift 6 concurrency)
- **`AppSession` actor per running app.** It owns that app's `AXUIElement` and `AXObserver`. Its observer runs on a dedicated thread with its own `CFRunLoop`, so a hung app can't stall others or the UI.
- `AXUIElementSetMessagingTimeout` is set to about 0.25 s per app element. A timeout produces `WindowEngineError.timeout(app:)` and the app is marked "unresponsive" in the UI.
- **Echo suppression.** Each engine-initiated `setFrame` records `(windowID, targetFrame, deadline)`. Incoming moved/resized notifications that match a pending entry within tolerance are dropped. Anything else counts as a user-initiated change.
- **Reconciliation.** Re-read the group's windows on app activation, wake, display change, and Space change. AX notifications aren't guaranteed delivery.
- Engine output is an `AsyncStream<WindowEvent>`. The `GroupCoordinator` (on `@MainActor`) is the single consumer and the only writer of group state.

```
NSWorkspace / AXObserver callbacks
        │
   AppSession actors (per app) ──► WindowEngine (aggregates, assigns IDs)
        │                                │ AsyncStream<WindowEvent>
        ▼                                ▼
   AX IPC (timeouts)           GroupCoordinator (@MainActor, owns runtime bindings)
                                   │                    │
                            GroupStore (model +     TabBarController (UI)
                            JSON persistence)
```

### 3.5 Private API policy
- All private symbols live in the `PrivateBridge` target, loaded through `dlsym` behind a protocol, with a public fallback and a runtime kill-switch.
- **ADR-0002 (decide in Milestone 1):** whether to adopt `_AXUIElementGetWindow` for stable window identity. Recommendation: adopt it, behind the bridge. It is widely used, low-risk, and we're already outside the Mac App Store. The public fallback is pid + frame + z-order matching.
- SkyLight/CGS APIs (Spaces, window alpha, cross-process ordering) need a separate ADR. Each one must show a concrete requirement that public APIs can't meet.

---

## 4. Interaction model (MVP)

| Action | Gesture | Notes |
|---|---|---|
| Create a group | Global hotkey ⌃⌥T on the focused window, or menu bar → "New Group from Front Window" | The window becomes the first tab and the group frame comes from its frame |
| Add a window to a group | Global hotkey ⌃⌥A shows a picker of windows; or press "+" on the tab bar | v1.1: drag a window's title bar onto a tab bar, which needs drag detection through AX move events |
| Switch tabs | Click a tab; ⌃⌥←/→; ⌃⌥1…9 | Hotkeys go through Carbon, so no extra permission |
| Reorder | Drag a tab | |
| Detach | Drag a tab out of the bar, or context menu → "Detach" | The window gets back its pre-group frame (stored), offset by 30 pt |
| Remove from group | ✕ on the tab | **Never closes the window.** "Close Window" is a separate context-menu item, guarded by confirmation |
| Move/resize the group | Drag the tab bar, or resize the active window | Other members follow |
| Dissolve a group | Context menu → "Ungroup All" | Restores the original frames |

When a group member closes, or its app quits, its tab is removed with a subtle
notice, and the group's next tab comes forward without the bar blinking. After
a TandemTabs launch, apps get 30 s to reopen their windows; tabs of apps that
are still not running are then removed (ADR-0013).

---

## 5. Shared contracts (owned by the lead; changes need an ADR)

### 5.1 Runtime (WindowEngine)

```swift
/// Engine-assigned and valid for this TandemTabs session only.
public struct WindowIdentifier: Hashable, Sendable {
    public let pid: pid_t
    public let token: UInt64            // monotonic, never reused in-session
    public let cgWindowID: CGWindowID?  // present only if the PrivateBridge is enabled
}

public struct WindowCapabilities: OptionSet, Sendable {
    public let rawValue: UInt8
    public static let move = Self(rawValue: 1 << 0)
    public static let resize = Self(rawValue: 1 << 1)
    public static let minimize = Self(rawValue: 1 << 2)
    public static let raise = Self(rawValue: 1 << 3)
    public static let close = Self(rawValue: 1 << 4)
}

public struct WindowDescriptor: Sendable, Equatable {
    public let id: WindowIdentifier
    public var bundleIdentifier: String?
    public var appName: String
    public var title: String
    public var frame: CGRect            // global coordinates, top-left origin (AX convention)
    public var role: String
    public var subrole: String?         // e.g. AXStandardWindow, AXDialog
    public var isMinimized: Bool
    public var isFullscreen: Bool
    public var capabilities: WindowCapabilities
}

public enum WindowEvent: Sendable {
    case appeared(WindowDescriptor)
    case disappeared(WindowIdentifier)
    case changed(WindowDescriptor, ChangeKind)   // moved, resized, titleChanged, minimized…
    case focused(WindowIdentifier?)
    case appLaunched(pid_t, bundleID: String?)
    case appTerminated(pid_t)
    case appUnresponsive(pid_t)
    case permissionChanged(granted: Bool)
}

public enum WindowEngineError: Error, Sendable {
    case permissionDenied
    case windowGone(WindowIdentifier)
    case unsupported(WindowIdentifier, operation: String)
    case timeout(pid_t)
    case rejected(WindowIdentifier, requested: CGRect, actual: CGRect)
}

public protocol WindowManaging: Sendable {
    var events: AsyncStream<WindowEvent> { get }
    func discoverWindows() async throws(WindowEngineError) -> [WindowDescriptor]
    func descriptor(for id: WindowIdentifier) async throws(WindowEngineError) -> WindowDescriptor?
    /// Returns the frame the app actually accepted, which may differ from the request.
    @discardableResult
    func setFrame(_ frame: CGRect, for id: WindowIdentifier) async throws(WindowEngineError) -> CGRect
    func focus(_ id: WindowIdentifier) async throws(WindowEngineError)
    func setVisibility(_ v: WindowVisibility, for id: WindowIdentifier,
                       strategy: VisibilityStrategyKind) async throws(WindowEngineError)
    func close(_ id: WindowIdentifier) async throws(WindowEngineError)
}
```

Two changes from v1: `setFrame` returns the **actual** frame, and the
protocol exposes an **event stream** in place of polling-style refresh.

### 5.2 Persisted intent (GroupManager), with no live handles

```swift
public struct Workspace: Identifiable, Codable, Sendable {
    public let id: UUID
    public var name: String
    public var groups: [WindowGroup]
}

public struct WindowGroup: Identifiable, Codable, Sendable {
    public let id: UUID
    public var name: String?
    public var tabs: [GroupTab]                 // order = display order
    public var activeTabID: GroupTab.ID?
    public var contentFrame: CGRect?       // last known; the display hint is in the next field
    public var displayHint: DisplayHint?   // screen localizedName + frame, for multi-monitor restore
}

public struct GroupTab: Identifiable, Codable, Sendable {
    public let id: UUID                    // stable tab identity, independent of the window
    public var reference: WindowReference
    public var preGroupFrame: CGRect?      // restored on detach or ungroup
}

public struct WindowReference: Codable, Sendable {
    public var bundleIdentifier: String
    public var appDisplayName: String
    public var lastKnownTitle: String
    public var lastKnownFrame: CGRect?
    public var subrole: String?
    public var windowIndexHint: Int?       // index within the app's window list at save time
    // No PID. PIDs are runtime-only.
}
```

**Runtime binding** is owned by `GroupCoordinator`, never persisted:
`[GroupTab.ID: BindingState]` where `BindingState = .bound(WindowIdentifier) | .searching | .disconnected | .ambiguous([WindowIdentifier])`.

### 5.3 Persistence
- A file `state.json` holding `{ "schemaVersion": N, "workspaces": [...] }`, written atomically after a debounce of about 500 ms.
- Migrations are pure functions `vN → vN+1` with fixture-based tests.
- A corrupt file is renamed to `state.corrupt-<timestamp>.json` and the app starts empty. It never crashes.

### 5.4 Re-resolution algorithm (after a restart or app relaunch)

For each unbound tab, candidates are the live windows with the same
`bundleIdentifier` that aren't already bound. Score each candidate:

| Signal | Points |
|---|---|
| Exact title match | +4 |
| Normalized/fuzzy title match (strip "— Edited", counters, app suffix) | +2 |
| Frame overlap ≥ 80% with `lastKnownFrame` | +2 |
| Same subrole | +1 |
| Same `windowIndexHint` | +1 |

Bind to the best candidate when its score is ≥ 4 and leads the runner-up by
at least 2. Otherwise mark the tab `.ambiguous` and let the user pick from a
list. **Never guess silently.** Windows are assigned globally in descending
score order, so two tabs never claim the same window.

---

## 6. Repository layout and tooling

```
TandemTabs/
├── project.yml                     # XcodeGen spec → TandemTabs.xcodeproj (gitignored)
├── App/                            # thin app shell: AppDelegate, menu bar, wiring
│   ├── TandemTabsApp.swift
│   ├── AppCoordinator.swift
│   ├── Info.plist                  # LSUIElement, NSAccessibilityUsageDescription
│   └── TandemTabs.entitlements     # sandbox OFF, hardened runtime ON
├── Packages/TandemKit/             # all logic lives here (SwiftPM)
│   ├── Package.swift
│   ├── Sources/
│   │   ├── TandemCore/             # models, protocols, errors (no AppKit)
│   │   ├── WindowEngine/           # AX, AppSession actors, discovery, observers
│   │   ├── PrivateBridge/          # dlsym-loaded private symbols + fallbacks
│   │   ├── GroupManager/           # GroupStore, GroupCoordinator, re-resolution
│   │   ├── Persistence/            # JSON store, migrations
│   │   ├── TandemUI/               # tab bar panel, tab views, onboarding
│   │   └── TandemTesting/          # FakeWindowEngine, scripted event replays
│   └── Tests/
│       ├── TandemCoreTests/
│       ├── GroupManagerTests/
│       ├── PersistenceTests/
│       └── WindowEngineTests/      # unit tests for parsing and echo suppression
├── Fixtures/FixtureApp/            # tiny AppKit app with scriptable windows (integration tests)
├── IntegrationTests/               # real-AX tests against FixtureApp (local only, not CI)
├── Spikes/                         # Milestone 1 throwaway experiments
└── docs/
    ├── PROJECT_PLAN.md             # this file
    ├── ARCHITECTURE.md
    ├── ROADMAP.md
    ├── QA_TEST_PLAN.md
    ├── KNOWN_LIMITATIONS.md
    ├── COMPATIBILITY.md            # app × macOS matrix
    ├── research/macos-window-apis.md
    ├── decisions/                  # ADR-0001-…md
    └── agents/                     # one brief per agent role
```

### 6.1 Dependency rule
`TandemCore` ← `WindowEngine`, `Persistence` ← `GroupManager` ← `TandemUI` ← `App`.
`TandemUI` depends on `TandemCore` protocols only, never on `WindowEngine`
concretely. That lets the UI run against `FakeWindowEngine` from day 1.

### 6.2 Conventions
- Swift 6 language mode with strict concurrency on in every target.
- `swift-format` config at the repo root; it is checked before every PR.
- Logging goes through `os.Logger` with subsystem `app.tandemtabs` and one category per module. Window titles are logged `.private` by default.

### 6.3 Development environment gotchas
- **Accessibility (TCC) grants are tied to the code signature.** Ad-hoc-signed debug builds lose the grant on every rebuild. Sign debug builds with a stable *Apple Development* identity. If a grant gets stuck, reset it with `tccutil reset Accessibility <bundle-id>`.
- Run the app from a fixed path, such as a DerivedData build product or `~/Applications/TandemTabs Dev.app`, and keep a separate bundle ID for dev and release.
- The App Sandbox must be **off**. Hardened Runtime is **on**, which notarization requires.

---

## 7. Team organization (agents)

The plan uses **five roles, activated in phases**. In Claude Code the lead is
the main session, and specialists run as subagents in **isolated git worktrees**.

| Role | Merged from v1 | Active from | Owns |
|---|---|---|---|
| **Agent 0 — Tech Lead** | Agent 0 | M0 | Contracts in `TandemCore`, ADRs, integration, `ARCHITECTURE.md`, `KNOWN_LIMITATIONS.md` |
| **Agent 1 — Window Platform** | Agents 1 + 2 | M1 | Spike → `WindowEngine` + `PrivateBridge`, research doc, capability matrix |
| **Agent 2 — UI/UX** | Agent 3 | M1 (mock data, after contracts land) | `TandemUI`, onboarding, menu bar |
| **Agent 3 — Groups & Persistence** | Agent 4 | M1 (after contracts land) | `GroupManager`, `Persistence`, re-resolution |
| **Agent 4 — QA & Compatibility** | Agent 5 | M1 (test plan); M2+ (tests) | `QA_TEST_PLAN.md`, `FixtureApp`, `IntegrationTests`, `COMPATIBILITY.md` |

**Why Agents 1 and 2 were merged:** the engine's design rests entirely on
the spike's findings: quirks, timings, and per-app behavior. A handoff
between two agents would lose that context, and that is exactly where the bugs live.

### Collaboration rules
1. The lead lands the `TandemCore` contracts (§5) and ADR-0001 (architecture) **before** any parallel work starts.
2. Agents work in separate worktrees and branches and open small PRs. Each PR includes tests, known limitations, and a manual verification procedure.
3. Any change to `TandemCore` requires the lead's review and an ADR entry if it changes behavior.
4. No private API outside `PrivateBridge`. Adding a symbol requires an ADR.
5. The UI and Groups agents use only `FakeWindowEngine` until the M2 exit gate.
6. Each agent writes a short report on completion: what was done, what was skipped, what failed, and its open questions.
7. Briefs live in `docs/agents/<role>.md`, so a fresh subagent can start cold.

---

## 8. Milestones

### M0 — Workspace setup (≈ 0.5 day, lead)
- `git init`, `.gitignore`, XcodeGen `project.yml`, a `TandemKit` package skeleton, and CI (build + unit tests on GitHub Actions macOS runners).
- ADR template; ADR-0001 (architecture, as §3); ADR-0003 (distribution: Developer ID).
- `CLAUDE.md` with build and test commands and the rules from §7.
- **Exit:** `xcodebuild` builds an empty menu-bar app and `swift test` passes.

### M1 — Feasibility spike (≈ 1 week, Window Platform; others start in parallel on mocks)
- Run experiments E1–E12 (§9) in `Spikes/`.
- Write `docs/research/macos-window-apis.md`, with the capability matrix filled in from §2.
- ADR-0002 (`_AXUIElementGetWindow` yes/no); ADR-0004 (default visibility strategy); ADR-0005 (tab bar ordering approach).
- **Exit gate (go/no-go):**
  - Screen recording of a demo: Chrome + Terminal grouped, the tabs switched 20 times, the group dragged and resized, and typing into each app after switching.
  - E1–E8 pass their criteria in §9 on macOS 15.
  - A written list of what flickers, what lags, and what can't be done.
  - **No product implementation of the engine starts before this review.**

### M2 — Window engine (≈ 2 weeks, Window Platform)
- `AppSession` actors, discovery, observers, echo suppression, timeouts, reconciliation.
- Permission monitoring (`AXIsProcessTrusted` checked on activation and on a slow timer while untrusted).
- Integration tests against `FixtureApp`.
- **Exit:** the FixtureApp scenario suite passes 10/10 runs in a row, and a Chrome + Terminal + Finder group switches repeatably.

### M3 — Container UI (≈ 2 weeks, UI; started in M1 on mocks)
- A non-activating tab bar panel; tabs with icon, title, and truncation; overflow scrolling; selection, reorder, detach, and close.
- Light and dark modes, VoiceOver labels, full keyboard navigation, Reduce Motion respected.
- Onboarding: why Accessibility is needed, a deep link to System Settings, and a live check of the grant.
- **Exit:** every interaction in §4 works on the fake engine, then on the real engine.

### M4 — Groups & persistence (≈ 1.5 weeks, Groups; started in M1)
- `GroupStore` operations, the JSON store with migrations, the re-resolution algorithm (§5.4), and the ambiguity UI hook.
- **Exit:** multiple groups survive a restart. Missing and ambiguous windows produce the right states, and 100% of the model logic is tested without real windows.

### M5 — Integration & reliability (≈ 2 weeks, Lead + QA, everyone fixing)
- Full QA plan: multi-display, Spaces, sleep/wake, permission revocation, app crash or quit, and hung apps.
- Measure against the performance budgets (§11) with Instruments.
- Fill in `COMPATIBILITY.md` for the six target apps on macOS 14, 15, and the current release.
- **Exit:** the MVP definition of done (§14) passes and there are no open P0/P1 bugs.

### M6 — Distribution (≈ 1 week)
- Developer ID signing, notarization, and a Sparkle auto-update feed (EdDSA-signed).
- App icon, website or README screenshots, and a privacy statement (no telemetry by default; crash reporting is opt-in only and needs its own ADR).
- Reassess every `PrivateBridge` symbol on the latest macOS beta.

---

## 9. Feasibility spike experiments (M1)

Each experiment records **macOS version, app versions, result, latency, and
visible artifacts** in the research doc.

| ID | Experiment | Pass criteria |
|---|---|---|
| E1 | Enumerate standard windows of every running regular app through AX | Finds all visible standard windows of Finder, Terminal, Safari, Chrome, VS Code, and Slack; filters out panels, sheets, and the Desktop |
| E2 | Map AX windows ↔ `CGWindowList` entries (private and public paths) | Private path is 100% correct; public fallback ≥ 95% correct on the test set |
| E3 | Read/set frame; log the requested vs. actual frame | Works for all six apps; min-size rejections are detected |
| E4 | Focus switching from a background agent app: (a) `activate`, (b) AX `kAXFrontmostAttribute` + `kAXRaiseAction`, (c) combination | One method gives correct key focus (typing goes to the target) ≥ 99/100 times; **p95 < 100 ms** |
| E5 | Occlusion strategy: two windows with the same frame, toggled 100× | No visible flash of a third app; no z-order drift |
| E6 | Order a non-activating `NSPanel` relative to a foreign window number | Determine whether it works. If it doesn't, validate the "visible only while the group is focused" fallback |
| E7 | Group drag through the tab bar: move 3 windows together | Follower lag ≤ 1 frame visually acceptable; measure ms per `setFrame` |
| E8 | User drags a member's own title bar → group follows through observer | Measure notification latency and judge it subjectively; it must not oscillate (echo suppression works) |
| E9 | Windows with native tabs (Finder, Terminal, Safari) | Document how the AX window and title behave when switching native tabs |
| E10 | Electron/Chrome AX quirks (`AXManualAccessibility`, `AXEnhancedUserInterface`) | Frame changes don't animate or fail after toggling the flags |
| E11 | Hung app: `kill -STOP` a member app | TandemTabs UI stays responsive; the timeout fires; the tab is shown as unresponsive |
| E12 | Spaces, multi-display, fullscreen, Stage Manager, and Sequoia window tiling | Document behavior; define what the MVP treats as unsupported |

**If E4 or E5 fail:** stop and run a design review before M2. That means
looking at Park or Minimize strategies, or narrowing the product scope.

---

## 10. Testing strategy

| Layer | Tool | Runs in CI |
|---|---|---|
| Models, re-resolution, migrations, coordinator logic | Swift Testing + `FakeWindowEngine` + scripted event replays | ✅ |
| Engine internals (echo suppression, descriptor parsing, scoring) | Swift Testing with recorded AX snapshots | ✅ |
| UI state (tab reorder, selection, overflow) | Swift Testing on view models; snapshot tests optional | ✅ |
| Real window operations | XCTest against `FixtureApp`, which opens N windows, enforces a min size, renames titles, hangs on command, and quits | ❌ local (needs a TCC grant) |
| Third-party apps | Manual scripts in `QA_TEST_PLAN.md` → `COMPATIBILITY.md` | ❌ manual |

The QA plan covers every v1 scenario plus the following: hung app, an app
refusing a resize, title churn (browser), two windows with identical titles,
permission revoked mid-session, display unplugged while a group is on it,
TandemTabs crash and relaunch, and a group member entering fullscreen.

**Bug classification:** P0 (data loss, a window lost off-screen, a crash),
P1 (wrong window focused, group state lies), P2 (cosmetic, lag), and
"Unsupported" (documented in `KNOWN_LIMITATIONS.md`).

---

## 11. Performance budgets

| Metric | Budget |
|---|---|
| Idle CPU (groups present, no interaction) | < 0.5% average |
| Resident memory | < 80 MB with 10 groups and 50 tabs |
| Tab switch → target window key | p95 < 100 ms |
| Group drag follower lag | ≤ 16 ms ideal, ≤ 50 ms acceptable |
| Launch → groups restored | < 1 s (excluding apps that are still launching) |
| Polling | None. Event-driven, plus reconciliation on triggers |

---

## 12. Risk register

| Risk | Likelihood | Impact | Mitigation |
|---|---|---|---|
| Cooperative activation blocks reliable focus switching | Med | **High** | E4 early; AX frontmost path; design review if it fails |
| Tab bar can't be ordered relative to foreign windows | Med | Med | E6; "visible only while focused" fallback |
| Apps reject frames (min/max sizes) → inactive windows peek out | High | Med | Group frame = max of members' minimums; per-app Minimize fallback |
| A macOS update breaks private or undocumented behavior | Med | High | `PrivateBridge` kill-switch, public fallbacks, test on betas each June |
| Hung apps freeze TandemTabs | Med | High | Per-app actors, messaging timeouts (E11) |
| Electron/Chrome AX quirks | High | Med | E10; per-app quirk table in the engine |
| Window lost off-screen after a crash (Park strategy) | Low | High | Persist pre-group frames; restore on next launch and on quit |
| Conflict with other window managers (Rectangle, AeroSpace, Stage Manager) | Med | Med | Detect and warn; document in limitations |
| `.pbxproj` merge conflicts across agents | High | Med | XcodeGen; logic in SwiftPM |
| Scope creep (live previews, Spaces, sync) | High | Med | Out-of-scope list (§14) enforced by the lead |

---

## 13. Distribution decision (made now, not in M6)

- **Direct distribution** (Developer ID + notarization + Sparkle). The Mac App Store is not viable: an App Sandbox app can't control other apps' windows through Accessibility.
- Requires an Apple Developer Program membership before M6. A development certificate is enough before then.
- Licensing and pricing are an open question (§15) and don't block engineering.

---

## 14. MVP definition of done

A user can:
- [ ] Launch TandemTabs (menu bar) and grant Accessibility through guided onboarding.
- [ ] Have TandemTabs discover windows from supported apps.
- [ ] Create a group with windows from ≥ 2 different apps.
- [ ] Switch between them through the tab bar and keyboard shortcuts, with focus landing correctly.
- [ ] Interact normally with the selected app, with no stolen focus and no input lag.
- [ ] Reorder, detach, and remove tabs. Removing a tab never closes the window or quits the app.
- [ ] Move and resize the group while members stay coordinated (where the apps allow it).
- [ ] Quit and relaunch TandemTabs and get the groups back, with ambiguous matches surfaced rather than guessed.
- [ ] Get a clear, specific message when macOS or an app prevents an operation.
- [ ] Have all original window frames restored on "Ungroup All" and on quit.

**Out of scope for the MVP:** literal embedding, guaranteed support for every
app, grouping fullscreen windows, cross-Space groups, live previews, cloud
sync, collaboration, plugins, and Mac App Store distribution.

---

## 15. Decisions (resolved 2026-11-30)

1. **Bundle ID:** `io.github.tandemtabs.TandemTabs` (Debug builds add `.dev`).
2. **Minimum macOS:** 14.
3. **Private API:** `_AXUIElementGetWindow` approved behind `PrivateBridge` (ADR-0002).
4. **License / price:** open source, MIT, free (ADR-0003).
5. **Shortcuts:** ⌃⌥ family approved (GroupShelf uses the same family; see `docs/research/prior-art.md`).

---

## 16. Immediate next steps

1. Answer the decisions in §15 (1–3 are needed for M0 and M1).
2. **M0:** initialize git, scaffold `project.yml` and `TandemKit`, write `CLAUDE.md`, ADR-0001, and the agent briefs.
3. Land the `TandemCore` contracts from §5.
4. Start **M1** (Window Platform spike E1–E12). In parallel, start the UI on mocks, the Groups model and persistence, and the QA test plan and FixtureApp.
