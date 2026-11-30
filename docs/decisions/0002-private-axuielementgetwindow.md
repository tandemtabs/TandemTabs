# ADR-0002: Use `_AXUIElementGetWindow` behind PrivateBridge

- Status: accepted (pending spike E2 confirmation)
- Date: 2026-11-30

## Context
There is no public way to map an AXUIElement window to its CGWindowID, which we need for stable
identity and z-order checks.

## Decision
Load `_AXUIElementGetWindow` with `dlsym` inside the `PrivateBridge` target only. Fallback: match on
pid + frame against CGWindowList. Kill-switch: the user default `TandemTabsDisablePrivateBridge`.

## Consequences
This is acceptable because we distribute outside the Mac App Store (ADR-0003). Re-verify on every
macOS beta.
