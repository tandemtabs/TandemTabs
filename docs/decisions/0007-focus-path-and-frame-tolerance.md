# ADR-0007: AX focus path and frame tolerance

- Status: accepted (E4 to be re-confirmed from the real menu-bar app before the M1 gate)
- Date: 2026-11-30

## Context
Spike E4 (PR #4, docs/research/macos-window-apis.md): the AX path (kAXFrontmostAttribute + kAXMainAttribute
+ kAXRaiseAction) succeeded 100/100, p95 21.9 ms. `NSRunningApplication.activate` alone reached a
non-main window only 10/20 times. E3 showed the system clamping frames to the visible screen area by about 1 pt.
E10 showed that `AXEnhancedUserInterface=true` silently drops position changes.

## Decision
1. `focus` uses the AX path. Calling `activate` afterwards is optional, to reinforce it.
2. `setFrame` treats the actual frame as success when every edge is within 1 pt of the request. Otherwise it returns `.rejected` with the actual frame.
3. The engine verifies frame changes by reading them back, never from AX error codes. It turns AXEnhancedUserInterface off for the duration of a move and then restores it.
4. With PrivateBridge disabled, stacked windows with the same frame are told apart by AX element identity. CGWindowID-based z-order checks are skipped (degraded mode).
