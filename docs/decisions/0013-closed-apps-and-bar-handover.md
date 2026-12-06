# ADR-0013: Tabs of closed apps are removed; the bar hands over without blinking

- Status: accepted
- Date: 2026-12-06
- Supersedes the "disconnected on quit" rule in PROJECT_PLAN §4. No `TandemCore` change.

## Context
Owner feedback: tabs of an app that has been closed should not stay in the group as
"disconnected" tabs. They should go. Also, closing the active tab's window (or quitting its app) made
the tab bar disappear and come back. The cause was the 750 ms close grace period: macOS moved the
focus away and the bar hid. Then the tab was removed and the next tab was selected, which showed the
bar again.

## Decision
1. **App quits → its tabs are removed at once**, with one notice ("Slack quit, so its tab was
   removed."). The window-close grace period existed only to tell a quit from a close. Both now remove
   the tab, so it is gone and a closed window's tab is also removed at once.
2. **At launch**, tabs are restored and rebound as before (§5.4). After a **30 s grace period**
   (apps that reopen at login get time to restore their windows), tabs that are still unbound and
   whose app is **not running** are removed, with one notice. Tabs of a running app whose window
   is not open yet stay and rebind when it appears. The owner chose this over removing
   immediately at launch, which would empty most groups after a reboot.
3. **Hand-over without blinking.** When the removed tab's window was the one the user was in
   (focused, or focused less than 1 s before macOS moved the focus away), and the focus is not in
   another group, the group's next tab is selected with the bar held up (the tab-switch state).
   A bar whose group lost the focus to an ungrouped window hides after **250 ms** instead of at once, so
   the hand-over never shows a gap. Full screen and focus in another group hide it at once.

## Consequences
- A group never shows tabs for apps that are closed. Quitting and reopening an app no longer
  brings its tabs back. The windows have to be added again.
- After a reboot, groups whose apps restore their windows within 30 s come back.
- The 250 ms hide delay is invisible in practice: the newly active app's windows cover the bar,
  which is not floating outside a switch.
- No polling: one sleeping task at launch, and one short task per hide.
