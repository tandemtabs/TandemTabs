# TandemTabs: status log

Agents append a report here after each task. The lead keeps the "Now" section current.
The auto-resume job reads this file to decide what to do next.

## Now
- M0 workspace setup: **done** (lead)
- M1 parallel tracks: in progress (see "Tracks")

## Tracks
| Track | Owner | Branch | State |
|---|---|---|---|
| Window Platform spike (E1–E12 tooling + research doc) | agent: window-platform | `feat/window-spike` | todo |
| Groups & Persistence (model ops, resolver, JSON store) | agent: groups | `feat/groups-persistence` | todo |
| UI (tab bar on FakeWindowEngine) | agent: ui | `feat/tab-bar-ui` | todo |
| QA (test plan, FixtureApp, compat matrix) | agent: qa | `feat/qa-fixture` | todo |
| Release engineering (CI, DMG, versioning, releases) | agent: release | `ci/release-pipeline` | todo |
| Website (separate repo `TandemTabs-site`) | agent: website | `main` of site repo | todo |

## Reports
### 2026-11-30, lead: M0
Done: git repo, XcodeGen project, TandemKit package with TandemCore contracts (PROJECT_PLAN §5), app shell
(menu bar + permission check), ADRs 0001–0003, prior-art research, CLAUDE.md. `swift test` passes and the app builds.
Open: none.
