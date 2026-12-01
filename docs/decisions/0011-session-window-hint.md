# ADR-0011: Window-number hint, scoped to the login session

- Status: accepted
- Date: 2026-12-01
- Changes `TandemCore` (`WindowReference.sessionWindowHint`, new `SessionWindowHint`).

## Context
Owner test (M4 restart check): two Terminal windows with the same title
("omarahmed — -zsh — 204×52") and the same frame were in two different groups. After TandemTabs
restarted, every saved field (bundle, title, frame, subrole, index) was identical, so the resolver
correctly refused to guess, and both Terminal tabs were left ambiguous. Grouped windows in full-size
groups often share a frame, and many apps use generic titles, so this is common.

## Decision
`WindowReference` gains an optional `sessionWindowHint`: the window server's window number
(`CGWindowID`, from the PrivateBridge, ADR-0002), plus an ID for the login session
(`CGSSessionUniqueSessionUUID`, falling back to boot time + audit session ID).
- The resolver adds +8 when the hint's session equals the current one and the window number
  matches. A matching window is then bound confidently, and the others keep their own scores.
- Hints from another session (after a logout or reboot) score nothing; window numbers restart.
- It is a hint, not a handle: nothing is ever addressed through the number, and it can never
  override the bundle check. This keeps the "no PIDs or live handles" rule's intent.
- Optional field: older state files decode with nil. No schema migration is needed.
- With PrivateBridge disabled there is no window number, and behaviour is as before.

## Consequences
- TandemTabs restarts (updates, crashes) keep identical windows in the right groups.
- After a reboot, identical windows still need one manual pick (unchanged).
