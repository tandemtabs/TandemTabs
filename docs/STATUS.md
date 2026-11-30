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
| Groups & Persistence (model ops, resolver, JSON store) | agent: groups | `feat/groups-persistence` | in progress |
| UI (tab bar on FakeWindowEngine) | agent: ui | `feat/tab-bar-ui` | in progress |
| QA (test plan, FixtureApp, compat matrix) | agent: qa | `feat/qa-fixture` | in progress |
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
