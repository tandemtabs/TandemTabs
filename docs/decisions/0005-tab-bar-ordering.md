# ADR-0005: Tab bar ordering strategy

- Status: accepted (revisit after M3 integration on real windows)
- Date: 2026-11-30

## Context
Spike E6 (PR #6): `order(.above, relativeTo:)` with a foreign window number works without Accessibility, but is
lost whenever the foreign window is raised again. Re-ordering on app activation with retries at 0/50/150/300 ms,
plus on mouse-up, kept the bar directly above in 491/520 samples. Floating the panel while the group's app is
active kept it above in 519/520 samples, but it then covers that app's *other* windows.

## Decision
- Default: **re-order** the bar above the active member after every raise. Triggers: our own focus confirmation,
  `didActivateApplication` (with the retry schedule above), AX focused-window/main-window changes, and global mouse-up.
- Fallback: float (`.floating`) only while the group's active app is frontmost **and** that app has no other
  visible ungrouped windows, or as an advanced user setting.
- The bar is hidden whenever no member of its group is the frontmost window, so it never sits over unrelated apps.

## Revision (2026-12-01, owner hands-on test)
At the normal level, every click inside the active app raised its window above the bar until the re-order retries
caught up, so the bar flickered on each click. **The bar now floats whenever it is shown.** It's still hidden as soon as no
member of its group is the focused window, so it never covers unrelated apps. The re-order schedule stays as a
safety net for the case where the bar is shown at the normal level.
