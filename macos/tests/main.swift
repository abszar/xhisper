import Foundation

// Selftest for the pure-logic Swift files (no AppKit). Run: make check
var failures = 0
func check(_ ok: Bool, _ name: String, line: Int = #line) {
    if ok { print("ok   \(name)") } else { failures += 1; print("FAIL \(name) (tests/main.swift:\(line))") }
}

// --- Runtime ---
let tmpRoot = NSTemporaryDirectory() + "xhisper-selftest-\(getpid())"
setenv("XHISPER_RUNTIME_DIR", tmpRoot, 1)
check(Runtime.dir == tmpRoot, "runtime dir honours XHISPER_RUNTIME_DIR")
var st = stat()
check(stat(tmpRoot, &st) == 0 && (st.st_mode & 0o777) == 0o700, "runtime dir is 0700")
check(Runtime.path("x.pid") == tmpRoot + "/x.pid", "runtime path join")
check(Runtime.darwinUserTempDir().hasSuffix("/T/"), "DARWIN_USER_TEMP_DIR found")
writePid(Runtime.path("t.pid"))
check(readPid(Runtime.path("t.pid")) == getpid(), "pid file round trip")
try? "123 1791800000\n".write(toFile: Runtime.path("u.pid"), atomically: true, encoding: .utf8)
check(readPid(Runtime.path("u.pid")) == 123, "pid file with epoch (xhisper.pid format)")
check(readPid(Runtime.path("missing.pid")) == nil, "missing pid file")
check(isAlive(getpid()), "self is alive")
check(!isAlive(99999), "unused pid is not alive")
if let t = startTime(getpid()) { check(t <= Date().timeIntervalSince1970 && t > 1_700_000_000, "start time plausible") } else { check(false, "start time readable") }
check(processArgs(getpid()).first.map { $0.hasSuffix("selftest") } ?? false, "own argv[0] via KERN_PROCARGS2")
check(userProcessIDs().contains(getpid()), "process scan sees self")
check(spawnDetached(["/usr/bin/true"]) != nil, "spawn detached")
appendLine(Runtime.path("log.txt"), "hello")
check((try? String(contentsOfFile: Runtime.path("log.txt"), encoding: .utf8))?.hasSuffix("hello\n") ?? false, "append log line")
let mixed = "h\u{e9}llo \u{1F44B} w\u{f6}rld"  // héllo 👋 wörld
check(scalarOffset(mixed, utf16: 8) == 7, "caret after emoji: utf16 8 -> scalar 7")
check(scalarOffset(mixed, utf16: 999) == mixed.unicodeScalars.count, "caret clamped to end")
check(scalarOffset(mixed, utf16: -1) == -1, "no caret stays -1")
let twoLines = Array("first line.\n".utf16)
check(webCaretOnEmptyLastLine(11, selection: 0, utf16: twoLines, isWeb: true) == 12, "web: empty last line reported before its newline")
check(webCaretOnEmptyLastLine(11, selection: 0, utf16: twoLines, isWeb: false) == 11, "native fields are trusted")
check(webCaretOnEmptyLastLine(5, selection: 0, utf16: twoLines, isWeb: true) == 5, "web: caret inside the text unchanged")
check(webCaretOnEmptyLastLine(11, selection: 2, utf16: twoLines, isWeb: true) == 11, "web: a selection is left alone")
let oneLine = Array("finished?".utf16)
check(webCaretOnEmptyLastLine(9, selection: 0, utf16: oneLine, isWeb: true) == 9, "web: caret at the end of plain text unchanged")

// --- LevelMeter ---
check(abs((rmsDB(Data(count: 3200)) ?? 0) - (-90.309)) < 0.01, "silence is -90.3 dBFS")
var half = Data(); for _ in 0..<1600 { var s = Int16(16384).littleEndian; half.append(Data(bytes: &s, count: 2)) }
check(abs((rmsDB(half) ?? 0) - (-6.0206)) < 0.01, "half scale is -6 dBFS")
check(rmsDB(Data()) == nil, "no samples, no level")
var meter = LevelMeter(bars: 17)
for _ in 0..<30 { meter.push(db: -60) }
check(meter.levels.allSatisfy { $0 < 0.01 }, "room noise stays flat")
for _ in 0..<5 { meter.push(db: -20) }
check(meter.level > 0.5, "speech fills the pill")
for _ in 0..<40 { meter.push(db: -60) }
check(meter.level < 0.1, "pause settles")
check(meter.levels.count == 17, "bar count fixed")
let wav = NSTemporaryDirectory() + "xhisper-selftest-\(getpid()).wav"
FileManager.default.createFile(atPath: wav, contents: Data(count: 44 + 3200))
check(abs((readTailDB(path: wav) ?? 0) - (-90.309)) < 0.01, "reads the WAV tail")
FileManager.default.createFile(atPath: wav, contents: Data(count: 100))
check(readTailDB(path: wav) == nil, "too short a WAV gives no level yet")
check(readTailDB(path: wav + ".missing") == nil, "missing WAV gives no level")
try? FileManager.default.removeItem(atPath: wav)

// --- HistoryStore ---
var utc = Calendar(identifier: .gregorian); utc.timeZone = TimeZone(identifier: "UTC")!
let noon = ISO8601DateFormatter().date(from: "2026-10-12T18:00:00Z")!
// noon = Monday 2026-10-12 18:00 UTC. Long time, the right pane's meta line (spec "History tab").
func label(_ stamp: String) -> String { HistoryStore.longTime(stamp, now: noon, calendar: utc) }
check(label("2026-10-12T17:59:30+0000") == "Just now", "30 s ago is Just now")
check(label("2026-10-12T17:59:01+0000") == "Just now", "59 s ago is Just now")
check(label("2026-10-12T17:59:00+0000") == "1 min ago", "60 s ago is 1 min ago")
check(label("2026-10-12T17:48:00+0000") == "12 min ago", "12 min ago")
check(label("2026-10-12T17:01:00+0000") == "59 min ago", "59 min ago")
check(label("2026-10-12T17:00:00+0000") == "1 h ago", "60 min ago is 1 h ago")
check(label("2026-10-12T12:01:00+0000") == "5 h ago", "5 h 59 min ago is 5 h ago")
check(label("2026-10-12T12:00:00+0000") == "Today, 12:00", "6 h ago, same day, is Today")
check(label("2026-10-12T00:05:00+0000") == "Today, 00:05", "earlier today")
check(label("2026-10-11T23:59:00+0000") == "Yesterday, 23:59", "previous day is Yesterday")
check(label("2026-10-11T09:00:00+0000") == "Yesterday, 09:00", "yesterday label")
check(label("2026-10-10T09:00:00+0000") == "Sat 10 Oct, 09:00", "2 days ago: weekday and date")
check(label("2026-10-05T18:00:00+0000") == "Mon 5 Oct, 18:00", "7 days ago: weekday and date, day without a zero")
check(label("2025-12-24T09:30:00+0000") == "Wed 24 Dec, 09:30", "much older label")
check(label("2026-10-12T18:00:30+0000") == "Just now", "stamp slightly in the future is Just now")
check(label("2026-11-01T09:00:00+0000") == "Just now", "stamp far in the future is Just now")
check(label("garbage") == "garbage", "bad stamp shown as is")
check(label("") == "", "empty stamp shown as is")
// Midnight crossing: 1 h ago but on the previous day stays "1 h ago" (relative rules win under 6 h).
check(HistoryStore.longTime("2026-10-11T23:30:00+0000", now: ISO8601DateFormatter().date(from: "2026-10-12T00:30:00Z")!, calendar: utc) == "1 h ago", "relative wins across midnight")
// Short time (list rows) and day labels (list groups).
func short(_ s: String) -> String { HistoryStore.shortTime(s, now: noon, calendar: utc) }
func day(_ s: String) -> String { HistoryStore.dayLabel(s, now: noon, calendar: utc) }
check(short("2026-10-12T17:59:30+0000") == "now" && short("2026-10-12T17:48:00+0000") == "12 min", "short: now, minutes")
check(short("2026-10-12T17:00:00+0000") == "1 h" && short("2026-10-12T12:01:00+0000") == "5 h", "short: hours under 6")
check(short("2026-10-12T12:00:00+0000") == "12:00" && short("2026-10-11T09:00:00+0000") == "09:00", "short: clock after 6 h")
check(short("2026-11-01T09:00:00+0000") == "now" && short("garbage") == "", "short: future is now, bad stamp empty")
check(day("2026-10-12T00:05:00+0000") == "Today" && day("2026-10-11T23:59:00+0000") == "Yesterday", "day: today, yesterday")
check(day("2026-10-10T09:00:00+0000") == "Saturday 10 October" && day("2026-11-01T09:00:00+0000") == "Today" && day("garbage") == "", "day: date, future, bad stamp")
check(HistoryStore.date("2026-10-12T18:00:00+0000") == noon && HistoryStore.date("garbage") == nil, "stamp parse")

// First line, words (left pane rows, meta line).
check(HistoryStore.firstLine("\n\n  hello world \nsecond") == "hello world", "first non-empty line, trimmed")
check(HistoryStore.firstLine(String(repeating: "a", count: 5000)).count == 200 && HistoryStore.firstLine("") == "", "first line capped at 200")
check(HistoryStore.wordCount("Three things:\n\u{2022} reply to Karim\n- book the train") == 8, "words: list markers aside")
check(HistoryStore.wordCount("السلام عليكم، هل") == 3 && HistoryStore.wordCount("") == 0, "words: Arabic, empty")
check(HistoryStore.wordsLabel(1) == "1 word" && HistoryStore.wordsLabel(31) == "31 words", "words label")

// --- Config (xhisperrc, parsed like xhisper.sh) ---
let rc = "# history-size : 5\nhistory-size : 50 # mine\ntyping-wpm : \"60\"\nstats : false\nhistory-size : 30\nbroken line\n"
check(Config.int("history-size", default: 20, in: rc) == 30, "config: last match wins, commented line skipped")
check(Config.value("history-size", in: "history-size : 50 # mine") == "50" && Config.value("language", in: "language : \"\"") == "", "config: trailing comment dropped, empty quoted value")
check(Config.int("typing-wpm", default: 40, in: rc) == 60, "config: quoted value")
check(Config.int("max-recording-seconds", default: 300, in: rc) == 300, "config: absent key")
check(Config.int("typing-wpm", default: 40, in: "typing-wpm : fast") == 40, "config: not a number")
check(Config.bool("stats", default: true, in: rc) == false && Config.bool("stats", default: true, in: "") == true, "config: bool")
check(Config.path(env: ["XDG_CONFIG_HOME": "/c"]) == "/c/xhisper/xhisperrc", "config path")
check(Config.path(env: ["XDG_CONFIG_HOME": ""]).hasSuffix("/.config/xhisper/xhisperrc"), "config path: empty XDG_CONFIG_HOME is unset")
check(Config.value("start-sound", in: "start-sound : \"/a b/c #1.aiff\" # x") == "/a b/c #1.aiff" && Config.value("x", in: "x : a#b") == "a#b",
      "config: quoted # kept, # without a space before it kept")
check(Config.value("stt-url", in: "  stt-url  :  https://h:8080/v1  ") == "https://h:8080/v1", "config: key and value trimmed, colons in the value kept")
check(Config.int("typing-wpm", default: 40, in: "typing-wpm :") == 40, "config: empty value")
// stats: on when absent, empty or true, off for anything else (xhisper.sh, xhisper-learn).
check(Config.enabled("stats", in: "") && Config.enabled("stats", in: "stats :") && Config.enabled("stats", in: "stats : true")
      && !Config.enabled("stats", in: "stats : false") && !Config.enabled("stats", in: "stats : yes"), "config: stats switch rule")
check(Config.load("/nonexistent/xhisperrc") == "", "config: unreadable file is empty")
// history-size as xhisper.sh uses it: 20 when absent, else the number, anything else 0 (off).
check(Config.historySize(in: "") == 20 && Config.historySize(in: rc) == 30, "history-size: default 20, set value")
check(Config.historySize(in: "history-size : 0") == 0 && Config.historySize(in: "history-size : lots") == 0 && Config.historySize(in: "history-size :") == 0, "history-size: 0, not a number, empty")
// typing-wpm (Stats sub line): a positive whole number, anything else 40.
check(Config.typingWPM(in: "") == 40 && Config.typingWPM(in: rc) == 60 && Config.typingWPM(in: "typing-wpm : 75") == 75, "typing-wpm: default 40, set value")
check(Config.typingWPM(in: "typing-wpm : 0") == 40 && Config.typingWPM(in: "typing-wpm : -5") == 40 && Config.typingWPM(in: "typing-wpm : fast") == 40
      && Config.typingWPM(in: "typing-wpm :") == 40 && Config.typingWPM(in: "typing-wpm : 50.5") == 40, "typing-wpm: not a positive whole number is 40")

// List display lines (design A9 section 8, "Lists").
func lines(_ t: String) -> [String] { HistoryStore.displayLines(t).map { ($0.bullet ?? "~") + "|" + $0.text } }
check(lines("hello world") == ["~|hello world"], "plain line has no bullet")
check(lines("- one\n* two\n\u{2022} three") == ["\u{2022}|one", "\u{2022}|two", "\u{2022}|three"], "dash, star and bullet markers")
check(lines("1. first\n2. second\n10. tenth") == ["1.|first", "2.|second", "10.|tenth"], "numbered lines keep their number")
check(lines("-nope\n*also\n1.no space\n2024 was good") == ["~|-nope", "~|*also", "~|1.no space", "~|2024 was good"], "markers without a space stay plain")
check(lines("intro:\n- a\n- b\noutro") == ["~|intro:", "\u{2022}|a", "\u{2022}|b", "~|outro"], "mixed lines")
check(lines("a\n\nb") == ["~|a", "~|", "~|b"], "blank lines are kept")
check(lines("- ") == ["\u{2022}|"], "empty bullet item")
check(lines("  - indented") == ["~|  - indented"], "indented marker stays plain")
check(HistoryStore.displayLines("").count == 1, "empty text is one empty line")
check(HistoryStore.defaultPath(env: ["XHISPER_HISTORY_FILE": "/x/h.jsonl"]) == "/x/h.jsonl", "history path from env")
check(HistoryStore.defaultPath(env: ["XDG_STATE_HOME": "/s"]) == "/s/xhisper/history.jsonl", "history path from XDG_STATE_HOME")
let hist = NSTemporaryDirectory() + "xhisper-selftest-\(getpid()).jsonl"
check(HistoryStore.load(hist).isEmpty, "missing history file is empty")
let lines = ["{\"time\":\"t1\",\"text\":\"first one\"}", "not json", "{\"time\":\"t2\",\"text\":\"\"}", "{\"time\":\"t3\",\"text\":\"third\"}", ""]
try? lines.joined(separator: "\n").write(toFile: hist, atomically: true, encoding: .utf8)
let loaded = HistoryStore.load(hist)
check(loaded == [HistoryEntry(time: "t3", text: "third"), HistoryEntry(time: "t1", text: "first one")], "load: newest first, bad lines skipped")
check(HistoryStore.update(hist, entry: loaded[1], newText: "fixed \"quoted\" é/x"), "update an entry")
let after = (try? String(contentsOfFile: hist, encoding: .utf8)) ?? ""
check(after.contains("not json\n"), "other lines kept verbatim")
check(HistoryStore.load(hist).last == HistoryEntry(time: "t1", text: "fixed \"quoted\" é/x"), "updated text round-trips")
var hs = stat(); stat(hist, &hs)
check((hs.st_mode & 0o777) == 0o600, "history stays 0600")
check(!FileManager.default.fileExists(atPath: hist + ".tmp"), "no temp file left")
check(!HistoryStore.update(hist, entry: HistoryEntry(time: "nope", text: "x"), newText: "y"), "unknown entry not updated")
try? FileManager.default.removeItem(atPath: hist)
// The app (bundle id) xhisper.sh writes after time and text, only when known.
check(HistoryStore.parse("{\"time\":\"t1\",\"text\":\"hi\",\"app\":\"com.apple.TextEdit\"}") == HistoryEntry(time: "t1", text: "hi", app: "com.apple.TextEdit"), "history line: app read")
check(HistoryStore.parse("{\"time\":\"t1\",\"text\":\"hi\"}")?.app == "", "old line: no app")
check(HistoryStore.parse("{\"time\":\"t1\",\"text\":\"hi\",\"app\":7}")?.app == "", "app of the wrong type ignored")
check(HistoryStore.encode(HistoryEntry(time: "t1", text: "hi")) == "{\"time\":\"t1\",\"text\":\"hi\"}", "encode without app unchanged")
check(HistoryStore.encode(HistoryEntry(time: "t1", text: "hi", app: "a.b")) == "{\"time\":\"t1\",\"text\":\"hi\",\"app\":\"a.b\"}", "encode keeps app")
check(HistoryEntry(time: "t1", text: "old", app: "a.b").with(text: "new") == HistoryEntry(time: "t1", text: "new", app: "a.b"), "with(text:) keeps time and app")
try? "{\"time\":\"t1\",\"text\":\"old\",\"app\":\"a.b\"}\n".write(toFile: hist, atomically: true, encoding: .utf8)
check(HistoryStore.update(hist, entry: HistoryStore.load(hist)[0], newText: "new"), "update a line with an app")
check(HistoryStore.load(hist).first == HistoryEntry(time: "t1", text: "new", app: "a.b"), "edit keeps the app")
try? FileManager.default.removeItem(atPath: hist)

// --- ComboDetector (Option then Control) ---
var combo = ComboDetector()
check(!combo.flagsChanged(keycode: 58, option: true, control: false, command: false, shift: false), "Option alone: nothing")
check(combo.flagsChanged(keycode: 59, option: true, control: true, command: false, shift: false), "Option then left Control: fire")
check(!combo.flagsChanged(keycode: 62, option: true, control: true, command: false, shift: false), "second Control while held: no refire")
check(!combo.flagsChanged(keycode: 62, option: true, control: true, command: false, shift: false), "right Control up, left still held")
check(!combo.flagsChanged(keycode: 59, option: true, control: false, command: false, shift: false), "Control up: nothing")
check(combo.flagsChanged(keycode: 62, option: true, control: true, command: false, shift: false), "re-armed: right Control fires")
check(!combo.flagsChanged(keycode: 62, option: true, control: false, command: false, shift: false), "release")
var reverse = ComboDetector()
check(!reverse.flagsChanged(keycode: 59, option: false, control: true, command: false, shift: false), "Control first: nothing")
check(!reverse.flagsChanged(keycode: 58, option: true, control: true, command: false, shift: false), "then Option: still nothing")
var withCmd = ComboDetector()
check(!withCmd.flagsChanged(keycode: 59, option: true, control: true, command: true, shift: false), "Command held: nothing")
var withShift = ComboDetector()
check(!withShift.flagsChanged(keycode: 59, option: true, control: true, command: false, shift: true), "Shift held: nothing")
var resync = ComboDetector()
check(resync.flagsChanged(keycode: 59, option: true, control: true, command: false, shift: false), "fire")
check(!resync.flagsChanged(keycode: 58, option: false, control: false, command: false, shift: false), "missed Control-up, all modifiers gone")
check(resync.flagsChanged(keycode: 59, option: true, control: true, command: false, shift: false), "resynced: fires again")
// --- DoubleTap (Option+Control twice opens History) ---
var dt = DoubleTap()
check(!dt.comboFired(at: 10.0, recordingLive: false), "first tap starts a recording")
check(dt.comboFired(at: 10.4, recordingLive: true), "second tap within 0.5 s: History")
check(!dt.comboFired(at: 10.6, recordingLive: false), "third tap: a fresh first tap")
var slow = DoubleTap()
check(!slow.comboFired(at: 10.0, recordingLive: false), "first tap")
check(!slow.comboFired(at: 10.7, recordingLive: true), "second tap after 0.5 s: a normal stop")
var stopThenStart = DoubleTap()
check(!stopThenStart.comboFired(at: 20.0, recordingLive: true), "a tap that stops a recording")
check(!stopThenStart.comboFired(at: 20.3, recordingLive: false), "quick start after a stop records, no History")
// --- isListener (Escape is only swallowed for a live key loop) ---
check(isListener(["/usr/bin/python3", "-"]), "python3 key loop")
check(isListener(["/Applications/Xcode.app/Contents/Developer/Library/Frameworks/Python3.framework/Versions/3.9/Resources/Python.app/Contents/MacOS/Python"]), "system python's real binary")
check(!isListener(["/usr/bin/vim"]), "recycled pid running something else")
check(!isListener([]), "unreadable argv")

// --- escapeAction (Escape only eaten while a key loop is live) ---
let fresh = escapeAction(keyDown: true, autorepeat: false, swallowing: false, listening: true)
check(fresh.swallow && fresh.writeCancel && fresh.swallowingAfter, "fresh press while listening: eat, write cancel")
let rep = escapeAction(keyDown: true, autorepeat: true, swallowing: true, listening: false)
check(rep.swallow && !rep.writeCancel && rep.swallowingAfter, "repeat while swallowing: eat, no second cancel")
let stale = escapeAction(keyDown: true, autorepeat: false, swallowing: true, listening: false)
check(!stale.swallow && !stale.writeCancel && !stale.swallowingAfter, "press not listening after stale flag: pass through")
let idle = escapeAction(keyDown: true, autorepeat: false, swallowing: false, listening: false)
check(!idle.swallow && !idle.writeCancel && !idle.swallowingAfter, "press while idle: pass through")
let strayRepeat = escapeAction(keyDown: true, autorepeat: true, swallowing: false, listening: false)
check(!strayRepeat.swallow && !strayRepeat.writeCancel, "repeat without swallowing: pass through")
let up = escapeAction(keyDown: false, autorepeat: false, swallowing: true, listening: false)
check(up.swallow && !up.writeCancel && !up.swallowingAfter, "key-up while swallowing: eat and clear")
let upIdle = escapeAction(keyDown: false, autorepeat: false, swallowing: false, listening: true)
check(!upIdle.swallow && !upIdle.writeCancel && !upIdle.swallowingAfter, "key-up of a passed press: pass through")

// --- HoldTracker (tap = toggle, hold = push-to-talk) ---
var tap = HoldTracker()
tap.comboFired(at: 10.0, recordingLive: false)
check(!tap.controlChanged(down: false, at: 10.2), "quick tap: recording keeps going (toggle)")
var hold = HoldTracker()
hold.comboFired(at: 10.0, recordingLive: false)
check(!hold.controlChanged(down: true, at: 10.1), "other Control down while held: nothing yet")
check(hold.controlChanged(down: false, at: 11.5), "held 1.5 s then released: stop (push-to-talk)")
check(!hold.controlChanged(down: false, at: 12.0), "a second release does not stop again")
var stopPress = HoldTracker()
stopPress.comboFired(at: 10.0, recordingLive: true)
check(!stopPress.controlChanged(down: false, at: 12.0), "the press that stops a recording is never a hold")
var edge = HoldTracker()
edge.comboFired(at: 10.0, recordingLive: false)
check(edge.controlChanged(down: false, at: 10.0 + HoldTracker.holdSeconds), "exactly the threshold counts as a hold")
var noCombo = HoldTracker()
check(!noCombo.controlChanged(down: false, at: 5.0), "release without a fired combo: nothing")

// --- Curve (design A8 timing curves) ---
func near(_ a: Double, _ b: Double, _ eps: Double = 1e-3) -> Bool { abs(a - b) < eps }
check(Curve.out(0) == 0 && Curve.out(1) == 1 && Curve.in(-1) == 0 && Curve.std(2) == 1, "curves pinned at 0 and 1, clamped outside")
check(near(Curve.linear(0.37), 0.37), "linear curve is the identity")
check(Curve.out(0.25) > 0.6, "out: fast start")
check(Curve.in(0.25) < 0.1, "in: slow start")
check(near(Curve.std(0.5), 0.878), "std at half time = 0.878 (bisection reference)")
check(near(Curve.out(0.25), 0.826), "out at a quarter = 0.826 (bisection reference)")
var monotonic = true
var prevY = 0.0
for i in 1...100 { let y = Curve.out(Double(i) / 100); if y < prevY - 1e-9 { monotonic = false }; prevY = y }
check(monotonic, "out curve never goes backwards")

// --- HistoryLayout (window size, position, edge resize) ---
let screenVisible = CGRect(x: 0, y: 80, width: 1512, height: 862)  // above a Dock
let opened = HistoryLayout.frame(size: HistoryLayout.defaultSize, visible: screenVisible)
check(opened == CGRect(x: 396, y: 135, width: 720, height: 500), "opens centred, bottom 55 above the Dock")
check(HistoryLayout.clamp(CGSize(width: 100, height: 100), visible: screenVisible) == HistoryLayout.minSize, "min size 600x360")
check(HistoryLayout.clamp(CGSize(width: 720, height: 2000), visible: screenVisible).height == 742, "max height = visible - 120")
let small = CGRect(x: 0, y: 0, width: 800, height: 400)
let tall = HistoryLayout.frame(size: HistoryLayout.defaultSize, visible: small)
check(tall.height == 360 && tall.minY == 28, "small screen: the minimum wins, top kept 12 inside")
check(HistoryLayout.defaultSize == CGSize(width: 720, height: 500) && HistoryLayout.minSize == CGSize(width: 600, height: 360), "window sizes")
check(HistoryLayout.restoredSize(nil) == HistoryLayout.defaultSize && HistoryLayout.restoredSize(CGSize(width: 440, height: 520)) == HistoryLayout.defaultSize, "old 440 x 520 opens at the default")
check(HistoryLayout.restoredSize(CGSize(width: 900, height: 340)) == HistoryLayout.defaultSize && HistoryLayout.restoredSize(CGSize(width: 600, height: 360)) == CGSize(width: 600, height: 360), "too low resets, the minimum is kept")
check(HistoryLayout.restoredSize(CGSize(width: 980, height: 640)) == CGSize(width: 980, height: 640), "a larger saved size is kept")
check(PaneLayout.listWidth == 274 && PaneLayout.rowHeight == 34 && PaneLayout.rowFill(selected: true, hovered: true) == 0.09 && PaneLayout.rowFill(selected: false, hovered: true) == 0.04, "pane numbers")
check(PaneLayout.rowFill(selected: true, hovered: false) == 0.09 && PaneLayout.rowFill(selected: false, hovered: false) == 0, "row fill: selected, at rest")
let offset = CGRect(x: -1920, y: 0, width: 1920, height: 1055)
check(HistoryLayout.frame(size: HistoryLayout.defaultSize, visible: offset).midX == -960, "second screen left of the main one")
let win = CGSize(width: 440, height: 520)
check(HistoryLayout.edges(at: CGPoint(x: 2, y: 200), in: win) == .left, "left edge zone")
check(HistoryLayout.edges(at: CGPoint(x: 437, y: 517), in: win) == [.right, .top], "top-right corner")
check(HistoryLayout.edges(at: CGPoint(x: 6, y: 6), in: win) == [], "6 pt inside is content")
check(HistoryLayout.edges(at: CGPoint(x: -1, y: 3), in: win) == [], "outside the window")
check(HistoryLayout.edges(at: CGPoint(x: 15, y: 2), in: win) == [.left, .bottom], "bottom-left corner: along the bottom edge, inside 19")
check(HistoryLayout.edges(at: CGPoint(x: 2, y: 15), in: win) == [.left, .bottom], "bottom-left corner: along the left edge, inside 19")
check(HistoryLayout.edges(at: CGPoint(x: 437, y: 505), in: win) == [.right, .top], "top-right corner: L arm on the right edge")
check(HistoryLayout.edges(at: CGPoint(x: 425, y: 2), in: win) == [.right, .bottom], "bottom-right corner: L arm on the bottom edge")
check(HistoryLayout.edges(at: CGPoint(x: 2, y: 20), in: win) == .left, "past 19 along the edge: plain left")
check(HistoryLayout.edges(at: CGPoint(x: 25, y: 518), in: win) == .top, "past 19 along the top: plain top")
check(HistoryLayout.edges(at: CGPoint(x: 15, y: 15), in: win) == [], "inside the L (6 deep) is content")
let start = CGRect(x: 396, y: 135, width: 720, height: 500)
check(HistoryLayout.resize(start, edges: .right, dx: 30, dy: 99, visible: screenVisible) == CGRect(x: 396, y: 135, width: 750, height: 500), "right edge widens, height kept")
check(HistoryLayout.resize(start, edges: .left, dx: 200, dy: 0, visible: screenVisible) == CGRect(x: 516, y: 135, width: 600, height: 500), "left edge stops at min, right edge fixed")
check(HistoryLayout.resize(start, edges: .bottom, dx: 0, dy: -50, visible: screenVisible) == CGRect(x: 396, y: 85, width: 720, height: 550), "bottom edge grows down, top fixed")
check(HistoryLayout.resize(start, edges: .top, dx: 0, dy: 1000, visible: screenVisible).height == 742, "top edge stops at max height")

// --- History list moves (↑/↓) ---
check(HistoryLayout.moveTarget(0, by: -1, count: 5) == 0, "up from the newest stays")
check(HistoryLayout.moveTarget(0, by: 1, count: 5) == 1, "down moves to the next row")
check(HistoryLayout.moveTarget(4, by: 1, count: 5) == 4, "down from the last stays")
check(HistoryLayout.moveTarget(3, by: 0, count: 0) == 0, "no rows: target 0")
check(HistoryLayout.moveTarget(7, by: -1, count: 3) == 2, "target past the end is pulled back")
// Live arrival, learned-word highlight (A7, A4)
let ea = HistoryEntry(time: "t1", text: "a"), eb = HistoryEntry(time: "t2", text: "b"), ec = HistoryEntry(time: "t3", text: "c")
let ed = HistoryEntry(time: "t4", text: "d"), ee = HistoryEntry(time: "t5", text: "e")
check(HistoryLayout.arrival(shown: [ec, eb, ea], file: [ec, eb, ea]) == .same, "arrival: unchanged file")
check(HistoryLayout.arrival(shown: [ec, eb, ea], file: [ed, ec, eb, ea]) == .insert(count: 1, keep: 3), "arrival: one new on top")
check(HistoryLayout.arrival(shown: [ec, eb, ea], file: [ee, ed, ec, eb, ea]) == .insert(count: 2, keep: 3), "arrival: two new on top")
check(HistoryLayout.arrival(shown: [ec, eb, ea], file: [ed, ec, eb]) == .insert(count: 1, keep: 2), "arrival: new on top, oldest trimmed")
check(HistoryLayout.arrival(shown: [ec, eb, ea], file: [ec, eb]) == .insert(count: 0, keep: 2), "arrival: trimmed only")
check(HistoryLayout.arrival(shown: [ec, eb, ea], file: [ec, HistoryEntry(time: "t2", text: "B"), ea]) == .rebuild,
      "arrival: an entry edited elsewhere rebuilds")
check(HistoryLayout.arrival(shown: [ec, eb, ea], file: [ee, ed]) == .rebuild, "arrival: nothing shown survives: rebuild")
check(HistoryLayout.arrival(shown: [], file: [ea]) == .rebuild, "arrival: from the empty state: rebuild")
check(HistoryLayout.arrival(shown: [ea], file: []) == .rebuild, "arrival: file cleared: rebuild")
check(HistoryLayout.arrival(shown: [eb, ea], file: [ea, eb]) == .rebuild, "arrival: reordered: rebuild")
check(HistoryLayout.targetAfterArrival(0, inserted: 2, keep: 5) == 0, "target on the newest follows the new newest")
check(HistoryLayout.targetAfterArrival(3, inserted: 2, keep: 5) == 5, "moved target stays on its entry")
check(HistoryLayout.targetAfterArrival(4, inserted: 1, keep: 4) == 0, "moved target dropped: back to the newest")
check(HistoryLayout.targetAfterArrival(0, inserted: 1, keep: 5, pinned: true) == 1, "edit just closed on the newest: the target stays on it")
check(HistoryLayout.targetAfterArrival(4, inserted: 1, keep: 4, pinned: true) == 0, "pinned but trimmed away: the newest")
check(HistoryLayout.newChipLabel(1) == "1 new" && HistoryLayout.newChipLabel(3) == "3 new", "new chip label")
check(HistoryLayout.arrivalMotion(tabVisible: true, scrolled: false) == (true, false), "arrival at the top: animated")
check(HistoryLayout.arrivalMotion(tabVisible: true, scrolled: true) == (false, true), "arrival while scrolled: chip, no motion")
check(HistoryLayout.arrivalMotion(tabVisible: false, scrolled: true) == (false, false), "arrival behind the other tab: silent")
// Two panes: list items, selection after a rebuild, footer (spec "History tab").
func e(_ t: String, _ x: String) -> HistoryEntry { HistoryEntry(time: t, text: x) }
let listed = [e("2026-10-12T17:59:00+0000", "a"), e("2026-10-12T09:00:00+0000", "b"), e("garbage", "c"),
              e("2026-10-11T23:59:00+0000", "d"), e("2026-10-10T09:00:00+0000", "e")]
check(HistoryLayout.listItems(listed, now: noon, calendar: utc) == [.day("Today"), .entry(0), .entry(1), .entry(2), .day("Yesterday"), .entry(3), .day("Saturday 10 October"), .entry(4)], "list: day groups, unreadable stamp joins the group above")
check(HistoryLayout.listItems([], now: noon, calendar: utc).isEmpty, "list: empty")
check(HistoryLayout.listItems([e("garbage", "x"), listed[0]], now: noon, calendar: utc) == [.entry(0), .day("Today"), .entry(1)], "list: an unreadable first stamp has no group to join")
check(HistoryLayout.listItems([e("2026-11-01T09:00:00+0000", "f"), listed[0]], now: noon, calendar: utc) == [.day("Today"), .entry(0), .entry(1)], "list: a future stamp groups with today")
// An arrival inserts only the new rows: what stays, and where the new labels and rows go.
let shownItems: [HistoryLayout.ListItem] = [.day("Today"), .entry(0), .entry(1), .day("Yesterday"), .entry(2)]
check(HistoryLayout.keptPositions(shownItems, keep: 3) == [0, 1, 2, 3, 4], "arrival keeps every shown row")
check(HistoryLayout.keptPositions(shownItems, keep: 2) == [0, 1, 2], "trimmed: the last row and its emptied label go")
check(HistoryLayout.keptPositions(shownItems, keep: 1) == [0, 1], "trimmed: only the first row stays")
check(HistoryLayout.keptPositions([.entry(0), .day("Today"), .entry(1)], keep: 1) == [0], "a row without a label stays alone")
check(HistoryLayout.arrivalSplice(kept: [.day("Today"), .entry(1), .entry(2), .day("Yesterday"), .entry(3)],
                                  next: [.day("Today"), .entry(0), .entry(1), .entry(2), .day("Yesterday"), .entry(3)], count: 1)
      == HistoryLayout.Splice(insert: [.entry(0)], at: 1), "arrival joins today's group: row under the shown label")
check(HistoryLayout.arrivalSplice(kept: [.day("Yesterday"), .entry(2)],
                                  next: [.day("Today"), .entry(0), .entry(1), .day("Yesterday"), .entry(2)], count: 2)
      == HistoryLayout.Splice(insert: [.day("Today"), .entry(0), .entry(1)], at: 0), "arrival with no Today yet: label comes with the rows")
check(HistoryLayout.arrivalSplice(kept: [.day("Today"), .entry(0)], next: [.day("Today"), .entry(0)], count: 0)
      == HistoryLayout.Splice(insert: [], at: 0), "trim only: nothing to insert")
check(HistoryLayout.arrivalSplice(kept: [.day("Today"), .entry(1)], next: [.day("Today"), .entry(0), .day("Yesterday"), .entry(1)], count: 1) == nil,
      "day changed meanwhile: rebuild")
check(HistoryLayout.arrivalSplice(kept: [.entry(1)], next: [.day("Today"), .entry(0)], count: 1) == nil, "rows do not line up: rebuild")
check(HistoryLayout.selectionAfterRebuild(selected: listed[3], wasIndex: 3, file: [e("new", "n")] + listed) == 4, "selection follows its entry")
check(HistoryLayout.selectionAfterRebuild(selected: listed[0], wasIndex: 0, file: [e("new", "n")] + listed) == 0, "selection on the newest goes to the new newest")
check(HistoryLayout.selectionAfterRebuild(selected: listed[4], wasIndex: 4, file: Array(listed.prefix(2))) == 0, "trimmed entry: newest")
check(HistoryLayout.selectionAfterRebuild(selected: nil, wasIndex: 0, file: []) == 0, "empty file")
// B2: an edit just closed on the entry (arrival held during it): the selection stays on the edited entry.
check(HistoryLayout.selectionAfterRebuild(selected: listed[0], wasIndex: 0, file: [e("new", "n")] + listed, pinned: true) == 1, "pinned: the edited newest stays selected")
let savedEdit = listed[0].with(text: "a, edited")
check(HistoryLayout.selectionAfterRebuild(selected: savedEdit, wasIndex: 0, file: [e("new", "n"), savedEdit] + listed.dropFirst(), pinned: true) == 1,
      "pinned: found by its saved text")
check(HistoryLayout.selectionAfterRebuild(selected: listed[2], wasIndex: 2, file: [e("new", "n")], pinned: true) == 0, "pinned but gone: newest")
check(HistoryLayout.keptLabel(count: 8, size: 20) == "8 of 20 kept" && HistoryLayout.keptLabel(count: 25, size: 20) == "25 kept" && HistoryLayout.keptLabel(count: 5, size: 0) == "History is off", "footer right text")
check(HistoryLayout.keptLabel(count: 20, size: 20) == "20 of 20 kept", "footer: full history")
check(HistoryLayout.keptLabel(count: 3, size: -1) == "History is off", "footer: a negative history-size is off too")
check(HistoryLayout.emptyBody(size: 20) == "Hold your dictation hotkey and speak. Your last 20 dictations will show up here.", "empty state: history-size in its copy")
check(HistoryLayout.emptyBody(size: 1) == "Hold your dictation hotkey and speak. Your last dictation will show up here.", "empty state: one kept")
check(HistoryLayout.emptyBody(size: 0) == "History is off (history-size : 0 in xhisperrc).", "empty state: history off")
// App name when the app has none to give (uninstalled): the last part of its id.
check(HistoryStore.fallbackAppName("com.example.gone") == "gone" && HistoryStore.fallbackAppName("Terminal") == "Terminal", "fallback app name: last part of the id")
check(HistoryStore.fallbackAppName("org.foo.") == "foo" && HistoryStore.fallbackAppName("") == "", "fallback app name: trailing dot, empty id")
func hints(_ h: [(key: String, label: String)]) -> [String] { h.map { $0.key + " " + $0.label } }
// Tabs (spec "Window"): History | Stats, Tab flips, a raise switches to what was asked.
check(TabLogic.initial(args: ["--stats"]) == .stats && TabLogic.initial(args: []) == .history, "opens on History unless --stats")
check(TabLogic.initial(args: ["--snapshot", "/tmp/a.png", "--stats"]) == .stats, "--stats anywhere in the args")
check(TabLogic.afterTabKey(.history, editing: false) == .stats && TabLogic.afterTabKey(.stats, editing: false) == .history, "Tab flips")
check(TabLogic.afterTabKey(.history, editing: true) == .history, "Tab does not flip under an edit")
check(TabLogic.afterRaise(.history, asked: .stats, editing: false) == .stats && TabLogic.afterRaise(.stats, asked: .history, editing: false) == .history, "a raise switches to what was asked")
check(TabLogic.afterRaise(.history, asked: .stats, editing: true) == .history, "a raise never switches under an edit")
check(TabLogic.afterRaise(.stats, asked: .stats, editing: false) == .stats, "a raise on the shown tab stays")
check(hints(HistoryLayout.footerHints(tab: .history, editing: false, empty: false, pasteTarget: true)) == ["↑↓ Move", "↩ Paste", "⇥ Stats", "esc Close"], "footer: history tab")
check(hints(HistoryLayout.footerHints(tab: .history, editing: false, empty: false, pasteTarget: false)) == ["↑↓ Move", "↩ Copy", "⇥ Stats", "esc Close"], "footer: no paste target")
check(hints(HistoryLayout.footerHints(tab: .history, editing: false, empty: true, pasteTarget: true)) == ["⇥ Stats", "esc Close"], "footer: empty history")
check(hints(HistoryLayout.footerHints(tab: .history, editing: true, empty: false, pasteTarget: true)) == ["↩ Save", "⇧↩ New line", "esc Cancel"], "footer: editing")
check(hints(HistoryLayout.footerHints(tab: .stats, editing: false, empty: false, pasteTarget: true)) == ["⇥ History", "esc Close"], "footer: stats tab")
check(hints(HistoryLayout.footerHints(tab: .stats, editing: false, empty: true, pasteTarget: false)) == ["⇥ History", "esc Close"], "footer: stats tab, empty history")
check(HistoryLayout.footerText(tab: .stats, count: 8, size: 20) == "Counts only, never your text" && HistoryLayout.footerText(tab: .history, count: 8, size: 20) == "8 of 20 kept", "footer right text per tab")
check(HistoryLayout.footerText(tab: .history, count: 3, size: 0) == "History is off", "footer right text: history off")
// Right pane actions: rebuilt for a new paste app, or to drop a Copied morph when another entry shows.
check(HistoryLayout.rebuildActions(empty: true, pasteChanged: false, entryChanged: false, copiedShowing: false), "actions: built the first time")
check(HistoryLayout.rebuildActions(empty: false, pasteChanged: true, entryChanged: false, copiedShowing: false), "actions: paste app changed")
check(HistoryLayout.rebuildActions(empty: false, pasteChanged: false, entryChanged: true, copiedShowing: true), "actions: Copied does not follow to another entry")
check(!HistoryLayout.rebuildActions(empty: false, pasteChanged: false, entryChanged: false, copiedShowing: true), "actions: same entry keeps its Copied morph")
check(!HistoryLayout.rebuildActions(empty: false, pasteChanged: false, entryChanged: true, copiedShowing: false), "actions: another entry, nothing running: buttons kept")
// The editor types no tab, whichever way it is asked for (⌥Tab included).
check(["insertTab:", "insertBacktab:", "insertTabIgnoringFieldEditor:"].allSatisfy(HistoryLayout.editorIgnoredCommands.contains)
      && !HistoryLayout.editorIgnoredCommands.contains("insertNewline:"), "editor: no tab character, newlines still handled")
// `history --snapshot FILE [--now STAMP]`: never without FILE, never from the real history.
let snapEnv = ["XHISPER_HISTORY_FILE": "/tmp/fixture.jsonl"]
check(HistoryLayout.snapshotRequest(["--toggle"], env: snapEnv) == nil, "snapshot: not asked")
check(HistoryLayout.snapshotRequest(["--snapshot"], env: snapEnv) == .usage, "snapshot: no FILE is usage")
check(HistoryLayout.snapshotRequest(["--snapshot", "--now", "2026-12-11T10:00:00+0100"], env: snapEnv) == .usage, "snapshot: a flag is no FILE")
check(HistoryLayout.snapshotRequest(["--snapshot", "/tmp/a.png"], env: [:]) == .usage
      && HistoryLayout.snapshotRequest(["--snapshot", "/tmp/a.png"], env: ["XHISPER_HISTORY_FILE": ""]) == .usage,
      "snapshot: refused without XHISPER_HISTORY_FILE (never the real dictations)")
check(HistoryLayout.snapshotRequest(["--snapshot", "/tmp/a.png"], env: snapEnv) == .run(file: "/tmp/a.png", now: nil), "snapshot: FILE")
check(HistoryLayout.snapshotRequest(["--snapshot", "/tmp/a.png", "--now", "2026-12-11T10:00:00+0100"], env: snapEnv)
      == .run(file: "/tmp/a.png", now: HistoryStore.date("2026-12-11T10:00:00+0100")), "snapshot: FILE and --now")
check(HistoryLayout.snapshotRequest(["--snapshot", "/tmp/a.png", "--now", "bogus"], env: snapEnv) == .usage
      && HistoryLayout.snapshotRequest(["--snapshot", "/tmp/a.png", "--now"], env: snapEnv) == .usage, "snapshot: bad or missing --now")
// A Stats snapshot never reads the real stats either (M19).
check(HistoryLayout.snapshotRequest(["--snapshot", "/tmp/a.png", "--stats"], env: snapEnv) == .usage
      && HistoryLayout.snapshotRequest(["--snapshot", "/tmp/a.png", "--stats"], env: snapEnv.merging(["XHISPER_STATS_FILE": ""]) { $1 }) == .usage,
      "snapshot: --stats refused without XHISPER_STATS_FILE")
check(HistoryLayout.snapshotRequest(["--snapshot", "/tmp/a.png", "--stats"], env: snapEnv.merging(["XHISPER_STATS_FILE": "/tmp/s.jsonl"]) { $1 })
      == .run(file: "/tmp/a.png", now: nil), "snapshot: --stats with both fixtures")
// `--range 7|30|all` picks the Stats range of a snapshot; 30 days without it.
check(TabLogic.range(args: ["--snapshot", "/tmp/a.png", "--range", "7"]) == .week && TabLogic.range(args: ["--range", "all"]) == .all
      && TabLogic.range(args: ["--range", "30"]) == .month && TabLogic.range(args: ["--stats"]) == .month, "snapshot: --range")
check(HistoryLayout.snapshotRequest(["--snapshot", "/tmp/a.png", "--range", "90"], env: snapEnv) == .usage
      && HistoryLayout.snapshotRequest(["--snapshot", "/tmp/a.png", "--range"], env: snapEnv) == .usage, "snapshot: bad or missing --range")
check(HistoryLayout.snapshotRequest(["--snapshot", "/tmp/a.png", "--range", "all"], env: snapEnv) == .run(file: "/tmp/a.png", now: nil), "snapshot: --range all")
check(HistoryLayout.toastHold(.saved) == 1.8 && HistoryLayout.toastHold(.learned) == 3.5
      && HistoryLayout.toastHold(.failed) == 6 && HistoryLayout.toastHold(.unlearned) == 1.8, "toast holds")
let hlText = "Kubernetes and kubernetes, Kubernetes-ready; notKubernetes Kubernetes2 Kubernetes."
check(HistoryLayout.wordRanges(["Kubernetes"], in: hlText).map { $0.location } == [0, 27, 71],
      "learned word: whole-word, case-sensitive matches")
check(HistoryLayout.wordRanges(["Sara", "Sara", ""], in: "Sara met Sara").count == 2, "learned word: duplicates and empty ignored")
check(HistoryLayout.wordRanges(["café"], in: "\u{1F44B} café!") == [NSRange(location: 3, length: 4)], "learned word: UTF-16 offsets after an emoji")
check(HistoryStore.isRightToLeft("سأرسل لك التقرير"), "Arabic reads right to left")
check(HistoryStore.isRightToLeft("שלום"), "Hebrew reads right to left")
check(!HistoryStore.isRightToLeft("Thanks, that works"), "English reads left to right")
check(HistoryStore.isRightToLeft("12. \u{2022} سأرسل"), "digits and bullets are weak: first strong is Arabic")
check(!HistoryStore.isRightToLeft("OK سأرسل"), "first strong character decides (Latin)")
check(!HistoryStore.isRightToLeft("123 ..."), "no strong character: left to right")

// --- Pipeline (History window vs a running dictation) ---
check(Pipeline.parse("4242 1791800000\n")! == (4242, 1791800000) && Pipeline.parse("17")! == (17, nil)
      && Pipeline.parse("") == nil && Pipeline.parse("x 1") == nil, "xhisper.pid parse")
let xargv = ["/bin/bash", "/usr/local/bin/xhisper", "--toggle"]
check(Pipeline.isLive(alive: true, argv: xargv, epoch: 1000, now: 1010), "a running xhisper is live")
check(!Pipeline.isLive(alive: false, argv: xargv, epoch: 1000, now: 1010), "a dead pid is not")
check(!Pipeline.isLive(alive: true, argv: ["/usr/bin/vim"], epoch: 1000, now: 1010), "a reused pid is not")
check(!Pipeline.isLive(alive: true, argv: [], epoch: nil, now: 0), "unreadable argv is not")
check(!Pipeline.isLive(alive: true, argv: xargv, epoch: 1000, now: 1000 + Pipeline.maxAge), "a wedged one is not")
check(Pipeline.isLive(alive: true, argv: xargv, epoch: nil, now: 0), "no epoch: alive decides")
try? "99999 1\n".write(toFile: Runtime.path("xhisper.pid"), atomically: true, encoding: .utf8)
check(Pipeline.current() == nil, "stale xhisper.pid: no pipeline")
check(Pipeline.current(Runtime.path("missing.pid")) == nil, "no xhisper.pid: no pipeline")
check(Pipeline.change(was: nil, now: 5) == .started && Pipeline.change(was: 5, now: 6) == .started,
      "a new pid is a new dictation")
check(Pipeline.change(was: 5, now: nil) == .finished, "pid gone: pipeline finished")
check(Pipeline.change(was: 5, now: 5) == .none && Pipeline.change(was: nil, now: nil) == .none, "no change")

// --- PillLayout / PillMotion (design B1 / B2, points) ---
check(PillLayout.barBlockWidth == 116, "bar block: 17 x 4 with gaps of 3 = 116")
check(PillLayout.barX(0) == 16 && PillLayout.barX(16) == 128, "bars start at the 16 pt padding")
check(PillLayout.labelX == 144, "label 12 after the bars")
let pillChip = PillLayout.chipRect(pillWidth: 310, chipWidth: PillLayout.chipWidth(labelWidth: 39.4))
check(pillChip == CGRect(x: 243, y: 7, width: 60, height: 24), "chip: padding 10, 24 tall, inset 7 (radius 12 concentric)")
check(PillLayout.hitRect(pillWidth: 310, chip: pillChip) == CGRect(x: 237, y: 0, width: 73, height: 38),
      "hit area: full height, 6 left of the chip to the pill's end")
check(PillLayout.learnedWidth(check: 12, text: 20, chipWidth: nil) == 200, "learned pill: at least 200 wide")
check(PillLayout.learnedWidth(check: 12, text: 120, chipWidth: 62) == 14 + 12 + 8 + 120 + 14 + 62 + 7, "learned pill hugs check, text and chip")
check(PillLayout.barAlpha("recording") == 1 && PillLayout.barAlpha("transcribing") == 0.55 && PillLayout.barAlpha("editing") == 0.55
      && PillLayout.barAlpha("silent") == 0.35 && PillLayout.barAlpha("cancelled") == 0.30 && PillLayout.barAlpha("error") == 1,
      "bar group opacity per state")
check(PillLayout.labelAlpha("cancelled") == 0.62 && PillLayout.labelAlpha("recording") == 0.9, "label 0.9, Cancelled 0.62")
check(PillLayout.closeDelay(state: "silent", timeoutMs: 0) == 2.4 && PillLayout.closeDelay(state: "error", timeoutMs: 0) == 2.4
      && PillLayout.closeDelay(state: "cancelled", timeoutMs: 0) == 0.9 && PillLayout.closeDelay(state: "learned", timeoutMs: 0) == 3,
      "design holds without --timeout")
check(PillLayout.closeDelay(state: "silent", timeoutMs: 3500) == 3.18, "a caller's timeout includes the 320 ms exit")
check(PillLayout.closeDelay(state: "cancelled", timeoutMs: 200) == 0.1, "a tiny timeout still shows the pill a moment")
check(PillLayout.closeDelay(state: "recording", timeoutMs: 0) == nil && PillLayout.closeDelay(state: "transcribing", timeoutMs: 0) == nil,
      "dictation pills stay until told")
check(PillLayout.accepts(from: "recording", to: "cancelled") && PillLayout.accepts(from: "transcribing", to: "error")
      && PillLayout.accepts(from: "editing", to: "done"), "dictation pills take their own later stages")
check(!PillLayout.accepts(from: "learned", to: "transcribing") && !PillLayout.accepts(from: "silent", to: "error")
      && !PillLayout.accepts(from: "recording", to: "learned"), "other pills are not updated in place")
check(PillMotion.entry(0, reduceMotion: false) == (60, 0) && PillMotion.entry(0.36, reduceMotion: false) == (0, 1),
      "entry: 60 below and clear, to rest")
check(PillMotion.entry(0.24, reduceMotion: false).alpha == 1 && PillMotion.entry(0.24, reduceMotion: false).offset > 0,
      "entry fade (240) ends before the slide (360)")
check(PillMotion.entry(0, reduceMotion: true).offset == 0, "Reduce Motion: no slide in")
let exitEnd = PillMotion.exit(0.32, from: (0, 1), reduceMotion: false)
check(exitEnd.offset == 16 && exitEnd.alpha == 0, "exit: 16 down and out in 320")
check(PillMotion.exit(0.32, from: (30, 0.5), reduceMotion: false) == (46, 0), "exit starts from a pill still arriving")
check(PillMotion.exit(0.32, from: (0, 1), reduceMotion: true).offset == 0, "Reduce Motion: exit fades in place")
check(PillMotion.launch(0.28, from: (0, 1), reduceMotion: false) == (-24, 0), "History click: 24 up and out in 280")
check(PillMotion.dotAlpha(0, 0) == 0.25 && near(Double(PillMotion.dotAlpha(0, 0.6)), 1), "dot pulse 0.25 -> 1 over half of 1.2 s")
check(near(Double(PillMotion.dotAlpha(1, 0.8)), 1) && near(Double(PillMotion.dotAlpha(2, 1.0)), 1), "each dot 200 ms behind the last")
check(near(Double(PillMotion.dotAlpha(0, 1.2)), 0.25), "dot period 1.2 s")
var waveLo: CGFloat = 99, waveHi: CGFloat = 0
for i in 0..<17 { for k in 0..<160 { let h = PillMotion.slowWave(i, Double(k) / 100); waveLo = min(waveLo, h); waveHi = max(waveHi, h) } }
check(waveLo >= 8 - 1e-9 && waveHi <= 16 + 1e-9 && waveHi - waveLo > 7.9, "slow wave spans 8...16")
check(near(Double(PillMotion.slowWave(3, 0.25)), Double(PillMotion.slowWave(3, 1.85))), "slow wave period 1.6 s")
check((0..<17).map { PillMotion.ridge($0) } == [4, 5, 6, 7, 8, 7, 6, 5, 4, 5, 6, 7, 8, 7, 6, 5, 4], "Failed ridge 4...8 (mockup)")
check(PillMotion.stillHeight("silent", 5) == 3 && PillMotion.stillHeight("cancelled", 5) == 4 && PillMotion.stillHeight("recording", 5) == nil,
      "No sound flat at 3, Cancelled dots of 4")
check(PillMotion.liveHeight(level: 0, bar: 0) == 4 && PillMotion.liveHeight(level: 1, bar: 8) <= 24
      && PillMotion.liveHeight(level: 1, bar: 8) > PillMotion.liveHeight(level: 1, bar: 0), "live bars 4...24, centre taller")
check((0..<17).allSatisfy { i in (0..<50).allSatisfy { k in
    let h = PillMotion.idleHeight(i, Double(k) / 10); return h >= 4 && h <= 24 } }, "idle bars stay in 4...24")
let tw = PillTween(from: 1, to: 0.55, start: 10, duration: 0.24)
check(tw.value(at: 10) == 1 && tw.value(at: 10.24) == 0.55 && tw.value(at: 99) == 0.55, "tween runs on the clock, clamped")
check(near(tw.retarget(0.35, at: 10.12, duration: 0.24).from, tw.value(at: 10.12)), "retarget starts where the tween is")
check(PillTween(0.3).value(at: 0) == 0.3, "a still value")
check(PillHandoff.encode(state: "silent", timeoutMs: 3500) == "silent 3500" && PillHandoff.encode(state: "done", timeoutMs: 0) == "done",
      "hand-off message")
check(PillHandoff.decode("silent 3500")! == ("silent", 3500) && PillHandoff.decode("editing\n")! == ("editing", 0)
      && PillHandoff.decode("") == nil, "hand-off parse")
check(PillHandoff.accepted(PillHandoff.ack(state: "error", accepted: true), for: "error") == true
      && PillHandoff.accepted(PillHandoff.ack(state: "error", accepted: false), for: "error") == false
      && PillHandoff.accepted(PillHandoff.ack(state: "silent", accepted: true), for: "error") == nil, "ack is per state")
check(splitNotice("Learned: Kubernetes") == ("Learned", ["Kubernetes"]) && splitNotice("Learned: a, b").words == ["a", "b"]
      && splitNotice("Could not unlearn") == ("Could not unlearn", []), "learned notice: prefix and words")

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
let leavingPose: PillMotion.Pose = (0, 1)
check(!PillPhase.shown.isLeaving && PillPhase.sinking.isLeaving && PillPhase.closing(leavingPose).isLeaving
      && PillPhase.launching(leavingPose).isLeaving, "sinking, closing and launching are leaving: no hand-off, no new close")
check(PillPhase.shown.chipLive && PillPhase.sinking.chipLive && !PillPhase.closing(leavingPose).chipLive
      && !PillPhase.launching(leavingPose).chipLive, "the chip takes clicks while shown and during the pocket's sink")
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
// Raw AXError values (ApplicationServices): success 0, attributeUnsupported -25205, noValue -25212 answer;
// failure -25200, illegalArgument -25201, invalidUIElement -25202, cannotComplete -25204 (timeout),
// notImplemented -25208, apiDisabled -25211 are doubt.
check([0, -25205, -25212].allSatisfy { FocusLogic.answered($0) }, "an AX read that answered: success, attribute unsupported, no value")
check(![-25200, -25201, -25202, -25204, -25208, -25211, -25214, 1].contains { FocusLogic.answered($0) },
      "a failed or timed-out AX read is doubt, never a no")

// --- Pill state copied (clipboard fallback) ---
check(PillLayout.accepts(from: "recording", to: "copied") && PillLayout.accepts(from: "transcribing", to: "copied") && PillLayout.accepts(from: "editing", to: "copied"),
      "a dictation pill turns into Copied in place")
check(!PillLayout.accepts(from: "copied", to: "done") && !PillLayout.accepts(from: "learned", to: "copied") && !PillLayout.accepts(from: "silent", to: "copied"),
      "Copied is final, and other pills do not take it")
check(PillHandoff.ackedStates.contains("copied"), "copied must be seen: the pill acks it, a refusal makes the sender show its own pill")
check(PillLayout.closeDelay(state: "copied", timeoutMs: 0) == 3 && PillLayout.closeDelay(state: "copied", timeoutMs: 3320) == 3, "Copied holds 3 s")
check(PillLayout.barAlpha("copied") == 0 && PillLayout.transitionSeconds(to: "copied") == (0.18, 0.18), "the bars fade out in 180 ms")
check(PillLayout.showsMessage("copied") && !PillLayout.showsMessage("recording") && !PillLayout.showsMessage("learned"), "only Copied replaces bars and label by a message")
check(PillLayout.copiedTextX(check: 12) == 36 && PillLayout.copiedTextX(check: 0) == 16, "message: check at the 16 pt padding, text 8 after it")
check(PillLayout.copiedTextWidth(pillWidth: 310, chip: pillChip, check: 12) == 195 && PillLayout.copiedTextWidth(pillWidth: 310, chip: nil, check: 12) == 258,
      "the text slot ends 12 before the chip, 16 before the pill's end without one")
check(!PillPocket.shows(state: "copied") && !PillLayout.usesPalette("copied"), "Copied: no pocket, no app colours")

// --- MenuBarLogic ---
check(menuBarState(pipelineLive: false, wavAge: 0.1) == .idle, "menu bar: no live run is idle")
check(menuBarState(pipelineLive: true, wavAge: 0.2) == .recording, "menu bar: growing WAV is recording")
check(menuBarState(pipelineLive: true, wavAge: 0.9) == .working, "menu bar: stale WAV is working")
check(menuBarState(pipelineLive: true, wavAge: nil) == .working, "menu bar: no WAV yet is working")
let xhArgs: (pid_t) -> [String] = { _ in ["/bin/bash", "/usr/local/bin/xhisper", "--toggle"] }
check(xhisperRunLive(pidText: "123 1000\n", now: 1500, alive: { _ in true }, args: xhArgs), "run live: fresh xhisper pid")
check(!xhisperRunLive(pidText: "123 1000\n", now: 1000 + 1801, alive: { _ in true }, args: xhArgs), "run live: wedged after 1800 s")
check(!xhisperRunLive(pidText: "123 1000", now: 1500, alive: { _ in false }, args: xhArgs), "run live: dead pid")
check(!xhisperRunLive(pidText: "123 1000", now: 1500, alive: { _ in true }, args: { _ in ["/usr/bin/vim"] }), "run live: recycled pid")
check(!xhisperRunLive(pidText: nil, now: 1500, alive: { _ in true }, args: xhArgs)
      && !xhisperRunLive(pidText: "junk", now: 1500, alive: { _ in true }, args: xhArgs), "run live: missing or bad pid file")
check(xhisperRunLive(pidText: "123", now: 1500, alive: { _ in true }, args: xhArgs), "run live: pid without epoch")
check(menuBarAction(.plain, live: false, sendAlways: false) == .toggle
      && menuBarAction(.plain, live: true, sendAlways: false) == .toggle, "click: plain toggles")
check(menuBarAction(.plain, live: false, sendAlways: true) == .toggle, "click: a starting click never sends")
check(menuBarAction(.plain, live: true, sendAlways: true) == .send, "click: send every time turns a stop into a send")
check(menuBarAction(.send, live: true, sendAlways: false) == .send
      && menuBarAction(.send, live: false, sendAlways: false) == .toggle, "click: Option-click sends a live run, starts otherwise")
check(menuBarAction(.menu, live: true, sendAlways: true) == .showMenu, "click: right click opens the menu")
check(menuBarMenuTitles(live: false) == ["Start dictation", "Stop and send (Return)", "Send with Enter every time", "-", "History", "Stats", "-", "Quit menu bar button"], "menu: Stats under History")
check(menuBarMenuTitles(live: true).first == "Stop dictation", "menu: live run")
var clickGuard = ClickGuard()
check(clickGuard.accept(at: 10) && !clickGuard.accept(at: 10.2) && clickGuard.accept(at: 10.4), "click guard: 0.35 s debounce")
let traySettings = tmpRoot + "/state/xhisper/tray.json"
check(TraySettings.path(["XDG_STATE_HOME": "/s"]) == "/s/xhisper/tray.json"
      && TraySettings.path([:]).hasSuffix("/.local/state/xhisper/tray.json"), "tray settings path (same as Linux)")
check(!TraySettings.sendAlways(traySettings), "tray settings: off when missing")
try? FileManager.default.createDirectory(atPath: tmpRoot + "/state/xhisper", withIntermediateDirectories: true)
try? "{\"other\": 1}".write(toFile: traySettings, atomically: true, encoding: .utf8)
check(TraySettings.setSendAlways(true, traySettings) && TraySettings.sendAlways(traySettings)
      && (TraySettings.load(traySettings)["other"] as? Int) == 1, "tray settings: saved, other keys kept")
check(TraySettings.setSendAlways(false, traySettings) && !TraySettings.sendAlways(traySettings), "tray settings: unticked")

// --- StatsStore --- (spec "Data": stats.jsonl, counts only)
var paris = Calendar(identifier: .gregorian); paris.timeZone = TimeZone(identifier: "Europe/Paris")!
let fri = HistoryStore.date("2026-12-11T10:00:00+0100")!
/// A dictation line as xhisper.sh writes it.
func L(_ time: String, _ outcome: String = "pasted", words: Int = 10, raw: Int = 12, secs: Double = 5.0,
       app: String = "", lang: String = "", stp: Double? = 1.0) -> String {
    "{\"time\":\"\(time)\",\"event\":\"dictation\",\"outcome\":\"\(outcome)\",\"seconds\":\(secs),\"words\":\(words),\"raw_words\":\(raw),"
        + "\"app\":\"\(app)\",\"language\":\"\(lang)\",\"stop_to_paste\":\(stp.map { "\($0)" } ?? "null")}"
}
/// A learned / unlearned line as xhisper-learn writes it.
func E(_ time: String, _ event: String, _ count: Int) -> String {
    "{\"time\":\"\(time)\",\"event\":\"\(event)\",\"count\":\(count)}"
}
func sum(_ lines: [String], _ range: StatsRange, _ now: Date) -> StatsSummary {
    StatsSummary.make(lines.compactMap { StatsStore.parse(Substring($0)) }, range: range, now: now, calendar: paris)
}
let good = StatsStore.parse(Substring(L("2026-12-11T09:14:05+0100", words: 31, raw: 34, secs: 12.4, app: "com.google.Chrome", lang: "en", stp: 1.42)))
check(good?.outcome == .pasted && good?.words == 31 && good?.rawWords == 34 && good?.seconds == 12.4 && good?.app == "com.google.Chrome" && good?.stopToPaste == 1.42, "stats line read")
check(good?.event == "dictation" && good?.language == "en" && good?.date == HistoryStore.date("2026-12-11T09:14:05+0100"), "stats line: event, language, time")
check(StatsStore.parse(Substring(E("2026-12-11T09:15:40+0100", "learned", 2)))?.count == 2, "learn line read")
check(StatsStore.parse(Substring(E("2026-12-11T09:15:40+0100", "unlearned", 1)))?.event == "unlearned", "unlearn line read")
for bad in ["not json", "{}", "{\"time\":\"2026-12-11T09:14:05+0100\",\"event\":\"dicta", "{\"time\":\"garbage\",\"event\":\"dictation\",\"outcome\":\"pasted\"}",
            "{\"time\":\"2026-12-11T09:14:05+0100\",\"event\":\"party\"}", "{\"time\":\"2026-12-11T09:14:05+0100\",\"event\":\"dictation\",\"outcome\":\"lost\"}",
            "{\"time\":\"2026-12-11T09:14:05+0100\",\"event\":\"dictation\"}", "{\"time\":12,\"event\":\"learned\",\"count\":1}", "[1,2]", ""] {
    check(StatsStore.parse(Substring(bad)) == nil, "bad stats line skipped: \(bad.prefix(24))")
}
let odd = StatsStore.parse("{\"time\":\"2026-12-11T09:14:05+0100\",\"event\":\"dictation\",\"outcome\":\"pasted\",\"words\":-5,\"raw_words\":\"12\",\"stop_to_paste\":null,\"text\":\"secret\"}")
check(odd?.words == 0 && odd?.rawWords == 0 && odd?.seconds == 0 && odd?.stopToPaste == nil, "wrong types and negatives read as 0")
let odd2 = StatsStore.parse("{\"time\":\"2026-12-11T09:14:05+0100\",\"event\":\"dictation\",\"outcome\":\"silent\",\"seconds\":true,\"words\":2.5,\"raw_words\":1e300,\"app\":7,\"language\":null}")
check(odd2?.seconds == 0 && odd2?.words == 0 && odd2?.rawWords == 0 && odd2?.app == "" && odd2?.language == "" && odd2?.stopToPaste == nil, "booleans, fractions, huge numbers, wrong strings: 0 or empty")
check(StatsStore.parse("{\"time\":\"2026-12-11T09:14:05+0100\",\"event\":\"learned\",\"count\":-3}")?.count == 0, "negative count reads as 0")
check(StatsStore.parse("{\"time\":\"2026-12-11T09:14:05+0100\",\"event\":\"dictation\",\"outcome\":\"pasted\",\"stop_to_paste\":-1}")?.stopToPaste == nil, "negative stop to paste is no value")
check(StatsStore.parse("{\"time\":\"2026-12-11T09:14:05+0100\",\"event\":\"dictation\",\"outcome\":\"pasted\",\"language\":\"English\"}")?.language == "english", "language lowercased")
check(StatsStore.load("/nonexistent/stats.jsonl").isEmpty, "missing stats file")
let statsFile = tmpRoot + "/stats.jsonl"
try? ([L("2026-12-11T09:00:00+0100", words: 1), "{\"time\":\"2026-12-11T09:0", "", E("2026-12-11T09:01:00+0100", "learned", 1), L("2026-12-10T09:00:00+0100", words: 3)]
      .joined(separator: "\n") + "\n").write(toFile: statsFile, atomically: true, encoding: .utf8)
let statsLoaded = StatsStore.load(statsFile)
check(statsLoaded.map { $0.event } == ["dictation", "learned", "dictation"] && statsLoaded.first?.words == 1 && statsLoaded.last?.words == 3, "load: file order, bad lines skipped")
// M16: the selftest is built without -O, so the bound is generous; correctness is the point.
let bigFile = tmpRoot + "/big-stats.jsonl"
try? (0..<20_000).map { L(String(format: "2026-12-%02dT09:%02d:%02d+0100", $0 % 11 + 1, $0 / 60 % 60, $0 % 60), words: $0 % 50) }
    .joined(separator: "\n").write(toFile: bigFile, atomically: true, encoding: .utf8)
let bigStart = Date()
let big = StatsStore.load(bigFile)
check(big.count == 20_000 && big[19_999].words == 19_999 % 50 && Date().timeIntervalSince(bigStart) < 20, "20 000 lines load")
// The window loads off the main thread: each load has its own date parser.
var parallel = [[StatsLine]](repeating: [], count: 4)
let parallelLock = NSLock()
DispatchQueue.concurrentPerform(iterations: 4) { i in
    let lines = StatsStore.load(bigFile)
    parallelLock.lock(); parallel[i] = lines; parallelLock.unlock()
}
check(parallel.allSatisfy { $0 == big }, "loads on several threads agree")
// The snapshot fixture: every line reads, counts only.
let fixturePath = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("fixtures/stats.jsonl").path
let fixtureText = (try? String(contentsOfFile: fixturePath, encoding: .utf8)) ?? ""
let fixture = StatsStore.load(fixturePath)
check(fixture.count > 150 && fixture.count == fixtureText.split(separator: "\n").count && !fixtureText.contains("\"text\""), "fixture: every line reads, no text")
let fixtureAll = StatsSummary.make(fixture, range: .all, now: fri, calendar: paris)
check(fixtureAll.weeks == 26 && fixtureAll.apps.count == 5 && fixtureAll.apps.last?.key == "" && fixtureAll.languages.map { $0.key }.contains("Arabic")
      && fixtureAll.silent > 0 && fixtureAll.failed > 0 && fixtureAll.learned > 0, "fixture: 26 weeks, four apps and Other, every block")
check(StatsStore.defaultPath(env: ["XHISPER_STATS_FILE": "/x/s.jsonl"]) == "/x/s.jsonl" && StatsStore.defaultPath(env: ["XDG_STATE_HOME": "/s"]) == "/s/xhisper/stats.jsonl", "stats path")
check(StatsStore.defaultPath(env: ["XHISPER_STATS_FILE": "", "XDG_STATE_HOME": ""]).hasSuffix("/.local/state/xhisper/stats.jsonl"), "stats path: empty variables count as unset")

// --- StatsSummary ---
check(StatsRange.allCases.map { $0.title } == ["7 days", "30 days", "All"] && StatsRange.week.rawValue == "7", "range titles")
let wk = sum([L("2026-12-11T09:00:00+0100", words: 10), L("2026-12-11T09:30:00+0100", words: 20), L("2026-12-10T12:00:00+0100", words: 5),
              L("2026-12-05T12:00:00+0100", words: 7), L("2026-12-04T12:00:00+0100", words: 100)], .week, fri)
check(wk.buckets.count == 7 && wk.buckets.last?.words == 30 && wk.buckets.last?.dictations == 2 && wk.buckets[0].words == 7, "week: 7 day bars, today last")
check(wk.words == 42 && wk.dictations == 4, "week: the 8th day back is out")
check(wk.buckets.first?.start == HistoryStore.date("2026-12-05T00:00:00+0100") && wk.buckets.allSatisfy { $0.days == 1 } && wk.weeks == 0, "week: bars start at local midnight, weeks only for All")
check(sum([L("2026-12-04T12:00:00+0100", words: 100)], .month, fri).buckets.count == 30, "month: 30 bars")
let dstNow = ISO8601DateFormatter().date(from: "2026-10-30T11:00:00Z")!
let dst = sum([L("2026-10-25T23:30:00+0100", words: 3), L("2026-10-26T00:10:00+0100", words: 4)], .month, dstNow)
check(Set(dst.buckets.map { $0.start }).count == 30 && dst.buckets[24].words == 3 && dst.buckets[25].words == 4, "25 hour day is one bar")
let spring = sum([L("2026-03-29T00:30:00+0100", words: 2), L("2026-03-29T23:30:00+0200", words: 6)], .week, ISO8601DateFormatter().date(from: "2026-03-31T10:00:00Z")!)
check(spring.buckets[4].words == 8 && spring.buckets[4].start == HistoryStore.date("2026-03-29T00:00:00+0100"), "23 hour day is one bar")
check(sum([L("2026-12-12T09:00:00+0100", words: 9)], .week, fri).buckets.last?.words == 9, "a line dated tomorrow counts today")
check(sum([L("2031-01-01T09:00:00+0100", words: 9)], .all, fri).buckets.count == 1 && sum([L("2031-01-01T09:00:00+0100", words: 9)], .all, fri).words == 9, "far future: one bar, today")
check(sum([L("2026-12-11T09:00:00+0100")], .all, fri).buckets.count == 1 && sum([L("2026-12-11T09:00:00+0100")], .all, fri).weeks == 1, "all: one day of data is one week")
check(sum([L("2026-06-13T12:00:00+0200")], .all, fri).buckets.count == 26, "all: 26 weeks")
let old = sum([L("2024-12-11T12:00:00+0100")], .all, fri)
check(old.buckets.count == 35 && old.buckets[0].days == 21 && old.weeks == 105, "all: past 52 weeks a bar covers more weeks")
check(old.buckets[0].words == 10 && old.buckets.last?.start == HistoryStore.date("2026-11-21T00:00:00+0100"), "all: oldest line in the first bar, the last bar ends today")
check(sum([L("2026-12-11T09:00:00+0100", words: 1), L("2024-12-11T12:00:00+0100", words: 2)], .all, fri).weeks == 105, "all: the earliest line counts, not the first in the file")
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
check(!sum([E("2026-12-11T09:07:00+0100", "learned", 1)], .week, fri).isEmpty && !sum([L("2026-12-11T09:00:00+0100", "cancelled")], .week, fri).isEmpty, "any line in the range makes it non-empty")

// --- Shares (spec "Where you dictate", "Languages") ---
func sh(_ s: [StatsShare]) -> [String] { s.map { "\($0.key):\($0.percent)" } }
check(sh(StatsSummary.shares(["a": 584, "b": 233, "c": 119, "d": 46, "e": 10, "": 8], top: 4)) == ["a:58", "b:23", "c:12", "d:5", ":2"], "top 4 + Other, sums to 100")
check(sh(StatsSummary.shares(["a": 1, "b": 1, "c": 1], top: 4)) == ["a:34", "b:33", "c:33"], "ties: first in order gets the remainder, no Other row")
check(StatsSummary.shares(["": 10], top: 4).isEmpty && StatsSummary.shares([:], top: 4).isEmpty, "no named key: no block")
check(StatsSummary.shares(["a": 0, "": 0], top: 4).isEmpty && sh(StatsSummary.shares(["a": 5, "b": 0], top: 4)) == ["a:100"], "a key at 0 words is no row; total 0: no block")
let byApp = sum([L("2026-12-11T09:00:00+0100", words: 30, app: "com.apple.TextEdit", lang: "en"), L("2026-12-11T09:01:00+0100", words: 10, app: "", lang: "english"),
                 L("2026-12-11T09:02:00+0100", words: 10, app: "com.apple.Safari", lang: "fr")], .week, fri)
check(sh(byApp.apps) == ["com.apple.TextEdit:60", "com.apple.Safari:20", ":20"], "apps by words, unknown app in Other")
check(sh(byApp.languages) == ["English:80", "French:20"], "en and english are one language")
check(sum([L("2026-12-11T09:00:00+0100")], .week, fri).apps.isEmpty && sum([L("2026-12-11T09:00:00+0100")], .week, fri).languages.isEmpty, "no app, no language: blocks hidden")
let unknownLang = sum([L("2026-12-11T09:00:00+0100", words: 30, lang: "en"), L("2026-12-11T09:01:00+0100", words: 70, lang: "")], .week, fri)
check(sh(unknownLang.languages) == ["English:100"], "an unknown language is left out, not Other (M17)")
let notPasted = sum([L("2026-12-11T09:00:00+0100", "silent", words: 30, app: "com.apple.TextEdit", lang: "en"), L("2026-12-01T09:00:00+0100", words: 30, app: "com.apple.Notes", lang: "fr")], .week, fri)
check(notPasted.apps.isEmpty && notPasted.languages.isEmpty, "shares: pasted lines in the range only")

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

// --- StatsFormat ---
check(StatsFormat.number(12345) == "12,345" && StatsFormat.number(999) == "999" && StatsFormat.number(0) == "0" && StatsFormat.number(1234567) == "1,234,567", "grouped numbers")
check(StatsFormat.duration(seconds: 42) == "42 s" && StatsFormat.duration(seconds: 0) == "0 s" && StatsFormat.duration(seconds: 59.6) == "1 min", "seconds under a minute")
check(StatsFormat.duration(seconds: 3540) == "59 min" && StatsFormat.duration(seconds: 3570) == "1 h 0 min" && StatsFormat.duration(seconds: 5000) == "1 h 23 min", "minutes and hours")
check(StatsFormat.headline(words: 12345, range: .month, weeks: 0) == "12,345 words in the last 30 days" && StatsFormat.headline(words: 1, range: .week, weeks: 0) == "1 word in the last 7 days", "headline")
check(StatsFormat.headline(words: 500, range: .all, weeks: 26) == "500 words in 26 weeks" && StatsFormat.headline(words: 500, range: .all, weeks: 1) == "500 words in 1 week", "headline: all")
// A duration never breaks across lines: its spaces are no-break spaces.
func nb(_ s: String) -> String { s.replacingOccurrences(of: "\u{00A0}", with: " ") }
check(nb(StatsFormat.subline(seconds: 5000, words: 12000, typingWPM: 40)) == "Said in 1 h 23 min. Typing them would have taken about 5 h 0 min.", "sub line")
check(StatsFormat.subline(seconds: 5000, words: 12000, typingWPM: 40).contains("1\u{00A0}h\u{00A0}23\u{00A0}min.") && StatsFormat.subline(seconds: 5000, words: 12000, typingWPM: 40).hasPrefix("Said in 1"), "sub line: durations hold together")
check(nb(StatsFormat.subline(seconds: 60, words: 80, typingWPM: 0)) == "Said in 1 min. Typing them would have taken about 2 min.", "typing-wpm 0 counts as 40")
check(StatsFormat.subline(seconds: 60, words: 80, typingWPM: -3) == StatsFormat.subline(seconds: 60, words: 80, typingWPM: 40), "negative typing-wpm counts as 40")
check(StatsFormat.subline(seconds: 0, words: 0, typingWPM: 40) == "Nothing pasted in this range.", "sub line with no words")
check(StatsFormat.wordsPerMinute(words: 300, seconds: 120) == "150" && StatsFormat.wordsPerMinute(words: 10, seconds: 0) == "\u{2013}", "words a minute, no division by zero")
check(StatsFormat.stopToPaste(1.42) == "1.4 s" && StatsFormat.stopToPaste(nil) == "\u{2013}", "stop to paste")
check(StatsFormat.languageName("en") == "English" && StatsFormat.languageName("english") == "English" && StatsFormat.languageName("ar") == "Arabic" && StatsFormat.languageName("") == "", "language names")
check(StatsFormat.languageName("fr") == "French" && StatsFormat.languageName("french") == "French" && StatsFormat.languageName("haitian creole") == "Haitian Creole", "language names: codes and Whisper's full names")
check(HistoryStore.fallbackAppName("com.google.Chrome") == "Chrome" && HistoryStore.fallbackAppName("google-chrome,Google-chrome") == "Google-chrome" && HistoryStore.fallbackAppName("") == "", "app name from its id (one rule, M7)")
let sat = StatsBucket(start: paris.date(from: DateComponents(year: 2026, month: 12, day: 5))!, days: 1, words: 1204, dictations: 14, seconds: 0)
let week = StatsBucket(start: sat.start, days: 7), fortnight = StatsBucket(start: paris.date(from: DateComponents(year: 2026, month: 11, day: 28))!, days: 14, words: 40, dictations: 1, seconds: 0)
check(StatsFormat.bucketLabel(sat, calendar: paris) == "Sat 5 Dec" && StatsFormat.bucketLabel(week, calendar: paris) == "Week to 11 Dec" && StatsFormat.bucketLabel(fortnight, calendar: paris) == "2 weeks to 11 Dec", "bar labels")
check(StatsFormat.tipDetail(sat) == "1,204 words, 14 dictations" && StatsFormat.tipDetail(fortnight) == "40 words, 1 dictation" && StatsFormat.tipDetail(week) == "nothing dictated", "tip")
check(StatsFormat.axis([sat, sat], range: .week, calendar: paris) == ("Sat 5 Dec", "Today") && StatsFormat.axis([week], range: .all, calendar: paris) == ("December", "This week"), "axis")
check(StatsFormat.axis([], range: .month, calendar: paris) == ("", "Today"), "axis with no bars")
// The view's other words (G2): empty state, figures, the "did" block, shares.
check(StatsFormat.emptyTitle(range: .all) == "No stats yet" && StatsFormat.emptyTitle(range: .week) == "Nothing in the last 7 days"
      && StatsFormat.emptyTitle(range: .month) == "Nothing in the last 30 days", "empty title")
check(StatsFormat.emptyBody(statsOn: true) == "Dictate something and the counts show up here. Counts only, never your text."
      && StatsFormat.emptyBody(statsOn: false) == "Stats are off (stats : false in xhisperrc).", "empty body")
check(StatsFormat.percent(58) == "58 %" && StatsFormat.percent(100) == "100 %" && StatsFormat.percent(0) == "<1 %", "percent: a share that rounds to 0 reads <1 %")
check(StatsFormat.languageKey(StatsShare(key: "English", percent: 81)) == "English 81 %" && StatsFormat.languageKey(StatsShare(key: "", percent: 2)) == "Other 2 %", "language key")
check(StatsFormat.appName(StatsShare(key: "", percent: 2), name: { _ in "x" }) == "Other"
      && StatsFormat.appName(StatsShare(key: "com.apple.TextEdit", percent: 2), name: { _ in "TextEdit" }) == "TextEdit"
      && StatsFormat.appName(StatsShare(key: "com.example.gone", percent: 2), name: { _ in nil }) == "gone", "app name: own name, else the id's last part, Other")
func fg(_ f: [StatsFigure]) -> [String] { f.map { "\($0.value) \($0.label)" } }
check(fg(StatsFormat.did(trimmed: 1234, learned: 1, silent: 0, failed: 2)) == ["1,234 words trimmed", "1 word learned", "0 silent takes dropped", "2 failed"], "did block")
check(fg(StatsFormat.did(trimmed: 1, learned: 2, silent: 1, failed: 1)) == ["1 word trimmed", "2 words learned", "1 silent take dropped", "1 failed"], "did block: singulars")
check(StatsFormat.did(trimmed: 0, learned: 0, silent: 0, failed: 0).isEmpty, "did block: all 0 is hidden")
check(fg(StatsFormat.figures(mix)) == ["2 dictations", "\(Int((43.0 / (16.0 / 60)).rounded())) words a minute", "1.0 s from stop to paste"], "three figures")
check(fg(StatsFormat.figures(sum([L("2026-12-11T09:00:00+0100", secs: 0, stp: nil)], .week, fri))) == ["1 dictation", "\u{2013} words a minute", "\u{2013} from stop to paste"], "figures: one, no time, no stop to paste")
check(StatsFormat.chartLabel(wk) == "Words per day, the last 7 days: 42 in total, most 30."
      && StatsFormat.chartLabel(old) == "Words per 3 weeks, 105 weeks: 10 in total, most 10.", "chart label (accessibility)")

// --- StatsChart ---
check(StatsChart.gap(count: 7) == 6 && StatsChart.gap(count: 26) == 6 && StatsChart.gap(count: 30) == 4, "gap")
check(StatsChart.barWidth(count: 7, width: 344) == 26 && abs(StatsChart.barWidth(count: 30, width: 344) - 7.6) < 0.001 && StatsChart.barWidth(count: 52, width: 100) == 2, "bar width: 26 at most, 2 at least")
check(StatsChart.barHeight(words: 0, max: 100) == 4 && StatsChart.barHeight(words: 50, max: 100) == 90 && StatsChart.barHeight(words: 1, max: 1000) == 4 && StatsChart.barHeight(words: 5, max: 0) == 4, "bar height")
check(StatsChart.barHeight(words: 100, max: 100) == StatsChart.height, "the busiest day fills the chart")
check(StatsChart.opacity(isLast: true, zero: false, hovered: false) == 1 && StatsChart.opacity(isLast: false, zero: false, hovered: false) == 0.46 && StatsChart.opacity(isLast: false, zero: false, hovered: true) == 1 && StatsChart.opacity(isLast: false, zero: true, hovered: false) == 0.3 && StatsChart.opacity(isLast: true, zero: true, hovered: false) == 1, "bar opacity: today and hover are full ink, an empty day 0.3")
check(StatsChart.column(at: 172, count: 7, width: 344) == 3 && StatsChart.column(at: 2, count: 7, width: 344) == nil, "hover: bars are centred in the width")
check(StatsChart.column(at: 63, count: 7, width: 344) == 0 && StatsChart.column(at: 280.9, count: 7, width: 344) == 6 && StatsChart.column(at: 281, count: 7, width: 344) == nil && StatsChart.column(at: 100, count: 0, width: 344) == nil, "hover: edges of the bars, no bars")

try? FileManager.default.removeItem(atPath: tmpRoot)
print(failures == 0 ? "selftest: all passed" : "selftest: \(failures) failed")
exit(failures == 0 ? 0 : 1)
