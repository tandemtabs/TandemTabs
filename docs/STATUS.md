# TandemTabs: status log

Agents append a report here after each task. The lead keeps the "Now" section current.
The auto-resume job reads this file to decide what to do next.

## Now
- M0 workspace setup: **done** (lead)
- M1 parallel tracks: in progress (see "Tracks")

## Tracks
| Track | Owner | Branch | State |
|---|---|---|---|
| Window Platform spike (E1–E12 tooling + research doc) | agent: window-platform | `feat/window-spike` | in progress |
| Groups & Persistence (model ops, resolver, JSON store) | agent: groups | `feat/groups-persistence` | merged (PR #3) |
| UI (tab bar on FakeWindowEngine) | agent: ui | `feat/tab-bar-ui` | in progress |
| QA (test plan, FixtureApp, compat matrix) | agent: qa | `feat/qa-fixture` | merged (PR #2) |
| Release engineering (CI, DMG, versioning, releases) | agent: release | `ci/release-pipeline` | in progress |
| Website (separate repo `TandemTabs-site`) | agent: website | `main` of site repo | done (private repo TandemTabs-site) |

## Reports
### 2026-11-30, lead: M0
Done: git repo, XcodeGen project, TandemKit package with TandemCore contracts (PROJECT_PLAN §5), app shell
(menu bar + permission check), ADRs 0001–0003, prior-art research, CLAUDE.md. `swift test` passes and the app builds.
Open: none.

### 2026-11-30, website agent: landing page
Done: repo OMAR-AHMED-SAAD/TandemTabs-site (private). Static index.html: hero + DMG download (releases/latest/download/TandemTabs.dmg),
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
