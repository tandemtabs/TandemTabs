# ADR-0008: Rename `Tab` to `GroupTab`; add `renameGroup`

- Status: accepted
- Date: 2026-11-30

## Context
`TandemCore.Tab` collides with `SwiftUI.Tab` (macOS 15 SDK), so every SwiftUI file had to write
`TandemCore.Tab` (raised by the UI agent in PR #5). Group renaming lived only in the view model.

## Decision
- Rename the persisted model `Tab` → `GroupTab`. The JSON shape is unchanged (type names aren't encoded), so no migration is needed.
- Add `Workspace.renameGroup(_:to:)` to GroupManager (trims whitespace; blank → nil).
- Tab presentation status (unresponsive/minimized/fullscreen) stays a UI concern (`TabStatus` in TandemUI) and is NOT added to `BindingState`.
- When the last tab is removed, the group is deleted. The coordinator closes that group's tab bar.
