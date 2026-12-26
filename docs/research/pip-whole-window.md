# Picture in picture of a whole app window: design proposal

Status: proposal; spike run 2026-12-26 (results below). Date: 2026-12-26. Owner request: "when I talked PiP I meant PiP of the
whole application, not media."

## What the user gets
- **Starting PiP.** Right-click a tab → **Picture in Picture**, or press ⌃⌥P for the current tab.
  A small floating window then shows that app window live: a build log, a terminal running tests,
  a chat, a dashboard, or a video call.
- **The PiP panel:**
  - It stays above everything, on every Space, including next to full screen apps. It never takes
    the focus.
  - Drag it anywhere. It snaps to screen corners.
  - Resize it from its edges. The aspect ratio is locked to the source window.
  - **Click** → the real window comes forward. If it is a tab, it is selected in its group.
  - **Hover** shows three controls: "Back to tab", close, and opacity.
  - **Scroll** passes nothing through. PiP is for watching; interacting means bringing the real
    window forward with one click.
- **The source window stays where it is.** It stays in its group, as a background tab, behind the
  active one. Nothing about the group changes.

## How (public APIs only)
- **ScreenCaptureKit**, macOS 14+:
  - `SCShareableContent` gives the `SCWindow` for our window ID. The ID comes from PrivateBridge's
    `_AXUIElementGetWindow` mapping, which we already keep for occlusion ordering.
  - Capture uses `SCContentFilter(desktopIndependentWindow:)`, which captures the window's own
    backing store. It works while the window is **covered** by other windows, which is exactly the
    background-tab case, so the source does not need to be on top.
  - `SCStream` runs at 5 fps by default, or 15 fps on hover or when "smooth" is chosen. Output is
    BGRA at the panel's pixel size (not the source size), with `showsCursor = false`.
  - Frames go into an `AVSampleBufferDisplayLayer`, which takes the IOSurface directly with no CPU
    copy.
- **Panel:** a non-activating `NSPanel`, `.floating`, with collection behavior
  `[.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]` and `hidesOnDeactivate = false`.
- **Cost control:**
  - The stream pauses (`stopCapture`) when the panel is fully off screen, the display sleeps, the
    screen locks, or the source window is minimized.
  - If the source becomes the active tab, the PiP auto-hides while the real window is visible, and
    returns when the user switches away.
  - Target: under 3 % CPU at 5 fps for a 1440×900 source on Apple Silicon (to be measured in the
    spike).
- **Background tabs.** A window shown in PiP must not be minimized (ADR-0004 fallback, ADR-0012).
  Minimized windows are not rendered, so the capture would freeze. PiP tabs are exempt, the same
  way split panes are (ADR-0016).

## Permission
- PiP needs **Screen Recording**. TandemTabs asks for it only the first time PiP is used, never at
  onboarding. The explanation names the window: "To show Terminal in picture in picture, TandemTabs
  needs Screen Recording. Nothing is recorded or saved; frames stay on this Mac."
- If it is denied: a notice with an "Open System Settings" button. The feature stays unavailable
  and nothing else changes.
- **macOS 15 re-prompts** apps that use ScreenCaptureKit directly every month ("…is requesting to
  bypass the system private window picker"). Two options:
  1. Accept the monthly prompt. It is simple, and PiP is opt-in per use.
  2. Use `SCContentSharingPicker`, the system window picker, for the first selection. It avoids the
     monthly prompt but adds a system picker step, which is clunky.

  Recommendation: start with option 1, and measure how annoying it is in practice before adding
  the picker.

## Persistence
- PiP is live only and is not saved. A PiP panel is tied to a live window, and windows are
  re-matched after a relaunch, so restoring PiP could show the wrong window. After a relaunch the
  user re-opens PiP with one click.
- If saving is wanted later: `GroupTab.pipFrame: CGRect?` in TandemCore (needs an ADR). It would
  hold no handles.

## Architecture
- A new target, `WindowMirror`, the only module that imports ScreenCaptureKit. It contains:
  - a `MirrorSession` actor: stream lifecycle, fps changes, pause and resume, and errors as
    `WindowEngineError`-like cases (`permissionDenied`, `windowGone`, `captureFailed`);
  - `MirrorPanel`, the AppKit panel and layer.
- Coordinator:
  - `startPictureInPicture(tabID)` / `endPictureInPicture(tabID)`.
  - It listens for the window's disappearance, which ends PiP, and for tab selection, which
    auto-hides it.
  - It makes `isMirrored(window)` part of `minimizesWhenInactive` and the background timers.
- Control: `windows.pip {window, on}` so agents can put a test runner in PiP while they work. This
  fits the "Claude can work and show the user" goal: an agent can open a build window in PiP next
  to the user's work.

## Risks and unknowns (to settle in a spike before building)
1. Whether capturing a covered window of every app works: Electron, Chrome with GPU compositing,
   and Metal apps. It is expected to work, since ScreenCaptureKit captures the window's surface,
   but it needs to be measured across our compatibility list.
2. CPU and memory at 5 and 15 fps, with one and with three PiP panels.
3. Behaviour when the source window moves to another Space. The capture continues, but this needs
   to be checked.
4. Windows that are excluded from capture, such as DRM video (they show black). Show "This window
   can't be shown in picture in picture" instead of a black box.
5. The monthly re-prompt on macOS 15/26, and how annoying it is in practice.

## Plan
1. Spike (`Spikes/MirrorSpike`, about a day): capture a covered FixtureApp window and a covered
   Chrome window into a panel, and measure CPU, latency and the re-prompt behaviour. Needs the
   owner present, because of the Screen Recording prompt.
2. ADR-0017 with the measured numbers.
3. Build it behind the tab context menu and ⌃⌥P, with tests through a `FakeMirror`, as with
   `FakeWindowEngine`.

## Spike results (2026-12-26, `Spikes/MirrorSpike`)
Setup: MacBook (Apple Silicon), one 1440×900 display, macOS 15.7. The panel was 480 pt wide
(960 px). Each run lasted 12 s and the first 2 s were dropped. "cpu" is the mirroring process only;
WindowServer was 28–40 % throughout with the owner's apps open, and its baseline was 32 % before
any capture.

| Source | State | fps asked | Frames/s delivered | Non-blank | First frame | CPU (ours) | replayd | Memory |
|---|---|---|---|---|---|---|---|---|
| Ticker (changes at 30 Hz) | covered by 10 windows | 5 | 5.1 | 100 % | 0.25 s | 3.0 % | 0.5 % | 10 MB |
| Ticker | covered | 15 | 15.0 | 100 % | 0.09 s | 2.5 % | 0.8 % | 10 MB |
| Ticker | covered | 30 | 30.0 | 100 % | 0.06 s | 4.9 % | 1.9 % | 10 MB |
| Chrome (background tab) | covered | 5 | 0.0 (static page: idle frames) | 99 % | 0.08 s | 4.3 % | 0.1 % | 10 MB |
| VS Code (background tab) | covered | 5 | 0.3 | 100 % | 0.07 s | 0.8 % | 0.3 % | 10 MB |
| Chrome (second window) | covered | 5 | 0.1 | 99 % | 0.07 s | 0.5 % | 0.3 % | 10 MB |
| Ticker | **minimized** | 5 | **0** (no frames at all) | n/a | never | 0.1 % | n/a | 9 MB |

Findings:
1. **Covered windows are captured live and correctly.** Chrome (GPU compositing) and VS Code
   (Electron) were not black. This is the background-tab case PiP needs, and it works.
2. **Cost is small.** It is under 5 % of one core even at 30 fps, and about 10 MB. Static
   windows cost almost nothing, because ScreenCaptureKit sends "idle" instead of frames. The CPU
   for the static Chrome run (4.3 %) comes mostly from the spike's own once-per-second analysis
   and setup.
3. **Minimized windows produce no frames.** This confirms that PiP tabs must be exempt from
   minimizing (ADR-0004 fallback, ADR-0012 auto-minimize), as split panes already are. The panel
   should show the last frame plus "Minimized" when that happens anyway.
4. **The first frame arrives in under 0.25 s,** so opening PiP feels instant.
5. **Permission.** One Screen Recording grant was enough. While the permission was missing,
   `CGRequestScreenCaptureAccess` returned false and ScreenCaptureKit failed with
   `-3801 "user declined TCCs"`, which is easy to detect and surface. The monthly re-prompt on
   macOS 15 was not observed, because it needs time to pass.

Decision input for ADR-0017: build it. Default to 5 fps, rising to 15 fps on hover. Keep 30 fps as
an option for video-like sources.

## Hidden apps (2026-12-26)
- `MirrorSpike ticker --hide` hides the ticker's app, then `mirror` captures its window at 15 fps for 8 s. Result: 0 complete frames (same as a minimized window).
- So a PiP source window must stay visible: its app can't be hidden and the window can't be minimized. It stays in Mission Control.
- The owner chose to keep the current behavior: no minimizing to clean up Mission Control. Other windows of the app in use, and the PiP source's app, stay visible there. There is no public way to minimize without the animation.
