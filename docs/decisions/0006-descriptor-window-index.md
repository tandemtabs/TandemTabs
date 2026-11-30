# ADR-0006: Add `windowIndex` to `WindowDescriptor`

- Status: accepted
- Date: 2026-11-30

## Context
The re-resolution scoring (PROJECT_PLAN §5.4) uses `windowIndexHint`. Without an engine-supplied index, the
coordinator would have to infer it from discovery order. The Groups agent proposed this in PR #3.

## Decision
Add an optional `windowIndex: Int?` (the AX window-list index at discovery) to `WindowDescriptor`. It
defaults to nil, so the change is source-compatible.

## Consequences
The engine should populate it. The resolver can use it as a weak (+1) signal only.
