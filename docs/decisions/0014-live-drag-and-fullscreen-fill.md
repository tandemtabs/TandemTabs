# ADR-0014: Live window drags; the full screen button fills the screen with the group

- Status: accepted
- Date: 2026-12-26
- Changes `TandemCore`: `WindowManaging.setFullscreen(_:for:)`.

## Context
Owner, after a day of use: the app feels clunky, "specially with going full screen and also
moving between screens and windows".

- **Dragging.** While the user dragged a grouped window, every move event re-synced the whole group,
  and the target was clamped to one screen. The dragged window itself was then pushed back
  mid-drag, which looked like jitter. It was most visible across two displays, where the "screen"
  of a straddling rect flips halfway.
- **Full screen.** Native full screen moves the window to a Space of its own. Its group and tab bar
  stay behind, and switching tabs slides between desktops. Earlier the owner accepted Fill Screen
  (ADR-0010) as the group's full screen, but the green button still did native full screen.

## Decision
1. **Live drag.** While the primary mouse button is down (`NSEvent.pressedMouseButtons`; no
   extra permission), a move or resize of the active member:
   - moves the bar and the other members to the same frame, coalesced and unclamped;
   - never sets the dragged window.
   A watcher polls the button state every 40 ms, and only while a drag lasts. On release, the group
   is synced once with the usual clamping and negotiation.
2. **Full screen → Fill Screen** (Settings → Groups, default on). When a grouped window enters
   native full screen, the coordinator waits for the enter animation (~0.8 s), then calls
   `setFullscreen(false)` (`AXFullScreen`). Apps ignore that while still animating, so it retries
   up to 6 times, every 0.4 s, and verifies each time. Once the window is back, the group fills
   its screen (ADR-0010; "Restore Size" returns to the earlier size) and the tab is selected. Off:
   native full screen as before.
3. **Bar hide delay** (ADR-0013). The bar is floating while shown, so during the 250 ms delay
   it is first dropped to the normal level (`lowerLevel()`). The windows of the app the user
   switched to then cover it at once.

## Consequences
- Drags feel native: the group moves with the pointer and settles once.
- The green button plays macOS's enter and exit animations before the fill (~1.5 s). This is
  the price of keeping the group together. There is no public API to intercept the button.
- One more `WindowManaging` operation: the real engine, the fake (with scripted ignored exits) and
  the stub implement it.
