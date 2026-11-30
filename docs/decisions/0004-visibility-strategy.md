# ADR-0004: Default visibility strategy is occlusion; group size follows what apps accept

- Status: accepted
- Date: 2026-11-30

## Context
E5: two windows stacked at the same frame and switched 100× (automated) and 20× at 700 ms (owner visual
check, which looked clean): z-order correct 20/20 and 100/100, no third window in between, no visible flicker. Terminal snaps
to its character grid (646×418 requested → 647×413), so a few pixels of an inactive member can peek out.

## Decision
- **Occlusion** is the default `VisibilityStrategyKind`. Park and Minimize stay available as per-app fallbacks.
- **Group content frame negotiation:** after `setFrame`, the coordinator reads back each member's actual frame.
  The group content frame becomes the largest frame every member accepts (the union of minimums, clamped to the
  screen). When a member still differs by more than 2 pt, it is centered behind the active window. If it would visibly
  peek out by more than 8 pt, that app gets the Minimize fallback, and `KNOWN_LIMITATIONS.md` gets an entry.
