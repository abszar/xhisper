# Pill App Icon Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** On macOS, the dictation pill grows a pocket over its 17 bars holding the icon of the app the text will land in, and the bars take colours sampled from that icon.

**Architecture:** Geometry, timings and the colour sampler are pure Swift (`PillLayout.swift`, new `PillPocket.swift`, new `IconPalette.swift`), selftested by `make check`. A small AppKit helper `AppIcon.swift` resolves the frontmost app and its icon. `Overlay.swift` grows its panel 22 pt upward (bottom-left unchanged), draws the pocket outline, the icon and per-bar colours, and polls the frontmost app every 0.5 s. `xhisper.sh` hands the two new config keys to the overlay as environment variables, like its other overlay settings.

**Tech Stack:** Swift compiler in Swift 5 mode (`swiftc -O -swift-version 5 -target $(uname -m)-apple-macos13.0`), AppKit + CoreGraphics, bash; no new dependency, no new permission.

**Spec:** `docs/superpowers/specs/2026-12-11-pill-app-icon-design.md` (numbers, the sampling algorithm in 8 steps, state rules). Visual reference: `docs/mockups/pill-app-icon.html` (not in git; one ~90 KB line starts `const ICONS =`: never read it, use `grep -v 'const ICONS' docs/mockups/pill-app-icon.html`).

## Global Constraints

- macOS only. Linux behaviour unchanged: `xhisper-notify`, `xhisper-history`, `xhisper-hotkey`, `xhisper-tray`, `xhisper-learn`, `xhispertool.c`, `tests/` are not edited. Platform split as in CLAUDE.md (`if [ "$OS" = "Darwin" ]`, Swift only in `macos/`).
- Feature off or no icon: exactly today's pill (same panel size, same drawing).
- The pill stays 310 x 38 at the same place on screen; only the History chip's hit area takes clicks.
- Privacy: never log dictated text or window titles; nothing new in argv.
- Numbers come from the spec; new constants go in `macos/PillLayout.swift` (Mac points = GTK logical pixels) so the Linux port can copy them.
- `macos/AppIcon.swift` keeps exactly: `enum AppIcon { static func image(bundleID: String) -> NSImage?; static func name(bundleID: String) -> String?; static func frontmost(excluding ownBundleID: String) -> (bundleID: String, pid: pid_t)? }` (a second plan consumes it).
- Commits: one per task, directly on `main`, pushed to `origin main` after each task. The owner gave standing approval (2026-12-11): do not ask before committing or pushing. No `Co-Authored-By`, no AI attribution. Messages extremely concise. Never commit `docs/mockups/` (local only, the repo is public) or `.DS_Store`.
- Execution: subagent-driven (fresh subagent per task, review between tasks).
- The owner is often away from this Mac. Tasks 1-6 send no synthetic keys or clicks, drive no window and need no screen: they are verified with `make`, `make check` and the two headless commands of Tasks 3 and 4. Everything on screen is in Task 7, which asks first.
- Never start a dev server or a GUI; never `pkill` anything but xhisper's own processes.
- Keyboard is French AZERTY; say keys as Alt (Option), Control, ⌘.

## Review Focus

1. **Coordinates under the taller panel.** The top margin changes from 30 to 52 in three conversions (view draw, view click point, pointer hover). A missed one shifts the History chip's hit area by 22 pt or lets the pocket take clicks. Expected: pill at the same place, clicks only on the chip, a click on the pocket reaches the app below. Pinned: Task 1 (`PillLayout.pillPoint`, `topInset`), Task 4 Step 5 (grep), Task 7 step 7.
2. **Failed next to an orange app.** Claude's palette (221, 138, 109) sits close to the Failed coral (232, 115, 102). Expected: Failed bars are the exact coral, also in the middle of an app switch. Pinned: Task 2 (`barColor` with `coralMix` 1), Task 5 snapshot, Task 7 step 8.
3. **Icons with no usable colour.** Grey, black, transparent, mostly white, or with colour only in a thin fringe. Expected: ink bars, pocket still shown, no crash, no hue picked from antialiasing. Pinned: Task 2 (grey / black / alpha / 12 % / 5-column tests), Task 3 Step 3 (real icons).
4. **The pocket across the in-place hand-off.** `update(to:)` must not restart the rise or drop the icon; a `done` that arrives while the pocket is still rising must sink from where it is. Expected: no jump from Recording to Transcribing to the exit. Pinned: Task 1 (`pocketRise`, `exitDelay`, retarget test), Task 4 Step 3 (rule), Task 7 step 1.
5. **Frontmost app that changes, quits, has no bundle id, or is Xhisper.** Expected: the icon follows a switch within about 0.5 s; otherwise the pill keeps what it shows; Xhisper's own icon never appears. Pinned: Task 1 (`nextApp`), Task 3 (`frontmost(excluding:)`), Task 7 step 4.

---

## File Structure

```
macos/PillLayout.swift     + pocket/icon constants, topInset, pillPoint, usesPalette; PillMotion pocket timings   [logic, selftested]
macos/PillPocket.swift     new: outline path, icon rect/opacity, enabled(), shows(), nextApp()                    [logic, selftested]
macos/IconPalette.swift    new: RGB, sample(rgba:), straight(premultiplied:), mix, barColor, ink, coral           [logic, selftested]
macos/AppIcon.swift        new: enum AppIcon (fixed interface), iconPixels(_:), AppIconCommand (`appicon`)        [AppKit]
macos/Overlay.swift        pocket, icon, app following, bar colours, sink before exit, --snapshot
macos/main.swift           `appicon` case
macos/tests/main.swift     selftests for the three logic files
Makefile                   LOGIC_SOURCES += PillPocket.swift IconPalette.swift (APP_SOURCES is a wildcard)
xhisper.sh                 two config keys, one export line
default_xhisperrc          the two keys
README.md, CLAUDE.md       docs
```

---

### Task 1: Pocket geometry and timings (pure)

**Files:**
- Modify: `macos/PillLayout.swift`, `macos/tests/main.swift`, `Makefile` (`LOGIC_SOURCES` gets `macos/PillPocket.swift`)
- Create: `macos/PillPocket.swift`

**Interfaces:**
- Produces, in `enum PillLayout`:
  - `static let pocketHeight: CGFloat = 22`, `pocketWidth: CGFloat = 36`, `pocketTopRadius: CGFloat = 12`, `pocketTopRatio: CGFloat = 0.55`, `pocketFillet: CGFloat = 7`, `pocketFilletRatio: CGFloat = 0.32`, `pocketMinRise: CGFloat = 0.5`
  - `static var pocketCentreX: CGFloat` (`padLeft + barBlockWidth / 2` = 74)
  - `static let iconSize: CGFloat = 22`, `iconTop: CGFloat = 2`, `iconFadeFrom: CGFloat = 6`, `iconFadeSpan: CGFloat = 16`
  - `static func topInset(pocket: Bool) -> CGFloat` (`shadowMargin`, plus `pocketHeight` when true)
  - `static func pillPoint(screen: CGPoint, panelFrame: CGRect, topInset: CGFloat) -> CGPoint` (screen point, y up, to pill coordinates, y down: `x - minX - shadowMargin`, `maxY - topInset - y`)
  - `static func usesPalette(_ state: String) -> Bool` (true for recording, transcribing, editing)
- Produces, in `enum PillMotion`:
  - `static let pocketDelay = 0.26, pocketRiseSeconds = 0.3, pocketSinkSeconds = 0.2, iconSwapSeconds = 0.12, colorSeconds = 0.2, appPollSeconds = 0.5`, `static let iconSwapScale: CGFloat = 0.8`
  - `static func pocketRise(entryStart: Double, now: Double, reduceMotion: Bool) -> PillTween` (0 to 22, starting at `max(entryStart + pocketDelay, now)`, `Curve.out`; Reduce Motion: `PillTween(22)`)
  - `static func exitDelay(rise: CGFloat, reduceMotion: Bool) -> Double` (`pocketSinkSeconds` when the pocket is up, 0 under `pocketMinRise` or Reduce Motion)
  - `static func iconSwap(elapsed: Double, reduceMotion: Bool) -> (scale: CGFloat, old: Bool)` (first 0.12 s: old icon, 1 down to 0.8 on `Curve.std`; next 0.12 s: new icon, 0.8 up to 1; after, or under Reduce Motion: `(1, false)`)
- Produces, in `enum PillPocket` (`macos/PillPocket.swift`, imports CoreGraphics + Foundation only):
  - `static func outline(rise: CGFloat, width: CGFloat = PillLayout.width) -> CGPath`
  - `static func iconRect(rise: CGFloat, scale: CGFloat = 1) -> CGRect` (scaled about its centre)
  - `static func iconAlpha(rise: CGFloat) -> CGFloat`
  - `static func enabled(_ value: String?) -> Bool` (nil, empty or `"true"`)
  - `static func shows(state: String) -> Bool` (false only for `learned`)
  - `static func nextApp(current: String?, front: String?, own: String) -> String?` (the bundle id to switch to, nil = keep)

- [ ] **Step 1: Write the failing tests** — append to `macos/tests/main.swift`, before `// --- MenuBarLogic ---`:

```swift
// --- Pill pocket (app icon over the bars; spec 2026-12-11) ---
check(PillLayout.pocketCentreX == 74 && PillLayout.pocketHeight == 22 && PillLayout.pocketWidth == 36, "pocket 36 x 22, centred on the bars (x 74)")
check(PillLayout.topInset(pocket: false) == 30 && PillLayout.topInset(pocket: true) == 52, "the panel grows 22 above, only for a pocket pill")
let pocketUp = PillPocket.outline(rise: 22), upBox = pocketUp.boundingBoxOfPath
check(near(Double(upBox.minX), 0) && near(Double(upBox.maxX), 310) && near(Double(upBox.minY), -22) && near(Double(upBox.maxY), 38), "outline: the capsule plus 22 above")
check(pocketUp.contains(CGPoint(x: 74, y: -21)) && pocketUp.contains(CGPoint(x: 155, y: 19)) && !pocketUp.contains(CGPoint(x: 74, y: -23))
      && !pocketUp.contains(CGPoint(x: 2, y: 2)), "pocket and capsule are one shape")
check(!pocketUp.contains(CGPoint(x: 57, y: -21.5)) && pocketUp.contains(CGPoint(x: 60, y: -18)), "top corners radius 12")
check(pocketUp.contains(CGPoint(x: 55, y: -1)) && !pocketUp.contains(CGPoint(x: 51, y: -5))
      && pocketUp.contains(CGPoint(x: 93, y: -1)) && !pocketUp.contains(CGPoint(x: 97, y: -5)), "concave fillets radius 7 on both sides")
let pocketHalf = PillPocket.outline(rise: 10)
check(pocketHalf.contains(CGPoint(x: 74, y: -9)) && !pocketHalf.contains(CGPoint(x: 74, y: -11))
      && !pocketHalf.contains(CGPoint(x: 56.5, y: -9.5)), "outline follows the rise, radii scale (5.5 and 3.2 at 10)")
let pocketDown = PillPocket.outline(rise: 0.4)
check(near(Double(pocketDown.boundingBoxOfPath.minY), 0) && !pocketDown.contains(CGPoint(x: 74, y: -0.2)), "under 0.5 it is the plain capsule")
check(PillPocket.iconRect(rise: 22) == CGRect(x: 63, y: -20, width: 22, height: 22) && PillPocket.iconRect(rise: 0).minY == 2, "icon 22 x 22 on x 74, top at 2 - rise")
let iconDip = PillPocket.iconRect(rise: 22, scale: 0.8)
check(near(Double(iconDip.midX), 74) && near(Double(iconDip.midY), -9) && near(Double(iconDip.width), 17.6), "the icon scales about its centre")
check(PillPocket.iconAlpha(rise: 22) == 1 && PillPocket.iconAlpha(rise: 14) == 0.5 && PillPocket.iconAlpha(rise: 6) == 0 && PillPocket.iconAlpha(rise: 3) == 0, "icon opacity (rise - 6) / 16")
let tallPanel = CGRect(x: 100, y: 200, width: 370, height: 120)  // 310 x 38, margins 30, top inset 52
check(PillLayout.pillPoint(screen: CGPoint(x: 130, y: 268), panelFrame: tallPanel, topInset: 52) == CGPoint(x: 0, y: 0), "pill top-left under the taller panel")
check(PillLayout.pillPoint(screen: CGPoint(x: 130, y: 268), panelFrame: CGRect(x: 100, y: 200, width: 370, height: 98), topInset: 30) == CGPoint(x: 0, y: 0),
      "no pocket: today's conversion, same place on screen")
let onPocket = PillLayout.pillPoint(screen: CGPoint(x: 204, y: 278), panelFrame: tallPanel, topInset: 52)
check(onPocket == CGPoint(x: 74, y: -10) && !CGRect(x: 0, y: 0, width: 310, height: 38).contains(onPocket)
      && !PillLayout.hitRect(pillWidth: 310, chip: pillChip).contains(onPocket), "the pocket is outside the pill's rect and the chip's hit area")
let rise = PillMotion.pocketRise(entryStart: 100, now: 100, reduceMotion: false)
check(rise.value(at: 100) == 0 && rise.value(at: 100.25) == 0 && rise.value(at: 100.6) == 22 && rise.value(at: 100.41) > 11, "the pocket rises 0.26 s after the entry, 0.3 s ease-out")
let lateRise = PillMotion.pocketRise(entryStart: 100, now: 103, reduceMotion: false)
check(lateRise.value(at: 103) == 0 && lateRise.value(at: 103.31) == 22, "an icon that comes later rises from then")
check(PillMotion.pocketRise(entryStart: 100, now: 100, reduceMotion: true).value(at: 100) == 22, "Reduce Motion: pocket up at once")
check(PillMotion.exitDelay(rise: 22, reduceMotion: false) == 0.2 && PillMotion.exitDelay(rise: 9, reduceMotion: false) == 0.2
      && PillMotion.exitDelay(rise: 0.3, reduceMotion: false) == 0 && PillMotion.exitDelay(rise: 22, reduceMotion: true) == 0, "the pocket sinks 0.2 s before the exit")
let sink = rise.retarget(0, at: 100.35, duration: PillMotion.pocketSinkSeconds, curve: .in)
check(sink.value(at: 100.35) == rise.value(at: 100.35) && sink.value(at: 100.56) == 0, "a done during the rise sinks from where the pocket is")
let swapStart = PillMotion.iconSwap(elapsed: 0, reduceMotion: false), swapMid = PillMotion.iconSwap(elapsed: 0.12, reduceMotion: false)
check(swapStart.scale == 1 && swapStart.old && swapMid.scale == 0.8 && !swapMid.old && PillMotion.iconSwap(elapsed: 0.3, reduceMotion: false) == (1, false),
      "app switch: the old icon dips to 0.8 in 0.12 s, the new one grows back in 0.12 s")
check(PillMotion.iconSwap(elapsed: 0, reduceMotion: true) == (1, false), "Reduce Motion: the icon just changes")
check(PillPocket.enabled(nil) && PillPocket.enabled("") && PillPocket.enabled("true") && !PillPocket.enabled("false") && !PillPocket.enabled("0"),
      "pill-app-icon / pill-app-colors: on unless set to something else than true")
check(PillPocket.shows(state: "recording") && PillPocket.shows(state: "error") && PillPocket.shows(state: "cancelled") && !PillPocket.shows(state: "learned"),
      "pocket on every dictation state, never on Learned")
check(PillLayout.usesPalette("recording") && PillLayout.usesPalette("transcribing") && PillLayout.usesPalette("editing")
      && !PillLayout.usesPalette("error") && !PillLayout.usesPalette("silent") && !PillLayout.usesPalette("cancelled"), "app colours only while recording, transcribing, editing")
let ownID = "io.github.abszar.xhisper"
check(PillPocket.nextApp(current: nil, front: "com.google.Chrome", own: ownID) == "com.google.Chrome"
      && PillPocket.nextApp(current: "com.google.Chrome", front: "com.google.Chrome", own: ownID) == nil
      && PillPocket.nextApp(current: "com.google.Chrome", front: nil, own: ownID) == nil
      && PillPocket.nextApp(current: "com.google.Chrome", front: "", own: ownID) == nil
      && PillPocket.nextApp(current: "com.google.Chrome", front: ownID, own: ownID) == nil, "follow the frontmost app; keep the last one when none or when it is Xhisper")
```

- [ ] **Step 2: Run** `make check` → FAIL to compile (`cannot find 'PillPocket' in scope`), after adding `macos/PillPocket.swift` to `LOGIC_SOURCES`.

- [ ] **Step 3: Implement.** Constants and functions as in Interfaces. `outline` is the only body the tests do not fully determine; build it with tangent arcs (`CGMutablePath.addArc(tangent1End:tangent2End:radius:)`), pill coordinates, y down:

```
rise < 0.5: the plain capsule, CGPath(roundedRect: (0, 0, width, 38), cornerWidth: 19, cornerHeight: 19)
else: rt = min(12, rise * 0.55), rf = min(7, rise * 0.32), L = 74 - 18, R = 74 + 18, y = -rise
move (19, 0) · line (L - rf, 0) · arc via (L, 0) to (L, -rf), rf · line (L, y + rt) · arc via (L, y) to (L + rt, y), rt
· line (R - rt, y) · arc via (R, y) to (R, y + rt), rt · line (R, -rf) · arc via (R, 0) to (R + rf, 0), rf
· line (width - 19, 0) · arc via (width, 0) to (width, 19), 19 · arc via (width, 38) to (width - 19, 38), 19
· line (19, 38) · arc via (0, 38) to (0, 19), 19 · arc via (0, 0) to (19, 0), 19 · close
```

- [ ] **Step 4: Run** `make check` → `selftest: all passed`; `make` → builds.

- [ ] **Step 5: Commit and push:** `feat(macos): pill pocket geometry and timings`

---

### Task 2: Icon palette sampler (pure)

**Files:**
- Create: `macos/IconPalette.swift` (Foundation only)
- Modify: `macos/tests/main.swift`, `Makefile` (`LOGIC_SOURCES` gets `macos/IconPalette.swift`)

**Interfaces:**
- Produces, in `enum IconPalette`:
  - `struct RGB: Equatable { var r, g, b: Double; init(_ r: Double, _ g: Double, _ b: Double) }` (0...255)
  - `static let ink = RGB(237, 232, 217)`, `static let coral = RGB(232, 115, 102)`
  - `static let columns = 17, sampleWidth = 34, sampleHeight = 24`
  - `static func sample(rgba: [UInt8]) -> [RGB]?` (straight RGBA, row-major, exactly `34 * 24 * 4` bytes, else nil; 17 colours with whole-number channels, or nil = ink bars)
  - `static func straight(premultiplied: [UInt8]) -> [UInt8]` (per pixel `min(255, round(c * 255 / a))`, zeros when `a == 0`)
  - `static func mix(_ a: RGB, _ b: RGB, _ t: Double) -> RGB` (returns `a` at `t <= 0` and `b` at `t >= 1` exactly: no float residue, Failed must be the exact coral)
  - `static func barColor(from: RGB, to: RGB, progress: Double, paletteMix: Double, coralMix: Double) -> RGB` (`mix(mix(ink, mix(from, to, progress), paletteMix), coral, coralMix)`)

- [ ] **Step 1: Write the failing tests** — append before `// --- MenuBarLogic ---`:

```swift
// --- IconPalette (17 bar colours from an app icon; spec "Colour sampling") ---
func iconBytes(_ f: (Int, Int) -> [UInt8]) -> [UInt8] { (0..<24).flatMap { y in (0..<34).flatMap { x in f(x, y) } } }
let pxRed: [UInt8] = [255, 0, 0, 255], pxBlue: [UInt8] = [0, 0, 255, 255], pxGrey: [UInt8] = [128, 128, 128, 255], pxGreen: [UInt8] = [0, 255, 0, 255]
let redBar = IconPalette.RGB(254, 119, 118), blueBar = IconPalette.RGB(148, 147, 252), seamA = IconPalette.RGB(222, 128, 158), seamB = IconPalette.RGB(170, 141, 224)
check(IconPalette.sample(rgba: iconBytes { _, _ in pxRed }) == Array(repeating: redBar, count: 17), "pure red, lifted to luminance 0.6, 8 % ink: 254,119,118")
check(IconPalette.sample(rgba: iconBytes { _, _ in pxGrey }) == nil, "grey icon: no palette (ink bars)")
check(IconPalette.sample(rgba: iconBytes { _, _ in [255, 0, 0, 0] }) == nil && IconPalette.sample(rgba: iconBytes { _, _ in [255, 0, 0, 199] }) == nil, "pixels under alpha 200 are not seen")
check(IconPalette.sample(rgba: iconBytes { _, _ in [255, 0, 0, 200] })?.first == redBar, "alpha 200 counts")
check(IconPalette.sample(rgba: iconBytes { _, _ in [69, 0, 0, 255] }) == nil && IconPalette.sample(rgba: iconBytes { _, _ in [70, 0, 0, 255] }) != nil, "black icon: max channel under 70 is not vivid")
check(IconPalette.sample(rgba: iconBytes { x, _ in x < 8 ? pxRed : pxGrey }) == nil, "4 coloured columns of 17: still ink")
check(IconPalette.sample(rgba: iconBytes { x, _ in x < 10 ? pxRed : pxGrey }) == Array(repeating: redBar, count: 17), "5 coloured columns: the grey ones take the nearest colour")
check(IconPalette.sample(rgba: iconBytes { _, y in y < 14 ? pxRed : pxGreen }) == Array(repeating: redBar, count: 17), "a column keeps its winning hue, not the average (Chrome)")
check(IconPalette.sample(rgba: iconBytes { _, y in y < 10 ? pxRed : pxGreen })?.first == IconPalette.RGB(26, 253, 25), "green wins when it covers more")
check(IconPalette.sample(rgba: iconBytes { x, y in x % 2 == 0 && y < 5 ? pxRed : pxGrey }) == nil
      && IconPalette.sample(rgba: iconBytes { x, y in x % 2 == 0 && y < 6 ? pxRed : pxGrey })?.first == redBar, "a column counts over 12 % vivid (5 of 48 no, 6 of 48 yes)")
let split = IconPalette.sample(rgba: iconBytes { x, _ in x < 16 ? pxRed : pxBlue }) ?? []
check(split.count == 17 && Array(split.prefix(7)) == Array(repeating: redBar, count: 7) && split[7] == seamA && split[8] == seamB
      && Array(split.suffix(8)) == Array(repeating: blueBar, count: 8), "left to right, 1-2-1 smoothing at the seam")
let gapped = IconPalette.sample(rgba: iconBytes { x, _ in x < 6 ? pxRed : (x >= 28 ? pxBlue : pxGrey) }) ?? []
check(gapped.count == 17 && gapped[7] == redBar && gapped[8] == seamA && gapped[9] == seamB && gapped[10] == blueBar, "grey columns take the nearest colour, the left one on a tie")
check(IconPalette.sample(rgba: iconBytes { _, _ in [255, 200, 0, 255] })?.first == IconPalette.RGB(254, 203, 17), "a light colour is not lifted, only mixed 8 % with ink")
let claudeBar = IconPalette.RGB(221, 138, 109)
check(IconPalette.sample(rgba: iconBytes { _, _ in [217, 119, 87, 255] })?.first == claudeBar, "Claude's orange")
check(IconPalette.sample(rgba: [255, 0, 0, 255]) == nil && IconPalette.sample(rgba: []) == nil, "wrong byte count: no palette, no crash")
check(IconPalette.straight(premultiplied: [100, 50, 0, 200, 9, 9, 9, 0, 7, 8, 9, 255]) == [128, 64, 0, 200, 0, 0, 0, 0, 7, 8, 9, 255], "un-premultiply before sampling")
check(IconPalette.barColor(from: claudeBar, to: claudeBar, progress: 1, paletteMix: 1, coralMix: 1) == IconPalette.coral
      && IconPalette.barColor(from: IconPalette.ink, to: claudeBar, progress: 0.4, paletteMix: 0.7, coralMix: 1) == IconPalette.coral, "Failed is the exact coral whatever the app, even mid-switch")
check(IconPalette.barColor(from: claudeBar, to: claudeBar, progress: 1, paletteMix: 0, coralMix: 0) == IconPalette.ink, "states without app colours: ink")
check(IconPalette.barColor(from: IconPalette.ink, to: claudeBar, progress: 1, paletteMix: 1, coralMix: 0) == claudeBar
      && IconPalette.barColor(from: IconPalette.RGB(0, 0, 0), to: IconPalette.RGB(100, 200, 50), progress: 0.5, paletteMix: 1, coralMix: 0) == IconPalette.RGB(50, 100, 25),
      "app switch: each bar crossfades to its new colour")
```

- [ ] **Step 2: Run** `make check` → FAIL to compile (`cannot find 'IconPalette' in scope`).

- [ ] **Step 3: Implement.** `sample` is the spec's "Colour sampling" steps 1-8, ported as written: JavaScript's `%` is `truncatingRemainder`, the heaviest bin is the first one on a tie (strict `>`), the nearest valid column tries left before right at each distance, rounding is `.rounded()`. Do not tune a threshold to make a real icon look better: report it.

- [ ] **Step 4: Run** `make check` → `selftest: all passed`.

- [ ] **Step 5: Commit and push:** `feat(macos): icon palette sampler`

---

### Task 3: `AppIcon` helper and the `appicon` check

**Files:**
- Create: `macos/AppIcon.swift`
- Modify: `macos/main.swift` (case `"appicon"`, usage string, header comment)

**Interfaces:**
- Consumes: `IconPalette.sample(rgba:)`, `IconPalette.straight(premultiplied:)`, `IconPalette.sampleWidth/Height` (Task 2).
- Produces:
  - `enum AppIcon` with exactly the three functions of Global Constraints. `image`: the running app's `icon` (`NSRunningApplication.runningApplications(withBundleIdentifier:)`), else the installed app's (`NSWorkspace.shared.urlForApplication(withBundleIdentifier:)` then `icon(forFile:)`), else nil. `name`: the running app's `localizedName`, else the installed bundle's display name without `.app`, else nil. `frontmost`: `NSWorkspace.shared.frontmostApplication`; nil when there is none, when it has no bundle id, or when its bundle id is `ownBundleID`.
  - `func iconPixels(_ image: NSImage) -> [UInt8]?` (top level): the image stretched into a 34 x 24 sRGB bitmap (8 bits, `premultipliedLast`, high interpolation), then `IconPalette.straight`; nil when the image has no bitmap.
  - `enum AppIconCommand { static func main(_ args: [String]) -> Int32 }`: `Xhisper appicon BUNDLE_ID` prints the name (or the bundle id when unknown) on line 1 and, on line 2, 17 `#RRGGBB` separated by spaces or the word `ink`; exit 1 with `no icon for BUNDLE_ID` on stderr; exit 2 on a missing argument. No window, no pid file.

- [ ] **Step 1: Implement** the three pieces and the `main.swift` case.

- [ ] **Step 2: Run** `make && make check` → builds, `selftest: all passed`.

- [ ] **Step 3: Headless check on real icons** (no screen needed):

```bash
X=build/Xhisper.app/Contents/MacOS/Xhisper
$X appicon com.apple.finder; $X appicon com.google.Chrome; $X appicon com.anthropic.claudefordesktop; $X appicon com.googlecode.iterm2
$X appicon no.such.app; echo "exit $?"
```

Expected: Finder, Chrome and Claude each print a name and 17 colours (Chrome's change of hue along the line, Claude's all near `#DD8A6D`); iTerm prints `ink`; the last prints `no icon for no.such.app` and `exit 1`. If Chrome prints `ink` or iTerm prints colours, stop and report the output: do not change a threshold. Put the four outputs in the task report.

- [ ] **Step 4: Commit and push:** `feat(macos): AppIcon helper, appicon check`

---

### Task 4: The pocket on the pill

**Files:**
- Modify: `macos/Overlay.swift`, `xhisper.sh` (defaults near `pause_media="true"`, the config `case`, one export beside `XHISPER_OVERLAY_MAX_SECONDS`), `default_xhisperrc`

**Interfaces:**
- Consumes: Task 1 (`PillPocket.*`, `PillLayout.topInset`, `pillPoint`, `PillMotion.pocketRise`, `exitDelay`, `iconSwap`, `appPollSeconds`, `pocketSinkSeconds`), Task 3 (`AppIcon`).
- Produces:
  - `xhisper.sh`: `pill_app_icon="true"`, `pill_app_colors="true"`, keys `pill-app-icon` / `pill-app-colors`, `export XHISPER_PILL_APP_ICON="$pill_app_icon" XHISPER_PILL_APP_COLORS="$pill_app_colors"` (exported on both platforms; the Linux pill ignores them until its port).
  - `Pill`: `let iconOn: Bool`, `let colorsOn: Bool` (`!learned && PillPocket.enabled(env[...])`), `let topInset: CGFloat` (`PillLayout.topInset(pocket: iconOn)`), `var appID: String?`, `var icon: NSImage?`, `var pocket: PillTween` (the rise in points, `PillTween(0)` at start), `func followApp(at t: Double)`, `func setApp(_ bundleID: String, at t: Double, animated: Bool)`, `Phase.sinking`.
  - `Xhisper notify STATE --snapshot FILE [--app BUNDLE_ID]`: draws that pill once into a PNG at 2x, pocket fully up when it has an icon, and exits 0 (1 when the file cannot be written). Handled first in `Overlay.main`: no hand-off, no `killExisting`, no pid file, no panel. `--app` picks the app instead of the frontmost one.

- [ ] **Step 1: Config.** `xhisper.sh` as above. `default_xhisperrc`, after the Pause media block:

```
# App icon on the pill (macOS for now): while you dictate, a small pocket over
# the bars shows the icon of the app the text will land in, and the bars take
# that icon's colours (grey or black icons keep the usual bars).
pill-app-icon            : true
pill-app-colors          : true
```

Run: `bash -n xhisper.sh` → no output. `git diff --stat -- xhisper-notify xhisper-history xhisper-hotkey xhisper-tray xhisper-learn xhispertool.c tests` → empty.

- [ ] **Step 2: The taller panel.** The view is `PillLayout.height + PillLayout.shadowMargin + topInset` tall. Exactly three conversions use `topInset` instead of `shadowMargin` for y: the translate in `PillView.draw`, `PillView.pillPoint`, and `Pill.pointerMoved` (which calls `PillLayout.pillPoint`). `show()` and `tick()` keep placing the panel by its bottom-left, so the pill does not move. `pointerInside` stays the 310 x 38 rect and `hitRect` is untouched.

- [ ] **Step 3: App, pocket, icon.** Rules:
  - `followApp(at:)` runs from `tick()`. The first call always looks; later calls look every `PillMotion.appPollSeconds` and only while `PillLayout.updatableStates.contains(state)` and the pill is not leaving. It switches when `PillPocket.nextApp(current: appID, front: AppIcon.frontmost(excluding: own)?.bundleID, own: own)` is not nil (`own` = `Bundle.main.bundleIdentifier ?? "io.github.abszar.xhisper"`).
  - `setApp`: first icon → `pocket = PillMotion.pocketRise(entryStart: phaseStart, now: t, reduceMotion:)`; a later one → the swap of `PillMotion.iconSwap` (old icon kept until its half is over); an app without icon → the pocket sinks over `pocketSinkSeconds` (at once under Reduce Motion) with the old icon still in it. Icons are cached per bundle id.
  - `update(to:)` does not touch `pocket`, `icon` or `appID`.
  - Drawing, for a pill with `iconOn`: body = `PillPocket.outline(rise:width:)` for fill and both shadows; when the rise is under `PillLayout.pocketMinRise` the edge is today's inset capsule stroke, otherwise the outline stroked 2 wide while clipped to itself (a 1 pt inner edge); the icon in `PillPocket.iconRect(rise:scale:)` at `PillPocket.iconAlpha(rise:)`, drawn with `respectFlipped: true`. A pill without `iconOn` (learned, key off) runs today's drawing code unchanged.
  - `startClose()`: after the pointer-hold check, `delay = PillMotion.exitDelay(rise:reduceMotion:)`. When positive: `phase = .sinking` (a leaving phase: `isLeaving` true, clicks off, pose still the entry pose, `phaseStart` untouched), `pocket` retargets to 0 over `delay` on `Curve.in`, and the usual exit starts after `delay`. Otherwise the exit starts now, as today. `riseIntoHistory()` is unchanged: no sink.

- [ ] **Step 4: Snapshot** as in Interfaces.

- [ ] **Step 5: Verify** (headless; `S` is this session's scratchpad directory):

```bash
make && make check
X=build/Xhisper.app/Contents/MacOS/Xhisper
$X notify recording --snapshot $S/rec-chrome.png --app com.google.Chrome
$X notify error --snapshot $S/err-claude.png --app com.anthropic.claudefordesktop
XHISPER_PILL_APP_ICON=false $X notify recording --snapshot $S/rec-off.png --app com.google.Chrome
$X notify learned --label "Learned: Kubernetes" --unlearn Kubernetes --snapshot $S/learned.png
sips -g pixelWidth -g pixelHeight $S/rec-chrome.png $S/rec-off.png
grep -n 'shadowMargin' macos/Overlay.swift
```

Expected: `selftest: all passed`; `rec-chrome.png` 740 x 240, `rec-off.png` 740 x 196; no `xhisper-notify.pid` written by these runs. Open the four PNGs with the Read tool: Chrome's icon in a pocket centred over the bars, fillets smooth, shadow not cut at the top, label / chip / bars where they are in `rec-off.png` (which has no pocket); `err-claude.png` has the pocket with Claude's icon; `learned.png` has none. In the grep, no remaining `shadowMargin` is a distance from the top of the view or panel. Attach the PNG paths to the task report.

- [ ] **Step 6: Commit and push:** `feat(macos): app icon pocket on the pill (pill-app-icon)`

---

### Task 5: Bars in the app's colours

**Files:**
- Modify: `macos/Overlay.swift`

**Interfaces:**
- Consumes: Task 2 (`IconPalette`), Task 3 (`iconPixels`), Task 4 (`setApp`, `colorsOn`), `PillLayout.usesPalette`, `PillMotion.colorSeconds`, `iconSwapSeconds`.
- Produces, in `Pill`: `var barsFrom`, `var barsTo: [IconPalette.RGB]` (17 each, ink at start), `var barsTween: PillTween` (0...1), `var paletteMix: PillTween` (`colorsOn && PillLayout.usesPalette(state) ? 1 : 0`).

- [ ] **Step 1: Implement.**
  - `setApp`: when `colorsOn`, the target is `IconPalette.sample(rgba: iconPixels(image))` or 17 x ink (palette cached with the icon). Not animated, or Reduce Motion: `barsFrom = barsTo = target`. Animated: `barsFrom` = the colours on screen now, `barsTo = target`, `barsTween` from 0 to 1 over `PillMotion.colorSeconds`, starting `PillMotion.iconSwapSeconds` after `t`.
  - `update(to:)`: `paletteMix` retargets to `colorsOn && PillLayout.usesPalette(next) ? 1 : 0` over the same `seconds.alpha` as `coralMix`.
  - `drawBars`: bar `i` is filled with `IconPalette.barColor(from: barsFrom[i], to: barsTo[i], progress:, paletteMix:, coralMix:)` at `barAlpha`. The file-private `coral` tuple goes; `IconPalette.coral` is the one source.

- [ ] **Step 2: Verify** (headless):

```bash
make && make check
X=build/Xhisper.app/Contents/MacOS/Xhisper
$X notify recording --snapshot $S/rec-chrome.png --app com.google.Chrome
$X notify recording --snapshot $S/rec-claude.png --app com.anthropic.claudefordesktop
$X notify recording --snapshot $S/rec-iterm.png --app com.googlecode.iterm2
$X notify transcribing --snapshot $S/tr-chrome.png --app com.google.Chrome
$X notify error --snapshot $S/err-claude.png --app com.anthropic.claudefordesktop
$X notify silent --snapshot $S/silent-chrome.png --app com.google.Chrome
XHISPER_PILL_APP_COLORS=false $X notify recording --snapshot $S/rec-nocolor.png --app com.google.Chrome
```

Expected, read from the PNGs: Chrome's bars carry the colours `appicon com.google.Chrome` printed in Task 3, in the same left-to-right order; Claude's are orange; iTerm's are ink (cream) with the pocket; Transcribing shows the same colours dimmed; `err-claude.png` bars are coral (232, 115, 102), visibly not Claude's orange; `silent-chrome.png` and `rec-nocolor.png` have ink bars and the pocket.

- [ ] **Step 3: Commit and push:** `feat(macos): pill bars in the app's colours (pill-app-colors)`

---

### Task 6: Docs

**Files:**
- Modify: `CLAUDE.md`, `README.md`

- [ ] **Step 1: CLAUDE.md.**
  - In the `xhisper-notify` paragraph, after the sentence ending "text is Pango in the desktop's UI font.", add: "App icon (macOS, 2026-12-11; Linux ⏳): a dictation pill grows a pocket on its top edge, 36 x 22 centred on the bars (x 74), top radius 12, fillets 7 (`PillPocket.outline`, radii `min(12, rise * 0.55)` / `min(7, rise * 0.32)`), holding the 22 pt icon of the frontmost app (`AppIcon`, never Xhisper; polled every 0.5 s while recording / transcribing / editing; a switch dips the icon to 0.8 and back in 2 x 0.12 s). The 17 bars take colours sampled from the icon (`IconPalette.sample`: 34 x 24 straight RGBA, 17 columns, winning hue per column so Chrome is not averaged to grey, lifted to luminance 0.6, 8 % ink; fewer than 5 coloured columns = ink). Failed is always the exact coral, and Silent / Cancelled go back to ink. The pocket rises 0.26 s after the entry (0.3 s) and sinks (0.2 s) before the exit, which therefore starts 0.2 s later; not on the rise into History. The panel is 22 taller at the top only (`PillLayout.topInset`): its bottom-left, the pill's place and the chip's hit area do not move, and the pocket takes no clicks. Keys `pill-app-icon` / `pill-app-colors` reach the pill as `XHISPER_PILL_APP_ICON` / `XHISPER_PILL_APP_COLORS` (unset, empty or `true` = on). The learned pill has neither. Headless checks: `Xhisper appicon BUNDLE_ID` (name + 17 colours or `ink`) and `Xhisper notify STATE --snapshot FILE [--app BUNDLE_ID]` (one PNG, no window, no pid file)."
  - In the `macos/` paragraph: add `appicon` to the subcommand list, and `PillPocket` (pocket outline, icon rect, app-following rule) and `IconPalette` (bar colours from an icon) to the pure-logic list; mention `AppIcon.swift` (frontmost app, icon, name; AppKit).

- [ ] **Step 2: README.md.** New row at the end of the Platform support table:

```
| Pill shows the app you dictate into: its icon in a pocket over the bars, the bars in the icon's colours (`pill-app-icon`, `pill-app-colors`) | ⏳ needs porting (prompt in docs/superpowers/plans/2026-12-11-pill-app-icon.md, Task 7) | ⏳ built, selftested, checked on PNG snapshots; not watched on screen yet |
```

Features list, after "Animated status overlay": "- **Shows where the text will land (macOS)** — A small pocket on the pill holds the icon of the app you are dictating into, and the bars take that icon's colours (`pill-app-icon`, `pill-app-colors`)".

- [ ] **Step 3: Run** `make check` → `selftest: all passed` (nothing else changed).

- [ ] **Step 4: Commit and push:** `docs: pill app icon`

---

### Task 7: At the Mac — install, the owner's checks, Linux hand-over

Run by the controller in the owner's session (it waits for him), not by a silent subagent. The agent sends no key and no click in this task either: the owner does the steps.

**Files:**
- Modify: `README.md` (the new row's macOS cell)

- [ ] **Step 1: Prepare without the screen.** `make && make check` → green. Stage the install copy: `rsync -a --exclude .git --exclude .superpowers /Users/abszar/Documents/xhisper/ /tmp/xhisper-install-stage/`.

- [ ] **Step 2: Ask first, in plain text** (no question pop-up): "I need you at the Mac for about 10 minutes. One admin password dialog (the install), nothing else to approve. I will not touch the keyboard or the mouse; you do the steps below. Tell me when you are there."

- [ ] **Step 3: Install, only after his go-ahead:**

```bash
osascript -e 'do shell script "make -C /tmp/xhisper-install-stage install INSTALL_USER='"$(id -un)"'" with administrator privileges'
rm -rf /tmp/xhisper-install-stage
```

If the dialog is dismissed or times out: stop, say what it was for, wait; no retry loop.

- [ ] **Step 4: Give the owner these steps:**

1. Click in the message box of the Claude app. Press Alt (Option), then Control. The pill slides in as usual; a quarter of a second later a small pocket rises over the bars with Claude's icon, and the bars are orange. Say a sentence, press Alt (Option) then Control again: the text turns to "Transcribing", the bars dim, the pocket and icon stay with no jump. After the paste the pocket sinks, then the pill leaves.
2. Same in Chrome (a text field): Chrome's icon, and several colours across the bars, in the icon's left-to-right order.
3. Same in iTerm: iTerm's icon in the pocket, bars cream as before.
4. Start a recording in Chrome, then ⌘Tab to Claude while it records: within about half a second the icon dips, becomes Claude's, and the bars turn orange.
5. Start a recording, press Escape: "Cancelled", pocket still there, cream dots, then it leaves.
6. Start and stop without speaking: "No sound", pocket still there, flat cream bars, History chip present.
7. Start a recording over a TextEdit document so that the pill covers some text. Click on the pocket (the icon): the click must land in TextEdit, the pill does not react. Then click the History chip: the recording is cancelled and History opens as before.
8. Keep Claude in front and tell the agent "go": it shows a Recording pill, then Failed (commands below, no keys sent). The Failed bars must be coral and still, clearly not the orange of step 1.
9. In `~/.config/xhisper/xhisperrc` add the line `pill-app-icon : false`, dictate once in Chrome: no pocket, coloured bars. Change it to `pill-app-colors : false`: pocket, cream bars. Remove the line.
10. If a second screen is connected: move the pointer there and dictate: pill and pocket appear on that screen, nothing cut off.
11. Optional: System Settings, Accessibility, Display, Reduce motion on: the pocket is up at once with the pill, no rise; turn it off again.

Step 8, run by the agent after "go":

```bash
X=/Applications/Xhisper.app/Contents/MacOS/Xhisper
($X notify recording &) ; sleep 4 ; $X notify error --timeout 4000
```

- [ ] **Step 5: Record the result.** Set the row's macOS cell to what the owner reported: ✅ with the date and the apps seen for the steps that passed, ⏳ with the reason for any he skipped. The Linux cell stays `⏳ needs porting`. A failed step is a bug: fix it in the task that owns the code (new review round), then repeat only that step.

- [ ] **Step 6: Commit and push:** `docs: pill app icon verified on macOS`

- [ ] **Step 7: End the final message with `Other platform (Linux)`**, verdict "Partly": after `git pull && make && sudo make install` Linux behaves as before (`xhisper.sh` only exports two variables the GTK pill ignores; add `pill-app-icon` / `pill-app-colors` to `xhisperrc` if wanted, both default true). The feature itself needs this prompt, pasted as is:

```
Port the "app icon on the pill" feature from macOS to the Linux pill (xhisper-notify, GTK 3 / cairo). Read CLAUDE.md first, then docs/superpowers/specs/2026-12-11-pill-app-icon-design.md: it has every number and the colour sampling algorithm in 8 steps. The Swift implementation to mirror: macos/PillLayout.swift (constants, topInset, pillPoint, usesPalette, pocket timings in PillMotion), macos/PillPocket.swift (outline path, icon rect and opacity, nextApp rule), macos/IconPalette.swift (sample, mix, barColor), macos/AppIcon.swift, and the pocket parts of macos/Overlay.swift (followApp, setApp, the sinking phase in startClose, drawBars). The test vectors are in macos/tests/main.swift under "Pill pocket" and "IconPalette".

What the user sees: while dictating, the pill grows a small pocket on its top edge, centred over the 17 bars (x 74), 36 wide and 22 high, top radius 12, concave fillets 7, holding the 22 px icon of the app the text will land in. The 17 bars take colours sampled from that icon, left to right. Nothing inside the pill moves (310 x 38, bars, label, History chip). Grey or black icons keep the ink bars. Failed is always coral; No sound and Cancelled go back to ink; the pocket stays on every dictation state; the learned pill has neither. The pocket rises 0.26 s after the entry (0.3 s ease-out) and sinks (0.2 s) before the exit; not on the rise into History. On an app switch the icon dips to 0.8 and back (2 x 0.12 s) and the colours change over 0.2 s. With reduce_motion() the pocket is up at once and nothing animates.

How it is built on the Mac, and the likely Linux equivalent:
- Config: xhisper.sh already exports XHISPER_PILL_APP_ICON and XHISPER_PILL_APP_COLORS (unset, empty or "true" = on). Read them with os.environ in xhisper-notify; do not parse xhisperrc there.
- Geometry: add the new constants next to WIDTH / HEIGHT at the top of xhisper-notify with the same values. The window must be 22 taller at the top only: every place that uses SHADOW_MARGIN as a distance from the top needs the top inset instead (win_h, rest_y on X11 which positions by the top-left so it must move up by 22 to keep the pill where it is, the translate in shadows() and draw_pill(), update_input_shape(), poll_pointer(), on_press()). Layer-shell anchors the bottom, so there the margin stays. The input shape must stay the chip's hit area only: the pocket takes no clicks.
- Outline: a cairo path function pocket_path(cr, rise, width) with cr.arc / cr.arc_negative for the four pocket corners, used for the fill, the 1 px inner edge (clip to the path, stroke 2 wide) and the shadows. draw_shadow() builds its stacked outlines from rounded_rect and shadows() caches one surface: cache one surface for the plain capsule and one for the full pocket, and draw live only during the 0.3 s rise and 0.2 s sink.
- Which app: X11: xdotool getactivewindow, then xprop -id WID WM_CLASS, each capped at 1 s, as the top of xhisper-history does (lines 84-96). Map the class to an icon: Gio.DesktopAppInfo for "<class>.desktop" / "<instance>.desktop" (lowercase too), else scan Gio.AppInfo.get_all() for a matching StartupWMClass, then Gtk.IconTheme.get_default().lookup_by_gicon(gicon, 22, scale_factor, 0).load_icon(); fall back on the window's _NET_WM_ICON. Do the lookup in a thread and hand the result to the main loop with GLib.idle_add: the pill must not appear later than today, the pocket simply rises when the icon arrives. Poll every 0.5 s while the state is recording, transcribing or editing; never show xhisper's own windows (the History window). Wayland: where the active window's class cannot be read (GNOME without unsafe Eval, see get_active_window_class in xhisper.sh) there is no pocket; say so in README.
- Colours: GdkPixbuf.scale_simple(34, 24, BILINEAR), add an alpha channel if missing, read get_pixels() with rowstride and n_channels. GdkPixbuf is straight alpha, which is what the sampler wants; do not sample from a cairo surface (premultiplied BGRA). Per bar colour = mix(mix(ink, palette[i], palette_mix), coral, coral_mix), with mix returning its end points exactly, so Failed is the exact coral.
- Tests: tests/test_history.py loads xhisper-notify without GTK, so keep pocket geometry (as numbers a test can check, e.g. the list of path segments), sample_palette, bar_color, next_app, icon_swap and the timing helpers at module level and copy the Swift vectors (pure red -> 254,119,118; grey, black, transparent -> None; 4 coloured columns -> None, 5 -> colours; the red|blue seam 222,128,158 then 170,141,224; Claude orange 217,119,87 -> 221,138,109).

Rules to keep: Linux and macOS draw the same numbers; one overlay at a time and the kill rules of xhisper-notify untouched; anything that waits on another program is capped (1 s); no window title and no dictated text in the log; nothing new in argv; feature off or no icon = exactly today's pill; commit and push without asking (the owner's standing rule for this repo), no Co-Authored-By; docs/mockups/ is not in git, the spec is the reference.

How to test for real: first on a private Xvfb + openbox display (start a Chrome or gedit window there, run xhisper-notify recording with XHISPER_RUNTIME_DIR pointing to a temp dir, screenshot with xwd or import and look at the pocket, the icon and the bar colours; then xhisper-notify error for coral). Then real dictations with the Alt then Ctrl hotkey, cursor on this machine (Deskflow): Chrome (several colours), a terminal (probably ink), switch windows while recording, Escape, a silent run, a click on the pocket (must reach the window below) and on the History chip. make check, sudo make install (pkexec from Claude Code), then update the README row and CLAUDE.md, and end with the "Other platform (macOS)" verdict.
```

---

## Unresolved questions

Defaults the plan assumes; say so to change one.

1. Silent / Cancelled bars: ink, or app colours dimmed? Assumed ink.
2. Pocket sinks before the pill leaves: every exit 0.2 s later. Assumed OK.
3. `pill-app-icon : false` with colours on = coloured bars, no pocket. Assumed OK (keys independent).
4. Keep dev aids `Xhisper appicon` and `notify --snapshot`? Assumed yes (they replace the screen for Tasks 3-5).
5. History rise (chip, double tap): pocket fades with the pill, no sink. Assumed OK.
6. Stop following the app once Failed / No sound / Cancelled shows. Assumed OK.

Settled 2026-12-11: mockups stay local (spec only for Linux); work on `main`, commit and push without asking.
