# ADR-0010: "Fill Screen" instead of native fullscreen for groups

- Status: accepted
- Date: 2026-12-01

## Context
The owner asked for TandemTabs groups to go full screen. In native macOS fullscreen, each window
gets its own Space. Putting several apps' windows into one fullscreen Space needs the private
SkyLight space APIs (`CGSAddWindowsToSpaces` and similar). Since macOS 14.5 those no longer move
other apps' windows unless SIP is disabled (the yabai situation). Putting each member into its own
native fullscreen Space would make every tab switch a Space slide animation. It would also put the
bar over the apps' own toolbars, because a fullscreen window leaves no strip for it.

## Decision
A group "fills the screen" instead. The content frame becomes the screen's visible frame minus the
bar strip at the top, and every member follows. This uses public AX only.
- Toggle: ⌃⌥F, the bar's context menu ("Fill Screen" / "Restore Size") and the menu bar item.
- The size before filling is kept and restored on the next toggle. Dragging the bar or resizing
  the active window ends the filled state, the way a zoomed window behaves.
- A group that already fills the screen with no earlier size (made from a maximized window)
  shrinks to 80 % of the screen, centered, like the Zoom button (owner test 2026-12-01).
- The state is runtime only; it is not persisted, so `TandemCore` does not change.
- A member the user puts into native fullscreen keeps the current behaviour: the bar hides and the
  window rejoins the group frame when it leaves fullscreen.

## Consequences
- The menu bar and Dock stay visible; TandemTabs cannot auto-hide them for other apps.
- Later: re-fill when the visible frame changes (Dock or display changes), which belongs to M5
  multi-display work.
