# Clipboard Fallback Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development to implement this plan task-by-task (owner's rule: fresh subagent per task, review between tasks, never inline). Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** On macOS, when a dictation is ready and no text field has the focus, nothing is pasted: the text stays in the clipboard and the pill says "Copied. Paste it anywhere".

**Architecture:** Just before the paste step `xhisper.sh` asks a new `Xhisper focus` probe for one of three answers (`field`, `nofield`, `unknown`). The classification is pure Swift (`FocusLogic.swift`, selftested); only `nofield` leaves today's path, and only on Darwin with `clipboard-when-no-field : true` outside terminals. The `nofield` branch is one shell function (`leave_in_clipboard`): copy, keep the clipboard, no keystroke, stats outcome `copied`, pill state `copied`. The pill gets `copied` as a final in-place state.

**Tech Stack:** bash 3.2 + awk + jq (`xhisper.sh`), Swift 5 mode with AppKit and the Accessibility API (`macos/`), Python 3 stdlib `unittest` (`tests/`), `make` / `make check`. No new dependency, no new permission.

**Spec:** `docs/superpowers/specs/2026-12-11-clipboard-fallback-design.md` (the eight probe rules, the clipboard path, the pill state, known costs).

## Global Constraints

- **Order: this plan runs third**, after `docs/superpowers/plans/2026-12-11-pill-app-icon.md` and `docs/superpowers/plans/2026-12-11-history-stats-window.md`, and is written against the code they leave. Before Task 1, check their names are there; if one is missing, stop and report (do not recreate it):

```bash
grep -c 'enum PillPocket' macos/PillPocket.swift           # 1   pill plan, Task 1
grep -c -- '--snapshot' macos/Overlay.swift                # >=1 pill plan, Task 4
grep -c '^write_stats() {' xhisper.sh                      # 1   window plan, Task 1
grep -c 'enum StatsOutcome' macos/StatsStore.swift         # 1   window plan, Task 10
ls tests/test_stats.py macos/tests/fixtures/history.jsonl  # both: window plan, Tasks 1 and 7
```

- Read `CLAUDE.md` first.
- Linux behaviour unchanged: `xhisper-notify`, `xhisper-history`, `xhisper-hotkey`, `xhisper-tray`, `xhisper-learn`, `xhispertool.c` are not edited. The shared shell code is gated by `[ "$OS" = "Darwin" ]` (inside `paste_destination`); Swift only in `macos/`.
- `field` and `unknown` are exactly today's behaviour. Unknown must never stop a paste that works today: every doubt (probe failed, timed out, empty or odd answer, an older Xhisper.app without `focus`) pastes.
- Privacy: no dictated text in argv or in a log; the probe prints a role and a bundle id, never field text or a window title.
- Shell: bash 3.2 compatible, no `bc`, `awk` always with `LC_ALL=C`. macOS has no `timeout` binary: the probe caps itself.
- Config key: `clipboard-when-no-field : true`. Only the value `true` turns the feature on.
- The History window's paste path is not touched: no edit in `macos/History*.swift` or `macos/Paste.swift`.
- Pure logic goes in AppKit-free files listed in the Makefile's `LOGIC_SOURCES`, tested in `macos/tests/main.swift` (one top-level script: rename a test helper from this plan when its name is already taken there).
- Commits: one per task, directly on `main`, then `git push origin main`. The owner gave standing approval (2026-12-11): do not ask before committing or pushing. Never `Co-Authored-By` or any AI attribution. Messages extremely concise. Never commit `docs/mockups/` or `.DS_Store`.
- Execution: subagent-driven (fresh subagent per task, review between tasks).
- The owner is often away from this Mac. Tasks 1-5 send no synthetic keys or clicks, show no window and need no screen: they are verified with `make`, `make check`, `Xhisper focus` (prints one line) and the pill plan's `Xhisper notify STATE --snapshot FILE`. Everything on screen is in Task 6, which asks first and where the owner does the steps himself.
- Never start a dev server or a GUI; never `pkill` anything but xhisper's own processes.
- Keys for the owner: Alt (Option), Control, ⌘ (Command); his layout is French AZERTY, so name keys by what is printed on them. The trigger is Alt (Option) then Control, the same again to stop.
- `S` in commands = this session's scratchpad directory.

## Review Focus

1. **Every doubt must paste.** Apps whose text fields are invisible to accessibility: Electron apps with accessibility off (the Claude app), custom-drawn editors, Chrome before its tree is live, a selected spreadsheet cell; also a failed or slow read and an Xhisper.app without `focus`. Expected: `unknown` (or an empty answer), then today's paste; never a silent "Copied". Pinned: Task 1 (container roles, empty web area, failed read, no permission, `--stall`), Task 4 (`PasteDestination`, `ProbeFocus`), Task 6 steps 1, 5, 6, 7.
2. **The clipboard after a "Copied".** `cleanup()` restores `SAVED_CLIPBOARD` on every exit: left as is, it would put the old clipboard back over the dictation a moment after the pill said "Copied". Expected: the dictation, exact bytes, no leading space, still there after the run; the paste path restores as today. Pinned: Task 4 (`LeaveInClipboard`), Task 6 steps 2-3.
3. **`--send` with no field.** Return in Finder renames the selected file. Expected: no Return, the submit flag removed, `Send: skipped, nothing was pasted` in the log. Pinned: Task 4 (`test_no_enter_for_send`), Task 6 step 4.
4. **The `copied` hand-off and the pocket.** A pill that cannot take `copied` (a Learned notice, one on its way out, none on screen) must make the sender show its own; the pocket sinks on `copied` and never rises on a Copied pill; the chip stays where it was. Pinned: Task 2 (`accepts`, `ackedStates`, `shows`, snapshots), Task 6 steps 2, 6 and 10.
5. **History's Paste button.** Its yes/no test moves into `FocusLogic.takesText`: moved, not changed. Expected: the same answer for the same element, no edit in `macos/History*.swift` or `macos/Paste.swift`. Pinned: Task 1 (`takes` tests, the `git diff --stat` step), Task 6 step 9.

---

## File Structure

```
macos/FocusLogic.swift     new: FocusVerdict, FocusFacts, FocusLogic (rules, cap, output line)        [logic, selftested]
macos/AX.swift             focusFacts(), the `focus` command; hasFocusedTextField through takesText
macos/main.swift           `focus` case
macos/PillLayout.swift     copied: hold, bar opacity, transition, message slot, followStates, ackedStates   [logic]
macos/PillPocket.swift     shows(state:) false for copied                    (file from the pill plan)
macos/Overlay.swift        copied: label, message drawing, pocket sink, chip, hover hold
macos/StatsStore.swift     StatsOutcome.copied, delivered                    (file from the window plan)
macos/StatsSummary.swift   totals over delivered lines                       (file from the window plan)
macos/tests/main.swift     selftests
Makefile                   LOGIC_SOURCES += macos/FocusLogic.swift
xhisper.sh                 clipboard-when-no-field, paste_destination, probe_focus, leave_in_clipboard, main flow, macOS notification fallback
tests/test_paste.py        new: shell tests, on the harness of tests/test_stats.py
tests/test_stats.py        + one copied line
default_xhisperrc, README.md, CLAUDE.md
```

---

### Task 1: The focus probe (`FocusLogic`, `Xhisper focus`)

**Files:**
- Create: `macos/FocusLogic.swift` (Foundation only)
- Modify: `macos/AX.swift`, `macos/main.swift` (case `"focus"`, usage string, header comment), `Makefile` (`LOGIC_SOURCES` gets `macos/FocusLogic.swift`), `macos/tests/main.swift`

**Interfaces:**
- Consumes: nothing from the two earlier plans.
- Produces:

```swift
enum FocusVerdict: String { case field, nofield, unknown }
enum FocusRead { case element, none, failed }      // an element was read / the app answered "none" / error or timeout
struct FocusFacts: Equatable {
    var trusted = true            // AXIsProcessTrusted()
    var read = FocusRead.element
    var hasWindow = true          // only read when read == .none: the app has a focused or main window
    var bundleID = ""             // the element's app, else the frontmost app
    var role = ""
    var editableAncestor = false  // AXEditableAncestor present
    var stringValue = false       // AXValue is a String
    var settable = false          // AXValue is settable
    var childCount = 0            // only read for AXWebArea
}
enum FocusLogic {
    static let capSeconds = 0.3                    // the whole probe
    static let axTimeout: Float = 0.25             // each AX call
    static let textRoles: Set<String> = ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"]
    static let nonTextRoles: Set<String>           // moved from AXCommand, the same seven
    static let inertRoles: Set<String>             // nonTextRoles + AXButton, AXMenuButton, AXColorWell, AXLink, AXImage, AXList, AXOutline,
                                                   // AXTable, AXBrowser, AXRow, AXTabGroup, AXToolbar, AXMenu, AXMenuBar, AXMenuItem, AXMenuBarItem
    static let nativeApps: Set<String> = ["com.apple.finder"]
    static func takesText(role: String, editableAncestor: Bool, stringValue: Bool, settable: Bool) -> Bool
    static func verdict(_ f: FocusFacts) -> FocusVerdict
    static func line(_ v: FocusVerdict, role: String, bundleID: String) -> String    // "nofield AXList com.apple.finder"; "-" for empty, whitespace -> "_"
}
// AX.swift
extension AXCommand {
    static func focusFacts() -> FocusFacts
    static func focus(_ args: [String]) -> Int32   // `Xhisper focus [--stall SECONDS]`: one line on stdout, exit 0
}
```

- [ ] **Step 1: Write the failing tests** — append to `macos/tests/main.swift`, before `// --- MenuBarLogic ---`:

```swift
// --- FocusLogic (clipboard fallback: field / nofield / unknown; spec 2026-12-11) ---
func focus(_ role: String, app: String = "com.example.app", editable: Bool = false, string: Bool = false, settable: Bool = false, children: Int = 0) -> FocusVerdict {
    FocusLogic.verdict(FocusFacts(bundleID: app, role: role, editableAncestor: editable, stringValue: string, settable: settable, childCount: children))
}
for role in ["AXTextField", "AXTextArea", "AXComboBox", "AXSearchField"] { check(focus(role) == .field, "\(role): field") }
check(focus("AXGroup", editable: true) == .field && focus("AXWebArea", editable: true, children: 4) == .field, "web contenteditable, an editable page: field")
check(focus("AXLayoutArea", string: true, settable: true) == .field, "custom editor with a settable text value: field")
check(focus("AXSlider", string: true, settable: true) == .nofield && focus("AXCheckBox", string: true, settable: true) == .nofield, "a settable value on a slider or checkbox is not text")
for role in ["AXButton", "AXPopUpButton", "AXLink", "AXImage", "AXList", "AXOutline", "AXTable", "AXRow", "AXTabGroup", "AXMenuItem"] {
    check(focus(role) == .nofield, "\(role) focused: nofield")
}
check(FocusLogic.inertRoles.isSuperset(of: FocusLogic.nonTextRoles), "every slider-like role is inert")
check(focus("AXWebArea", children: 4) == .nofield && focus("AXWebArea") == .unknown, "a web page with a live tree: nofield; an empty web area proves nothing")
for role in ["AXWindow", "AXGroup", "AXScrollArea", "AXSplitGroup", "AXLayoutArea", "AXCell", "AXStaticText", "AXUnknown", "AXApplication", ""] {
    check(focus(role) == .unknown, "\(role.isEmpty ? "no role" : role): unknown (containers, custom-drawn apps, spreadsheet cells paste as today)")
}
let finderID = "com.apple.finder"
check(focus("AXScrollArea", app: finderID) == .nofield && focus("AXGroup", app: finderID) == .nofield && focus("", app: finderID) == .nofield, "Finder is native: anything but a field is nofield (the desktop)")
check(focus("AXTextField", app: finderID) == .field, "renaming a file in Finder: field")
check(FocusLogic.verdict(FocusFacts(trusted: false, bundleID: finderID, role: "AXButton")) == .unknown, "no Accessibility permission: unknown")
check(FocusLogic.verdict(FocusFacts(read: .failed, bundleID: finderID)) == .unknown && FocusLogic.verdict(FocusFacts(read: .failed, role: "AXButton")) == .unknown,
      "a failed or timed-out read: unknown, even in Finder")
check(FocusLogic.verdict(FocusFacts(read: .none, hasWindow: false)) == .nofield, "no focused element and no window: nothing is focused")
check(FocusLogic.verdict(FocusFacts(read: .none, hasWindow: true)) == .unknown, "a window but no readable focus: unknown")
check(FocusLogic.verdict(FocusFacts(read: .none, hasWindow: true, bundleID: finderID)) == .nofield, "Finder with nothing focused")
check(FocusLogic.verdict(FocusFacts(read: .none, hasWindow: false, role: "AXTextField")) == .nofield, "an element's facts are ignored when none was read")
func takes(_ role: String, _ editable: Bool, _ string: Bool, _ settable: Bool) -> Bool {
    FocusLogic.takesText(role: role, editableAncestor: editable, stringValue: string, settable: settable)
}
check(takes("AXTextField", false, false, false) && takes("AXSearchField", false, false, false) && takes("AXGroup", true, false, false) && takes("AXLayoutArea", false, true, true),
      "History's Paste rule: text roles, an editable ancestor, a settable text value")
check(!takes("AXSlider", false, true, true) && !takes("AXScrollBar", false, true, true) && !takes("AXGroup", false, true, false)
      && !takes("AXGroup", false, false, true) && !takes("", false, false, false), "History's Paste rule: not sliders and the like, not a value that is not settable text")
check(FocusLogic.line(.nofield, role: "AXList", bundleID: "com.apple.finder") == "nofield AXList com.apple.finder"
      && FocusLogic.line(.unknown, role: "", bundleID: "") == "unknown - -" && FocusLogic.line(.field, role: "AX Text", bundleID: "a b") == "field AX_Text a_b",
      "probe output: three words, - for none")
check(FocusLogic.capSeconds == 0.3 && FocusLogic.axTimeout == 0.25, "probe capped at 0.3 s")
```

- [ ] **Step 2: Run** `make check` → FAIL to compile (`cannot find 'FocusLogic' in scope`), after adding `macos/FocusLogic.swift` to `LOGIC_SOURCES`.

- [ ] **Step 3: Implement `FocusLogic`.** `takesText` is today's `hasFocusedTextField` rule: a text role, or an editable ancestor, or (`!nonTextRoles.contains(role) && stringValue && settable`). `verdict`, first match wins:

```
1. !trusted                                  -> unknown
2. read == .failed                           -> unknown
3. read == .element && takesText(...)        -> field
4. nativeApps.contains(bundleID)             -> nofield
5. read == .none                             -> hasWindow ? unknown : nofield
6. role == "AXWebArea"                       -> childCount > 0 ? nofield : unknown
7. inertRoles.contains(role)                 -> nofield
8. otherwise                                 -> unknown
```

- [ ] **Step 4: Run** `make check` → `selftest: all passed`.

- [ ] **Step 5: The AX side** (`macos/AX.swift`).
  - `focusFacts()`: not trusted → `FocusFacts(trusted: false)`. Else the system-wide element's `kAXFocusedUIElementAttribute`; when that gives no element, the frontmost app's (no frontmost app → `read: .failed`): `.success` → element, `.noValue` → `read: .none` with `hasWindow` = its `kAXFocusedWindowAttribute` or `kAXMainWindowAttribute` answers, any other error → `read: .failed`. Every element it creates gets `AXUIElementSetMessagingTimeout(_, FocusLogic.axTimeout)`. For an element: `bundleID` from `AXUIElementGetPid` + `NSRunningApplication(processIdentifier:)`, `role`, `AXEditableAncestor` present, value is a `String`, value settable, and for `AXWebArea` only `AXUIElementGetAttributeValueCount(_, kAXChildrenAttribute, _)`. It needs the raw `AXError`: add a small reader beside `copy` that returns it.
  - `focus(_:)`: a watchdog on a background queue prints `FocusLogic.line(.unknown, role: "", bundleID: "")` and exits 0 at `FocusLogic.capSeconds`; the main path prints `FocusLogic.line(FocusLogic.verdict(facts), role: facts.role, bundleID: facts.bundleID)` and returns 0; exactly one line is ever written. `--stall SECONDS` sleeps before reading (the cap's test aid). Nothing else on stdout; no field text, no title, anywhere.
  - `hasFocusedTextField(_:)` reads the same four facts as today and returns `FocusLogic.takesText(...)` (it may stay lazy: the result must be that function's for those facts). `AXCommand.nonTextRoles` goes; `FocusLogic.nonTextRoles` is the one list.
  - `macos/main.swift`: `case "focus": exit(AXCommand.focus(rest))`, `focus` in the usage string and in the header comment ("focus    does a text field have the focus: field, nofield or unknown").

- [ ] **Step 6: Verify** (headless; the probe reads whatever has the focus on this Mac right now):

```bash
make && make check
X=build/Xhisper.app/Contents/MacOS/Xhisper
$X focus; echo "exit $?"
time $X focus --stall 2
grep -n 'nonTextRoles' macos/*.swift
git diff --stat -- macos/History*.swift macos/Paste.swift
```

Expected: `selftest: all passed`; one line of three words starting with `field`, `nofield` or `unknown` (`unknown - -` when this build has no Accessibility grant: say which in the report), `exit 0`; the stalled run prints `unknown - -` in well under 1 s of real time; `nonTextRoles` only in `FocusLogic.swift` and its uses; the last diff is empty. Put the two probe outputs and the `real` time in the task report.

- [ ] **Step 7: Commit and push:** `feat(macos): focus probe (field / nofield / unknown)`

---

### Task 2: Pill state `copied`

**Files:**
- Modify: `macos/PillLayout.swift`, `macos/PillPocket.swift`, `macos/Overlay.swift`, `macos/tests/main.swift`

**Interfaces:**
- Consumes, from the pill plan: `PillPocket.shows(state:)`, `Pill.pocket` (the rise tween), `Pill.iconOn`, `PillMotion.pocketSinkSeconds`, `PillLayout.usesPalette`, `Pill.paletteMix`, `Xhisper notify STATE --snapshot FILE [--app BUNDLE_ID]`. From the window plan: `macos/tests/fixtures/history.jsonl` (a non-empty history for the chip).
- Produces, in `enum PillLayout`:
  - `defaultHoldMs("copied") == 3000`, `barAlpha("copied") == 0`, `transitionSeconds(to: "copied") == (0.18, 0.18)`
  - `followStates` gets `"copied"`
  - `static func showsMessage(_ state: String) -> Bool` (true only for `copied`)
  - `static let copiedGap: CGFloat = 8` (check to text), `copiedChipGap: CGFloat = 12` (text to chip)
  - `static func copiedTextX(check: CGFloat) -> CGFloat` (`padLeft`, plus `check + copiedGap` when there is a check)
  - `static func copiedTextWidth(pillWidth: CGFloat, chip: CGRect?, check: CGFloat) -> CGFloat` (to `chip.minX - copiedChipGap`, or to `pillWidth - padLeft` without a chip)
- `PillHandoff.ackedStates` gets `"copied"`. `PillPocket.shows(state: "copied") == false`.
- In `Overlay.swift`: `stateLabels["copied"] = "Copied. Paste it anywhere"`; `"copied"` in `historyStates` and `inPlaceStates`; `Pill.message: PillTween` (0...1, the check and text's opacity; 1 from the start on a fresh Copied pill).

- [ ] **Step 1: Write the failing tests** — append before `// --- MenuBarLogic ---`:

```swift
// --- Pill state copied (clipboard fallback) ---
check(PillLayout.accepts(from: "recording", to: "copied") && PillLayout.accepts(from: "transcribing", to: "copied") && PillLayout.accepts(from: "editing", to: "copied"),
      "a dictation pill turns into Copied in place")
check(!PillLayout.accepts(from: "copied", to: "done") && !PillLayout.accepts(from: "learned", to: "copied") && !PillLayout.accepts(from: "silent", to: "copied"),
      "Copied is final, and other pills do not take it")
check(PillHandoff.ackedStates.contains("copied") && PillHandoff.accepted(PillHandoff.ack(state: "copied", accepted: false), for: "copied") == false,
      "copied must be seen: a refusal makes the sender show its own pill")
check(PillLayout.closeDelay(state: "copied", timeoutMs: 0) == 3 && PillLayout.closeDelay(state: "copied", timeoutMs: 3320) == 3, "Copied holds 3 s")
check(PillLayout.barAlpha("copied") == 0 && PillLayout.transitionSeconds(to: "copied") == (0.18, 0.18), "the bars fade out in 180 ms")
check(PillLayout.showsMessage("copied") && !PillLayout.showsMessage("recording") && !PillLayout.showsMessage("learned"), "only Copied replaces bars and label by a message")
check(PillLayout.copiedTextX(check: 12) == 36 && PillLayout.copiedTextX(check: 0) == 16, "message: check at the 16 pt padding, text 8 after it")
check(PillLayout.copiedTextWidth(pillWidth: 310, chip: pillChip, check: 12) == 195 && PillLayout.copiedTextWidth(pillWidth: 310, chip: nil, check: 12) == 258,
      "the text slot ends 12 before the chip, 16 before the pill's end without one")
check(!PillPocket.shows(state: "copied") && !PillLayout.usesPalette("copied"), "Copied: no pocket, no app colours")
```

- [ ] **Step 2: Run** `make check` → FAIL (`type 'PillLayout' has no member 'showsMessage'`).

- [ ] **Step 3: Implement the pure parts**, then `make check` → `selftest: all passed`.

- [ ] **Step 4: The pill** (`macos/Overlay.swift`). Rules:
  - A fresh Copied pill (no dictation pill to update): 310 x 38, History chip when the history is not empty, check and message, no bars, no pocket: `iconOn` is false for it (`PillPocket.shows(state:)`), so its panel is today's size and it never looks up the frontmost app.
  - `update(to: "copied")`, on top of what a final state already does there: the label becomes an empty one (the old word fades out through the existing crossfade); `barAlpha` goes to 0 and the bars ease to `PillLayout.minBar` over 0.18 s; `message` goes 0 → 1 over `PillMotion.labelSeconds`; the pocket retargets to 0 over `PillMotion.pocketSinkSeconds` on `Curve.in` (at once under Reduce Motion), with its icon; `setApp` is not called again. The chip stays as it was.
  - Drawing, when `message` is above 0: the existing `checkImage` at x `PillLayout.padLeft`, centred on the pill's height; the text in `labelFont` and the label ink at `0.9 * message`, at `copiedTextX(check:)`, inside `copiedTextWidth(...)`, cut with a tail ellipsis when wider; both rise `PillMotion.labelLift * (1 - message)` (no lift under Reduce Motion).
  - `holdsUnderPointer` also holds `copied`.
  - The usage string's state list gets `copied`.

- [ ] **Step 5: Verify** (headless):

```bash
make && make check
X=build/Xhisper.app/Contents/MacOS/Xhisper; F=$PWD/macos/tests/fixtures/history.jsonl
XHISPER_HISTORY_FILE=$F $X notify copied --snapshot $S/copied-chip.png
XHISPER_HISTORY_FILE=/nonexistent $X notify copied --snapshot $S/copied-nochip.png
XHISPER_HISTORY_FILE=$F $X notify copied --snapshot $S/copied-app.png --app com.google.Chrome
XHISPER_HISTORY_FILE=$F $X notify recording --snapshot $S/rec.png --app com.google.Chrome
sips -g pixelWidth -g pixelHeight $S/copied-chip.png $S/copied-app.png $S/rec.png
```

Expected: `selftest: all passed`; the three Copied PNGs are 740 x 196 (no pocket, also with `--app`), `rec.png` 740 x 240; no `xhisper-notify.pid` written. Read the PNGs: a green check then "Copied. Paste it anywhere" in the label ink, no bars; in `copied-chip.png` the History chip sits where it does in `rec.png` and the text ends clear of it; `copied-nochip.png` has no chip. If the text is cut, report its measured width: do not change the font or the copy. Attach the PNG paths to the task report.

- [ ] **Step 6: Commit and push:** `feat(macos): pill state copied`

---

### Task 3: Stats outcome `copied`

**Files:**
- Modify: `macos/StatsStore.swift`, `macos/StatsSummary.swift`, `macos/tests/main.swift`, `tests/test_stats.py`

**Interfaces:**
- Consumes, from the window plan: `StatsOutcome`, `StatsStore.parse`, `StatsSummary.make`, `write_stats`; in the selftest its helpers `L(...)`, `sum(...)`, `sh(...)`, `fri`.
- Produces: `StatsOutcome.copied`; `var delivered: Bool` on `StatsOutcome` (true for `pasted` and `copied`). No change to `write_stats`: it writes whatever outcome it is given.

- [ ] **Step 1: Write the failing tests** — after the window plan's `// --- Shares ---` tests:

```swift
// --- Outcome copied (clipboard fallback): counts like pasted ---
let copiedLine = StatsStore.parse(Substring(L("2026-12-11T09:20:00+0100", "copied", words: 7, raw: 9, secs: 3, app: "c.d", lang: "fr", stp: 3.0)))
check(copiedLine?.outcome == .copied && copiedLine?.words == 7 && copiedLine?.stopToPaste == 3.0, "copied line read")
check(StatsOutcome.pasted.delivered && StatsOutcome.copied.delivered && !StatsOutcome.silent.delivered && !StatsOutcome.failed.delivered && !StatsOutcome.cancelled.delivered,
      "pasted and copied are delivered dictations")
let both = sum([L("2026-12-11T09:00:00+0100", words: 10, raw: 12, secs: 5, app: "a.b", lang: "en", stp: 1.0),
                L("2026-12-11T09:20:00+0100", "copied", words: 7, raw: 9, secs: 3, app: "c.d", lang: "fr", stp: 3.0)], .week, fri)
check(both.words == 17 && both.dictations == 2 && both.seconds == 8 && both.trimmed == 4 && both.stopToPaste == 2.0, "copied counts in words, dictations, time, trimmed and the median")
check(both.buckets.last?.words == 17 && both.buckets.last?.dictations == 2, "copied is in the day's bar")
check(sh(both.apps) == ["a.b:59", "c.d:41"] && sh(both.languages) == ["English:59", "French:41"], "copied is in the app and language shares")
check(both.silent == 0 && both.failed == 0, "copied is neither silent nor failed")
```

In `tests/test_stats.py`, class `WriteStats` (a pin: it passes without a shell change):

```python
    def test_copied_line(self):   # write_stats copied 4.2 7 9 com.apple.finder en 0.93
        line = last(stats); line.pop("time")
        self.assertEqual(line, {"event": "dictation", "outcome": "copied", "seconds": 4.2, "words": 7,
                                "raw_words": 9, "app": "com.apple.finder", "language": "en", "stop_to_paste": 0.93})
```

- [ ] **Step 2: Run** `make check` → FAIL to compile (`type 'StatsOutcome' has no member 'copied'`).
- [ ] **Step 3: Implement.** In `StatsSummary.make`, every place that keeps `pasted` lines (totals, buckets, median, trimmed, app and language shares) keeps `delivered` lines instead. The `silent` and `failed` counts do not change. `grep -n '\.pasted' macos/Stats*.swift` afterwards: only the `delivered` definition.
- [ ] **Step 4: Run** `make && make check` → all passed, `test_copied_line` included.
- [ ] **Step 5: Commit and push:** `feat: stats outcome copied`

---

### Task 4: `xhisper.sh` leaves the dictation in the clipboard

**Files:**
- Modify: `xhisper.sh` (defaults near `pause_media="true"`, the config `case`, three functions after `paste()`, the main flow after `save_history`, the Darwin `osascript` branch of `show_status`), `default_xhisperrc`
- Create: `tests/test_paste.py`

**Interfaces:**
- Consumes: Task 1 (`Xhisper focus`), Task 2 (`notify copied`), Task 3 and the window plan (`write_stats`, `count_words`, `RAW_WORDS`, `LANGUAGE_FILE`, `save_history TEXT APP`, the `run` / `SCRIPT` helpers of `tests/test_stats.py`).
- Produces:
  - `clipboard_when_no_field="true"`, config key `clipboard-when-no-field`
  - `paste_destination OS ENABLED IS_TERMINAL FOCUS` prints `clipboard` or `paste`
  - `probe_focus` sets the globals `FOCUS`, `FOCUS_ROLE`, `FOCUS_APP` and logs one `Focus:` line (nothing when the probe cannot matter)
  - `leave_in_clipboard` does the whole `nofield` branch except the `exit`
  - Log lines: `Focus: VERDICT (ROLE, BUNDLE_ID), 0.031s`, `Paste: no text field focused, left in the clipboard`, `Send: skipped, nothing was pasted`, `Stop to clipboard: 1.042s`

- [ ] **Step 1: Write the failing tests** in `tests/test_paste.py`. It starts with `sys.path.insert(0, HERE)` and `from test_stats import run, SCRIPT` (functions are cut out of `xhisper.sh` by name and run in bash 3.2 with a throwaway dir `$S`; nothing records, pastes or reaches the network). `last(path)` = `json.loads` of the file's last line.

```python
class PasteDestination(unittest.TestCase):   # dest(os, enabled, terminal, focus) = run(["paste_destination"], 'paste_destination "$A" "$B" "$C" "$D"', env).stdout
    def test_nofield_on_mac(self):  self.assertEqual(dest("Darwin", "true", "0", "nofield"), "clipboard")
    def test_field(self):           self.assertEqual(dest("Darwin", "true", "0", "field"), "paste")
    def test_unknown(self):         self.assertEqual(dest("Darwin", "true", "0", "unknown"), "paste")
    def test_no_or_odd_answer(self):
        for focus in ("", "NOFIELD", "nofield2", "usage: Xhisper"): self.assertEqual(dest("Darwin", "true", "0", focus), "paste")
    def test_terminal(self):        self.assertEqual(dest("Darwin", "true", "1", "nofield"), "paste")
    def test_key_off(self):
        for enabled in ("false", "", "yes", "1"): self.assertEqual(dest("Darwin", enabled, "0", "nofield"), "paste")
    def test_linux(self):           self.assertEqual(dest("Linux", "true", "0", "nofield"), "paste")

class ProbeFocus(unittest.TestCase):
    # body: OS=Darwin clipboard_when_no_field=true IS_TERMINAL=0 LOGFILE=$S/log XHISPER_APP=$S/app (a fake script that
    # touches $S/ran and prints $ANSWER); probe_focus; printf '%s|%s|%s' "$FOCUS" "$FOCUS_ROLE" "$FOCUS_APP"
    # functions: paste_destination probe_focus log_line now_seconds elapsed_since
    def test_three_words(self):     # ANSWER="nofield AXList com.apple.finder" -> stdout "nofield|AXList|com.apple.finder";
                                    # the log's only line matches r"^Focus: nofield \(AXList, com\.apple\.finder\), \d+\.\d+s$"
    def test_silent_binary(self):   # the fake prints nothing and exits 1 (an older Xhisper.app) -> "||"; log "Focus: unknown (-, -), ..."
    def test_not_run_when_it_cannot_matter(self):
        # IS_TERMINAL=1, then clipboard_when_no_field=false, then OS=Linux: $S/ran does not exist, no log file, stdout "||"
    def test_missing_binary(self):  # XHISPER_APP=/nonexistent -> "||", exit 0, no log line
    def test_stale_answer_cleared(self):   # FOCUS=nofield set before, IS_TERMINAL=1 -> "||"

class LeaveInClipboard(unittest.TestCase):
    # functions: leave_in_clipboard log_line now_seconds elapsed_since count_words write_stats
    # body: LOGFILE=$S/log STATS_FILE=$S/xhisper/stats.jsonl stats=true STATS_DONE=0 OS=$(uname) RUNTIME_DIR=$S
    #   CLIP_COPY=$S/clip (a fake: cat > $S/clip.out)   show_status() { printf '%s\n' "$*" >> "$S/status"; }
    #   XHISPER_APP=$S/app XHISPER_LEARN=$S/learn (fakes that touch $S/ran-app, $S/ran-learn)
    #   TRANSCRIPTION=$T RAW_WORDS=6 ACTIVE_CLASS=com.apple.finder RECORDING_DURATION=4.2 LANGUAGE_FILE=$S/lang ("en")
    #   STOP_TIME=$(now_seconds) SAVED_CLIPBOARD=old SUBMITFILE=$S/submit FINAL_OVERLAY=0
    #   leave_in_clipboard; printf '[%s][%s]' "$SAVED_CLIPBOARD" "$FINAL_OVERLAY"
    # T = 'Hello there.\n- second "line"'
    def test_clipboard_gets_the_plain_text(self):     # bytes of $S/clip.out == T encoded: no leading space, no added newline
    def test_previous_clipboard_not_restored(self):   # stdout == "[][1]"
    def test_no_enter_for_send(self):                 # $S/submit exists before -> gone after; the log has "Send: skipped, nothing was pasted";
                                                      # without the file: no "Send:" line
    def test_log_has_no_text(self):                   # the log has "Paste: no text field focused, left in the clipboard" and a line
                                                      # matching r"^Stop to clipboard: \d+\.\d+s$"; "Hello" is not in it
    def test_stats_line(self):                        # last(stats): outcome "copied", words 4, raw_words 6, app "com.apple.finder",
                                                      # language "en", seconds 4.2, stop_to_paste a number
    def test_pill(self):                              # $S/status == "copied --timeout 3320\n"
    def test_nothing_else_runs(self):                 # a pre-written $S/last-paste.json is byte-identical after;
                                                      # $S/ran-app and $S/ran-learn do not exist (no keystroke, no spacing, no watcher)

class Wiring(unittest.TestCase):
    def test_probe_sits_between_history_and_spacing(self):
        src = open(SCRIPT, encoding="utf-8").read()
        saved, probe, spacing = src.index('\nsave_history "$TRANSCRIPTION"'), src.index('\nprobe_focus\n'), src.index('\nPASTE_TEXT="$TRANSCRIPTION"')
        self.assertTrue(saved < probe < spacing)
        branch = src[probe:spacing]
        self.assertIn('leave_in_clipboard', branch); self.assertIn('exit 0', branch)
```

(`T` has 4 words by `count_words`: the lone `-` is not one.)

- [ ] **Step 2: Run** `python3 -m unittest discover -s tests -v` → errors `no function paste_destination in xhisper.sh`.

- [ ] **Step 3: Config.** `clipboard_when_no_field="true"` after `pause_media="true"`; `clipboard-when-no-field) clipboard_when_no_field="$value" ;;` in the reader. `default_xhisperrc`, after the Smart spacing block:

```
# Clipboard fallback (macOS for now): when the dictation is ready and no text
# field has the focus (the desktop, a Finder window, a web page with no field
# clicked), nothing is pasted: the text stays in the clipboard and the pill
# says so, ready for Cmd+V wherever you want it. What the clipboard held before
# is replaced. Where xhisper cannot tell (apps that hide their fields) and in
# terminals it pastes as before. false = always paste.
clipboard-when-no-field  : true
```

- [ ] **Step 4: The three functions**, after `paste()`:

```bash
# Where a finished dictation goes: "clipboard" only when the focus probe says
# no text field has the focus (macOS for now, clipboard-when-no-field on, not
# a terminal). Any other answer, or none, pastes as before.
paste_destination() {
  if [ "$1" = "Darwin" ] && [ "$2" = "true" ] && [ "$3" != "1" ] && [ "$4" = "nofield" ]; then
    printf 'clipboard'
  else
    printf 'paste'
  fi
}

# Ask Xhisper what has the focus, only when the answer can change something.
# It caps itself at 0.3 s (no `timeout` on macOS). Never the field's text.
probe_focus() {
  FOCUS="" FOCUS_ROLE="" FOCUS_APP=""
  [ "$(paste_destination "$OS" "$clipboard_when_no_field" "$IS_TERMINAL" nofield)" = "clipboard" ] || return 0
  [ -x "$XHISPER_APP" ] || return 0
  local started
  started=$(now_seconds)
  read -r FOCUS FOCUS_ROLE FOCUS_APP <<< "$("$XHISPER_APP" focus 2>/dev/null)"
  log_line "Focus: ${FOCUS:-unknown} (${FOCUS_ROLE:--}, ${FOCUS_APP:--}), $(elapsed_since "$started")s"
}

# No text field to paste into: the dictation stays in the clipboard, as it is
# (no smart space), and the pill says so. No keystroke, no Return, no watcher.
leave_in_clipboard() {
  printf '%s' "$TRANSCRIPTION" | $CLIP_COPY
  # cleanup() puts a saved clipboard back on exit: not over the dictation.
  SAVED_CLIPBOARD=""
  STOP_TO_PASTE=$(elapsed_since "$STOP_TIME")
  if [ -f "$SUBMITFILE" ]; then
    rm -f "$SUBMITFILE"
    log_line "Send: skipped, nothing was pasted"
  fi
  log_line "Paste: no text field focused, left in the clipboard"
  log_line "=== Total ==="
  log_line "Stop to clipboard: ${STOP_TO_PASTE}s"
  write_stats copied "$RECORDING_DURATION" "$(count_words "$TRANSCRIPTION")" "$RAW_WORDS" "$ACTIVE_CLASS" "$(cat "$LANGUAGE_FILE" 2>/dev/null)" "$STOP_TO_PASTE"
  show_status copied --timeout 3320
  FINAL_OVERLAY=1
}
```

- [ ] **Step 5: The main flow.** Right after the `save_history "$TRANSCRIPTION" "$ACTIVE_CLASS"` line, before `PASTE_TEXT="$TRANSCRIPTION"`; nothing below it changes:

```bash
probe_focus
if [ "$(paste_destination "$OS" "$clipboard_when_no_field" "$IS_TERMINAL" "$FOCUS")" = "clipboard" ]; then
  leave_in_clipboard
  rm -f "$RECORDING"
  exit 0
fi
```

In `show_status`, the Darwin `osascript` fallback only: `copied) osascript -e 'display notification "Copied. Paste it anywhere" with title "xhisper"' ;;`. The Linux branches are not edited.

- [ ] **Step 6: Run**

```bash
bash -n xhisper.sh && make check
grep -n 'clipboard_when_no_field\|clipboard-when-no-field' xhisper.sh
git diff --stat -- xhisper-notify xhisper-history xhisper-hotkey xhisper-tray xhisper-learn xhispertool.c
```

Expected: `test_paste` all OK, everything else as before; the grep shows the default, the config case and the two calls; the last diff is empty.

- [ ] **Step 7: Commit and push:** `feat: leave the dictation in the clipboard when no text field is focused (macOS)`

---

### Task 5: Docs

**Files:**
- Modify: `CLAUDE.md`, `README.md`

- [ ] **Step 1: `CLAUDE.md`.**
  - Architecture flow: after the "save current clipboard → copy transcription → simulate paste → restore clipboard" line, add `      (macOS, no text field focused: leave it in the clipboard, "copied" pill; see Clipboard fallback)`.
  - New paragraph after "Smart spacing": "Clipboard fallback (`clipboard-when-no-field`, default true; macOS 2026-12-11, Linux ⏳): right after `save_history`, `probe_focus` runs `Xhisper focus`, which prints `VERDICT ROLE BUNDLE_ID` (`field`, `nofield`, `unknown`; never field text or a title) for the system-wide focused element, else the frontmost app's. The rules are `FocusLogic.verdict` (selftested), first match wins: no Accessibility or a failed read = unknown; an element that takes text (`takesText`, the same test as History's Paste button) = field; Finder = nofield; no focused element = nofield only when the app has no window either; `AXWebArea` = nofield when it has children; a short list of roles that only a real non-text control reports (`inertRoles`: buttons, lists, tables, links, menus) = nofield; everything else is unknown, on purpose: `AXWindow`, `AXGroup`, `AXScrollArea` are what custom-drawn apps and Electron apps with accessibility off report, and `AXCell` is a spreadsheet cell that takes a paste. Only `nofield` changes anything (`paste_destination`: Darwin, key on, not a terminal; terminals are never probed): `leave_in_clipboard` copies the dictation as is (no smart space), sends no ⌘V and no Return for `--send` (in Finder it would rename the selected file), skips `last-paste.json` and the learn watcher, writes stats outcome `copied` (counted like `pasted`) and shows the `copied` pill. It empties `SAVED_CLIPBOARD`: `cleanup()` restores that variable on every exit and would otherwise put the old clipboard back over the dictation. The previous clipboard is lost on purpose. The probe caps itself (AX timeout 0.25 s per call, watchdog 0.3 s, then `unknown`); an older Xhisper.app without `focus` prints nothing, which pastes. Logged `Focus: VERDICT (ROLE, BUNDLE_ID), Xs`, `Paste: no text field focused, left in the clipboard`, `Send: skipped, nothing was pasted`, `Stop to clipboard: Xs`. A wrong verdict in some app: add its role as a selftest vector first, then change the list. Known costs: pages that take ⌘V on the page itself (Figma, Excalidraw) and apps that paste text into a focused list now need a manual ⌘V."
  - `xhisper-notify` paragraph, with the states: "`copied` (macOS only for now, Linux ⏳): a final in-place state, acknowledged like `silent` / `error` / `cancelled`; the pill keeps its size and History chip, bars and label fade out (0.18 s) and a green check + "Copied. Paste it anywhere" fade in (check at x 16, text 8 after it, slot ending 12 before the chip); holds 3 s, stays under the pointer; the app-icon pocket sinks when it shows and a fresh Copied pill never has one."
  - `macos/` paragraph: `focus` in the subcommand list; `FocusLogic` (focus verdict rules) in the pure-logic list.
  - "Runtime state", the Stats bullet: outcome list gets `copied`.

- [ ] **Step 2: `README.md`.** Features, after "Clipboard preservation": "- **Clipboard fallback (macOS)** — When no text field has the focus (the desktop, a Finder window, a web page with nothing clicked), nothing is pasted: the dictation stays in the clipboard and the pill says "Copied. Paste it anywhere". Where xhisper cannot tell, it pastes as before. `clipboard-when-no-field : false` turns it off". New row at the end of the Platform support table:

```
| No text field focused: the dictation stays in the clipboard, pill says "Copied. Paste it anywhere" (`clipboard-when-no-field`) | ⏳ needs porting (prompt in docs/superpowers/plans/2026-12-11-clipboard-fallback.md, Task 6) | ⏳ built, selftested, pill checked on PNG snapshots; not tried on a real dictation yet |
```

- [ ] **Step 3: Run** `make check` → passes (nothing else changed).
- [ ] **Step 4: Commit and push:** `docs: clipboard fallback`

---

### Task 6: At the Mac — install, the owner's checks, Linux hand-over

Run by the controller in the owner's session (it waits for him), not by a silent subagent. The agent sends no key and no click: the owner does the steps.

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

- [ ] **Step 4: Give the owner these steps** ("dictate" = press Alt (Option) then Control, say a sentence, press Alt (Option) then Control again):

1. Click in a TextEdit document and dictate. The text lands as before; no "Copied".
2. Select a word in TextEdit and press ⌘C. Click on the desktop (the wallpaper), then dictate. Nothing is typed anywhere. The pill does not leave: its bars fade and it shows a green check and "Copied. Paste it anywhere", with the History chip still at its right. If the pill had a pocket with Finder's icon, it sinks at that moment. It stays about 3 seconds; with the pointer on it, it stays until you move away.
3. Click in TextEdit and press ⌘V. The dictated sentence appears, not the word from step 2, with no extra space in front.
4. Open a Finder window and click a file once. Start a dictation, speak, and stop it with Alt (Option) + click on the xhisper button in the menu bar. The pill says "Copied"; the file's name must not turn into an edit field.
5. In your terminal (iTerm or cmux), dictate at the prompt. The text lands as before.
6. In Chrome, click on an empty part of a page (not in a field) and dictate: "Copied", nothing happens in the page. Then click in a text field of that page and dictate: the text lands in the field.
7. In the Claude app, click in the message box and dictate. The text lands as before. (The most important one: say so if it shows "Copied".)
8. Optional, if you use them: the same in a new Mail message, in Slack or VS Code, in a Google Doc. All must paste.
9. Press Alt (Option) then Control twice quickly: History opens, its newest entries include the sentences of steps 2 and 4. Press Escape.
10. Tell the agent "go": a "Learned: test" pill appears, and two seconds later it is replaced by a "Copied" pill (commands below, no keys sent).
11. In `~/.config/xhisper/xhisperrc` add the line `clipboard-when-no-field : false`, click on the desktop and dictate: no "Copied" pill, as before this feature. Remove the line.

Step 10, run by the agent after "go":

```bash
X=/Applications/Xhisper.app/Contents/MacOS/Xhisper
($X notify learned --label "Learned: test" --timeout 8000 &) ; sleep 2 ; $X notify copied --timeout 3320
```

- [ ] **Step 5: Read the log** (these lines hold no dictated text; print no other line of the log):

```bash
xhisper --log | grep -E '^(Focus|Paste: no text field|Send|Stop to clipboard):' | tail -n 40
tail -n 14 "${XDG_STATE_HOME:-$HOME/.local/state}/xhisper/stats.jsonl" | jq -c '{outcome, words, app}'
```

Expected: step 1 `Focus: field (AXTextArea, com.apple.TextEdit)`; steps 2 and 4 `nofield (…, com.apple.finder)`, step 4 followed by `Send: skipped, nothing was pasted`; step 5 no `Focus:` line (a terminal is not probed) or `field`; step 6 `nofield (AXWebArea, com.google.Chrome)` then `field`; step 7 `field` or `unknown`; step 11 no `Focus:` line. Stats: `copied` for steps 2, 4 and the first half of 6, `pasted` for the others. Report the slowest `Focus:` time; say so when one is over 0.1 s.

- [ ] **Step 6: Record the result.** Set the row's macOS cell to what the owner reported: ✅ with the date and the apps seen, ⏳ with the reason for a step he skipped. A failed step is a bug: fix it in the task that owns the code (a wrong verdict: the logged role as a new selftest vector in Task 1, then the list), new review round, then repeat only that step. The Linux cell stays `⏳ needs porting`.

- [ ] **Step 7: Commit and push:** `docs: clipboard fallback verified on macOS`

- [ ] **Step 8: End the final message with `Other platform (Linux)`**, verdict "Partly": after `git pull && make && sudo make install` Linux behaves as before (`paste_destination` answers `paste` off Darwin; `clipboard-when-no-field` is read and ignored; stats never get `copied` there). The feature itself needs this prompt, pasted as is:

```
Port the "clipboard fallback" from macOS to Linux. Read CLAUDE.md first (the "Clipboard fallback" paragraph), then docs/superpowers/specs/2026-12-11-clipboard-fallback-design.md.

What the user sees: when a dictation is ready and no text field has the focus (the desktop, a file manager window, a web page with no field clicked), nothing is pasted. The text stays in the clipboard and the pill, in place, replaces its bars and label by a green check and "Copied. Paste it anywhere" for 3 s (History chip kept, stays while hovered). When xhisper cannot tell, it pastes exactly as before. Key: clipboard-when-no-field (default true).

How it is built on the Mac:
- xhisper.sh, shared and already on your machine: paste_destination OS ENABLED IS_TERMINAL FOCUS (answers "clipboard" only for Darwin today), probe_focus (runs `Xhisper focus`, sets FOCUS / FOCUS_ROLE / FOCUS_APP, logs "Focus: VERDICT (ROLE, APP), Xs"), leave_in_clipboard (copies $TRANSCRIPTION as is, empties SAVED_CLIPBOARD because cleanup() restores it on every exit, removes the --send flag without pressing Enter, logs, write_stats copied, show_status copied --timeout 3320). The call sits right after save_history, before smart spacing. Tests: tests/test_paste.py.
- The probe: macos/FocusLogic.swift (pure rules, first match wins, vectors in macos/tests/main.swift under "FocusLogic") and AXCommand.focusFacts / focus in macos/AX.swift. Three answers: field, nofield, unknown. nofield needs positive proof; every doubt is unknown.
- The pill: "copied" in macos/PillLayout.swift (followStates, ackedStates, hold 3000 ms, bar opacity 0, transition 0.18 / 0.18, showsMessage, copiedTextX, copiedTextWidth) and macos/Overlay.swift (update(to:), the message drawing). Vectors under "Pill state copied".

Likely Linux equivalent:
- Probe: a new `xhisper-learn focus [PID]` beside `editable`, printing "VERDICT ROLE CLASS". `editable()` returns False both for "not editable" and for every failure: split it. unknown: AT-SPI missing, an exception, no active window pid (Wayland without a class), an app that exposes no accessible tree (Chrome or Electron without accessibility: nothing for the page), a focused node of a container role. field: an EDITABLE focused node or a `terminal`. nofield: a focused node that is positively not text (push button, list, tree, table, a `document web` that has children when no editable focused node exists anywhere in the active window: Chrome leaves FOCUSED on stale documents, see focused_text_node), or no active window at all (xdotool getactivewindow fails on X11), or the file manager's window with no editable focus. Keep the rule table a pure function with tests in tests/test_learn.py, mirroring the Swift vectors.
- Wiring: in probe_focus add the Linux branch `timeout 0.5 "$XHISPER_LEARN" focus` (xdotool getactivewindow getwindowpid for the pid, as History's Paste does) and let paste_destination accept Linux. Python start-up is the cost here: measure the "Focus:" time in the log; if it is over ~0.15 s, start the probe in the background before the spacing wait instead of adding it to the paste.
- Terminals (is_terminal_window) are never probed.
- leave_in_clipboard is shared: check that xclip / wl-copy still own the clipboard after xhisper exits, and that the copyq cleanup in paste() is not reached.
- Pill: add "copied" to xhisper-notify's labels, IN_PLACE_STATES, ACKED_STATES, FOLLOW_STATES and HISTORY_STATES, bar alpha 0, transition (0.18, 0.18), hold 3000, the hover hold list, and draw the learned pill's check plus the text at x 16 / 16 + check + 8 in a slot ending 12 before the chip (ellipsis when longer). Mirror the Swift vectors in tests/test_history.py. If the Linux pill has the app-icon pocket by then: it sinks on copied, and a fresh Copied pill has none. Add the notify-send line to show_status's Linux fallback.

Rules to keep: unknown must never stop a paste that works today; no dictated text in argv or logs (the probe prints a role and a class, never text or a title); anything that waits on another program is capped; no Enter for --send when nothing was pasted (in a file manager it opens or renames the selection); no smart-spacing space, no last-paste.json update, no learn watcher on copied; history saved as usual; the previous clipboard is lost on purpose; one overlay at a time and xhisper-notify's kill rules untouched; commit and push without asking (the owner's standing rule for this repo), no Co-Authored-By.

How to test for real: make check. The pill on a private Xvfb + openbox display (xhisper-notify recording, then xhisper-notify copied: in place; xhisper-notify learned then copied: replaced). Then real dictations with Alt then Ctrl, cursor on this machine (Deskflow): GNOME Text Editor (pastes), Nautilus with a file selected (Copied; then Ctrl+V in the editor gives the dictation, not the old clipboard), the same with "Stop and send" from the tray (the file must not open or rename), Tilix (pastes), Chrome with accessibility on: page (Copied) then a text field (pastes), an Electron app (must paste), and clipboard-when-no-field : false. Read `xhisper --log | grep -E '^(Focus|Paste: no|Send|Stop to clipboard)'`. Then sudo make install (pkexec from Claude Code), update the README row and CLAUDE.md, and end with the "Other platform (macOS)" verdict.
```

---

## Unresolved questions

Defaults the plan assumes; say so to change one.

1. Copy: "Copied. Paste it anywhere" (plan), "Copied to clipboard", or "Copied. ⌘V to paste"?
2. Web page focused, no field clicked (Chrome, Claude app outside its box): "Copied" (plan). Pages that take ⌘V on the page itself (Figma, Excalidraw) then need a manual ⌘V. Ok?
3. A list or table focused (Mail's list, a sidebar): "Copied" (plan). Apps that paste text into a list (Things, Reminders) then need a manual ⌘V. Ok?
4. Selected spreadsheet cell (Excel): pastes as today (plan). Ok?
5. Old clipboard lost on "Copied", and clipboard managers keep the dictation. Ok?
6. Stats: a copied dictation counts in "from stop to paste" (time to clipboard) and under the app that was in front, e.g. Finder (plan). Ok? Show a "left in clipboard" count in Stats (plan: no)?
7. A sound with "Copied" (plan: none)?
8. Probe = one extra short process on every non-terminal paste, time logged per dictation. Ok, or only probe certain apps?
9. Keep `Xhisper focus` and the `Focus:` log line (role + app, never text) for diagnosing? Assumed yes.
10. History's Paste button keeps its own yes/no rule (plan), not the three answers. Ok?
