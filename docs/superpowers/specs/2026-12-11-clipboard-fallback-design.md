# Clipboard fallback — design

Date: 2026-12-11. Status: the owner asked for the feature in one sentence and
delegated wording and details.

Marks: **(owner)** = his words. **(call)** = decided for him, by the main
session or while writing this spec; open to change.

Runs third, after `2026-12-11-pill-app-icon` and
`2026-12-11-history-stats-window`; it uses their names (pocket, `write_stats`,
`StatsOutcome`).

## Intent

(owner) "If nothing is focused, no text field is focused, and the
transcription has finished, put a message to say the text is in your
clipboard, you can paste it anywhere, or something like that."

## Goals

- When the dictation is ready and no text field has the focus, nothing is
  pasted: the text stays in the clipboard and the pill says so (owner).
- A paste that works today keeps working: every doubt pastes (call).
- One config key, `clipboard-when-no-field : true`; false = always paste (call).

## Non-goals

- Linux: later port. This change leaves Linux behaviour untouched, marks the
  README row ⏳ and hands over a ready prompt (call).
- The History window's own Paste button: same rule and path as today.
- A "left in the clipboard" figure in the Stats tab; a sound for it.
- Forcing accessibility on in Chrome or Electron apps.

## Anti-goals

- A silent "Copied" in an app that would have taken the paste (terminals,
  Electron apps, custom-drawn editors).
- Return pressed for `--send` when nothing was pasted (in Finder it renames
  the selected file).
- Dictated text in argv or in a log.
- A noticeably slower paste.

## Constraints

- Shared decision in `xhisper.sh`, active only under `[ "$OS" = "Darwin" ]`;
  probe and pill in `macos/` (call).
- bash 3.2, no `bc`, awk with `LC_ALL=C`. macOS has no `timeout` binary.
- Pure Swift logic in an AppKit-free file, selftested by `make check`.
- No task before the last may need the screen.

## Approaches considered

- **Where the answer comes from.**
  (a) Smart spacing's `xhisper-learn before`: read when the recording stops,
  seconds before the paste, and its `U` mixes "no field" with "cannot tell".
  (b) Inside `Xhisper paste` (probe and ⌘V in one process, no gap): the
  leading space and `last-paste.json` are decided before it, so a "no field"
  would have to undo them.
  (c) A separate `Xhisper focus` right after the history is saved, before
  spacing and paste. Chosen (call): one short process, and everything after
  it is simply skipped. It reuses `AX.swift`'s helpers and the rule behind
  `AXCommand.hasFocusedTextField`; `Xhisper ax` (prints field text) and
  `Xhisper front` (no focus) do not fit.
- **What counts as "no field".**
  (a) Everything that is not a text field (History's yes/no rule): every app
  that hides its fields from accessibility would say "Copied".
  (b) Only focus that is positively known to take no text; the rest is
  "unknown" and pastes. Chosen (call).
- **Who caps the probe.** The probe itself, 0.3 s, as `xhisper-learn before`
  does on macOS. A shell polling loop would add up to 50 ms to every paste.

## Design

### Probe: `Xhisper focus`

Prints one line, `VERDICT ROLE BUNDLE_ID` (`-` for none), exit 0. Never any
field text or window title. Verdicts: `field`, `nofield`, `unknown`.

It reads the system-wide focused element (so a Spotlight or Raycast panel
counts), else the frontmost app's. Rules, first match wins (call):

1. Xhisper has no Accessibility permission: `unknown`.
2. The read failed or timed out: `unknown`.
3. An element was read and it takes text: `field`. Same test as History's
   Paste button: role `AXTextField`, `AXTextArea`, `AXComboBox`,
   `AXSearchField`; or an `AXEditableAncestor` (web contenteditable); or a
   settable text value outside slider-like roles.
4. The element's app is Finder: `nofield` (Finder is fully native; this is
   the desktop and file lists).
5. The app answered "no focused element": `nofield` when it has no window
   either, else `unknown`.
6. `AXWebArea` (a web page, no field in it): `nofield` when it has children,
   `unknown` when empty (a tree that is not really there).
7. A role that only shows up when a real non-text control has the focus:
   buttons, checkboxes, pop-ups, sliders, links, images, lists, outlines,
   tables, rows, tab groups, toolbars, menus: `nofield`.
8. Anything else: `unknown`. That covers `AXWindow`, `AXGroup`,
   `AXScrollArea`, `AXUnknown` (what custom-drawn and accessibility-off
   Electron apps report), `AXCell` (a selected spreadsheet cell takes a
   paste) and `AXStaticText`.

Cap: AX messaging timeout 0.25 s per call, and a watchdog that prints
`unknown - -` and exits at 0.3 s.

### Decision (`xhisper.sh`)

`paste_destination OS ENABLED IS_TERMINAL FOCUS` answers `clipboard` only for
Darwin + key on + not a terminal + `nofield`; anything else, an empty or odd
answer included, is `paste`. Terminal windows (`is_terminal_window`) are
never probed. The probe runs after `save_history`, before smart spacing.
Logged: `Focus: VERDICT (ROLE, BUNDLE_ID), 0.03s`.

Timing: the verdict is the focus about 0.15 s before the keystroke would go
out (spacing and the clipboard copy sit in between), not the focus at
recording stop. A switch inside that gap behaves like today's paste, or
leaves a "Copied" for a field clicked a moment too late; the text is
reachable either way (call).

### The clipboard path (`nofield`)

- The dictation is copied as is: no smart-spacing space, no paste keystroke.
- The previous clipboard is **not** restored: it is lost on purpose, the
  dictation has to stay there. `cleanup()` restores `SAVED_CLIPBOARD` on
  every exit, so the variable is emptied. Clipboard managers will keep the
  dictation like any copy.
- No Return for `--send` (logged `Send: skipped, nothing was pasted`), no
  `last-paste.json` update, no learn watcher.
- History is saved as usual, with the app that was in front.
- Log, never the text: `Paste: no text field focused, left in the clipboard`
  and `Stop to clipboard: Xs`.
- Stats: outcome `copied`. It counts like `pasted` in every total (words,
  dictations, time, trimmed, shares, day bars); its `stop_to_paste` is the
  time until the text was in the clipboard and joins the median (call).

### Pill: state `copied`

- A final in-place state like No sound / Failed: the dictation pill keeps its
  310 x 38, its place and its History chip. Bars fade out (0.18 s), the label
  fades out, and a check mark in the success green (150, 200, 140, the
  learned pill's) plus the message fade in with the label's 4 pt lift.
- Copy: `Copied. Paste it anywhere` (call), label font 12 medium. Check at
  x 16, text 8 after it, in a slot that ends 12 before the chip (16 before
  the pill's end without a chip); a longer text is cut with an ellipsis,
  never drawn under the chip.
- Holds 3 s, stays while the pointer is on it, then the usual exit.
- The hand-off is acknowledged like the other final states: if the pill on
  screen cannot take it (a Learned notice, a pill on its way out, none), the
  sender shows its own Copied pill, with the History chip.
- Pocket (pill plan): it sinks (0.2 s) when `copied` shows, since the text
  did not land in that app; the app colours go with the bars. A fresh Copied
  pill never has a pocket.

### Config

`clipboard-when-no-field : true` in xhisperrc. Only `true` turns it on.

### Known costs (call)

- The clipboard's previous content is gone after a "Copied".
- A web page that takes ⌘V on the page itself (Figma, Excalidraw) and apps
  that paste text into a focused list (Things, Reminders) now get "Copied"
  and need a manual ⌘V.
- The probe adds one short process to every non-terminal paste; its real
  time is in the `Focus:` log line.
- Not verified before the owner's session: which role each real app reports.
  The log names it, and a wrong one is a one-line change with a selftest.

## Left to the builder

- Private names in `Overlay.swift` and `AX.swift` beyond those the plan fixes.
- How the watchdog and the normal answer avoid printing twice.

## Open questions

None: the owner accepted every default on 2026-12-11. See "Settled questions" at the end of the plan.
