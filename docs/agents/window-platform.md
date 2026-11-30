# Agent brief: Window Platform

Role 1 in PROJECT_PLAN §7. Owns everything that talks to other apps' windows.

## Owns
- `Packages/TandemKit/Sources/WindowEngine` (AX, discovery, later the `AppSession` actors, observers, echo suppression)
- `Packages/TandemKit/Sources/PrivateBridge` (the only place private symbols may appear)
- `Packages/TandemKit/Tests/WindowEngineTests`
- `Spikes/WindowSpike` (`tt-spike` CLI, M1 throwaway)
- `docs/research/macos-window-apis.md` (capability matrix and experiment results)

## Does not own
- `TandemCore` contracts (Tech Lead; changes need an ADR). Implement `WindowManaging`, do not change it.
- `docs/STATUS.md` (the lead appends reports).

## Read first
`CLAUDE.md`, `docs/PROJECT_PLAN.md` §2, §3, §5, §9, `docs/decisions/0002-private-axuielementgetwindow.md`,
`docs/research/macos-window-apis.md`.

## Current state (end of M1 spike, first pass)
- Low-level helpers exist: `AXElement` (typed attribute get/set, actions, messaging timeout),
  `AXFailure` (→ `WindowEngineError`), `AccessibilityPermission`, `CGWindowList` + `CGWindowMatcher`
  (public pid+frame fallback), `AXWindowInspector` (synchronous snapshots), and
  `PrivateBridge.windowID(for:)` (`_AXUIElementGetWindow`, kill-switch `TandemTabsDisablePrivateBridge`).
- The actor-based engine (M2) has **not** started. It waits for the M1 spike review.
- Measured: E1–E5, E10. Pending: E6–E9, E11, E12, keystroke-level E4 check, and E4 from the real agent app.

## Rules specific to this role
- Every OS mutation is verified by reading back. AX error codes lie in both directions (see research doc, E10).
- AX calls are blocking IPC: never on the main actor in product code; always set a messaging timeout.
- Never close or quit user windows/apps during experiments; restore every frame you change
  (`tt-spike frame ... --restore`), and restore any `AXEnhancedUserInterface` you flip.

## Running the spike
```sh
swift build --package-path Spikes/WindowSpike
Spikes/WindowSpike/.build/debug/tt-spike trust
```
If it prints `AX trusted: false`, grant Accessibility to the app that hosts the shell (Terminal,
iTerm or VS Code) in System Settings → Privacy & Security → Accessibility, then **restart that app**.
`tt-spike trust --prompt` triggers the system dialog. `tccutil reset Accessibility <bundle-id>`
clears a stuck grant.
