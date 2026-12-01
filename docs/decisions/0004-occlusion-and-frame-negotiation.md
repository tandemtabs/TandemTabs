
## Revision 2026-12-01: only visible overhang counts

Owner test: unused tabs kept getting minimized. Chrome and Warp kept an ~798 pt height against a
765 pt content frame, so their extra height hung off the bottom of the screen. That overhang
could not be seen, yet it triggered the Minimize fallback. Now:

- The peek check uses the member's frame clipped to the screen. Overhang past a screen edge never
  triggers the fallback.
- The engine retries once when an app snaps back to a larger size: it sets ~90 % of the target
  first, then the target (Chrome rejects 798→765 but accepts 700→765).
