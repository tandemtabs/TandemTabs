# Agent 3: Groups & Persistence

You own the group model operations, the re-resolution algorithm, and the on-disk state.
Read `CLAUDE.md`, `docs/PROJECT_PLAN.md` §4–§5, and `Packages/TandemKit/Sources/TandemCore/` first.

## Scope
| Module | Owns |
|---|---|
| `GroupManager` | Pure operations on `Workspace`, `WindowResolver` (§5.4), title normalization. Later: `GroupCoordinator` (main actor; applies `WindowEvent`s, owns `[Tab.ID: BindingState]`) |
| `Persistence` | `JSONStateStore` (`state.json`), `MigrationPipeline`, `Debouncer` |

Not yours: `TandemCore` (Tech Lead; propose changes, ADR required), `WindowEngine`, `TandemUI`.
No AppKit and no AX types in these modules. Never persist PIDs or `WindowIdentifier`s.

## Where things are
- `Sources/GroupManager/Workspace+GroupOperations.swift`: `createGroup`, `deleteGroup`, `ungroup`, `addTab`,
  `removeTab` (also "detach"), `moveTab(_:toIndex:)`, `moveTab(_:toGroup:)`, `mergeGroup`, `selectTab`,
  `selectAdjacentTab`, `selectTab(at:in:)`, `group(containing:)`, `location(of:)`.
  All throw `GroupStoreError` and leave the workspace unchanged on error.
- `Sources/GroupManager/WindowResolver.swift`: `WindowCandidate` (Sendable, built from `WindowDescriptor`),
  `ResolutionRequest`, `ResolutionOutcome` (`bound` / `ambiguous` / `notFound`, mapped to `BindingState`).
- `Sources/GroupManager/TitleNormalizer.swift`: the fuzzy title rules.
- `Sources/Persistence/JSONStateStore.swift` (actor), `Migration.swift`, `Debouncer.swift`, `PersistenceError.swift`.
- Tests: `Tests/GroupManagerTests`, `Tests/PersistenceTests` (fixtures in `Tests/PersistenceTests/Fixtures`).

## Invariants (every group operation keeps these)
1. No group in a workspace is empty. Removing or moving out the last tab deletes the group.
2. A group's `activeTabID` names one of its tabs. Removing the active tab selects the tab that takes
   its place (the right neighbor), or the left neighbor if it was last.
3. A `Tab.ID` appears at most once in a workspace.
4. Detach = `removeTab`. The coordinator moves the window to `TabRemoval.tab.preGroupFrame` (+30 pt, §4).
   Ungroup = `ungroup`, which returns the tabs for the same restore. Operations never touch windows.

## Re-resolution rules (§5.4, as implemented)
- Candidates: live windows with the same bundle ID, minus windows already bound (`excluding:`).
- Score: exact title +4, *otherwise* normalized title +2 (they do not stack); candidate frame covers
  ≥80% of `lastKnownFrame` +2; same subrole +1; same `windowIndexHint` +1 (both sides must be non-nil).
- Bind when best ≥4 and leads the runner-up (among still-unclaimed windows) by ≥2.
- Global greedy: repeatedly bind the highest-scoring eligible pair, then re-evaluate everyone.
  A window that another unresolved tab scores at least as high on is *contested* and given to neither.
  Ties break by request order, then candidate order, so results are deterministic.
- Leftovers: `ambiguous(ids)` (all unclaimed same-bundle candidates, best first) if any exist, else
  `notFound` (→ `.disconnected`). A low-scoring single candidate is ambiguous, never a silent bind.

## Persistence rules (§5.3)
- `~/Library/Application Support/TandemTabs/state.json`, envelope `{schemaVersion, workspaces}`, pretty,
  sorted keys, written atomically. Current schema: **1**.
- Migrations are pure `JSONObject → JSONObject` steps `vN → vN+1` registered in
  `MigrationPipeline.standard`. To change the format: bump `currentVersion`, add a step, add a fixture
  `state-vN.json`, and test it. Loading migrates in memory; the next save writes the current schema.
- Corrupt file (bad JSON, bad/missing `schemaVersion`, failed migration, failed decode) → renamed to
  `state.corrupt-<UTC timestamp>.json`, empty state returned with `.recoveredFromCorruption`.
- Newer schema → `PersistenceError.unsupportedSchemaVersion`; the file is never overwritten and every
  later `save` on that store is refused.
- Saves go through `Debouncer` (500 ms default). Call `flush()` on app termination.

## Working rules
- Swift 6 strict concurrency; `swift test --package-path Packages/TandemKit` must pass.
- Swift Testing, temp directories for file tests, no real windows (use `FakeWindowEngine` for the coordinator).
- Small conventional commits; PRs include tests, limitations, and a manual verification procedure.
- Do not edit `docs/STATUS.md` from a feature branch unless the lead asks.
