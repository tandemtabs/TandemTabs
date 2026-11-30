# ADR-0009: Window classification and native tabs

- Status: accepted
- Date: 2026-11-30

## Context
Spike round 2 (PR #6): minimized windows and windows of hidden apps report subrole `AXDialog` instead of
`AXStandardWindow`. With native tabs (Finder, Terminal), each tab is its own AX window. Only the selected tab's
window is listed, but a hidden tab's element stays valid and readable.

## Decision
1. Discovery classifies windows by state (minimized via `kAXMinimizedAttribute`, app hidden via
   `NSRunningApplication.isHidden`) **before** applying the subrole filter. A window first seen as standard keeps
   its standard classification while minimized or hidden.
2. A grouped window that leaves the app's window list but whose element is still valid is reported as
   **hidden native tab**, not closed. `disappeared` is emitted only when the element is invalid
   (`kAXErrorInvalidUIElement`) or the app terminates. The UI shows such tabs dimmed (like minimized).
3. The FixtureApp lose-key hook added in PR #6 is accepted.
