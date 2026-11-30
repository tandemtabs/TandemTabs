# FixtureApp

A tiny, scriptable AppKit app for **deterministic TandemTabs integration tests**
(PROJECT_PLAN §10). It opens ordinary titled windows (`NSApplication.setActivationPolicy(.regular)`,
`AXStandardWindow` subrole) whose titles, sizes, size limits, and responsiveness are
controlled from a test, so tests never depend on Chrome, Slack, and so on.

It is a standalone SwiftPM package. It's not part of `TandemKit` or `project.yml` and never ships.

## Layout

| Path | What |
|---|---|
| `Sources/FixtureApp` | The app (AppKit, `@MainActor`) |
| `Sources/fixturectl` | CLI that sends one command to a running instance and prints the reply |
| `Sources/FixtureProtocol` | Command parser, launch options, notification names, state model. Integration tests can depend on this library |
| `Tests/FixtureProtocolTests` | Unit tests for the parser (`swift test`) |
| `scripts/make-app.sh` | Builds and wraps the binary in `.build/FixtureApp.app` with a bundle ID |
| `Resources/Info.plist` | Bundle ID `io.github.tandemtabs.TandemTabs.FixtureApp` |

## Build

```sh
cd Fixtures/FixtureApp
swift build                 # binaries in .build/debug/
swift test                  # parser unit tests
scripts/make-app.sh         # → .build/FixtureApp.app (use this for TandemTabs tests)
```

Use the **`.app` bundle** for anything involving TandemTabs. TandemTabs keys persisted tabs
on `bundleIdentifier`, and a bare SwiftPM executable has none. The bare binary works for
smoke tests.

## Launch

```sh
.build/FixtureApp.app/Contents/MacOS/FixtureApp \
    --instance A --windows 3 --title-prefix "Doc" --size 640x420 \
    --min-size 500x300 --state-file /tmp/fixture-A.json
```

| Option | Default | Meaning |
|---|---|---|
| `--instance ID` | `default` | Name used to address this process over the control channel. Use a unique one per test |
| `--windows N` | `1` | Windows opened at launch (`0` is allowed) |
| `--title-prefix TEXT` | `Fixture` | Titles are `<prefix> <id>`, e.g. `Doc w2` |
| `--size WxH` | `640x420` | Initial content size |
| `--min-size WxH` / `--max-size WxH` | none | Content size limits applied to every window opened |
| `--state-file PATH` | none | JSON snapshot rewritten after every change; deleted on quit |
| `--run "CMD"` | — | Command run right after launch (repeatable, in order) |
| `--no-stdin` | off | Don't read commands from stdin |

Running the binary directly (not via `open`) keeps stdin/stdout attached. `open -n
.build/FixtureApp.app --args …` also works; then use `fixturectl`.

On startup it prints `ready pid=<pid> instance=<id>`. Wait for that line, or for the state
file to appear, before sending commands. A command sent earlier is lost.

## Control channels

Both channels accept the same one-line commands and produce exactly one reply that starts with
`ok` or `error`:

1. **stdin → stdout:** write a line, read a line. Unsolicited events (`event closed w2`,
   `event hang-ended`) are also printed.
2. **Distributed notifications:** post `io.github.tandemtabs.TandemTabs.FixtureApp.command`
   with `object = <instance>` and `userInfo = ["command": line, "seq": <any string>]`. The reply is
   posted as `…FixtureApp.reply` with `userInfo["reply"]` and the same `seq`. These are delivered
   even while FixtureApp is in the background. `fixturectl` wraps this:

```sh
.build/debug/fixturectl --instance A rename w2 Same Title    # → ok w2
.build/debug/fixturectl --instance A --timeout 1 ping        # exit 2 if no reply (e.g. hung)
```

`fixturectl` exit codes: `0` ok, `1` error reply, `2` no reply before the timeout, `64` usage.

### Commands

Window IDs are `w1`, `w2`, … in creation order. They're never reused within a launch, and `3` is accepted as `w3`.

| Command | Effect | Reply |
|---|---|---|
| `open <n> [prefix…]` | Open `n` windows | `ok w4 w5` |
| `open-titled <title…>` | Open one window with an exact title (duplicates allowed) | `ok w6` |
| `rename <id> <title…>` | Set the window title (simulates browser title churn) | `ok w2` |
| `min-size <id\|all> <WxH>` | Set the content min size; grows the window if it's smaller | `ok …` |
| `max-size <id\|all> <WxH>` | Set the content max size; shrinks it if larger. `min == max` → fixed size | `ok …` |
| `resizable <id\|all> <on\|off>` | Toggle the `.resizable` style bit | `ok …` |
| `frame <id> <x> <y> <w> <h>` | Set the frame in **top-left-origin global coordinates** (AX convention) | `ok w1` |
| `focus <id>` | Activate the app and make the window key (activation may be refused by macOS 14+) | `ok w1` |
| `minimize <id>` | Miniaturize | `ok w1` |
| `close <id>` | Close the window (like the user clicking the close button) | `ok w1`, then `event closed w1` |
| `hang <seconds>` | Reply, then **block the main thread** for up to 600 s. AX calls time out meanwhile | `ok hanging 3.0`, later `event hang-ended` |
| `list` | Current state as one JSON object | `ok {"instance":…,"pid":…,"windows":[…]}` |
| `ping` | Liveness | `ok pong` |
| `quit` | Terminate normally | `ok bye` |

To simulate a hard hang that never recovers, or a crash, use signals instead:
`kill -STOP <pid>` / `kill -CONT <pid>` / `kill -9 <pid>`.

### State JSON

`list` and `--state-file` share `FixtureState` (see `FixtureProtocol`): per window `id`, `title`,
`x/y/width/height` (top-left origin, comparable with AX frames), `minWidth/minHeight`,
`maxWidth/maxHeight` (null when unbounded), `resizable`, `minimized`, `key`.

## Example: hung-app scenario (E11)

```sh
APP=.build/FixtureApp.app/Contents/MacOS/FixtureApp
$APP --instance hang --windows 2 --no-stdin &
sleep 1
# …group the two windows in TandemTabs…
.build/debug/fixturectl --instance hang hang 10
# TandemTabs must stay responsive and mark the tab unresponsive within ~0.25 s per call
.build/debug/fixturectl --instance hang --timeout 15 quit
```

## Notes and limitations

- The windows have `tabbingMode = .disallowed`, so each `NSWindow` is exactly one AX window.
  Native-tab behavior has to be tested with Finder, Terminal, or Safari.
- `focus` uses `NSApp.activate()`, which macOS 14+ may ignore when the fixture is in the background.
  Tests that need focus should drive it through TandemTabs or AX.
- Ad-hoc signing via `make-app.sh` is enough. FixtureApp needs no TCC permissions; only
  the TandemTabs process and the test runner need Accessibility.
