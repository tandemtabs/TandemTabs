# Agent 3: Groups & Persistence

You own the group model operations, the re-resolution algorithm, and the on-disk state.
Read `CLAUDE.md`, `docs/PROJECT_PLAN.md` §4–§5, and `Packages/TandemKit/Sources/TandemCore/` first.

## Scope
| Module | Owns |
|---|---|
| `GroupManager` | Pure operations on `Workspace`, `WindowResolver` (§5.4), title normalization |
| `Coordinator` | `GroupCoordinator` (main actor; single consumer of `WindowEvent`s, owns `[GroupTab.ID: BindingState]`), tab bar hosting/ordering, hotkeys |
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

## Coordinator (`Sources/Coordinator`)
Depends on TandemCore, GroupManager, Persistence, TandemUI. Shipped in the `TandemKit` product.

| File | What |
|---|---|
| `GroupCoordinator.swift` | State (`workspace`, `bindings`, `windows`, `focusedWindow`, `notices`…), `CoordinatorEnvironment` (injected bar factory, ordering, screen frame, sleep, schedule, grace, save delay), lifecycle (`start`/`stop`/`flush`), persistence, notices |
| `GroupCoordinator+Flows.swift` | User flows: create, add, select, ⌃⌥←/→/1…9, reorder, rename, remove, detach, close, ungroup, `bind` (user pick for ambiguous), `perform(HotkeyAction)`, `installHotkeys` |
| `GroupCoordinator+Events.swift` | `handle(WindowEvent)`, `reconcile()` (discover → hidden native tabs → resolve), `resolveUnboundTabs` |
| `GroupCoordinator+Frames.swift` | `applyFrame`, `syncFrames` (ADR-0004 negotiation), group move/resize (coalesced), follow, bars + ADR-0005 ordering schedule |
| `TabBarHosting.swift` | `TabBarHosting` / `TabBarOrdering` protocols and their AppKit implementations |
| `Hotkeys.swift` | `HotkeyAction`, `HotkeyBinding.defaults`, `HotkeyRegistering`, `CarbonHotkeyRegistrar` |
| `FrameMath.swift` | Pure tolerances and negotiation math |

Rules the coordinator keeps:
- **Single writer.** Only the coordinator mutates the workspace and bindings, always through the `Workspace` operations.
  Bindings are runtime only; every tab starts `.searching` on launch.
- **Launch:** load `state.json` → `discoverWindows` → bound windows missing from the list but still answering
  `descriptor(for:)` are hidden native tabs (ADR-0009) → resolve the rest (§5.4) → sync bound members to the
  group frame (no focus) → start consuming events (the stream buffers meanwhile).
- **Select:** de-minimize if needed → `syncFrames` (incoming first, before raising: ADR-0004) → `focus` → record
  the selection → re-order the bar at 0/50/150/300 ms. Any failure keeps the previous tab active and posts a notice.
  Fullscreen members are focused but never resized; the bar hides while one is active.
- **Negotiation:** set, read back the actual frame, grow the content to the largest accepted size (clamped to the
  screen), re-set members that differ, center members > 2 pt off, and use the Minimize strategy (while inactive) for
  members that would peek out > 8 pt.
- **Follow:** only the active member drives the group. Moves matching a frame we set (`expectedFrames`) or the
  current content frame are echoes and dropped. Changes are coalesced per group (latest frame wins).
- **Close vs quit:** `disappeared` marks the tab `.disconnected` and removes it after `closeGracePeriod` (750 ms)
  unless `appTerminated` arrives for that PID, which keeps it disconnected until the app relaunches and the
  resolver rebinds it. A window closed through "Close Window…" loses its tab as soon as it disappears.
- **Ambiguous** results are posted as a notice and shown on the tab; `bind(_:to:)` applies the user's pick.
- **Errors** never vanish: engine and persistence failures become `CoordinatorNotice`s (`notices`, `onNotice`).
- **Saves** go through `Debouncer` (500 ms); `flush()` on quit. A newer-schema file blocks saving (with a notice).

App wiring (`App/`): `makeWindowEngine()` in `WindowEngineFactory.swift` is the single swap point for the real
engine (currently `UnavailableWindowEngine`, which lists nothing and throws `.unsupported`). `AppCoordinator`
builds the coordinator, registers the Carbon hotkeys, forwards `didActivateApplication` and global mouse-up to the
ordering triggers, shows onboarding when untrusted, and flushes on quit. The DEBUG UI Playground still uses
`FakeWindowEngine` on its own.

Tests: `Tests/CoordinatorTests` (FakeWindowEngine + `FakeTabBar`/`FakeOrdering`/`FakeHotkeys`, temp-dir store).

## Working rules
- Swift 6 strict concurrency; `swift test --package-path Packages/TandemKit` must pass.
- Swift Testing, temp directories for file tests, no real windows (use `FakeWindowEngine` for the coordinator).
- Small conventional commits; PRs include tests, limitations, and a manual verification procedure.
- Do not edit `docs/STATUS.md` from a feature branch unless the lead asks.
