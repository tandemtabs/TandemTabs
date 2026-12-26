# ADR-0015: Local control interface, tandemctl and an MCP server

- Status: accepted
- Date: 2026-12-26
- No `TandemCore` change. New targets: `TandemControl`, `ControlServer`, `tandemctl`, `tandemtabs-mcp`.

## Context
Owner: "give Claude and other LLMs the ability to control windows in TandemTabs so it can work,
test and show the user." The same interface lets the Tech Lead reproduce stability issues on the
real app instead of asking the owner to click.

TandemTabs holds the Accessibility permission. Exposing window control to any local process would
hand that power to processes that were never granted it, so the interface must be narrow and
opt-in.

## Decision
1. **Transport.** A Unix domain socket at `~/Library/Application Support/TandemTabs/control.sock`.
   - The directory is 0700 and the socket is 0600.
   - Every connection is checked with `getpeereid` against the current uid.
   - Newline-delimited JSON: `{id, method, params}` → `{id, result | error{code, message}}`.
   - Event driven: dispatch sources, no polling, no cost while idle.
2. **Opt-in.** Settings → Automation, off by default.
   - The socket exists only while it is on.
   - The first client of each launch posts a notice.
   - The menu shows "Automation: On (N changes)".
   - Diagnostics log every request (`control.request`).
3. **Narrow surface** (`ControlProtocol.methods`):
   - Reading: status, displays, windows (with titles), groups.
   - Arranging: create a group, add a window, rename, set frame, move to a display, fill screen,
     ungroup; select or remove a tab; focus a window.
   - Diagnostics: tail, on/off.
   - It cannot type, click, read window contents, close windows, or quit apps. Removing a tab or
     ungrouping never closes a window.
4. **Clients.**
   - `tandemctl <method> key=value …` prints JSON.
   - `tandemtabs-mcp` is an MCP server (stdio, JSON-RPC 2.0, protocol 2025-06-18 with older
     versions accepted). It exposes the methods as tools named `windows_list`, `groups_create`, …,
     with JSON schemas and read-only annotations, and connects to the socket per call, so app
     restarts don't break it.
   - Both are built by an Xcode build phase (`scripts/embed-helpers.sh`) into
     `TandemTabs.app/Contents/Helpers` and signed with the app's identity.
   - Settings shows a copyable `claude mcp add tandemtabs -- …` command.
5. **Ids.** Windows are `pid:token`, valid while the app runs. Groups and tabs are UUIDs; a unique
   prefix of 4 or more characters is accepted.

## Consequences
- Agents can arrange and verify layouts end to end: list, then act, then read back state and
  diagnostics.
- A local process running as the user can steer window layout while automation is on. This is the
  same trust level as the user's own shell, which is why it is opt-in and visible.
- No first-connection approval prompt yet. If it turns out to be needed, it can be added in the
  handler without protocol changes.
