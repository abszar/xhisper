# Pill app icon — design

Date: 2026-12-11. Status: owner's decisions final (picked from the interactive
mockup `docs/mockups/pill-app-icon.html`, which is not in git: this spec carries
its numbers and its two algorithms). Items tagged **[my call]** were decided by
the plan writer, not the owner.

## Intent

While dictating, the status pill shows which app the text will land in.

## Goals (owner)

- **Pocket**: the pill's outline grows a small pocket on its top edge, centred
  over the 17 bars, holding the app's icon. Nothing inside the pill moves
  (still 310 x 38, 17 bars, label, History chip).
- **Colours**: the 17 bars take colours sampled from that icon, left to right.
- The app is the frontmost one when the pill appears, never Xhisper itself;
  the pill keeps following the frontmost app while the dictation pill is up
  (poll about every 0.5 s) and changes icon + colours on a switch.
- Two xhisperrc keys, `pill-app-icon` and `pill-app-colors`, both default true.
- No icon available, or feature off: exactly today's pill.

## Non-goals

- Linux (`xhisper-notify`): later port. This change leaves Linux behaviour
  untouched, marks the README row ⏳ and hands over a ready-to-paste prompt.
- The `learned` pill: no pocket, no colours.
- App name text, per-app settings, a History/Stats use of the icon (a second
  plan consumes `macos/AppIcon.swift`).

## Anti-goals

- The pocket must not take clicks: only the History chip's hit area does.
- The pill must not move on screen, resize, or get a second window.
- Failed must never look like an app colour: coral always wins.
- Nothing dictated in logs; nothing new in argv; no window titles logged.

## Constraints

- Pure Swift (no AppKit) for geometry, timings and the sampler, selftested by
  `make check`; the sampler takes raw RGBA bytes.
- New constants live in `PillLayout.swift` (Mac points = GTK logical pixels) so
  the Linux port copies them.
- `macos/AppIcon.swift` has exactly:
  `enum AppIcon { static func image(bundleID: String) -> NSImage?; static func name(bundleID: String) -> String?; static func frontmost(excluding ownBundleID: String) -> (bundleID: String, pid: pid_t)? }`
- The overlay gets its settings from environment variables exported by
  `xhisper.sh` (`XHISPER_RECORDING`, `XHISPER_HISTORYFLAG`,
  `XHISPER_OVERLAY_MAX_SECONDS`); no Swift code reads xhisperrc. The two new
  keys follow that.

## Approaches considered

- Config: env exported by `xhisper.sh` (chosen, existing pattern) vs. the
  overlay parsing xhisperrc (a second parser to keep in step).
- Room for the pocket: grow the existing panel upward by 22 (chosen: one
  window, one fade, pill's bottom-left unchanged) vs. a second child panel
  (two windows to move and fade together).
- Following the app: 0.5 s poll in the existing 60 Hz tick (owner's choice)
  vs. `NSWorkspace.didActivateApplicationNotification`.
- Motion: tweens on the pill's clock (`PillTween`, chosen: testable, frame-rate
  independent) vs. the mockup's per-frame `h += (target - h) * 0.17`.

## Design

Pill coordinates: points, y down, pill top = 0, pill 310 x 38.

### Pocket

- Height 22 above the top edge, 36 wide, centre x = 74 (padLeft 16 + bar
  block 116 / 2), so x 56...92. Top corner radius 12, concave fillet radius 7
  where it meets the capsule.
- Outline for a rise `h` in 0...22 (`pocketPath(h, c)` in the mockup): top
  corner radius `min(12, h * 0.55)`, fillet `min(7, h * 0.32)`; under
  `h = 0.5` it is the plain capsule. One closed path, capsule included, so
  fill, 1 pt edge and both shadows follow it.
- Icon 22 x 22 centred on x 74, top at `y = 2 - h` (-20...2 when up), opacity
  `max(0, (h - 6) / 16)`.
- The panel needs 22 more above the pill: top margin 52 instead of
  `PillLayout.shadowMargin` 30 (the ambient shadow, blur 18 y 6, needs about
  12 above the pocket; 30 - 22 = 8 would clip it). Only pills that can have a
  pocket get the taller panel **[my call]**. The panel's bottom-left and the
  pill's place on screen do not change. Checked: the panel's top is 145 pt
  above the bottom of the visible frame, so no screen edge clips it.

### Motion

- Rise: starts 0.26 s after the pill's entry starts, 0.3 s ease-out
  (`Curve.out`) **[my call: a tween for the mockup's per-frame easing]**. An
  icon that only becomes available later rises from that moment.
- Sink: before the exit starts, 0.2 s (`Curve.in`), then the usual 16 pt /
  0.32 s exit. This delays every exit of a pocket pill by 0.2 s, timed ones
  included **[my call; the mockup holds 0.52 s, which is demo pacing]**. The
  rise into the History window (chip click, double tap) does not sink first:
  the pocket fades with the pill **[my call]**.
- App switch: the old icon scales 1 -> 0.8 over 0.12 s, the new one 0.8 -> 1
  over 0.12 s (the mockup's `.swap`); bar colours change over 0.2 s, starting
  at the swap.
- Reduce Motion: pocket at full height from the first frame, no sink, icon
  and colours change at once.

### Colour sampling (`samplePalette` in the mockup)

Input: the icon stretched into 34 x 24 pixels, straight (not premultiplied)
RGBA, sRGB **[my call: CoreGraphics bitmaps are premultiplied, so the bytes
are un-premultiplied first; the mockup's canvas gives straight alpha]**.

1. 17 columns of 2 px. In each, look at pixels with alpha >= 200 (`seen`).
2. A pixel is vivid when saturation `(max - min) / max` >= 0.3 and max
   channel >= 70.
3. Each vivid pixel goes into one of 12 hue bins: `h` = `((g - b) / d) mod 6`
   when max is r, `(b - r) / d + 2` when g, `(r - g) / d + 4` when b
   (`d = max - min`, `mod` keeps the sign); bin = `floor(((h + 6) mod 6) * 2) mod 12`;
   weight `sat * max / 255`; the bin sums `r * w, g * w, b * w, w`.
4. The column's colour is the weighted mean of the heaviest bin (first one on
   a tie). The column is valid when `seen > 0` and `vivid / seen > 0.12`.
5. Fewer than 5 valid columns: no palette (ink bars as today).
6. An invalid column takes the nearest valid one (the left one on a tie).
7. Smooth across columns 1-2-1 (edges repeat).
8. Luminance `(0.299 r + 0.587 g + 0.114 b) / 255`; under 0.6, mix toward
   white by `(0.6 - lum) / (1 - lum)`. Then 92 % colour + 8 % ink
   (237, 232, 217), rounded.

Reference values: pure red -> (254, 119, 118); (255, 200, 0) -> (254, 203, 17);
Claude's orange (217, 119, 87) -> (221, 138, 109); uniform grey, black
(max < 70) or transparent -> no palette.

### State rules

- Bar opacity per state unchanged (Transcribing / Editing 0.55, No sound 0.35,
  Cancelled 0.30).
- Failed: coral bars whatever the app (palette ignored).
- Silent / Cancelled keep today's look: read as ink bars, palette ignored like
  Failed **[my call on the reading]**. The pocket stays on every dictation
  state.
- App colours therefore show in Recording, Transcribing, Editing only.
- Following the frontmost app goes on while the pill is in one of those three
  states; a pill in a final state looks once **[my call]**.
- Frontmost app unknown, without a bundle id, or Xhisper itself: keep what the
  pill shows (nothing at the start = today's pill). A switch to an app with no
  icon sinks the pocket and returns the bars to ink **[my call]**.

### Config

- xhisperrc `pill-app-icon : true`, `pill-app-colors : true`. `xhisper.sh`
  exports `XHISPER_PILL_APP_ICON` and `XHISPER_PILL_APP_COLORS`; the overlay
  treats unset, empty or `true` as on, anything else as off **[my call: names
  and rule]**. The keys are independent: icon off + colours on gives coloured
  bars without a pocket **[my call]**.

### Developer aids **[my call]**

No task before the last may need the screen, so two headless checks are added:
`Xhisper appicon BUNDLE_ID` (prints the app's name and its 17 colours or
`ink`) and `Xhisper notify STATE --snapshot FILE [--app BUNDLE_ID]` (draws that
pill once into a PNG; no window, no pid file, no signal to the live overlay).

## Left to the builder

- Caching (icon bitmap at 22 pt, palette per bundle id).
- How the 1 pt inner edge follows the pocket outline, as long as a pill
  without a pocket draws exactly as today.
- Private names inside `Overlay.swift` beyond those the plan fixes.

## Open questions

None: the owner accepted every default marked (call) on 2026-12-11. See "Settled questions" at the end of the plan.
