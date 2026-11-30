# ADR-0001: Coordinated real windows, not embedding

- Status: accepted
- Date: 2026-11-30

## Context
macOS has no public API to embed another process's window in our own window.

## Decision
TandemTabs coordinates real windows through the Accessibility API. Group members share one content
frame, the selected window is raised, and a non-activating `NSPanel` tab bar is pinned to the group.
Layering is: TandemCore (contracts) ← WindowEngine/Persistence ← GroupManager ← TandemUI ← App.
See PROJECT_PLAN §3 and §5.

## Consequences
Inactive windows remain real windows (they appear in Mission Control). Behavior depends on how each
app honors AX requests, so per-app quirks must be tracked in COMPATIBILITY.md.
