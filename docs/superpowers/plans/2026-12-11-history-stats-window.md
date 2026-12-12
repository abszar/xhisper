# History and Stats Window Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development to implement this plan task-by-task (owner's rule: fresh subagent per task, review between tasks, never inline). Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Turn the macOS History pop-up into one 720 × 500 window with two tabs, History (two panes) and Stats, fed by a new counts-only `stats.jsonl` and by the app now stored on each history line.

**Architecture:** `xhisper.sh` and `xhisper-learn` (shared, both platforms) write the data: `app` on history lines and one counts-only line per dictation or learning event in `stats.jsonl`. `Xhisper history` (Swift) reads both. `History.swift` is first split by a move-only task, then its row list is replaced by a list pane and a detail pane; a Stats view is added behind a segmented control. All decisions that can be computed (time labels, day groups, selection, ranges, buckets, shares, formats, chart geometry) live in AppKit-free files that `make check` selftests.

**Tech Stack:** bash 3.2 + awk + jq (`xhisper.sh`), Python 3 stdlib (`xhisper-learn`, `unittest`), Swift 5 mode with AppKit (`macos/`), `make` / `make check`.

**Spec:** `docs/superpowers/specs/2026-12-11-history-stats-window-design.md`. Visual reference: `docs/mockups/history-stats-window.html`; never read its `const ICONS =` line, use `grep -v 'const ICONS' docs/mockups/history-stats-window.html`. The mockup is local to this Mac (listed in `.git/info/exclude`), so the spec repeats every number a task needs.

Three phases, each shippable on its own: **1** data layer (Tasks 1-4), **2** two-pane History (Tasks 5-9), **3** Stats tab (Tasks 10-16).

## Global Constraints

- Read `CLAUDE.md` first: architecture, the `Pipeline` rules, install procedure.
- Linux behaves as today except two data additions: `app` on history lines and `stats.jsonl`. `xhisper-history`, `xhisper-tray`, `xhisper-notify`, `xhisper-hotkey` are not edited. Platform split: `if [ "$OS" = "Darwin" ]` in shell, `sys.platform == "darwin"` in Python, Swift only in `macos/`.
- Privacy: `stats.jsonl` never holds text, and a learned word is text. No dictated text in argv or in a log. `stats.jsonl` and `history.jsonl` are 0600 under the 0700 state dir.
- Shell: no `bc`; `awk` always with `LC_ALL=C`; bash 3.2 compatible (no `${var,,}`, no `mapfile`, no associative arrays); `jq` is available.
- Config keys: `stats : true` (false = write nothing, hide nothing else), `typing-wpm : 40`.
- The panel must never hold the keys while a dictation runs (`xhisper.pid` live). Nothing in a tab switch may call `makeKey…`, `bringToFront` or `NSApp.activate`.
- Pure logic goes in files without AppKit, listed in the Makefile's `LOGIC_SOURCES`, tested in `macos/tests/main.swift`. Swift build flags unchanged (`-swift-version 5`, macOS 13 target). The selftest is one top-level script: rename a test helper from this plan when its name is already taken there.
- Exact sizes, colours and copy: the spec, then the mockup. Copy is English, as written there.
- Commits: one per task, directly on `main`, then `git push origin main`. The owner gave standing approval (2026-12-11): do not ask before committing or pushing. Never add `Co-Authored-By` or any AI attribution. Commit messages extremely concise. Never commit `docs/mockups/` (local only, the repo is public) or `.DS_Store`.
- Order: the pill plan (`docs/superpowers/plans/2026-12-11-pill-app-icon.md`) runs first; it creates `macos/AppIcon.swift`.
- The owner is often away from this Mac. No task may send synthetic keys or clicks, show or drive a window, or need the screen, except the three "At the Mac" tasks (4, 9, 15), where the owner does every step himself. Before one: ask in plain text (no pop-up question), say how long it takes and that the install shows one admin password dialog, wait for his go-ahead. Never start the app or a dev server otherwise.
- Every other task is verified with `make`, `make check` and, for layout, the offscreen snapshot (`Xhisper history --snapshot`, Task 7), which shows no window and takes no input.
- Install on this Mac (Tasks 4, 9, 15 only), as in CLAUDE.md "Syncing changes to the installed binary": `make`, then `rsync -a --exclude .git --exclude .superpowers /Users/abszar/Documents/xhisper/ /tmp/xhisper-install-stage/`, then `osascript -e 'do shell script "make -C /tmp/xhisper-install-stage install INSTALL_USER=abszar" with administrator privileges'`, then `rm -rf /tmp/xhisper-install-stage`.
- Test steps for the owner: plain numbered text. Name keys as Alt (Option), Control, Shift, ⌘ (Command). His layout is French AZERTY: name keys by what is printed on them, never by a US position.
- Each phase's last message ends with the `Other platform (Linux)` section CLAUDE.md requires.

## Review Focus

1. **Keys during a live dictation.** The window opened from the History chip while a dictation runs shows without the keys; a click on a tab segment then, or a `--stats` raise, must switch the tab and still not take them. Pinned: Task 12 (grep step on the tab-switch path) and Task 15 step 6.
2. **A dictation arriving while an entry is edited, or while Stats shows.** The editor's text and selection must not move; afterwards the selection is on the edited entry. On Stats: no motion, no chip, and the list is current on return. Pinned: Task 6 (`selectionAfterRebuild` test), Task 8 (`arrivalMotion` test).
3. **Half-written or foreign lines.** `xhisper.sh` appends while the window reads: a cut last line, wrong types, an unknown event, a line carrying a `text` key, `stats : false` set midway. Expected: skipped or clamped, never a crash, never text shown. Pinned: Task 10 (parse tests), Task 3, Task 1 (`test_disabled`).
4. **Time that misbehaves.** A stamp in the future (clock change), a 25 hour day, a single day of data, zero seconds said. Expected: `now` / Today, one bar per calendar day, one week bar, `–` instead of a division by zero. Pinned: Task 6 (time labels), Task 10 (DST and future tests), Task 11 (`wordsPerMinute`).
5. **Rows that do not fit or have no app.** A 5000 character single-line dictation, right to left text, an app since uninstalled, an empty app. Expected: one ellipsised line (right-aligned for RTL), no icon and the id's last part as the name. Pinned: Task 6 (`firstLine`), Task 11 (`fallbackAppName`, shares with `""`), Task 7 (snapshot fixture holds all four).

---

## File Structure

```
xhisper.sh                    stats config, count_words, save_history (app), write_stats, language, --stats
xhisper-learn                 record_stat: learned / unlearned event lines
default_xhisperrc             stats, typing-wpm
tests/test_stats.py           new: shell data layer (functions cut out of xhisper.sh, fake STT endpoint)
tests/test_learn.py           + Stats tests
macos/
  HistoryStore.swift          [logic] + app, short/long time, day label, first line, word count
  HistoryLayout.swift         [logic] sizes, pane numbers, list items, selection, footer, tabs
  Config.swift                [logic] new: xhisperrc reader (history-size, typing-wpm, stats)
  StatsStore.swift            [logic] new: stats.jsonl path, parse, load
  StatsSummary.swift          [logic] new: ranges, buckets, totals, shares
  StatsFormat.swift           [logic] new: numbers, durations, labels, chart geometry
  HistoryStyle.swift          new (moved): tokens, Tween
  HistoryControls.swift       new (moved): buttons, chips, toast, edit field; + SegmentedControl
  HistoryWindow.swift         new (moved): panel, root view, header, footer
  HistoryList.swift           new: left pane
  HistoryDetail.swift         new: right pane
  StatsView.swift             new: Stats tab
  History.swift               controller + HistoryApp (rows removed)
  AppIcon.swift               consumed (created by the pill app icon plan)
  Overlay.swift               launchHistory(stats:)
  MenuBar.swift, MenuBarLogic.swift   Stats menu item
  tests/main.swift            selftests for every [logic] file
  tests/fixtures/history.jsonl, stats.jsonl   new: sample data for the snapshot
Makefile                      LOGIC_SOURCES
README.md, CLAUDE.md          docs, Platform support table
```

---

# Phase 1: data layer

### Task 1: `xhisper.sh` writes the app and the stats

**Files:**
- Modify: `xhisper.sh` (config block ~206-292, `save_history` ~571, `auto_edit_text` ~1055, `transcribe` / `recheck_language` ~784-844, `fail` ~409, `cleanup` ~1361, main flow ~1482-1647), `default_xhisperrc`, `CLAUDE.md` ("Runtime state" list)
- Create: `tests/test_stats.py`

**Interfaces:**
- Produces (shell):
  - `stats="true"` default, config key `stats`
  - `STATS_FILE="${XDG_STATE_HOME:-$HOME/.local/state}/xhisper/stats.jsonl"`, `export XHISPER_STATS_FILE="$STATS_FILE"` (beside `HISTORY_FILE`)
  - `LANGUAGE_FILE="$RUNTIME_DIR/stt-language.txt"` (removed in `cleanup`)
  - `count_words TEXT` prints an integer
  - `save_history TEXT APP` (the text reaches `jq` on stdin, never in argv)
  - `llm_request_body SYSTEM_FILE MODEL` (stdin = the user message; prints the chat-completions JSON body)
  - `LLM_SYSTEM_FILE="$RUNTIME_DIR/llm-system.txt"` (0600, removed right after the call and in `cleanup`)
  - `write_stats OUTCOME SECONDS WORDS RAW_WORDS APP LANGUAGE STOP_TO_PASTE` (at most one line per run)
  - `response_language RAW_RESPONSE` prints the last document's `.language`, lowercased, or nothing
- Line formats: spec, "Data layer".

- [ ] **Step 1: Write the test harness and the failing tests** in `tests/test_stats.py`

The functions are cut out of `xhisper.sh` by name and run in `bash` with a throwaway state dir, so nothing records, pastes or reaches the network.

```python
SCRIPT = os.path.join(HERE, "..", "xhisper.sh")
BASH = "/bin/bash" if os.path.exists("/bin/bash") else "bash"   # 3.2 on macOS

def shell_functions(*names):
    src = open(SCRIPT, encoding="utf-8").read()
    out = []
    for name in names:
        m = re.search(r"^%s\(\) \{\n.*?^\}\n" % re.escape(name), src, re.S | re.M)
        assert m, "no function %s in xhisper.sh" % name
        out.append(m.group(0))
    return "".join(out)

def run(names, body, env=None):
    return subprocess.run([BASH, "-c", shell_functions(*names) + body], capture_output=True,
                          text=True, env=dict(os.environ, **(env or {})))
```

Each test uses a fresh `tempfile.mkdtemp()` as `$S`; `body` starts with the variables the functions read (`STATS_FILE=$S/xhisper/stats.jsonl`, `HISTORY_FILE=$S/xhisper/history.jsonl`, `history_size=20`, `stats=true`, `STATS_DONE=0`). `last(path)` = `json.loads` of the file's last line.

```python
class CountWords(unittest.TestCase):          # run(["count_words"], 'count_words "$T"', {"T": text}).stdout.strip()
    def test_plain(self):         self.assertEqual(words("one two  three\nfour"), "4")
    def test_list_markers(self):  self.assertEqual(words("- one\n* two\n\u2022 three"), "3")
    def test_arabic(self):        self.assertEqual(words("السلام عليكم، هل"), "3")
    def test_empty(self):         self.assertEqual(words(""), "0")

class SaveHistory(unittest.TestCase):
    def test_app_key(self):       # save_history "hello" "com.apple.TextEdit"
        self.assertEqual(list(last(hist)), ["time", "text", "app"]); self.assertEqual(last(hist)["app"], "com.apple.TextEdit")
    def test_no_app(self):        # save_history "hello" ""
        self.assertEqual(list(last(hist)), ["time", "text"])
    def test_trim(self):          # history_size=2, three saves -> 2 lines, newest last
    def test_mode(self):          self.assertEqual(stat.S_IMODE(os.stat(hist).st_mode), 0o600)
    def test_text_roundtrip(self):  # save_history "$T" "" with T = 'a "q" \\ b\n- c  é ع $(x) `y`'
        self.assertEqual(last(hist)["text"], T)

class NoTranscriptInArgv(unittest.TestCase):
    def test_no_arg_text(self):   # the dictation must never be a jq argument (visible in ps)
        self.assertNotRegex(open(SCRIPT, encoding="utf-8").read(), r"--arg (text|system)\b")
    def test_request_body(self):  # printf '<transcript>\nhi "there"\n</transcript>' | llm_request_body "$S/sys" m1   ($S/sys holds 'SYS "x"\nline2')
        body = json.loads(out)
        self.assertEqual(body, {"model": "m1", "temperature": 0, "messages": [
            {"role": "system", "content": 'SYS "x"\nline2'},
            {"role": "user", "content": '<transcript>\nhi "there"\n</transcript>'}]})

class WriteStats(unittest.TestCase):
    def test_pasted_line(self):   # write_stats pasted 12.4 31 34 com.google.Chrome en 1.42
        line = last(stats); self.assertRegex(line.pop("time"), r"^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d[+-]\d{4}$")
        self.assertEqual(line, {"event": "dictation", "outcome": "pasted", "seconds": 12.4, "words": 31,
                                "raw_words": 34, "app": "com.google.Chrome", "language": "en", "stop_to_paste": 1.42})
    def test_silent_line(self):   # write_stats silent 3.071234 0 0 "" "" ""  -> seconds 3.07, stop_to_paste None
    def test_bad_numbers(self):   # write_stats failed "" abc "" "" "" ""     -> seconds 0, words 0, raw_words 0
    def test_once_per_run(self):  # two write_stats calls in one shell          -> 1 line
    def test_disabled(self):      # stats=false                                 -> no file
    def test_modes(self):         # file 0600, its dir 0700
```

`Language` (skipped unless `curl` and `jq` are on PATH): a `http.server` on `127.0.0.1:0` answers `POST /audio/transcriptions` with `{"text":" hello world","language":"English","segments":[]}` and records whether the body contains `name="response_format"`. The body sets `stt_url=http://127.0.0.1:$PORT stt_api_key=k stt_timeout=5 transcription_prompt= long_recording_threshold=1000 OS=$(uname) RUNTIME_DIR=$S LOGFILE=$S/log LANGUAGE_FILE=$S/lang RECHECK_MARGIN=0.15 ENGLISH_HINT="Hello, this is an English dictation."`, then `transcribe "$S/a.wav"` (a 1 s WAV written with the `wave` module). Functions: `log_line now_seconds elapsed_since logging_end_and_write_to_logfile get_duration curl_auth_config whisper_prompt strip_prompt_echo looks_foreign stt_request stt_logprob recheck_language response_language transcribe`.

```python
    def test_auto_model_asks_verbose(self):  # stt_model= language= stats=true
        # stdout == "hello world"; the request had response_format; $S/lang == "english"
    def test_custom_model_untouched(self):   # stt_model=whisper-1  -> no response_format; $S/lang == ""
    def test_forced_language(self):          # language=en          -> no response_format; $S/lang == "en"
    def test_stats_off(self):                # stats=false          -> no response_format
```

- [ ] **Step 2: Run them, see them fail**

Run: `python3 -m unittest tests.test_stats -v` (from the repo root; or `make check`). Expected: errors "no function count_words in xhisper.sh".

- [ ] **Step 3: Config and paths.** Add `stats="true"` to the defaults, `stats) stats="$value" ;;` to the reader, `STATS_FILE` / `XHISPER_STATS_FILE` beside `HISTORY_FILE`, `LANGUAGE_FILE` beside `TRANSCRIPT_FILE`, `"$LANGUAGE_FILE"` to `cleanup`'s `rm -f`, `STATS_DONE=0` beside `CLEANED_UP=0`. `typing-wpm` is not parsed here (only the window reads it).

- [ ] **Step 4: `count_words`, `save_history`, `write_stats`, `response_language`**

```bash
# Words of a text: whitespace-separated tokens, a lone list marker (- * •) aside.
count_words() {
  printf '%s' "$1" | LC_ALL=C awk '{ for (i = 1; i <= NF; i++) if ($i != "-" && $i != "*" && $i != "\342\200\242") n++ } END { print n + 0 }'
}
```

`save_history`: second argument, passed as `--arg app "$2"`. The text no longer goes through `--arg text` (argv, visible in `ps`): `printf '%s' "$1" | jq -Rsc --arg time … --arg app "$2" '{time: $time, text: .} + (if $app == "" then {} else {app: $app} end)'`. `printf` is a bash builtin, so nothing private reaches a process's arguments. Nothing else in it changes.

```bash
# One line per run in stats.jsonl: counts and timings only, never any text.
write_stats() {
  [ "$stats" = "true" ] || return 0
  [ "$STATS_DONE" = "1" ] && return 0
  STATS_DONE=1
  (
    umask 077
    mkdir -p "$(dirname "$STATS_FILE")" || exit 0
    jq -nc --arg time "$(date '+%Y-%m-%dT%H:%M:%S%z')" --arg outcome "$1" --arg seconds "$2" \
      --arg words "$3" --arg raw "$4" --arg app "$5" --arg language "$6" --arg stp "$7" \
      '{time: $time, event: "dictation", outcome: $outcome,
        seconds: ((($seconds | tonumber? // 0) * 100 | round) / 100),
        words: ($words | tonumber? // 0), raw_words: ($raw | tonumber? // 0),
        app: $app, language: $language,
        stop_to_paste: (if $stp == "" then null else ($stp | tonumber? // null) end)}' >> "$STATS_FILE"
  )
}
```

`response_language`: `printf '%s' "$1" | jq -s -r '.[-1].language // empty' 2>/dev/null | tr '[:upper:]' '[:lower:]'`.

- [ ] **Step 4b: Transcript out of argv in the auto-edit request** (existing leak, owner asked for the fix 2026-12-11). In `auto_edit_text`, the `jq -n --arg system … --arg text …` call put the system prompt (vocabulary, screen context) and the dictation in `jq`'s arguments. Replace it with:

```bash
# Chat-completions body. The user message comes on stdin and the system prompt
# from a 0600 file, so neither is ever an argument of a process (ps).
llm_request_body() {
  jq -Rs --rawfile system "$1" --arg model "$2" '{
    model: $model,
    messages: [ { role: "system", content: $system }, { role: "user", content: . } ],
    temperature: 0
  }'
}
```

Call site: `( umask 077; printf '%s' "$system_prompt" > "$LLM_SYSTEM_FILE" )`, then `printf '<transcript>\n%s\n</transcript>' "$raw_text" | llm_request_body "$LLM_SYSTEM_FILE" "$llm_model" > "$LLM_REQUEST" 2>/dev/null`, then `rm -f "$LLM_SYSTEM_FILE"` (also in `cleanup`'s `rm -f`). The body must stay byte-for-byte what it was (same keys, same `<transcript>` wrapping): the answer guard depends on it. `--rawfile` needs jq 1.6 or newer (Ubuntu 22.04 has 1.6, this Mac 1.7.1): say so in README's dependencies. Check the rest of `xhisper.sh` for any other `jq --arg` or command argument fed from `$TRANSCRIPTION`, `$raw_text`, `$PASTE_TEXT` or `$SCREEN_CONTEXT` and move it to stdin the same way; list what you found in the commit body.

- [ ] **Step 5: Language in `transcribe` and `recheck_language`.** In `transcribe`: the `stt_request` format argument is `verbose_json` when `[ "$stats" = "true" ] && [ -z "$stt_model" ] && [ -z "$language" ]`, else empty as today. After the transcript is parsed, write `$LANGUAGE_FILE`: `response_language "$raw_response"` when the format was `verbose_json`; the configured `$language` when it is set and `stt_model` is empty; empty otherwise. In `recheck_language`: overwrite it with `en` when `choice` is `en`, with the lowercased `auto_lang` when the text is kept as heard and `auto_lang` is not empty. The transcript parsing itself does not change.

- [ ] **Step 6: The four call sites.**
  - Cancelled (`KEY_RC` 4 or 5), before its `exit 0`: `write_stats cancelled "$(get_duration "$RECORDING")" 0 0 "" "" ""`
  - Silent, before `rm -f "$RECORDING"`: `write_stats silent "$RECORDING_DURATION" 0 0 "" "" ""`
  - `fail()`, before `show_status`: `[ -n "$REC_PID" ] && write_stats failed "${RECORDING_DURATION:-$(get_duration "$RECORDING")}" 0 0 "" "" ""`
  - Pasted: `RAW_WORDS=$(count_words "$TRANSCRIPTION")` just before the `if [ "$auto_edit" = "true" ]` block; `save_history "$TRANSCRIPTION" "$ACTIVE_CLASS"`; `STOP_TO_PASTE=$(elapsed_since "$STOP_TIME")` on the line after `paste "$PASTE_TEXT" "$IS_TERMINAL"`, and the log line becomes `Stop to paste: ${STOP_TO_PASTE}s`; after that log line: `write_stats pasted "$RECORDING_DURATION" "$(count_words "$TRANSCRIPTION")" "$RAW_WORDS" "$ACTIVE_CLASS" "$(cat "$LANGUAGE_FILE" 2>/dev/null)" "$STOP_TO_PASTE"`

- [ ] **Step 7: Run the tests**

Run: `bash -n xhisper.sh && make check`. Expected: `test_stats` all OK, everything else as before.

- [ ] **Step 8: Docs for the data.** `default_xhisperrc`: a `# Stats:` section after History with `stats : true` (what is counted, where, "never your text") and `typing-wpm : 40`. `CLAUDE.md` "Runtime state": the History bullet says `{time, text, app}`; a new Stats bullet (path, 0600, never trimmed, never text, the keys, who writes which event, `stats : false`); `stt-language.txt`; the `verbose_json` rule in the "STT/LLM pluggability" paragraph.

- [ ] **Step 9: Commit**

```bash
git add xhisper.sh default_xhisperrc CLAUDE.md tests/test_stats.py
git commit -m "feat: app on history lines, stats.jsonl (counts only); transcript out of jq argv"
```

### Task 2: `xhisper-learn` counts learned and unlearned words

**Files:**
- Modify: `xhisper-learn` (constants ~43-66, `follow` ~624 and ~651, `main` `remove` and `diff`), `tests/test_learn.py`

**Interfaces:**
- Produces: `STATS_FILE` (`$XHISPER_STATS_FILE`, else `${XDG_STATE_HOME:-~/.local/state}/xhisper/stats.jsonl`); `stats_enabled() -> bool` (`config_value("stats", "true") != "false"`); `record_stat(event: str, count: int) -> None`, which appends `{"time": "%Y-%m-%dT%H:%M:%S%z", "event": event, "count": count}` (0600, dir 0700) when `count > 0` and stats are on, and never raises.

- [ ] **Step 1: Failing tests** (class `Stats` in `tests/test_learn.py`; set `XHISPER_STATS_FILE` to a temp path beside the file's existing `XDG_CONFIG_HOME` setup, before the module loads)

```python
def test_learned_line(self):        # record_stat("learned", 2)
    self.assertEqual(sorted(line), ["count", "event", "time"]); self.assertEqual((line["event"], line["count"]), ("learned", 2))
    self.assertEqual(stat.S_IMODE(os.stat(learn.STATS_FILE).st_mode), 0o600)
def test_zero_writes_nothing(self): # record_stat("learned", 0) -> no file
def test_disabled(self):            # xhisperrc "stats : false" -> no file
def test_diff_counts(self):         # main(): diff with {"old": "we use Zorblacks", "new": "we use Zorblax"} -> one "learned", count 1
def test_remove_counts(self):       # main(): remove a word that is in the dictionary -> one "unlearned", count 1;
                                    # remove an unknown word -> no new line
def test_add_not_counted(self):     # main(): add WORD -> no line
def test_no_word_in_file(self):     # after a diff that learned "Zorblax": "Zorblax" not in the file's text
```

- [ ] **Step 2:** Run `python3 -m unittest tests.test_learn -v`. Expected: FAIL, `module has no attribute 'record_stat'`.
- [ ] **Step 3:** Implement the three names; call `record_stat("learned", len(learned))` after both `add_words(pending)` in `follow` and after `add_words` in `diff`; `record_stat("unlearned", len(removed))` in `remove`.
- [ ] **Step 4:** Run `make check`. Expected: PASS.
- [ ] **Step 5: Commit**: `git add xhisper-learn tests/test_learn.py && git commit -m "feat(learn): count learned/unlearned words in stats.jsonl"`

### Task 3: Swift `HistoryStore` keeps the app

**Files:**
- Modify: `macos/HistoryStore.swift`, `macos/tests/main.swift` (`// --- HistoryStore ---`)

**Interfaces:**
- Produces: `struct HistoryEntry: Equatable { let time: String; let text: String; var app: String = "" }`; `parse` reads `app` when it is a string; `encode` adds `,"app":…` when it is not empty; `update` writes the edited line with the entry's `app`.

- [ ] **Step 1: Failing tests**

```swift
check(HistoryStore.parse("{\"time\":\"t1\",\"text\":\"hi\",\"app\":\"com.apple.TextEdit\"}") == HistoryEntry(time: "t1", text: "hi", app: "com.apple.TextEdit"), "history line: app read")
check(HistoryStore.parse("{\"time\":\"t1\",\"text\":\"hi\"}")?.app == "", "old line: no app")
check(HistoryStore.parse("{\"time\":\"t1\",\"text\":\"hi\",\"app\":7}")?.app == "", "app of the wrong type ignored")
check(HistoryStore.encode(HistoryEntry(time: "t1", text: "hi")) == "{\"time\":\"t1\",\"text\":\"hi\"}", "encode without app unchanged")
check(HistoryStore.encode(HistoryEntry(time: "t1", text: "hi", app: "a.b")) == "{\"time\":\"t1\",\"text\":\"hi\",\"app\":\"a.b\"}", "encode keeps app")
// a file with one app line: update(...) then load(...).first == HistoryEntry(time: "t1", text: "new", app: "a.b")  -> "edit keeps the app"
```

- [ ] **Step 2:** `make check`: FAIL (extra argument `app`). **Step 3:** implement. **Step 4:** `make && make check`: PASS.
- [ ] **Step 5: Commit**: `git commit -m "feat(macos): history entries keep their app"`

### Task 4: At the Mac 1, install and one real dictation of each kind

**Files:** none.

- [ ] **Step 1: Ask first, in plain text.** "I need you at the Mac for about 5 minutes. One admin password dialog (the install). I send no keys or clicks: you do the steps." Wait for his go-ahead.
- [ ] **Step 2: Install** (Global Constraints). He types the password in the dialog.
- [ ] **Step 3: Give him these steps:**
  1. Click in a TextEdit document.
  2. Press Alt (Option) then Control, say "testing one two three", press Alt (Option) then Control again. The text should land as usual.
  3. Press Alt (Option) then Control, say nothing for 3 seconds, press them again. The pill should say "No sound".
  4. Press Alt (Option) then Control, say a few words, press Escape. The pill should say "Cancelled".
  5. Tell me "done".
- [ ] **Step 4: Check the files** (no text is printed):

```bash
S="${XDG_STATE_HOME:-$HOME/.local/state}/xhisper"
tail -n 3 "$S/stats.jsonl" | jq -c .          # outcomes pasted, silent, cancelled; pasted has app com.apple.TextEdit, about 4 words, a stop_to_paste
stat -f '%Sp' "$S/stats.jsonl"                # -rw-------
tail -n 1 "$S/history.jsonl" | jq -c 'del(.text)'   # {"time":"…","app":"com.apple.TextEdit"}
grep -c '"text"' "$S/stats.jsonl"             # 0
```

- [ ] **Step 5:** Report, ending with `Other platform (Linux)`: verdict 1, "Works on Linux as is: `git pull && make && sudo make install`", new keys `stats`, `typing-wpm`; note that a Linux History edit drops `app` from that entry until the port.

---

# Phase 2: two-pane History (macOS)

### Task 5: Split `History.swift`, move only

**Files:**
- Create: `macos/HistoryStyle.swift`, `macos/HistoryControls.swift`, `macos/HistoryWindow.swift`
- Modify: `macos/History.swift`

**Interfaces:**
- Produces: the same declarations, in new files (`APP_SOURCES` is a wildcard: no Makefile change).
  - `HistoryStyle.swift`: `HistoryStyle`, `extension Curve { var timing }`, `Tween`
  - `HistoryControls.swift`: `FlippedView`, `BarsView`, `PlainImageView`, `PressableView`, `CloseButton`, `RowButton`, `ToastChip`, `ToastView`, `NewChip`, `OverlayScroller`, `HighlightView`, `EditField`
  - `HistoryWindow.swift`: `HistoryWindow`, `HistoryRootView`, `HeaderView`, `FooterHint`, `FooterView`
  - `History.swift` keeps: its header comment, `pidFile`, `sizeKey`, `MoreButton`, `EntryTextView`, `HistoryRowView`, `HistoryController`, `HistoryApp`

- [ ] **Step 1:** Move the declarations, bodies untouched. Widen an access level only where the build demands it.
- [ ] **Step 2:** Run `make && make check`. Expected: builds, selftest "all passed".
- [ ] **Step 3: Prove nothing else changed.**

```bash
D=$(mktemp -d)
git show HEAD:macos/History.swift | grep -v '^import AppKit$' | grep -v '^$' | sort > "$D/before"
cat macos/History.swift macos/HistoryStyle.swift macos/HistoryControls.swift macos/HistoryWindow.swift | grep -v '^import AppKit$' | grep -v '^$' | sort > "$D/after"
diff "$D/before" "$D/after"
```

Expected: only new file header comments and any widened access level, each named in the commit body.
- [ ] **Step 4: Commit**: `git commit -m "refactor(macos): split History.swift (move only)"`

### Task 6: Pure logic for the two panes

**Files:**
- Create: `macos/Config.swift`
- Modify: `macos/HistoryStore.swift`, `macos/HistoryLayout.swift`, `Makefile` (`LOGIC_SOURCES` += `macos/Config.swift`), `macos/tests/main.swift`, `macos/History.swift` (only: `describe` -> `longTime`, `savedSize()` through `restoredSize`)

**Interfaces:**
- Produces:

```swift
enum Config {                                   // xhisperrc, parsed like xhisper.sh: last match wins, quotes verbatim, " # comment" dropped
    static func path(env: [String: String] = ProcessInfo.processInfo.environment) -> String   // $XDG_CONFIG_HOME/xhisper/xhisperrc, else ~/.config/…
    static func load(_ path: String = Config.path()) -> String                                // "" when unreadable
    static func value(_ key: String, in text: String) -> String?
    static func int(_ key: String, default d: Int, in text: String) -> Int                    // absent, empty or not an integer: d
    static func bool(_ key: String, default d: Bool, in text: String) -> Bool                 // only "true" / "false" count
}

extension HistoryStore {
    static func date(_ stamp: String) -> Date?
    static func shortTime(_ stamp: String, now: Date = Date(), calendar: Calendar = .current) -> String
    static func longTime(_ stamp: String, now: Date = Date(), calendar: Calendar = .current) -> String   // replaces describe
    static func dayLabel(_ stamp: String, now: Date = Date(), calendar: Calendar = .current) -> String
    static func firstLine(_ text: String, limit: Int = 200) -> String
    static func wordCount(_ text: String) -> Int
    static func wordsLabel(_ n: Int) -> String
}

enum PaneLayout {                               // in HistoryLayout.swift
    static let listWidth: CGFloat = 274, listPadding: CGFloat = 8, rowHeight: CGFloat = 34, rowRadius: CGFloat = 9
    static let rowIcon: CGFloat = 18, rowGap: CGFloat = 9
    static let detailPadding = (top: CGFloat(16), side: CGFloat(20), bottom: CGFloat(14))
    static let detailFont: CGFloat = 14, detailLineHeight: CGFloat = 22.4, actionHeight: CGFloat = 26
    static func rowFill(selected: Bool, hovered: Bool) -> CGFloat        // selected 0.09, hovered 0.04, else 0
}

extension HistoryLayout {
    // defaultSize 720 x 500, minSize 600 x 360
    static func restoredSize(_ saved: CGSize?) -> CGSize
    enum ListItem: Equatable { case day(String), entry(Int) }
    static func listItems(_ entries: [HistoryEntry], now: Date, calendar: Calendar = .current) -> [ListItem]
    static func selectionAfterRebuild(selected: HistoryEntry?, wasIndex: Int, file: [HistoryEntry]) -> Int
    static func keptLabel(count: Int, size: Int) -> String
    static func footerHints(editing: Bool, empty: Bool, pasteTarget: Bool) -> [(key: String, label: String)]
}
```

- [ ] **Step 1: Failing tests** (fixtures already in the selftest: `noon` = Monday 2026-10-12 18:00 UTC, calendar `utc`)

```swift
// --- Config ---
let rc = "# history-size : 5\nhistory-size : 50 # mine\ntyping-wpm : \"60\"\nstats : false\nhistory-size : 30\nbroken line\n"
check(Config.int("history-size", default: 20, in: rc) == 30, "config: last match wins, commented line skipped")
check(Config.value("history-size", in: "history-size : 50 # mine") == "50" && Config.value("language", in: "language : \"\"") == "", "config: trailing comment dropped, empty quoted value")
check(Config.int("typing-wpm", default: 40, in: rc) == 60, "config: quoted value")
check(Config.int("max-recording-seconds", default: 300, in: rc) == 300, "config: absent key")
check(Config.int("typing-wpm", default: 40, in: "typing-wpm : fast") == 40, "config: not a number")
check(Config.bool("stats", default: true, in: rc) == false && Config.bool("stats", default: true, in: "") == true, "config: bool")
check(Config.path(env: ["XDG_CONFIG_HOME": "/c"]) == "/c/xhisper/xhisperrc", "config path")

// --- Time labels (two panes) ---
func short(_ s: String) -> String { HistoryStore.shortTime(s, now: noon, calendar: utc) }
func long(_ s: String) -> String { HistoryStore.longTime(s, now: noon, calendar: utc) }
func day(_ s: String) -> String { HistoryStore.dayLabel(s, now: noon, calendar: utc) }
check(short("2026-10-12T17:59:30+0000") == "now" && short("2026-10-12T17:48:00+0000") == "12 min", "short: now, minutes")
check(short("2026-10-12T17:00:00+0000") == "1 h" && short("2026-10-12T12:01:00+0000") == "5 h", "short: hours under 6")
check(short("2026-10-12T12:00:00+0000") == "12:00" && short("2026-10-11T09:00:00+0000") == "09:00", "short: clock after 6 h")
check(short("2026-11-01T09:00:00+0000") == "now" && short("garbage") == "", "short: future is now, bad stamp empty")
check(long("2026-10-12T17:59:30+0000") == "Just now" && long("2026-10-12T17:48:00+0000") == "12 min ago" && long("2026-10-12T17:00:00+0000") == "1 h ago", "long: relative")
check(long("2026-10-12T12:00:00+0000") == "Today, 12:00" && long("2026-10-11T09:00:00+0000") == "Yesterday, 09:00", "long: today, yesterday")
check(long("2026-10-10T09:00:00+0000") == "Sat 10 Oct, 09:00" && long("2025-12-24T09:30:00+0000") == "Wed 24 Dec, 09:30", "long: date")
check(long("2026-11-01T09:00:00+0000") == "Just now" && long("garbage") == "garbage", "long: future, bad stamp")
check(day("2026-10-12T00:05:00+0000") == "Today" && day("2026-10-11T23:59:00+0000") == "Yesterday", "day: today, yesterday")
check(day("2026-10-10T09:00:00+0000") == "Saturday 10 October" && day("2026-11-01T09:00:00+0000") == "Today" && day("garbage") == "", "day: date, future, bad stamp")

// --- First line, words ---
check(HistoryStore.firstLine("\n\n  hello world \nsecond") == "hello world", "first non-empty line, trimmed")
check(HistoryStore.firstLine(String(repeating: "a", count: 5000)).count == 200 && HistoryStore.firstLine("") == "", "first line capped at 200")
check(HistoryStore.wordCount("Three things:\n\u{2022} reply to Karim\n- book the train") == 8, "words: list markers aside")
check(HistoryStore.wordCount("السلام عليكم، هل") == 3 && HistoryStore.wordCount("") == 0, "words: Arabic, empty")
check(HistoryStore.wordsLabel(1) == "1 word" && HistoryStore.wordsLabel(31) == "31 words", "words label")

// --- List items, selection, footer ---
func e(_ t: String, _ x: String) -> HistoryEntry { HistoryEntry(time: t, text: x) }
let listed = [e("2026-10-12T17:59:00+0000", "a"), e("2026-10-12T09:00:00+0000", "b"), e("garbage", "c"),
              e("2026-10-11T23:59:00+0000", "d"), e("2026-10-10T09:00:00+0000", "e")]
check(HistoryLayout.listItems(listed, now: noon, calendar: utc) == [.day("Today"), .entry(0), .entry(1), .entry(2), .day("Yesterday"), .entry(3), .day("Saturday 10 October"), .entry(4)], "list: day groups, unreadable stamp joins the group above")
check(HistoryLayout.listItems([], now: noon, calendar: utc).isEmpty, "list: empty")
check(HistoryLayout.selectionAfterRebuild(selected: listed[3], wasIndex: 3, file: [e("new", "n")] + listed) == 4, "selection follows its entry")
check(HistoryLayout.selectionAfterRebuild(selected: listed[0], wasIndex: 0, file: [e("new", "n")] + listed) == 0, "selection on the newest goes to the new newest")
check(HistoryLayout.selectionAfterRebuild(selected: listed[4], wasIndex: 4, file: Array(listed.prefix(2))) == 0, "trimmed entry: newest")
check(HistoryLayout.selectionAfterRebuild(selected: nil, wasIndex: 0, file: []) == 0, "empty file")
check(HistoryLayout.keptLabel(count: 8, size: 20) == "8 of 20 kept" && HistoryLayout.keptLabel(count: 25, size: 20) == "25 kept" && HistoryLayout.keptLabel(count: 5, size: 0) == "History is off", "footer right text")
func hints(_ h: [(key: String, label: String)]) -> [String] { h.map { $0.key + " " + $0.label } }
check(hints(HistoryLayout.footerHints(editing: false, empty: false, pasteTarget: true)) == ["↑↓ Move", "↩ Paste", "esc Close"], "footer: history")
check(hints(HistoryLayout.footerHints(editing: false, empty: false, pasteTarget: false)) == ["↑↓ Move", "↩ Copy", "esc Close"], "footer: no paste target")
check(hints(HistoryLayout.footerHints(editing: true, empty: false, pasteTarget: true)) == ["↩ Save", "⇧↩ New line", "esc Cancel"], "footer: editing")
check(hints(HistoryLayout.footerHints(editing: false, empty: true, pasteTarget: true)) == ["esc Close"], "footer: empty")

// --- Sizes ---
check(HistoryLayout.defaultSize == CGSize(width: 720, height: 500) && HistoryLayout.minSize == CGSize(width: 600, height: 360), "window sizes")
check(HistoryLayout.restoredSize(nil) == HistoryLayout.defaultSize && HistoryLayout.restoredSize(CGSize(width: 440, height: 520)) == HistoryLayout.defaultSize, "old 440 x 520 opens at the default")
check(HistoryLayout.restoredSize(CGSize(width: 900, height: 340)) == HistoryLayout.defaultSize && HistoryLayout.restoredSize(CGSize(width: 600, height: 360)) == CGSize(width: 600, height: 360), "too low resets, the minimum is kept")
check(PaneLayout.listWidth == 274 && PaneLayout.rowHeight == 34 && PaneLayout.rowFill(selected: true, hovered: true) == 0.09 && PaneLayout.rowFill(selected: false, hovered: true) == 0.04, "pane numbers")
```

Update the existing size tests to the new numbers: `opened == CGRect(x: 396, y: 135, width: 720, height: 500)`; `clamp(100 x 100) == minSize`; `clamp(720 x 2000).height == 742`; small screen (800 x 400): `tall.height == 360 && tall.minY == 28`; resize from `CGRect(x: 396, y: 135, width: 720, height: 500)`: right +30 -> `(396, 135, 750, 500)`, left +200 -> `(516, 135, 600, 500)`, bottom −50 -> `(396, 85, 720, 550)`, top +1000 -> height 742. Rename the `describe` tests' helper to `longTime` and replace the ones the new formats change.

- [ ] **Step 2:** `make check`: FAIL to compile. **Step 3:** implement. `longTime` keeps `describe`'s rules up to 6 h and the "relative wins across midnight" test. **Step 4:** `make && make check`: PASS.
- [ ] **Step 5: Commit**: `git commit -m "feat(macos): pure logic for the two-pane History"`

### Task 7: The two-pane window

**Files:**
- Create: `macos/HistoryList.swift`, `macos/HistoryDetail.swift`, `macos/tests/fixtures/history.jsonl`; `macos/AppIcon.swift` only if missing
- Modify: `macos/History.swift`, `macos/HistoryWindow.swift`, `macos/HistoryControls.swift`, `macos/HistoryStyle.swift`, `macos/HistoryLayout.swift`, `macos/tests/main.swift`

**Interfaces:**
- Consumes: Task 3 `HistoryEntry.app`; Task 6 names; `enum AppIcon { static func image(bundleID: String) -> NSImage?; static func name(bundleID: String) -> String?; static func frontmost(excluding ownBundleID: String) -> (bundleID: String, pid: pid_t)? }`.
- Produces:

```swift
final class HistoryListView: NSView {                    // HistoryList.swift: scroll view of day labels and 34 pt rows
    var onSelect: ((Int) -> Void)?                       // a row was clicked: its entry index
    var isScrolled: Bool { get }
    func show(_ entries: [HistoryEntry], selected: Int, now: Date)
    func select(_ index: Int, reveal: Bool)
    func updateRow(_ index: Int, entry: HistoryEntry)    // after a saved edit
    func setDimmed(except index: Int, _ on: Bool)        // edit mode: the other rows 40 %, no clicks
    func refreshTimes(now: Date)                         // rebuilds when a day label changed
}
final class HistoryDetailView: NSView {                  // HistoryDetail.swift: meta line, text, action row
    var onPaste: (() -> Void)?, onCopy: (() -> Void)?, onEdit: (() -> Void)?, onSave: (() -> Void)?, onCancel: (() -> Void)?
    var editor: EditField? { get }                       // non-nil while editing
    func show(_ entry: HistoryEntry?, pasteAppName: String?, now: Date)   // nil name: the primary is Copy
    func showCopied(shown: (() -> Void)?)
    func beginEdit(delegate: NSTextViewDelegate)
    func endEdit(showing entry: HistoryEntry)
    func refreshTime(now: Date)
}
// FooterView.setHints(_ hints: [FooterHint], trailingText: String)
// RowButton.init(_ style: Style, label: String, tooltip: String?, height: CGFloat = 28); Style loses .icon; .ghost gets the green Copied capsule
// HistoryStyle.entry(_ text: String, size: CGFloat = 13, lineHeight: CGFloat = 18) -> NSAttributedString
// Xhisper history --snapshot PATH [--now STAMP]: renders the card offscreen to a PNG and exits
```

- [ ] **Step 1: `AppIcon`.** If `macos/AppIcon.swift` is missing, create it with exactly the interface above (`NSWorkspace.urlForApplication(withBundleIdentifier:)`, `icon(forFile:)`, the bundle's display name; `frontmost` skips `ownBundleID`). If it exists, do not edit it.
- [ ] **Step 2: Drop the dead row logic and its tests**: `HistoryLayout.rowFill`, `clampLines`, `shownLines`, `paragraphCut`, `editorLines`, `editorHeight`; in `History.swift`: `MoreButton`, `EntryTextView`, `HistoryRowView`. `moveTarget`, `arrival`, `targetAfterArrival`, `wordRanges`, `toastHold`, `newChipLabel` stay.
- [ ] **Step 3: Left pane** (`HistoryListView`), from the spec's "Left pane" and `HistoryLayout.listItems`: icon from `AppIcon.image` (cached per id in the view), `HistoryStore.firstLine`, `shortTime`; right to left text (`HistoryStore.isRightToLeft`) right-aligned; rows take the first click (the panel's app is usually not active).
- [ ] **Step 4: Right pane** (`HistoryDetailView`), from the spec's "Right pane": name = `AppIcon.name(bundleID:)`, else the id's last part; text = `HistoryStyle.entry(text, size: 14, lineHeight: 22.4)` in a selectable, non-editable TextKit 1 view that copies plain text; actions `RowButton(.primary("Paste"))` with the ↩ glyph, `.ghost("Copy")`, `.ghost("Edit")`, 26 high; without a paste app: `.primary("Copy")` with ↩, `.ghost("Edit")`. `beginEdit` swaps the text for an `EditField` filling the same area (14 / 22.4, no grow-to-10-lines) and the actions for Save ↩ / Cancel, and appends " · Editing" to the long time.
- [ ] **Step 5: Controller.** `buildCard` lays out header, list (274) | 1 pt line | detail, footer; the empty state spans both panes with `Config`'s `history-size` in its copy. `targetIndex` becomes the selection: ↑/↓ through `HistoryLayout.moveTarget`, ↩ `activateTarget`, clicks through `onSelect`. `copyEntry`, `pasteEntry`, `sendPaste`, `learnFromEdit`, `unlearn`, `holdKey`, `watchPipeline`, `raise`, `bringToFront`, `closeAnimated` keep their bodies and timings; only what they read (`rows`, `row(index)`) changes to the two views. `editEntry` / `finishEdit` drive `detail.beginEdit` / `endEdit`, `list.setDimmed(except:)` and `list.updateRow`; arrivals still wait for the edit to close (`stale`). `rebuild` uses `selectionAfterRebuild`; a file change calls it with `targetAfterArrival` for the `.insert` case (no motion yet: Task 8). The editor's delegate also answers `insertTab(_:)` and `insertBacktab(_:)` with `true` (nothing typed). Toasts: centred on the detail pane, bottom 12 above the action row, at most the pane's width − 32. Footer: `footerHints` + `keptLabel(count: entries.count, size: history-size)`. Header: the bottom line always shown (`setScrolled` goes). Size: `window.minSize`, `savedSize()` = `restoredSize(saved)`.
- [ ] **Step 6: Snapshot.** In `HistoryApp.main`, before the single-instance check: `--snapshot PATH` builds the same card at `defaultSize` in a window that is never ordered in, with `--now STAMP` as the clock, writes a PNG and returns 0. It writes no pid file, signals nobody, reads no keys and looks for no paste target (the primary button is Copy).
- [ ] **Step 7: Fixture** `macos/tests/fixtures/history.jsonl`: the mockup's eight sample dictations (multi-line list, French, Arabic, one 5000 character single line added), times relative to `2026-12-11T10:00:00+0100` over three days, apps `com.apple.TextEdit`, `com.apple.Safari`, `com.apple.Terminal`, one `com.example.gone`, one line without `app`.
- [ ] **Step 8: Verify without the screen**

```bash
make && make check
grep -nE 'MoreButton|EntryTextView|HistoryRowView|clampLines|paragraphCut' macos/*.swift macos/tests/main.swift   # nothing
D=$(mktemp -d); XHISPER_HISTORY_FILE=macos/tests/fixtures/history.jsonl build/Xhisper.app/Contents/MacOS/Xhisper history --snapshot "$D/history.png" --now 2026-12-11T10:00:00+0100; echo $?   # 0
```

Read `$D/history.png` and compare with the mockup's History view: 720 × 500, list 274 wide, 34 pt rows under Today / Yesterday / a date label, newest selected, the long line ellipsised, the Arabic line right-aligned, no icon for `com.example.gone` and for the app-less line, the selected text in full on the right with Copy ↩ and Edit (no paste target offscreen). If a kind of view does not render offscreen, say which in the report: Task 9 covers it on screen.
- [ ] **Step 9: Commit**: `git commit -m "feat(macos): History in two panes"`

### Task 8: Live arrival, "N new" chip, learned highlight, day change

**Files:**
- Modify: `macos/HistoryList.swift`, `macos/HistoryDetail.swift`, `macos/History.swift`, `macos/HistoryLayout.swift`, `macos/tests/main.swift`

**Interfaces:**
- Consumes: Task 7 views; `HistoryLayout.arrival`, `targetAfterArrival`.
- Produces: `HistoryLayout.arrivalMotion(tabVisible: Bool, scrolled: Bool) -> (animated: Bool, chip: Bool)`; `HistoryListView.insert(_ file: [HistoryEntry], count: Int, keep: Int, selected: Int, animated: Bool, now: Date)`, `var inTransition: Bool`, `func scrollToTop()`; `HistoryDetailView.highlightWords(_ words: [String])`.

- [ ] **Step 1: Failing test**

```swift
check(HistoryLayout.arrivalMotion(tabVisible: true, scrolled: false) == (true, false), "arrival at the top: animated")
check(HistoryLayout.arrivalMotion(tabVisible: true, scrolled: true) == (false, true), "arrival while scrolled: chip, no motion")
check(HistoryLayout.arrivalMotion(tabVisible: false, scrolled: true) == (false, false), "arrival behind the other tab: silent")
```

- [ ] **Step 2:** `make check`: FAIL. **Step 3: Implement.** `insert`: `count` rows at the top (height 0 -> 34 in 220 ms out, content fade 180 ms after 60, `arrivalHighlight` flash fading over 900 ms), a `Today` label with them when the list had none, rows past `keep` dropped, scroll position kept when scrolled. Controller: `refreshFromFile`'s `.insert` case calls it with `arrivalMotion(tabVisible: true, scrolled: list.isScrolled)` (Task 12 passes the real tab), waits while `list.inTransition` or an edit is open (the existing `stale` / `retryPending` logic), shows the `NewChip` centred on the list pane 8 under the header, and the right pane follows the selection. `highlightWords`: today's 1500 ms hold + 600 ms fade, in the detail text, when the saved entry is still selected. The 30 s timer calls `list.refreshTimes` and `detail.refreshTime`.
- [ ] **Step 4:** `make && make check`: PASS.
- [ ] **Step 5: Commit**: `git commit -m "feat(macos): live arrival and N new chip in the two-pane History"`

### Task 9: At the Mac 2, the two panes for real

**Files:** none (fixes found here go back to the task that owns the code).

- [ ] **Step 1: Ask first, in plain text.** "I need you at the Mac for about 15 minutes. One admin password dialog (the install). I send no keys or clicks." Wait.
- [ ] **Step 2: Install** (Global Constraints).
- [ ] **Step 3: Give him these steps** and ask what he saw at each:
  1. Click in a TextEdit document. Press Alt (Option) then Control twice quickly. The History window should open 720 wide: one line per dictation on the left with the app's icon, the newest selected, its full text on the right; TextEdit stays the front app.
  2. Press ↓ twice, then ↑. The selection moves and the right side follows.
  3. Press ↩ (Return). The window closes and that dictation lands in TextEdit.
  4. Open it again (Alt (Option) then Control, twice). Click Edit, change one word, press ↩. A "Saved" or "Learned" note appears above the buttons and the line on the left changes.
  5. Click Copy. The button turns into "✓ Copied". Press Escape: the window closes.
  6. Dictate a sentence (Alt (Option) then Control, speak, the same two keys again). While the pill says "Transcribing", click its History chip. The window opens; the sentence lands in TextEdit, not in the window; then a new line slides in at the top of the list.
  7. Drag the window's right edge to the left. It stops at 600 wide.
  8. Click the desktop, then open History again. The main button reads "Copy ↩".
- [ ] **Step 4:** `xhisper --log | grep 'History:' | tail -n 20`: expect `paste: ⌘V` after step 3 and `dictation running: window shown without the keys` at step 6.
- [ ] **Step 5:** Report, ending with `Other platform (Linux)`: verdict 3 (data works after a pull; the window needs the port: Task 16's prompt).

---

# Phase 3: Stats tab

### Task 10: `StatsStore` and the aggregation

**Files:**
- Create: `macos/StatsStore.swift`, `macos/StatsSummary.swift`
- Modify: `Makefile` (`LOGIC_SOURCES`), `macos/tests/main.swift`

**Interfaces:**
- Produces:

```swift
enum StatsOutcome: String { case pasted, silent, cancelled, failed }
struct StatsLine: Equatable {
    let date: Date
    let event: String            // "dictation", "learned", "unlearned"
    let outcome: StatsOutcome?   // dictation only
    let seconds: Double, words: Int, rawWords: Int
    let app: String, language: String
    let stopToPaste: Double?
    let count: Int               // learned / unlearned
}
enum StatsStore {
    static func defaultPath(env: [String: String] = ProcessInfo.processInfo.environment) -> String   // XHISPER_STATS_FILE, else XDG_STATE_HOME…/xhisper/stats.jsonl
    static func parse(_ line: Substring) -> StatsLine?      // nil: not JSON, no readable time, unknown event or outcome
    static func load(_ path: String) -> [StatsLine]         // file order, bad lines skipped
}
enum StatsRange: String, CaseIterable { case week = "7", month = "30", all }    // title: "7 days", "30 days", "All"
struct StatsBucket: Equatable { let start: Date; let days: Int; var words = 0; var dictations = 0; var seconds = 0.0 }
struct StatsSummary: Equatable {
    let range: StatsRange
    let buckets: [StatsBucket]                 // oldest first; the last one holds today
    let words: Int, dictations: Int, seconds: Double      // pasted lines only
    let stopToPaste: Double?                   // median
    let trimmed: Int, learned: Int, silent: Int, failed: Int
    let isEmpty: Bool                          // no line at all in the range
    var weeks: Int { get }                     // all: weeks covered; else 0
    static func make(_ lines: [StatsLine], range: StatsRange, now: Date, calendar: Calendar = .current) -> StatsSummary
}
```

Rules: numbers of the wrong type or negative read as 0; a missing or null `stop_to_paste` is nil; no field of a line's `text` key exists to read. Week and month = today and the 6 or 29 calendar days before (`calendar.startOfDay`, never 86400 arithmetic). All: `span` = days from the first line's day to today, inclusive; `weeks = max(1, ceil(span / 7))`; `perBar = max(1, ceil(weeks / 52))`; `ceil(weeks / perBar)` buckets of `7 × perBar` days, the last ending today. A line after `now` goes into the last bucket. `learned` = learned − unlearned, at least 0; `trimmed` = sum of `max(0, rawWords − words)` over pasted lines.

- [ ] **Step 1: Failing tests** (calendar `paris` = gregorian, `Europe/Paris`; `fri` = `2026-12-11T10:00:00+0100`; helper `L(time, outcome = "pasted", words = 10, raw = 12, secs = 5.0, app = "", lang = "", stp: Double? = 1.0) -> String` builds a dictation line, `E(time, event, count)` a learn line; `sum(lines, range, now)` = `StatsSummary.make(lines.compactMap { StatsStore.parse(Substring($0)) }, …, calendar: paris)`)

```swift
// --- StatsStore ---
let good = StatsStore.parse(Substring(L("2026-12-11T09:14:05+0100", words: 31, raw: 34, secs: 12.4, app: "com.google.Chrome", lang: "en", stp: 1.42)))
check(good?.outcome == .pasted && good?.words == 31 && good?.rawWords == 34 && good?.seconds == 12.4 && good?.app == "com.google.Chrome" && good?.stopToPaste == 1.42, "stats line read")
check(StatsStore.parse(Substring(E("2026-12-11T09:15:40+0100", "learned", 2)))?.count == 2, "learn line read")
for bad in ["not json", "{}", "{\"time\":\"2026-12-11T09:14:05+0100\",\"event\":\"dicta", "{\"time\":\"garbage\",\"event\":\"dictation\",\"outcome\":\"pasted\"}",
            "{\"time\":\"2026-12-11T09:14:05+0100\",\"event\":\"party\"}", "{\"time\":\"2026-12-11T09:14:05+0100\",\"event\":\"dictation\",\"outcome\":\"lost\"}"] {
    check(StatsStore.parse(Substring(bad)) == nil, "bad stats line skipped: \(bad.prefix(24))")
}
let odd = StatsStore.parse("{\"time\":\"2026-12-11T09:14:05+0100\",\"event\":\"dictation\",\"outcome\":\"pasted\",\"words\":-5,\"raw_words\":\"12\",\"stop_to_paste\":null,\"text\":\"secret\"}")
check(odd?.words == 0 && odd?.rawWords == 0 && odd?.seconds == 0 && odd?.stopToPaste == nil, "wrong types and negatives read as 0")
check(StatsStore.load("/nonexistent/stats.jsonl").isEmpty, "missing stats file")
// a temp file of 20 000 good lines: load(...).count == 20000 and it took under 2 s  -> "20 000 lines load"
check(StatsStore.defaultPath(env: ["XHISPER_STATS_FILE": "/x/s.jsonl"]) == "/x/s.jsonl" && StatsStore.defaultPath(env: ["XDG_STATE_HOME": "/s"]) == "/s/xhisper/stats.jsonl", "stats path")

// --- StatsSummary ---
let wk = sum([L("2026-12-11T09:00:00+0100", words: 10), L("2026-12-11T09:30:00+0100", words: 20), L("2026-12-10T12:00:00+0100", words: 5),
              L("2026-12-05T12:00:00+0100", words: 7), L("2026-12-04T12:00:00+0100", words: 100)], .week, fri)
check(wk.buckets.count == 7 && wk.buckets.last?.words == 30 && wk.buckets.last?.dictations == 2 && wk.buckets[0].words == 7, "week: 7 day bars, today last")
check(wk.words == 42 && wk.dictations == 4, "week: the 8th day back is out")
check(sum([L("2026-12-04T12:00:00+0100", words: 100)], .month, fri).buckets.count == 30, "month: 30 bars")
let dstNow = ISO8601DateFormatter().date(from: "2026-10-30T11:00:00Z")!
let dst = sum([L("2026-10-25T23:30:00+0100", words: 3), L("2026-10-26T00:10:00+0100", words: 4)], .month, dstNow)
check(Set(dst.buckets.map { $0.start }).count == 30 && dst.buckets[24].words == 3 && dst.buckets[25].words == 4, "25 hour day is one bar")
check(sum([L("2026-12-12T09:00:00+0100", words: 9)], .week, fri).buckets.last?.words == 9, "a line dated tomorrow counts today")
check(sum([L("2026-12-11T09:00:00+0100")], .all, fri).buckets.count == 1 && sum([L("2026-12-11T09:00:00+0100")], .all, fri).weeks == 1, "all: one day of data is one week")
check(sum([L("2026-06-13T12:00:00+0200")], .all, fri).buckets.count == 26, "all: 26 weeks")
let old = sum([L("2024-12-11T12:00:00+0100")], .all, fri)
check(old.buckets.count == 35 && old.buckets[0].days == 21 && old.weeks == 105, "all: past 52 weeks a bar covers more weeks")
let mix = sum([L("2026-12-11T09:00:00+0100", words: 31, raw: 34, secs: 12), L("2026-12-11T09:01:00+0100", words: 12, raw: 10, secs: 4),
               L("2026-12-11T09:02:00+0100", "silent", words: 0, raw: 0, secs: 3, stp: nil), L("2026-12-11T09:03:00+0100", "silent", words: 0, raw: 0, secs: 3, stp: nil),
               L("2026-12-11T09:04:00+0100", "failed", words: 0, raw: 0, secs: 2, stp: nil), L("2026-12-11T09:05:00+0100", "cancelled", words: 0, raw: 0, secs: 1, stp: nil),
               E("2026-12-11T09:06:00+0100", "learned", 3), E("2026-12-11T09:07:00+0100", "unlearned", 1)], .week, fri)
check(mix.dictations == 2 && mix.silent == 2 && mix.failed == 1 && mix.seconds == 16, "only pasted lines count as dictations and time")
check(mix.trimmed == 3 && mix.learned == 2, "trimmed never negative; learned minus unlearned")
check(sum([E("2026-12-11T09:07:00+0100", "unlearned", 5)], .week, fri).learned == 0, "learned never negative")
func median(_ v: [Double]) -> Double? { sum(v.enumerated().map { L("2026-12-11T09:0\($0.offset):00+0100", stp: $0.element) }, .week, fri).stopToPaste }
check(median([0.8, 9.0, 1.4]) == 1.4 && median([1.0, 2.0]) == 1.5 && sum([], .week, fri).stopToPaste == nil, "stop to paste: median")
check(sum([L("2026-11-01T09:00:00+0100")], .week, fri).isEmpty && !sum([L("2026-11-01T09:00:00+0100")], .all, fri).isEmpty && sum([], .all, fri).isEmpty, "empty ranges")
```

- [ ] **Step 2:** `make check`: FAIL to compile. **Step 3:** implement. **Step 4:** `make check`: PASS.
- [ ] **Step 5: Commit**: `git commit -m "feat(macos): stats store and aggregation"`

### Task 11: Shares, formats, chart geometry

**Files:**
- Create: `macos/StatsFormat.swift`
- Modify: `macos/StatsSummary.swift`, `Makefile` (`LOGIC_SOURCES`), `macos/tests/main.swift`

**Interfaces:**
- Consumes: Task 10.
- Produces:

```swift
struct StatsShare: Equatable { let key: String; let percent: Int }          // key "" = Other
extension StatsSummary {
    static func shares(_ weights: [String: Int], top: Int) -> [StatsShare]  // "" = unknown, always in Other
    // new stored fields, filled by make from pasted lines, weighted by words:
    //   apps: [StatsShare]       shares(by app, top: 4)
    //   languages: [StatsShare]  shares(by StatsFormat.languageName, top: 3)
}
enum StatsFormat {
    static func number(_ n: Int) -> String
    static func duration(seconds: Double) -> String
    static func headline(words: Int, range: StatsRange, weeks: Int) -> String
    static func subline(seconds: Double, words: Int, typingWPM: Int) -> String
    static func wordsPerMinute(words: Int, seconds: Double) -> String
    static func stopToPaste(_ s: Double?) -> String
    static func languageName(_ raw: String) -> String
    static func fallbackAppName(_ id: String) -> String
    static func bucketLabel(_ b: StatsBucket, calendar: Calendar = .current) -> String
    static func tipDetail(_ b: StatsBucket) -> String
    static func axis(_ buckets: [StatsBucket], range: StatsRange, calendar: Calendar = .current) -> (from: String, to: String)
}
enum StatsChart {
    static let height: CGFloat = 180
    static func gap(count: Int) -> CGFloat
    static func barWidth(count: Int, width: CGFloat) -> CGFloat
    static func barHeight(words: Int, max: Int) -> CGFloat
    static func opacity(isLast: Bool, zero: Bool, hovered: Bool) -> CGFloat
    static func column(at x: CGFloat, count: Int, width: CGFloat) -> Int?
}
```

Shares: sort by weight, then key; the first `top` non-empty keys, the rest plus `""` as one Other row (left out at 0); percentages by largest remainder so they sum to 100; `[]` when the total is 0 or no key is named. `typingWPM <= 0` counts as 40.

- [ ] **Step 1: Failing tests**

```swift
// --- Shares ---
func sh(_ s: [StatsShare]) -> [String] { s.map { "\($0.key):\($0.percent)" } }
check(sh(StatsSummary.shares(["a": 584, "b": 233, "c": 119, "d": 46, "e": 10, "": 8], top: 4)) == ["a:58", "b:23", "c:12", "d:5", ":2"], "top 4 + Other, sums to 100")
check(sh(StatsSummary.shares(["a": 1, "b": 1, "c": 1], top: 4)) == ["a:34", "b:33", "c:33"], "ties: first in order gets the remainder, no Other row")
check(StatsSummary.shares(["": 10], top: 4).isEmpty && StatsSummary.shares([:], top: 4).isEmpty, "no named key: no block")
let byApp = sum([L("2026-12-11T09:00:00+0100", words: 30, app: "com.apple.TextEdit", lang: "en"), L("2026-12-11T09:01:00+0100", words: 10, app: "", lang: "english"),
                 L("2026-12-11T09:02:00+0100", words: 10, app: "com.apple.Safari", lang: "fr")], .week, fri)
check(sh(byApp.apps) == ["com.apple.TextEdit:60", "com.apple.Safari:20", ":20"], "apps by words, unknown app in Other")
check(sh(byApp.languages) == ["English:80", "French:20"], "en and english are one language")
check(sum([L("2026-12-11T09:00:00+0100")], .week, fri).apps.isEmpty && sum([L("2026-12-11T09:00:00+0100")], .week, fri).languages.isEmpty, "no app, no language: blocks hidden")

// --- StatsFormat ---
check(StatsFormat.number(12345) == "12,345" && StatsFormat.number(999) == "999" && StatsFormat.number(0) == "0", "grouped numbers")
check(StatsFormat.duration(seconds: 42) == "42 s" && StatsFormat.duration(seconds: 0) == "0 s" && StatsFormat.duration(seconds: 59.6) == "1 min", "seconds under a minute")
check(StatsFormat.duration(seconds: 3540) == "59 min" && StatsFormat.duration(seconds: 3570) == "1 h 0 min" && StatsFormat.duration(seconds: 5000) == "1 h 23 min", "minutes and hours")
check(StatsFormat.headline(words: 12345, range: .month, weeks: 0) == "12,345 words in the last 30 days" && StatsFormat.headline(words: 1, range: .week, weeks: 0) == "1 word in the last 7 days", "headline")
check(StatsFormat.headline(words: 500, range: .all, weeks: 26) == "500 words in 26 weeks" && StatsFormat.headline(words: 500, range: .all, weeks: 1) == "500 words in 1 week", "headline: all")
check(StatsFormat.subline(seconds: 5000, words: 12000, typingWPM: 40) == "Said in 1 h 23 min. Typing them would have taken about 5 h 0 min.", "sub line")
check(StatsFormat.subline(seconds: 60, words: 80, typingWPM: 0) == "Said in 1 min. Typing them would have taken about 2 min.", "typing-wpm 0 counts as 40")
check(StatsFormat.subline(seconds: 0, words: 0, typingWPM: 40) == "Nothing pasted in this range.", "sub line with no words")
check(StatsFormat.wordsPerMinute(words: 300, seconds: 120) == "150" && StatsFormat.wordsPerMinute(words: 10, seconds: 0) == "\u{2013}", "words a minute, no division by zero")
check(StatsFormat.stopToPaste(1.42) == "1.4 s" && StatsFormat.stopToPaste(nil) == "\u{2013}", "stop to paste")
check(StatsFormat.languageName("en") == "English" && StatsFormat.languageName("english") == "English" && StatsFormat.languageName("ar") == "Arabic" && StatsFormat.languageName("") == "", "language names")
check(StatsFormat.fallbackAppName("com.google.Chrome") == "Chrome" && StatsFormat.fallbackAppName("google-chrome,Google-chrome") == "Google-chrome" && StatsFormat.fallbackAppName("") == "", "app name from its id")
let sat = StatsBucket(start: paris.date(from: DateComponents(year: 2026, month: 12, day: 5))!, days: 1, words: 1204, dictations: 14, seconds: 0)
let week = StatsBucket(start: sat.start, days: 7), fortnight = StatsBucket(start: paris.date(from: DateComponents(year: 2026, month: 11, day: 28))!, days: 14, words: 40, dictations: 1, seconds: 0)
check(StatsFormat.bucketLabel(sat, calendar: paris) == "Sat 5 Dec" && StatsFormat.bucketLabel(week, calendar: paris) == "Week to 11 Dec" && StatsFormat.bucketLabel(fortnight, calendar: paris) == "2 weeks to 11 Dec", "bar labels")
check(StatsFormat.tipDetail(sat) == "1,204 words, 14 dictations" && StatsFormat.tipDetail(fortnight) == "40 words, 1 dictation" && StatsFormat.tipDetail(week) == "nothing dictated", "tip")
check(StatsFormat.axis([sat, sat], range: .week, calendar: paris) == ("Sat 5 Dec", "Today") && StatsFormat.axis([week], range: .all, calendar: paris) == ("December", "This week"), "axis")

// --- StatsChart ---
check(StatsChart.gap(count: 7) == 6 && StatsChart.gap(count: 26) == 6 && StatsChart.gap(count: 30) == 4, "gap")
check(StatsChart.barWidth(count: 7, width: 344) == 26 && abs(StatsChart.barWidth(count: 30, width: 344) - 7.6) < 0.001 && StatsChart.barWidth(count: 52, width: 100) == 2, "bar width: 26 at most, 2 at least")
check(StatsChart.barHeight(words: 0, max: 100) == 4 && StatsChart.barHeight(words: 50, max: 100) == 90 && StatsChart.barHeight(words: 1, max: 1000) == 4 && StatsChart.barHeight(words: 5, max: 0) == 4, "bar height")
check(StatsChart.opacity(isLast: true, zero: false, hovered: false) == 1 && StatsChart.opacity(isLast: false, zero: false, hovered: false) == 0.46 && StatsChart.opacity(isLast: false, zero: false, hovered: true) == 1 && StatsChart.opacity(isLast: false, zero: true, hovered: false) == 0.3 && StatsChart.opacity(isLast: true, zero: true, hovered: false) == 1, "bar opacity: today and hover are full ink, an empty day 0.3")
check(StatsChart.column(at: 172, count: 7, width: 344) == 3 && StatsChart.column(at: 2, count: 7, width: 344) == nil, "hover: bars are centred in the width")
```

(7 bars in 344: 26 wide, gap 6, total 218, starting at x 63; x 172 is in column 3.)

- [ ] **Step 2:** `make check`: FAIL. **Step 3:** implement. **Step 4:** `make check`: PASS.
- [ ] **Step 5: Commit**: `git commit -m "feat(macos): stats shares, formats and chart geometry"`

### Task 12: The tab shell

**Files:**
- Create: `macos/StatsView.swift` (empty state only in this task)
- Modify: `macos/HistoryControls.swift`, `macos/HistoryWindow.swift`, `macos/History.swift`, `macos/HistoryLayout.swift`, `macos/tests/main.swift`

**Interfaces:**
- Consumes: Tasks 7, 8, 10.
- Produces:

```swift
enum WindowTab: String { case history, stats }
enum TabLogic {                                                    // HistoryLayout.swift
    static func initial(args: [String]) -> WindowTab               // "--stats" in args
    static func afterTabKey(_ tab: WindowTab, editing: Bool) -> WindowTab
    static func afterRaise(_ tab: WindowTab, asked: WindowTab, editing: Bool) -> WindowTab
}
// HistoryLayout.footerHints(tab: WindowTab, editing: Bool, empty: Bool, pasteTarget: Bool) (replaces Task 6's)
// HistoryLayout.footerText(tab: WindowTab, count: Int, size: Int) -> String
final class SegmentedControl: NSView {                             // HistoryControls.swift
    init(titles: [String])
    var selected: Int
    var onSelect: ((Int) -> Void)?
    var inert: Bool                                                // 40 %, no clicks (an edit is open)
}
final class StatsView: NSView { func showEmpty(title: String, body: String) }
// HeaderView: let tabs: SegmentedControl (History, Stats), let range: SegmentedControl (7 days, 30 days, All; hidden on History)
// HistoryController: var tab: WindowTab; func setTab(_ tab: WindowTab); func raise(asking: WindowTab)
// HistoryApp: a second launch sends SIGUSR2 when its args hold "--stats", else SIGUSR1
```

- [ ] **Step 1: Failing tests**

```swift
check(TabLogic.initial(args: ["--stats"]) == .stats && TabLogic.initial(args: []) == .history, "opens on History unless --stats")
check(TabLogic.afterTabKey(.history, editing: false) == .stats && TabLogic.afterTabKey(.stats, editing: false) == .history, "Tab flips")
check(TabLogic.afterTabKey(.history, editing: true) == .history, "Tab does not flip under an edit")
check(TabLogic.afterRaise(.history, asked: .stats, editing: false) == .stats && TabLogic.afterRaise(.stats, asked: .history, editing: false) == .history, "a raise switches to what was asked")
check(TabLogic.afterRaise(.history, asked: .stats, editing: true) == .history, "a raise never switches under an edit")
check(hints(HistoryLayout.footerHints(tab: .history, editing: false, empty: false, pasteTarget: true)) == ["↑↓ Move", "↩ Paste", "⇥ Stats", "esc Close"], "footer: history tab")
check(hints(HistoryLayout.footerHints(tab: .history, editing: false, empty: true, pasteTarget: true)) == ["⇥ Stats", "esc Close"], "footer: empty history")
check(hints(HistoryLayout.footerHints(tab: .history, editing: true, empty: false, pasteTarget: true)) == ["↩ Save", "⇧↩ New line", "esc Cancel"], "footer: editing")
check(hints(HistoryLayout.footerHints(tab: .stats, editing: false, empty: false, pasteTarget: true)) == ["⇥ History", "esc Close"], "footer: stats tab")
check(HistoryLayout.footerText(tab: .stats, count: 8, size: 20) == "Counts only, never your text" && HistoryLayout.footerText(tab: .history, count: 8, size: 20) == "8 of 20 kept", "footer right text per tab")
```

- [ ] **Step 2:** `make check`: FAIL. **Step 3: Implement.**
  - `SegmentedControl`: the spec's numbers; segments are `PressableView`s (first click counts).
  - `HeaderView`: mark, 10, `tabs`, flexible space, `range`, 10, close; no title label; its `hitTest` lets both controls and the close button take clicks, the rest drags.
  - `setTab`: swaps the History view and `StatsView` (crossfade, none with Reduce Motion), shows or hides `range`, updates the footer, `window.makeFirstResponder(nil)`. It calls nothing that makes the window key or activates the app.
  - `handleKey`: key code 48 (Tab, with or without Shift) -> `setTab(TabLogic.afterTabKey(tab, editing: false))`, returns true; on Stats ↑, ↓ and ↩ are swallowed; esc and ⌘W as today.
  - Edit open: `header.tabs.inert = true`, `header.range.inert = true`.
  - `raise(asking:)`: today's `raise` body, then `setTab(TabLogic.afterRaise(tab, asked: asked, editing: editing != nil))`. SIGUSR1 asks `.history`, SIGUSR2 `.stats`. `HistoryApp.main` opens on `TabLogic.initial(args:)`; `--snapshot` honours `--stats`.
  - Arrivals: `arrivalMotion(tabVisible: tab == .history, …)`.
  - `holdKey` and `watchPipeline` are not touched: a dictation starting closes the window on either tab unless an edit is open, and a window shown during one gets the keys only when it has pasted.
  - `StatsView` shows the spec's empty state for now (`No stats yet`).
- [ ] **Step 4: Verify**

```bash
make && make check
grep -nE 'makeKey|orderFrontRegardless|activate\(' macos/History.swift macos/HistoryControls.swift macos/HistoryWindow.swift macos/StatsView.swift
```

Expected: every hit is inside `bringToFront`, `holdKey`, `sendPaste` or `handBackKeys` (the same places as before this task); none in `setTab`, `SegmentedControl` or `StatsView`. Then `D=$(mktemp -d); build/Xhisper.app/Contents/MacOS/Xhisper history --snapshot "$D/stats-empty.png" --stats` and read the PNG: Stats selected in the header, range control shown, the empty state, footer "⇥ History · esc Close" and "Counts only, never your text".
- [ ] **Step 5: Commit**: `git commit -m "feat(macos): History | Stats tabs"`

### Task 13: The Stats view

**Files:**
- Modify: `macos/StatsView.swift`, `macos/History.swift`
- Create: `macos/tests/fixtures/stats.jsonl`

**Interfaces:**
- Consumes: Tasks 10, 11, 12; `AppIcon`; `Config`.
- Produces: `StatsView.show(_ summary: StatsSummary, typingWPM: Int, statsOn: Bool)`; `HistoryController.loadStats()` (reads off the main thread, renders on it); `--snapshot` honours `--range 7|30|all`.

- [ ] **Step 1: Fixture** `macos/tests/fixtures/stats.jsonl`: about 200 lines over the 26 weeks before `2026-12-11T10:00:00+0100`, with weekends at 0 on some days, all four outcomes, five apps (`com.apple.TextEdit`, `com.apple.Safari`, `com.apple.Terminal`, `com.apple.Notes`, `com.example.gone`) plus lines with `""`, languages `en`, `french`, `ar` and `""`, a few `learned` / `unlearned` lines.
- [ ] **Step 2: Build the view** from the spec's "Stats tab": every string through `StatsFormat`, every bar through `StatsChart`; app name = `AppIcon.name(bundleID:)` else `StatsFormat.fallbackAppName`, icon = `AppIcon.image(bundleID:)` else the blank rounded square; a block whose data is empty is left out; `summary.isEmpty` shows the empty state (the `stats : false` line when `statsOn` is false). Hover on the waveform (`StatsChart.column(at:…)`, tracking area with `.activeAlways`): the bar goes to full ink and the tip shows above it, 6 over the bar's top, kept 110 from the card's sides, fading in 80 ms. The content sits in a vertical scroll view for a window lower than it.
- [ ] **Step 3: Wire it.** The tab's first show and every stamp change of the stats file (the existing 1 s timer, a second stamp) call `loadStats()`; the range control re-renders from the loaded lines; range starts at `.month` on every open; `typingWPM` and `statsOn` from `Config`.
- [ ] **Step 4: Verify**

```bash
make && make check
D=$(mktemp -d); for r in 7 30 all; do XHISPER_STATS_FILE=macos/tests/fixtures/stats.jsonl build/Xhisper.app/Contents/MacOS/Xhisper history --snapshot "$D/stats-$r.png" --stats --range $r --now 2026-12-11T10:00:00+0100; done
```

Read the three PNGs against the mockup's Stats view: headline and sub line, 7 / 30 / 26 bars with today's in full ink and dots on empty days, the three figures, four apps + Other with percentages summing to 100, the four "did" numbers, the language bar and its key. Then with `XHISPER_STATS_FILE=/nonexistent`: the empty state.
- [ ] **Step 5: Commit**: `git commit -m "feat(macos): Stats tab"`

### Task 14: Ways in: `xhisper --stats`, the menu bar's Stats item

**Files:**
- Modify: `xhisper.sh` (argument parsing ~110-198, `usage`), `macos/Overlay.swift` (`launchHistory`), `macos/MenuBar.swift`, `macos/MenuBarLogic.swift`, `macos/tests/main.swift`, `tests/test_stats.py`

**Interfaces:**
- Consumes: Task 12 (`history --stats`, SIGUSR2).
- Produces: `func launchHistory(stats: Bool = false)` (appends `--stats`; `XHISPER_STATS_FILE` joins the env keys it passes through `open --env`); `func menuBarMenuTitles(live: Bool) -> [String]` (`"-"` for a separator); `xhisper --stats`.

- [ ] **Step 1: Failing tests**

```swift
check(menuBarMenuTitles(live: false) == ["Start dictation", "Stop and send (Return)", "Send with Enter every time", "-", "History", "Stats", "-", "Quit menu bar button"], "menu: Stats under History")
check(menuBarMenuTitles(live: true).first == "Stop dictation", "menu: live run")
```

```python
class Usage(unittest.TestCase):
    def test_help_lists_stats(self):   # [BASH, SCRIPT, "--help"] exits 0 and its stdout contains "--stats"
```

- [ ] **Step 2:** `make check`: FAIL. **Step 3: Implement.** `MenuBar.showMenu` builds its items from `menuBarMenuTitles`; `menuStats()` calls `launchHistory(stats: true)`. `xhisper.sh`: `--stats` sets `STATS_MODE=1`; on Darwin `exec "$XHISPER_APP" history --stats` beside the `--history` exec; on Linux `echo "xhisper: the Stats window is macOS only for now" >&2; exit 1`; one `usage` line.
- [ ] **Step 4:** `bash -n xhisper.sh && make && make check`: PASS.
- [ ] **Step 5: Commit**: `git commit -m "feat: xhisper --stats, Stats in the menu bar menu"`

### Task 15: At the Mac 3, the Stats tab for real

**Files:** none.

- [ ] **Step 1: Ask first, in plain text.** "I need you at the Mac for about 10 minutes. One admin password dialog (the install). I send no keys or clicks." Wait.
- [ ] **Step 2: Install** (Global Constraints).
- [ ] **Step 3: Give him these steps:**
  1. Click in a TextEdit document. Press Alt (Option) then Control twice quickly. The window opens on History, with "History | Stats" in its header.
  2. Press Tab. Stats shows: a sentence with your word count, the bar chart, three figures, then your apps on the right. Press Tab again: back to History.
  3. On Stats, click "7 days", then "All". The chart and the numbers change.
  4. Move the pointer over a bar. A small label shows the day, its words and dictations.
  5. Press Escape. Right-click the xhisper button in the menu bar and choose Stats. The window shows Stats. Right-click the button again and choose History. The window shows History.
  6. Close it. Dictate a sentence; while the pill says "Transcribing", click its History chip, then click "Stats" in the window with the mouse. The sentence must still land in TextEdit, not in the window.
  7. In History, click Edit. Press Tab: nothing happens, and "History | Stats" is dimmed. Press Escape twice.
  8. In Terminal, run `xhisper --stats`. The window opens on Stats.
- [ ] **Step 4:** `xhisper --log | grep 'History:' | tail -n 20`: at step 6, `dictation running: window shown without the keys` and no paste into the panel.
- [ ] **Step 5:** Report what he saw; fixes go back to the owning task.

### Task 16: Docs and the Linux hand-over

**Files:**
- Modify: `README.md`, `CLAUDE.md`

- [ ] **Step 1: `README.md`.** Features and usage: the two tabs, `xhisper --stats`, the menu bar's Stats item, `stats` and `typing-wpm`. Platform support table, new rows:
  - "History lines carry the app; `stats.jsonl`, counts only (`stats`)": Linux `⏳ shared code, tests pass, untested on a real dictation there`; macOS `✅` with the date and what Task 4 checked.
  - "History | Stats window: two-pane History, Stats tab, `xhisper --stats`": Linux `⏳ needs porting (xhisper-history, xhisper-tray)`; macOS `✅` with the date and what Tasks 9 and 15 checked.
  - Update the existing History rows' macOS cells where the redesign replaced what they describe (hover actions, Show more).
- [ ] **Step 2: `CLAUDE.md`.** Rewrite the macOS half of the `xhisper-history` paragraph for the two panes and the tabs (what maps to what: the spec's table), keeping the `Pipeline` rule and the paste timings; the `macos/` paragraph: the new files and the logic list; "Build / install / run": `Xhisper history --snapshot PATH [--stats] [--range …] [--now …]` as the screen-free layout check, `tests/test_stats.py`; `--stats` in the flags; the menu bar paragraph: the Stats item.
- [ ] **Step 3:** `make check` still passes. **Commit**: `git commit -m "docs: History | Stats window, stats.jsonl, Linux port pending"`
- [ ] **Step 4: End the final message with this section** (CLAUDE.md, "Cross-platform parity", verdict 3):

````
Other platform (Linux)

Works after a pull (`git pull && make && sudo make install`): history lines carry `app`, `stats.jsonl` is written, `xhisper-learn` counts learned words. New optional keys: `stats : true`, `typing-wpm : 40`. `xhisper --stats` says it is macOS only for now. For the window, paste this to the Linux agent:

```
Port the History | Stats window to Linux (xhisper-history, xhisper-tray). Read CLAUDE.md first, then
docs/superpowers/specs/2026-12-11-history-stats-window-design.md: it holds every number and string.
The HTML mockup (docs/mockups/history-stats-window.html) is not in git (excluded on the Mac); if the
owner copied it over, never read its `const ICONS =` line (grep -v 'const ICONS').

What it does for the user: the History pop-up becomes one 720 x 500 window (min 600 x 360) with two
tabs. History: a 274 px list on the left, one 34 px line per dictation (app icon, first line, short
time, grouped by day), the selected dictation in full on the right with Paste / Copy / Edit always in
the same place. Stats: words dictated in 7 days / 30 days / All, a bar per day (per week for All),
three figures, top apps, what xhisper did, languages. Tab flips the tab (not while editing).

How it is built on macOS: the data is shared and already on your machine after a pull. xhisper.sh
writes `app` (the WM_CLASS class) on each history line and one counts-only line per dictation to
$XDG_STATE_HOME/xhisper/stats.jsonl ($XHISPER_STATS_FILE); xhisper-learn adds learned / unlearned
lines. All decisions are pure functions with tests you can port one to one: macos/HistoryStore.swift
(shortTime, longTime, dayLabel, firstLine, wordCount), macos/HistoryLayout.swift (sizes,
restoredSize, listItems, selectionAfterRebuild, arrivalMotion, footerHints, TabLogic),
macos/StatsStore.swift, macos/StatsSummary.swift (ranges, buckets, shares), macos/StatsFormat.swift
(strings, StatsChart geometry), macos/Config.swift. Their tests are in macos/tests/main.swift: turn
them into tests/test_history.py cases with the same inputs and expected values. The views are
macos/HistoryList.swift, HistoryDetail.swift, StatsView.swift, the controller macos/History.swift.

Likely equivalent here: in xhisper-history, replace the clamped rows with a Gtk.ListBox (or drawn
rows) in a 274 px pane and a detail pane (Gtk.TextView in a ScrolledWindow, the existing edit field
filling it), a Gtk.Stack for the two tabs with a drawn segmented control in the header, the chart
drawn with cairo. Everything goes through px() and scaled_css(). App icons and names: Gio.DesktopAppInfo
matched on the WM_CLASS (StartupWMClass, then the desktop file id), none found = no icon and the
class as the name. `xhisper --stats`: make xhisper.sh exec `xhisper-history --stats` on Linux and let
the Gtk.Application's second launch switch the open window to Stats (a command line or an action).
xhisper-tray: a "Stats" menu item under History. Saved size in history-window.json: below 600 x 360
(the old 440 x 520) opens at 720 x 500.

First fix, before the UI: update_history() in xhisper-history rebuilds the edited line from time and
text only, so an edit drops `app`. Keep every key of the parsed line and only replace `text`; add a
test. Also give xhisper-history's config_value the shared rule (last line wins, double quotes only,
cut at whitespace+#, a line without a colon is an empty value), and read history-size like
xhisper.sh (empty or non-integer = 0 = history off); see xhisper-learn's config_value and
macos/Config.swift.

Rules to keep: stats never contain text (a learned word is text); no dictated text in argv or logs;
files 0600; the window never holds the keys while a dictation runs (a live xhisper.pid closes it
unless an edit is open; opened during one it shows with accept_focus off) and a tab switch must not
take them either; it stays a separate program from xhisper-notify; Paste keeps its flow and timings
(xdotool windowactivate --sync, 100 ms, xhispertool paste or shift-paste, clipboard back 0.3 s
later); toasts, live arrival, the "N new" chip and Copied keep their behaviour as the spec's table
maps them onto the two panes. No bc; awk with LC_ALL=C.

How to test for real: make check; then on a private Xvfb + openbox display with XHISPERTOOL pointing
to a fake that runs `xdotool key ctrl+v` there (the real one types into the real desktop): open
History with a text field focused, arrow keys, Return pastes the selected entry, Edit + save learns a
word, Tab to Stats, change the range, hover a bar; open it during a live dictation and check the paste
lands in the app. Then a real dictation on the desktop (Alt then Ctrl, twice for History) and check
`jq -c . ~/.local/state/xhisper/stats.jsonl | tail -n 3` shows counts and no text. Then mark the two
README rows.
```
````

---

## Settled questions

The owner accepted every default on 2026-12-11:

1. Min 600 × 360; a smaller saved size is reset to 720 × 500; no single-list fallback.
2. Language: `verbose_json` only with an auto-picked model and empty `language`; `language : en` writes `en` unless the recheck kept another language; custom `stt-model` = none.
3. Words learned = learned − unlearned; a hand `xhisper-learn add` is not counted.
4. App and language shares by words.
5. Stop to paste: median.
6. A dictation starting while Stats shows closes the window, like History.
7. Double tap / History chip on a window showing Stats switches to History.
8. `xhisper --stats` on Linux before the port: an error line.
9. Hidden `Xhisper history --snapshot` is kept.
10. Three short Mac sessions (5 + 15 + 10 min), one per phase.
11. Copied: the button turns into "✓ Copied", as today.
12. Linux History edit dropping `app`: fixed in the Linux port, not here.
13. Mockups stay local; the spec is the reference for the Linux port.
14. The `jq --arg` transcript leak is fixed in Task 1 (Step 4b and `save_history`).
