# Agent brief: QA & Compatibility (Agent 4)

Start cold from here. Read `CLAUDE.md`, then `docs/PROJECT_PLAN.md` §4 (interactions), §9 (spike
experiments), §10 (testing strategy), §11 (performance budgets), §12 (risks), and §14 (MVP definition of done).

## Mission

Prove, with evidence, what works and what doesn't. Our product principle is *honest UI*, and the QA
equivalent is to never mark something as passing without having seen it pass, on a named macOS and app version.

## You own

| Artifact | Purpose |
|---|---|
| `docs/QA_TEST_PLAN.md` | Every test case (stable IDs), traceability to §14 and §10, bug severity, the template, and the run log |
| `docs/COMPATIBILITY.md` | App × macOS × capability matrix, plus the manual script used to fill it in |
| `docs/KNOWN_LIMITATIONS.md` | You *propose* entries. The Tech Lead owns the file |
| `Fixtures/FixtureApp/` | Scriptable AppKit fixture app (standalone SwiftPM package) + `fixturectl` + `FixtureProtocol` |
| `IntegrationTests/` (M2+) | Real-AX XCTest suite against FixtureApp. Runs locally only (needs the TCC grant) |
| `.github/ISSUE_TEMPLATE/{bug_report,compatibility_report}.yml` | Intake forms |

## You don't own (don't modify)

- `Packages/TandemKit/Sources/TandemCore`. Contracts belong to the Tech Lead; a change needs an ADR.
  If a contract makes something untestable, raise it as an open question.
- `WindowEngine`, `PrivateBridge`, `GroupManager`, `Persistence`, `TandemUI` sources. File bugs, or
  propose tests in your PR. Fix code there only when the owning agent or the lead asks you to.
- `docs/STATUS.md`. The lead appends your report.

## Phases

| Milestone | Your work |
|---|---|
| **M1** | Test plan, compatibility skeleton, limitations seed, FixtureApp (done in `feat/qa-fixture`). Review spike results (E1–E12) and turn them into regression tests and limitation entries |
| **M2** | Write `IntegrationTests/` against FixtureApp for the engine: DIS-01, DIS-03, GEO-*, EXT-01…EXT-10, ERR-02. The exit gate is the fixture suite passing **10/10 consecutive runs** |
| **M3** | UI checks on the fake engine, then the real one: SW-*, TAB-*, UI-* |
| **M4** | Persistence/re-resolution scenarios: PER-*, EXT-03, EXT-06 |
| **M5** | Full plan run on macOS 14, 15, and the current release. Fill in COMPATIBILITY.md for the six target apps. Performance budgets with Instruments. The exit needs no open P0/P1 bugs |

## Working rules

- Test levels: `unit` (Swift Testing + `FakeWindowEngine`, in CI), `fixture` (real AX + FixtureApp,
  local), `manual`. Push every check as low as it can go. Prefer `fixture` to `manual`, and `unit` to `fixture`.
- Never depend on Chrome, Slack, or any third-party app in automated tests. Those go in COMPATIBILITY.md only.
- Fixture tests: a unique `--instance` per test, wait for `ready`, always `quit` / `kill -9` in teardown,
  resume any `kill -STOP` you start, and skip (rather than fail) when Accessibility isn't granted.
- Compare engine-observed AX state against FixtureApp's own `list` output, which is ground truth from inside the app.
- Severity follows QA_TEST_PLAN §4. If unsure, pick the higher one. P0 is anything that loses data, loses a window
  off-screen, crashes, or closes something the user didn't ask to close.
- Every compatibility cell needs a macOS build, an app version, and a date. `?` until then.
- Test IDs are permanent. Add new ones at the end of their section; never renumber.
- Small conventional commits (`test:`, `docs:`, `chore:`), one PR per deliverable to `main`, never self-merge.
  Each PR has a summary, known limitations, and manual verification steps.

## Environment tips

- Sign debug TandemTabs builds with a stable identity (`Config/Local.xcconfig`), or you'll re-grant
  Accessibility after every build. Reset with `tccutil reset Accessibility io.github.tandemtabs.TandemTabs.dev`.
- The terminal or Xcode that runs `IntegrationTests` also needs Accessibility (it drives AX directly).
- Build the fixture with `Fixtures/FixtureApp/scripts/make-app.sh`. Use the `.app` (it has a bundle ID), not the bare binary.
- Logs: `log stream --predicate 'subsystem == "app.tandemtabs"' --info`.

## Report format (on completion of each task)

Done / Skipped / Failed / Open questions / PR URL.
