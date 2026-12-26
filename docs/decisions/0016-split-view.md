# ADR-0016: Split view: two tabs side by side in one group

- Status: accepted
- Date: 2026-12-26
- Changes `TandemCore`: `WindowGroup.split: SplitLayout?` (optional, so older saved workspaces still decode).

## Context
Owner: "maybe split windows all in one place without the need to keep switching windows like
before". A group shows one window at a time; comparing two (an editor next to a browser, a
terminal next to docs) meant switching tabs again and again.

## Decision
- **Model.** A group may hold one `SplitLayout {leading, trailing, ratio}`. The ratio is the
  leading pane's share of the content width, clamped to 0.15–0.85. The group's content frame stays
  the whole area. The panes are derived from it (`paneFrames(in:)`), so Fill Screen, moving to
  another display and screen changes all keep working unchanged.
- **Starting.** There are three ways in:
  - Tab context menu: "Show Side by Side with Current Tab", or "Show Side by Side" on the active
    tab, which pairs it with the previous tab.
  - ⌃⌥S, which toggles the current tab with the previous one.
  - The menu bar item.
  - Control: `groups.split` / `groups.unsplit`.

  Both windows must be open and not in native full screen. Minimized ones are restored.
- **While split:**
  - Both panes are on screen and both tabs are highlighted in the bar; the focused one gets the
    full accent.
  - Moving the focus between panes moves nothing.
  - Panes are never minimized as background tabs, whether by the per-group setting, the
    auto-minimize timer or the ADR-0004 fallback.
  - Frame negotiation runs only for the other members. The panes take their frames after the
    content frame is settled.
- **Resizing.**
  - A pane that keeps its size but moves → the whole group moves.
  - A pane resized → the shared edge becomes the divider (new ratio). The pane's outer edge and
    its top and bottom become the group's.
  - While the mouse is down, the other pane and the bar follow live (ADR-0014). On release, one
    clamped sync runs.
- **Ending.** Any of these ends side by side:
  - Selecting or focusing a third tab.
  - "End Side by Side" or ⌃⌥S.
  - Removing or closing one pane. The other pane stays active and takes the whole frame.

## Consequences
- Only two panes, horizontal only. A vertical split and more panes would extend `SplitLayout`
  later without changing the persisted shape of existing fields.
- Apps with a large minimum width can refuse their pane width. The window then keeps the size it
  accepted. No negotiation is done for panes: it would shrink the other pane unpredictably.
- No divider handle of our own yet: resizing uses the windows' own edges.
