# ADR-0017: Picture in picture of whole windows

- Status: accepted
- Date: 2026-12-26
- Design and spike numbers: `docs/research/pip-whole-window.md`, `Spikes/MirrorSpike`.
- No `TandemCore` change: the window number comes from the existing `WindowIdentifier.cgWindowID`
  (PrivateBridge, ADR-0002), and PiP state is live only, never persisted.

## Context
Owner: "PiP of the whole application window, not media". The goal is to keep a build, a test run,
a chat or a call in view while working in another tab or app.

## Decision
- **Opening PiP.**
  - Right-click a tab → "Picture in Picture".
  - ⌃⌥P for the focused window.
  - The menu bar item.
  - Control: `windows.pip`, so agents can keep a run in view for the user.
- **Capture.**
  - New module `WindowMirror`, the only one that imports ScreenCaptureKit. It uses
    `SCContentFilter(desktopIndependentWindow:)`, so covered windows capture live. The spike
    verified this for covered Chrome and VS Code windows.
  - It runs at 5 fps by default and 15 fps while the pointer is over the panel.
  - Capture is at the panel's pixel size, without the cursor or the window shadow. Frames go to an
    `AVSampleBufferDisplayLayer` renderer with no CPU copy.
- **Panel (revised the same day, owner: "visible only inside my group, not on top of other windows
  and other groups").**
  - A panel belongs to its group. It shows only while that group is in use (the bar's rule,
    ADR-0005), inside the group's content area, and hides at once when the focus moves to another
    app or group. Only grouped windows can go into PiP.
  - A non-activating, borderless panel (`.transient`). It does not join other Spaces.
  - Placement: the group's bottom-right corner, 28 % of the group's width (200–480 pt), with the
    source's aspect ratio. More panels stack upwards. It keeps its spot relative to the group when
    the group moves or resizes, and is never larger than 90 % of it.
  - Drag moves it inside the group and snaps near the group's edges.
  - Resizing works from any edge or corner, with resize cursors. It keeps the aspect ratio and the
    opposite edges in place, and the capture resolution follows.
  - Click brings the real window forward: its tab is selected if it is grouped. A close button
    appears on hover.
- **Lifecycle.**
  - The panel hides and its capture stops while its window is the focused one. It comes back when
    the focus moves away.
  - It closes when the window closes, its tab leaves the group (remove, detach, ungroup), or
    capture stops.
  - On quit, all panels close; they are not restored after a relaunch.
- **Minimizing.**
  - PiP windows are exempt from every minimize path: the ADR-0004 fallback, per-group "Minimize
    Background Tabs", and auto-minimize. Minimized windows produce no frames (spike).
  - Opening PiP on a minimized window restores it first and keeps the current window in front.
- **Bar.** The tab shows a PiP badge (`TabStatus.pictureInPicture`), and the context menu offers
  "Close Picture in Picture".
- **Permission.**
  - Screen Recording is asked for on first use only, through `CGRequestScreenCaptureAccess`.
  - If it is denied, a notice explains where to allow it and that nothing is recorded or saved.
    Nothing else changes.

## Consequences
- macOS 15+ may re-confirm the Screen Recording permission monthly for apps that use
  ScreenCaptureKit directly. This is accepted for now (PiP is opt-in per use). The system content
  picker is the fallback if it proves annoying.
- Windows whose app excludes them from capture (DRM video) show black. A detector for that can
  come later.
- The panel only shows the window. Typing or scrolling into it would need synthesized input,
  which is out of scope.
