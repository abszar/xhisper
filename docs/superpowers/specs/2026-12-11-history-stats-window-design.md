# History and Stats window — design

Date: 2026-12-11. Status: owner picked the design from the mockup; this spec
pending his review.

Visual reference: `docs/mockups/history-stats-window.html`. Never read its
`const ICONS =` line (90 KB of base64): use
`grep -v 'const ICONS' docs/mockups/history-stats-window.html`.

Marks: **(owner)** = decided by the owner. **(call)** = chosen while writing
this spec, open to change. Unmarked numbers come from the mockup.

## Intent

The History pop-up becomes one wider window with two tabs, **History | Stats**.
History shows every dictation as one line with the selected one in full beside
it. Stats shows how much was dictated, where, and what xhisper did, from a new
counts-only log.

## Goals

- One window, 720 × 500, two tabs (owner).
- History in two panes: list left, selected dictation right, actions always in
  the same place (owner).
- Stats tab in the mockup's wide layout (owner).
- A data layer in the shared shell code: the app on each history line, and
  `stats.jsonl`, which never holds text (owner).
- Everything today's window does keeps working: toasts, live arrival, Copied,
  paste flow, single window, and the rule that the panel never holds the keys
  while a dictation runs (owner).

## Non-goals

- The Linux GTK window (`xhisper-history`, `xhisper-tray`): a later port. This
  work ends with a ready prompt for it (owner).
- Remembering the tab or the Stats range between opens (call).
- Exporting, clearing or editing stats from the window.
- A single-list fallback for a narrow window (owner's suggestion; the mockup
  page mentions one under 560 wide, see Questions).

## Anti-goals

- Dictated text in `stats.jsonl`, in argv, or in a log. Learned words are text
  too: stats count them, never name them.
- Any path where the panel takes the keys while `xhisper.pid` is live.
- Provider-specific fields sent to a custom STT endpoint.
- A change in what Linux users see or how a dictation behaves there.

## Constraints

- Shared code must stay harmless on Linux: bash + awk (`LC_ALL=C`) + jq, no
  `bc`, bash 3.2 compatible.
- Files 0600 under the 0700 state dir.
- Pure logic in AppKit-free Swift files, selftested by `make check`.
- App icons and names come from `macos/AppIcon.swift` (pill app icon plan,
  executed first): `AppIcon.image(bundleID:)`, `AppIcon.name(bundleID:)`.
- The owner is often away from the Mac: on-screen checks are grouped, asked
  for first, and never driven by synthetic input.

## Approaches considered

- **Where the stats come from.** (a) Parse `xhisper.log`: it is trimmed to 200
  lines and holds text. (b) Derive from `history.jsonl`: trimmed to
  `history-size`, has no durations or outcomes. (c) A new append-only
  `stats.jsonl`, counts only. Chosen: (c) (owner).
- **Counting learned words.** (a) Event lines in `stats.jsonl`, written by
  `xhisper-learn`. (b) Diff `dictionary.txt` over time: no dates, hand edits
  count. Chosen: (a) (owner's suggestion).
- **Language of a dictation.** (a) `verbose_json` on every main STT call: other
  OpenAI-compatible models refuse it (OpenAI's gpt-4o-transcribe accepts only
  `json`). (b) Never: no Languages block. (c) `verbose_json` only where the
  code already assumes Groq's Whisper (empty `stt-model`, the gate the language
  recheck uses), and only when `language` is empty, since a forced language is
  just echoed back. Chosen: (c) (call). See "Language".
- **Old saved window size.** (a) Single-list fallback under ~560 wide. (b) A
  minimum of 600 × 360, smaller saved sizes reset to the default. Chosen: (b)
  (owner's suggestion, call).
- **History.swift (2843 lines).** Rewrite in place, or split first. Chosen:
  a move-only split, then the rebuild, so each review reads one thing (call).

## Design

### Data layer (shared, both platforms)

**History line** gains the app (owner):

```json
{"time":"2026-12-11T09:14:03+0100","text":"…","app":"com.google.Chrome"}
```

`app` is the window class `xhisper.sh` already detects (`ACTIVE_CLASS`: bundle
id on macOS, WM_CLASS class on Linux). The key is left out when the class is
empty. Old lines without it show no icon. Readers: both `HistoryStore`s read
only `time` and `text` today, so the new key is harmless. Writers: the Swift
`HistoryStore.update` is changed to keep `app`; the Linux `update_history`
drops it when an entry is edited, until the port (the entry then shows no
icon; nothing else).

**`stats.jsonl`**: `${XDG_STATE_HOME:-~/.local/state}/xhisper/stats.jsonl`
(exported as `XHISPER_STATS_FILE`, like the history file), 0600, appended,
never trimmed, never any text (owner). Key names and types (call):

| key | type | meaning |
|---|---|---|
| `time` | string | `%Y-%m-%dT%H:%M:%S%z`, when the line was written |
| `event` | string | `dictation`, `learned` or `unlearned` |
| `outcome` | string | `pasted`, `silent`, `cancelled`, `failed` (dictation) |
| `seconds` | number | audio recorded, 2 decimals (dictation) |
| `words` | integer | words pasted; 0 unless pasted (dictation) |
| `raw_words` | integer | words before auto-edit; 0 unless pasted (dictation) |
| `app` | string | window class, `""` unknown (dictation) |
| `language` | string | lowercase, as known, `""` unknown (dictation) |
| `stop_to_paste` | number or null | seconds from stop to paste, 3 decimals (dictation) |
| `count` | integer | words learned or unlearned (learned / unlearned) |

```json
{"time":"2026-12-11T09:14:05+0100","event":"dictation","outcome":"pasted","seconds":12.4,"words":31,"raw_words":34,"app":"com.google.Chrome","language":"en","stop_to_paste":1.42}
{"time":"2026-12-11T09:15:40+0100","event":"learned","count":1}
```

- One dictation line per run that started a recording: `pasted` after the
  paste, `silent` when the clip is dropped, `cancelled` on Escape or a History
  cancel, `failed` from `fail()` once a recording exists. A run killed by a
  signal writes nothing (call).
- A word (call): a whitespace-separated token other than a lone `-`, `*` or
  `•`. Same rule in the shell and in Swift ("N words" in the window).
- Words trimmed = `raw_words − words`, never negative, computed when read
  (owner).
- `stop_to_paste` is measured right after the paste keystroke, before the
  `--send` Return; the log's "Stop to paste" line uses the same number (call).
- `xhisper-learn` writes `learned` from the correction watcher and from
  `diff` (History's Edit), `unlearned` from `remove`. A hand `add` is not
  counted. Words learned in a range = learned − unlearned, never negative
  (call).

**Config** (owner): `stats : true` (false = nothing is written, nothing else
changes; the Stats tab still opens on whatever was recorded) and
`typing-wpm : 40` (the "typing would have taken" speed; read by the window
only; a value that is not a positive integer counts as 40).

**Language** (call):

| setup | main STT request | `language` written |
|---|---|---|
| custom `stt-model` | unchanged | `""` |
| auto-picked model, `language` empty, `stats` on | adds `response_format=verbose_json` | the response's `.language`, lowercased |
| auto-picked model, `language` set (e.g. `en`) | unchanged | the configured value; when the recheck ran and kept the text as heard, the recheck's detected language |
| `stats : false` | unchanged | nothing written |

`verbose_json` still carries `.text`, so the transcript is read as today.

### Window

- Default 720 × 500 (owner). Minimum 600 × 360; a saved size narrower or lower
  than that (the old 440 × 520 in the `HistoryWindowSize` default) opens at
  the default (call, see Questions).
- Card as today: radius 19, same material, tint and shadow, 44 header, 32
  footer, 6 pt resize bands, the header drags it (owner).
- Header, left to right: five-bar mark (16 in), 10, segmented **History |
  Stats**, flexible space, on Stats the range control **7 days | 30 days |
  All**, 10, close. The "History" title is gone; the header's bottom line is
  always shown.
- Segmented control: track padding 2, gap 2, radius 12, white 6 %; segment 20
  high, padding 0 10, radius 10, 12 medium, secondary ink; hover primary ink;
  selected white 14 % + primary ink.
- **Tab** flips the tab, not while editing (owner). In the editor Tab does
  nothing: no tab character goes into a dictation (call).
- Opens on History from the double tap, the History chip and `xhisper
  --history` (owner). Opens on Stats from `xhisper --stats` and the menu bar
  menu's **Stats** item; if the window is already open, that switches it to
  Stats (owner). A History launch on an open window switches it to History
  (call). Neither switches under an open edit.
- Single window as today: pid file, then a signal to the open one. SIGUSR1 =
  raise on History, SIGUSR2 = raise on Stats (call).
- `xhisper --stats` on Linux prints that the Stats window is macOS only for
  now and exits 1 (call).
- Stats range on open: 30 days.

### History tab

**Left pane**, 274 wide, 8 padding, a 1 pt line on its right (owner):

- One row per dictation: 34 high, radius 9, padding 0 8, columns 18 / flexible
  / auto with 9 between: app icon 18 (empty slot when the app is unknown),
  first line of the text (12, one line, ellipsis; right to left text is
  right-aligned), short time (11, secondary).
- Fill: hover white 4 %, selected white 9 % with the text in primary ink.
- Short time: `now` under 1 min (and for a stamp in the future), `N min` under
  60 min, `N h` under 6 h, then `HH:mm`. Unparsable stamp: empty.
- Day labels (11, secondary, padding 12 8 4; 4 on top for the first): `Today`,
  `Yesterday`, then weekday + date (`Tuesday 8 December`). A label is emitted
  wherever it differs from the row above; a row whose stamp cannot be read
  joins the group above. A stamp in the future counts as today.
- The first line shown is the first non-empty line, trimmed, cut at 200
  characters before it reaches the label.

**Right pane**, padding 16 20 14 (owner):

- Meta line (11, secondary, 8 between): icon 18, app name (12 semibold,
  primary), long time, flexible space, `N words` (`1 word`). No app: no icon,
  no name. An app that is no longer installed: no icon, the last part of its
  id as the name.
- Long time: `Just now`, `N min ago`, `N h ago` (under 6 h), `Today, 09:14`,
  `Yesterday, 18:40`, `Tue 8 Dec, 16:27`. While editing: ` · Editing` after it.
- Text: 14 / 1.6 (22.4 line), primary ink, 14 below the meta line, 12 above
  the actions, scrolls, selectable, with today's bullet / numbered-line
  rendering and right to left alignment. Selecting another entry scrolls it
  back to the top.
- Action row, fixed at the bottom, 8 between, capsules 26 high (radius 13):
  primary **Paste ↩**, ghost **Copy**, ghost **Edit**. With no paste target
  (same test as today): primary **Copy ↩**, ghost **Edit**.

**Gone** (owner): the 3-line clamp, Show more, hover-only buttons, per-row
actions.

**Keys** (owner): ↑/↓ move the selection (also while the text has the focus),
↩ acts on it (Paste, or Copy then close after 500 ms), esc closes, ⌘W too,
Tab flips. On Stats: Tab, esc and ⌘W only.

**Empty** (no dictations): today's empty state across both panes, its copy
using the real `history-size`.

How today's behaviours map onto the two panes:

| today | two panes |
|---|---|
| Enter target, newest on open | the selected row; newest on every open and raise |
| ↑/↓ move the target | same; the list scrolls the row into view, the right pane follows |
| Copied (button morph, 160 ms in, 1.2 s, 200 ms back) | same, on the right pane's Copy: the ghost Copy turns into the green "✓ Copied" capsule, the primary Copy into "✓ Copied" (call: the mockup's inline "Copied" text is not used) |
| Paste: fade 120 ms, order out, ⌘V at 160 ms (≥ 40 ms after order out), clipboard back 0.3 s later, quit | unchanged, from the right pane's Paste or ↩ |
| Edit: row becomes a field, others dim | the right pane's text becomes the field, filling the text area (black 28 %, border 237,232,217 at 55 %, radius 8, padding 7); actions become **Save ↩** and **Cancel**; the other list rows and both header controls go to 40 % and take no clicks; ↩ save, ⇧↩ new line, esc cancel |
| Save: write, then learn through `xhisper-learn diff` | unchanged; the list row's first line and the right pane update |
| Toasts: Saved 1.8 s, Learned + Unlearn 3.5 s (paused while hovered), Could not save + Retry 6 s, Unlearned 1.8 s | unchanged, centred on the right pane, 12 above the action row; they belong to the History view and hide with it |
| Learned words highlighted in the text | same, in the right pane, when that entry is still selected |
| New dictation at the top: row slides in | a 34 pt row slides in at the top of the list (height 220 ms, fade, flash 900 ms), with a `Today` label when the list had none |
| Selection when one arrives | on the newest: it follows to the new newest and the right pane shows it. Moved to an older entry: it stays on that entry. Entry trimmed away: the newest |
| "N new" chip when scrolled | same, when the left list is scrolled: centred on the list, 8 under the header; a click scrolls the list to the top |
| Arrival during an edit | held until the edit closes, then applied; the selection stays on the edited entry |
| Arrival while Stats shows | the list is updated without motion or chip; Stats reloads |
| Relative times age (30 s timer) | same; a day change regroups the list |
| Single window, pid file + signal | unchanged, plus SIGUSR2 for Stats |
| A dictation starting closes the window, unless an entry is being edited | unchanged, on both tabs (call) |
| Opened during a dictation: shown without the keys, takes them when it has pasted | unchanged, on both tabs. A click on a segment switches the tab without taking the keys; nothing in a tab switch asks for them |
| A click elsewhere closes it, except over an edit | unchanged |
| Close over unsaved changes: beep, stays | unchanged |

**Footer**: hints per tab; right side text (owner).

| state | hints | right |
|---|---|---|
| History | `↑↓` Move, `↩` Paste (Copy with no target), `⇥` Stats, `esc` Close | `N of {history-size} kept` |
| History, editing | `↩` Save, `⇧↩` New line, `esc` Cancel | same |
| History, empty | `⇥` Stats, `esc` Close | same |
| Stats | `⇥` History, `esc` Close | `Counts only, never your text` |

`history-size : 0` reads `History is off`; more entries than the size reads
`N kept` (call).

### Stats tab

Padding 18 20; two columns, 28 between, left 1.12 : right 1. Shorter than its
content, the tab scrolls (call).

Counted: `pasted` lines for words, dictations, time and shares; `silent` and
`failed` lines for their two counts; `cancelled` lines are recorded but not
shown.

**Ranges**: 7 days = today and the 6 days before; 30 days likewise; All = from
the first line. Calendar days in local time (a 23 or 25 hour day is still one
day). A line dated after now goes into today's bar (call).

**Left column**

- Headline, 19 semibold: `{words} words in {range}`; range reads `the last 7
  days`, `the last 30 days`, `{N} weeks` (`1 week`). Numbers grouped as
  `12,345`.
- Sub line, 12, 5 below: `Said in {duration}. Typing them would have taken
  about {duration}.` Durations: `42 s` under a minute, then `59 min`,
  `1 h 23 min`. Typing time = words ÷ `typing-wpm`. With no words in the
  range: `Nothing pasted in this range.` (call)
- Waveform, 180 high, 14 below: one centre-aligned bar per day, radius 4,
  height = words that day against the busiest day (4 at least); today's bar
  full ink, the others 46 %, a day with nothing a 4 pt dot at 30 % (full ink
  when it is today or under the pointer). Gap 6 up
  to 26 bars, 4 above; bars at most 26 wide. All = one bar per week (7-day
  blocks ending today); past 52 weeks a bar covers 2 weeks, then 3, so there
  are never more than 52 (call).
- Hover: the bar goes to full ink and a tip shows above it (surface 48,48,48,
  radius 8, padding 5 9, 11): `Thu 5 Dec` + `1,204 words, 14 dictations`
  (`1 dictation`), or `nothing dictated`. Weeks read `Week to 11 Dec`
  (`2 weeks to 11 Dec`).
- Axis under it, 11 secondary: first bar's label left, `Today` right (All:
  the first bar's month, `This week`).
- Three figures, 16 below, a line above, 12 padding, split by vertical lines:
  value 17 semibold, caption 11 secondary. `dictations`; `words a minute`
  (words ÷ minutes said; `–` with no time); `from stop to paste` (median,
  `1.4 s`; `–` with none) (call: median).

**Right column**, blocks 24 apart, titles 12 semibold:

- **Where you dictate**: top 4 apps + `Other`, by words (call). Row 27 high:
  icon 20, name (76 wide, ellipsis), bar (6 high, radius 3, width against the
  top app, 6 at least, ink 80 %), `58 %`. `Other` has a blank rounded square
  for its icon and holds the rest, including lines with no app. Percentages
  sum to 100.
- **What xhisper did**: two columns of `{n} words trimmed`, `{n} words
  learned`, `{n} silent takes dropped`, `{n} failed` (value 14 semibold).
- **Languages**: one stacked bar (8 high, 2 between, radius 4) and a key under
  it; top 3 + `Other`, by words, at ink 100 %, 55 %, 28 %, 16 %. `en` and
  `english` are one language.

A block with no data is hidden, not shown as zeros (owner): apps when no line
names an app, the "did" block when its four numbers are all 0, Languages when
no line has one.

**Empty** (no line in the range): the seven-bar mark, a title (`No stats yet`
for All, else `Nothing in {range}`) and one line: `Dictate something and the
counts show up here. Counts only, never your text.`, or with `stats : false`:
`Stats are off (stats : false in xhisperrc).` The range control stays.

Stats load off the main thread and reload when the file changes (1 s check).

### Entry points

- `xhisper --stats` (owner): macOS `Xhisper history --stats`.
- Menu bar menu: **Stats** under **History** (owner).
- Double tap, History chip, `xhisper --history`: History, as today.

## Out of scope

Linux GTK window and tray menu; stats export; per-app or per-day drill-down;
changing how history is trimmed.

## Left to the builder

- Exact AppKit structure of the panes and the chart (layers or `draw`).
- Crossfade timings not given above (tab switch, entering and leaving the
  edit): 120 to 180 ms, none with Reduce Motion.
- How the app icons are cached.

## Questions

Listed at the end of the plan.
