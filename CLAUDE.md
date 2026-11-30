# TandemTabs: agent guide

Native macOS menu-bar app that groups windows from different apps into one tabbed container.
Open source (MIT), free. Read `docs/PROJECT_PLAN.md` first; progress lives in `docs/STATUS.md`.

## Build & test
- Package logic + unit tests: `swift test --package-path Packages/TandemKit`
- App: `xcodegen generate && xcodebuild -project TandemTabs.xcodeproj -scheme TandemTabs -configuration Debug -derivedDataPath build/DerivedData build`
- `TandemTabs.xcodeproj` is generated. Never edit or commit it; edit `project.yml`.
- Signing: `Config/Local.xcconfig` (gitignored) holds DEVELOPMENT_TEAM. Without it, builds are ad-hoc signed.

## Rules
- Swift 6, strict concurrency. macOS 14+. AppKit-first UI.
- `TandemCore` (models, protocols, errors) is owned by the Tech Lead. Changes need an ADR in `docs/decisions/`.
- Private APIs ONLY inside `PrivateBridge`, each behind an ADR with a public fallback.
- Never claim success for an OS operation that failed. Surface `WindowEngineError`.
- Persisted models (`Workspace`/`WindowGroup`/`Tab`/`WindowReference`) never contain PIDs or live handles.
- Small commits with conventional-commit messages (`feat:`, `fix:`, `docs:`, `ci:`, `test:`, `chore:`).
- Every completed task: tests + a short report (done / skipped / failed / open questions) appended to `docs/STATUS.md`.
- GitHub Actions minutes are scarce: CI is manual-only (`workflow_dispatch`) and releases run only on `v*` tags.
  Verify locally before merging. Never add push/PR triggers or schedules without asking the owner.
- Repos are private in the `tandemtabs` org. Never make them public.
