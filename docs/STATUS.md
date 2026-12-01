# TandemTabs: status log

Agents append a report here after each task. The lead keeps the "Now" section current.
The auto-resume job reads this file to decide what to do next.

## Now
- M0 workspace setup: **done** (lead)
- M1 feasibility gate: **PASSED** 2026-11-30 (owner reviewed; E4 100/100 from the agent app; E5 visually clean)
- M2 window engine + coordinator: in progress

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
  1. Grant Accessibility to `/Users/omarahmed/Omar/TandemTabs/Spikes/SpikeAgent/.build/SpikeAgent.app`, then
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
