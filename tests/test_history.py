"""Tests for the pure logic of the History window, the pill and the hotkey's
double tap (the GTK parts are tested by hand).

Run: python3 -m unittest discover -s tests -v   (or: make check)
"""
import importlib.machinery
import importlib.util
import json
import os
import shutil
import stat
import subprocess
import tempfile
import unittest
from unittest import mock
from datetime import date, datetime, timedelta, timezone

HERE = os.path.dirname(os.path.abspath(__file__))


def load(name):
    path = os.path.join(HERE, "..", name)
    module_name = name.replace("-", "_")
    loader = importlib.machinery.SourceFileLoader(module_name, path)
    module = importlib.util.module_from_spec(importlib.util.spec_from_loader(module_name, loader))
    loader.exec_module(module)
    return module


def load_gtk(name):
    """None where PyGObject is missing (macOS): xhisper-history exits then."""
    try:
        return load(name)
    except SystemExit:
        return None


history = load_gtk("xhisper-history")
notify = load("xhisper-notify")  # imports without GTK (falls back to notify-send)
hotkey = load("xhisper-hotkey")
needs_gtk = unittest.skipIf(history is None, "PyGObject (GTK 3) not installed")


UTC = timezone.utc
NOON = datetime(2026, 10, 12, 18, 0, 0, tzinfo=UTC)  # Monday 2026-10-12 18:00 UTC


@needs_gtk
class Times(unittest.TestCase):
    """macos/tests/main.swift "HistoryStore": the same stamps, the same answers."""

    def long(self, stamp):
        return history.long_time(stamp, NOON, UTC)

    def test_long_time(self):
        cases = {"2026-10-12T17:59:30+0000": "Just now", "2026-10-12T17:59:01+0000": "Just now",
                 "2026-10-12T17:59:00+0000": "1 min ago", "2026-10-12T17:48:00+0000": "12 min ago",
                 "2026-10-12T17:01:00+0000": "59 min ago", "2026-10-12T17:00:00+0000": "1 h ago",
                 "2026-10-12T12:01:00+0000": "5 h ago", "2026-10-12T12:00:00+0000": "Today, 12:00",
                 "2026-10-12T00:05:00+0000": "Today, 00:05", "2026-10-11T23:59:00+0000": "Yesterday, 23:59",
                 "2026-10-11T09:00:00+0000": "Yesterday, 09:00", "2026-10-10T09:00:00+0000": "Sat 10 Oct, 09:00",
                 "2026-10-05T18:00:00+0000": "Mon 5 Oct, 18:00", "2025-12-24T09:30:00+0000": "Wed 24 Dec, 09:30",
                 "2026-10-12T18:00:30+0000": "Just now", "2026-11-01T09:00:00+0000": "Just now",
                 "garbage": "garbage", "": ""}
        for stamp, want in cases.items():
            self.assertEqual(self.long(stamp), want, stamp)
        self.assertEqual(history.long_time("2026-10-11T23:30:00+0000", datetime(2026, 10, 12, 0, 30, tzinfo=UTC), UTC),
                         "1 h ago")  # relative wins across midnight

    def test_short_time_and_day(self):
        short = lambda s: history.short_time(s, NOON, UTC)
        day = lambda s: history.day_label(s, NOON, UTC)
        self.assertEqual((short("2026-10-12T17:59:30+0000"), short("2026-10-12T17:48:00+0000")), ("now", "12 min"))
        self.assertEqual((short("2026-10-12T17:00:00+0000"), short("2026-10-12T12:01:00+0000")), ("1 h", "5 h"))
        self.assertEqual((short("2026-10-12T12:00:00+0000"), short("2026-10-11T09:00:00+0000")), ("12:00", "09:00"))
        self.assertEqual((short("2026-11-01T09:00:00+0000"), short("garbage")), ("now", ""))
        self.assertEqual((day("2026-10-12T00:05:00+0000"), day("2026-10-11T23:59:00+0000")), ("Today", "Yesterday"))
        self.assertEqual((day("2026-10-10T09:00:00+0000"), day("2026-11-01T09:00:00+0000"), day("garbage")),
                         ("Saturday 10 October", "Today", ""))
        self.assertEqual(history.stamp_date("2026-10-12T18:00:00+0000"), NOON)
        self.assertIsNone(history.stamp_date("garbage"))

    def test_english_whatever_the_locale(self):
        import locale
        try:
            locale.setlocale(locale.LC_TIME, "fr_FR.UTF-8")
        except locale.Error:
            self.skipTest("no French locale")
        try:
            self.assertEqual(self.long("2026-10-10T09:00:00+0000"), "Sat 10 Oct, 09:00")
        finally:
            locale.setlocale(locale.LC_TIME, "C")

    def test_text_summaries(self):
        self.assertEqual(history.first_line("\n\n  hello world \nsecond"), "hello world")
        self.assertEqual((len(history.first_line("a" * 5000)), history.first_line("")), (200, ""))
        self.assertEqual(history.word_count("Three things:\n\u2022 reply to Karim\n- book the train"), 8)
        self.assertEqual((history.word_count("السلام عليكم، هل"), history.word_count("")), (3, 0))
        self.assertEqual((history.words_label(1), history.words_label(31)), ("1 word", "31 words"))
        self.assertEqual((history.fallback_app_name("com.example.gone"), history.fallback_app_name("Terminal")),
                         ("gone", "Terminal"))
        self.assertEqual((history.fallback_app_name("org.foo."), history.fallback_app_name("")), ("foo", ""))
        self.assertEqual(history.fallback_app_name("google-chrome,Google-chrome"), "Google-chrome")


@needs_gtk
class Lines(unittest.TestCase):
    def test_bullets(self):
        self.assertEqual(history.display_lines("- a\n* b\n\u2022 c\n12. d\nplain"),
                         [("\u2022", "a"), ("\u2022", "b"), ("\u2022", "c"), ("12.", "d"), (None, "plain")])

    def test_not_bullets(self):
        self.assertEqual(history.display_lines("-a\n1.5 kg"), [(None, "-a"), (None, "1.5 kg")])

    def test_swift_vectors(self):
        lines = lambda t: ["%s|%s" % (b or "~", x) for b, x in history.display_lines(t)]
        self.assertEqual(lines("1. first\n2. second\n10. tenth"), ["1.|first", "2.|second", "10.|tenth"])
        self.assertEqual(lines("-nope\n*also\n1.no space\n2024 was good"),
                         ["~|-nope", "~|*also", "~|1.no space", "~|2024 was good"])
        self.assertEqual(lines("a\n\nb"), ["~|a", "~|", "~|b"])
        self.assertEqual(lines("- "), ["\u2022|"])
        self.assertEqual(lines("  - indented"), ["~|  - indented"])
        self.assertEqual(len(history.display_lines("")), 1)

    def test_rtl(self):
        self.assertTrue(history.is_rtl("مرحبا world"))
        self.assertTrue(history.is_rtl("12, שלום"))
        self.assertFalse(history.is_rtl("hello مرحبا"))
        self.assertFalse(history.is_rtl("123 !"))
        self.assertTrue(history.is_rtl("12. \u2022 سأرسل"))
        self.assertFalse(history.is_rtl("OK سأرسل"))

    def test_word_ranges(self):
        text = "Kubernetes and kubernetes, Kubernetes-ready; notKubernetes Kubernetes2 Kubernetes."
        self.assertEqual([r[0] for r in history.word_ranges(["Kubernetes"], text)], [0, 27, 71])
        self.assertEqual(len(history.word_ranges(["Sara", "Sara", ""], "Sara met Sara")), 2)
        self.assertEqual(history.word_ranges(["café"], "\U0001F44B café!"), [(2, 6)])  # code points


@needs_gtk
class File(unittest.TestCase):
    def write(self, *lines):
        d = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, d, True)
        path = os.path.join(d, "history.jsonl")
        with open(path, "w", encoding="utf-8") as f:
            f.write("\n".join(lines) + "\n")
        return path

    def test_update_in_place(self):
        path = self.write(history.encode_entry("t1", "one"), history.encode_entry("t2", "two \u00e9"))
        E = history.Entry
        self.assertTrue(history.update_history(E("t2", "two \u00e9"), "deux", path))
        self.assertEqual(history.load_entries(path), [E("t2", "deux"), E("t1", "one")])
        self.assertEqual(stat.S_IMODE(os.stat(path).st_mode), 0o600)
        with open(path, encoding="utf-8") as f:
            self.assertEqual(json.loads(f.read().split("\n")[1]), {"time": "t2", "text": "deux"})
        self.assertFalse(history.update_history(E("t9", "gone"), "x", path))
        self.assertEqual([n for n in os.listdir(os.path.dirname(path)) if n != "history.jsonl"], [])

    def test_edit_keeps_every_key(self):
        # The owner's rule: an edit replaces the text and nothing else (app included).
        line = '{"time":"t1","text":"old","app":"google-chrome,Google-chrome","future":{"k":[1,2]}}'
        path = self.write(line, "not json", '{"time":"t2","text":"other"}')
        entry = history.load_entries(path)[1]
        self.assertEqual(entry, history.Entry("t1", "old", "google-chrome,Google-chrome"))
        self.assertTrue(history.update_history(entry, "new \"q\" \u00e9", path))
        with open(path, encoding="utf-8") as f:
            written = f.read().split("\n")
        self.assertEqual(written[0], '{"time":"t1","text":"new \\"q\\" \u00e9","app":"google-chrome,Google-chrome",'
                                     '"future":{"k":[1,2]}}')
        self.assertEqual(written[1:], ["not json", '{"time":"t2","text":"other"}', ""])
        self.assertEqual(history.load_entries(path)[1], history.Entry("t1", "new \"q\" \u00e9", "google-chrome,Google-chrome"))

    def test_edit_matches_the_app_too(self):
        path = self.write('{"time":"t1","text":"same","app":"a"}', '{"time":"t1","text":"same","app":"b"}')
        self.assertTrue(history.update_history(history.Entry("t1", "same", "a"), "fixed", path))
        self.assertEqual(history.load_entries(path), [history.Entry("t1", "same", "b"), history.Entry("t1", "fixed", "a")])

    def test_parse_line(self):
        self.assertEqual(history.parse_line('{"time":"t1","text":"hi","app":"x"}'), history.Entry("t1", "hi", "x"))
        self.assertEqual(history.parse_line('{"time":"t1","text":"hi"}').app, "")
        self.assertEqual(history.parse_line('{"time":"t1","text":"hi","app":7}').app, "")
        for bad in ("not json", '{"time":"t1","text":""}', "[1]", ""):
            self.assertIsNone(history.parse_line(bad))

    def test_same_shape_as_jq(self):
        self.assertEqual(history.encode_entry("t", 'a "b"'), '{"time":"t","text":"a \\"b\\""}')

    def test_arrival(self):
        E = history.Entry
        a, b, c, d = E("1", "a"), E("2", "b"), E("3", "c"), E("4", "d")
        self.assertEqual(history.arrival([b, a], [b, a]), ("same",))
        self.assertEqual(history.arrival([b, a], [c, b, a]), ("insert", 1, 2))
        self.assertEqual(history.arrival([c, b, a], [d, c, b]), ("insert", 1, 2))  # trimmed
        self.assertEqual(history.arrival([b, a], [E("2", "edited"), a]), ("rebuild",))
        self.assertEqual(history.arrival([], [a]), ("rebuild",))


@needs_gtk
class Config(unittest.TestCase):
    """xhisperrc as xhisper.sh reads it, through xhisper-learn's one reader."""

    def rc(self, text):
        d = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, d, True)
        path = os.path.join(d, "xhisperrc")
        with open(path, "w", encoding="utf-8") as f:
            f.write(text)
        patcher = mock.patch.object(history.LEARN, "CONFIG_FILE", path)
        patcher.start()
        self.addCleanup(patcher.stop)

    def test_one_implementation(self):
        self.assertIsNotNone(history.LEARN)
        self.assertTrue(os.path.samefile(history.LEARN.__file__, os.path.join(HERE, "..", "xhisper-learn")))

    def test_rule(self):
        self.rc('# history-size : 5\nhistory-size : 50 # mine\ntyping-wpm : "60"\nstats : false\n'
                'history-size : 30\nbroken line\nstart-sound : "/a b/c #1.aiff" # x\nx : a#b\n'
                "  stt-url  :  https://h:8080/v1  \nq : 'single' # c\n")
        self.assertEqual(history.config_value("history-size"), "30")       # last line wins, comment skipped
        self.assertEqual(history.config_value("typing-wpm"), "60")         # quoted
        self.assertEqual(history.config_value("start-sound"), "/a b/c #1.aiff")
        self.assertEqual(history.config_value("x"), "a#b")                 # no whitespace before #
        self.assertEqual(history.config_value("stt-url"), "https://h:8080/v1")
        self.assertEqual(history.config_value("q"), "'single'")            # single quotes stay
        self.assertEqual(history.config_value("broken line"), "")          # no colon: empty value
        self.assertIsNone(history.config_value("absent"))
        self.assertEqual(history.config_value("absent", "d"), "d")

    def test_history_size(self):
        cases = {"": 20, "history-size : 30\n": 30, "history-size : 0\n": 0, "history-size : lots\n": 0,
                 "history-size :\n": 0, "history-size : 5.0\n": 0, "history-size : -3\n": -3,
                 "history-size : +7\n": 7, "history-size : 1_0\n": 0, "history-size : 9 # n\n": 9,
                 'history-size : "12"\n': 12, "history-size : 40\nhistory-size : x\n": 0}
        for text, size in cases.items():
            self.rc(text)
            self.assertEqual(history.history_size(), size, text)

    def test_typing_wpm_and_stats(self):
        for text, wpm in {"": 40, 'typing-wpm : "60"\n': 60, "typing-wpm : 75\n": 75, "typing-wpm : 0\n": 40,
                          "typing-wpm : -5\n": 40, "typing-wpm : fast\n": 40, "typing-wpm :\n": 40,
                          "typing-wpm : 50.5\n": 40}.items():
            self.rc(text)
            self.assertEqual(history.typing_wpm(), wpm, text)
        for text, on in {"": True, "stats :\n": True, "stats : true\n": True, "stats : false\n": False,
                         "stats : yes\n": False}.items():
            self.rc(text)
            self.assertEqual(history.stats_enabled(), on, text)

    def test_history_size_matches_the_shell(self):
        # xhisper.sh keeps history when `[ "$history_size" -gt 0 ]` holds.
        for value in ("20", "0", "lots", "", "5.0", "-3", "+7", "007"):
            shell = subprocess.run(["bash", "-c", '[ "$1" -gt 0 ] 2>/dev/null', "_", value]).returncode == 0
            self.rc("history-size : %s\n" % value)
            self.assertEqual(history.history_size() > 0, shell, value)


@needs_gtk
class Layout(unittest.TestCase):
    """macos/tests/main.swift "HistoryLayout", "History list moves", "Two panes", "Tabs"."""

    def test_sizes(self):
        self.assertEqual((history.DEFAULT_SIZE, history.MIN_SIZE), ((720, 500), (600, 360)))
        self.assertEqual(history.restored_size(None), (720, 500))
        self.assertEqual(history.restored_size((440, 520)), (720, 500))  # the old one-pane window
        self.assertEqual(history.restored_size((900, 340)), (720, 500))
        self.assertEqual(history.restored_size((600, 360)), (600, 360))
        self.assertEqual(history.restored_size((980, 640)), (980, 640))
        self.assertEqual((history.LIST_WIDTH, history.ROW_HEIGHT), (274, 34))
        self.assertEqual((history.row_fill(True, True), history.row_fill(False, True)), (0.09, 0.04))
        self.assertEqual((history.row_fill(True, False), history.row_fill(False, False)), (0.09, 0))

    def test_moves(self):
        m = history.move_target
        self.assertEqual((m(0, -1, 5), m(0, 1, 5), m(4, 1, 5), m(3, 0, 0), m(7, -1, 3)), (0, 1, 4, 0, 2))

    def test_arrival(self):
        E = history.Entry
        ea, eb, ec, ed, ee = (E("t%d" % i, x) for i, x in enumerate("abcde", 1))
        arr = history.arrival
        self.assertEqual(arr([ec, eb, ea], [ec, eb, ea]), ("same",))
        self.assertEqual(arr([ec, eb, ea], [ed, ec, eb, ea]), ("insert", 1, 3))
        self.assertEqual(arr([ec, eb, ea], [ee, ed, ec, eb, ea]), ("insert", 2, 3))
        self.assertEqual(arr([ec, eb, ea], [ed, ec, eb]), ("insert", 1, 2))
        self.assertEqual(arr([ec, eb, ea], [ec, eb]), ("insert", 0, 2))
        self.assertEqual(arr([ec, eb, ea], [ec, E("t2", "B"), ea]), ("rebuild",))
        self.assertEqual(arr([ec, eb, ea], [ee, ed]), ("rebuild",))
        self.assertEqual((arr([], [ea]), arr([ea], []), arr([eb, ea], [ea, eb])), (("rebuild",),) * 3)
        t = history.target_after_arrival
        self.assertEqual((t(0, 2, 5), t(3, 2, 5), t(4, 1, 4)), (0, 5, 0))
        self.assertEqual((t(0, 1, 5, pinned=True), t(4, 1, 4, pinned=True)), (1, 0))
        self.assertEqual((history.new_chip_label(1), history.new_chip_label(3)), ("1 new", "3 new"))
        self.assertEqual(history.arrival_motion(True, False), (True, False))
        self.assertEqual(history.arrival_motion(True, True), (False, True))
        self.assertEqual(history.arrival_motion(False, True), (False, False))

    def test_list_items(self):
        E = history.Entry
        listed = [E("2026-10-12T17:59:00+0000", "a"), E("2026-10-12T09:00:00+0000", "b"), E("garbage", "c"),
                  E("2026-10-11T23:59:00+0000", "d"), E("2026-10-10T09:00:00+0000", "e")]
        items = lambda entries: history.list_items(entries, NOON, UTC)
        self.assertEqual(items(listed), [("day", "Today"), ("entry", 0), ("entry", 1), ("entry", 2),
                                         ("day", "Yesterday"), ("entry", 3), ("day", "Saturday 10 October"),
                                         ("entry", 4)])
        self.assertEqual(items([]), [])
        self.assertEqual(items([E("garbage", "x"), listed[0]]), [("entry", 0), ("day", "Today"), ("entry", 1)])
        self.assertEqual(items([E("2026-11-01T09:00:00+0000", "f"), listed[0]]),
                         [("day", "Today"), ("entry", 0), ("entry", 1)])
        shown = [("day", "Today"), ("entry", 0), ("entry", 1), ("day", "Yesterday"), ("entry", 2)]
        kp = history.kept_positions
        self.assertEqual((kp(shown, 3), kp(shown, 2), kp(shown, 1)), ([0, 1, 2, 3, 4], [0, 1, 2], [0, 1]))
        self.assertEqual(kp([("entry", 0), ("day", "Today"), ("entry", 1)], 1), [0])
        sp = history.arrival_splice
        self.assertEqual(sp([("day", "Today"), ("entry", 1), ("entry", 2), ("day", "Yesterday"), ("entry", 3)],
                            [("day", "Today"), ("entry", 0), ("entry", 1), ("entry", 2), ("day", "Yesterday"),
                             ("entry", 3)], 1), ([("entry", 0)], 1))
        self.assertEqual(sp([("day", "Yesterday"), ("entry", 2)],
                            [("day", "Today"), ("entry", 0), ("entry", 1), ("day", "Yesterday"), ("entry", 2)], 2),
                         ([("day", "Today"), ("entry", 0), ("entry", 1)], 0))
        self.assertEqual(sp([("day", "Today"), ("entry", 0)], [("day", "Today"), ("entry", 0)], 0), ([], 0))
        self.assertIsNone(sp([("day", "Today"), ("entry", 1)],
                             [("day", "Today"), ("entry", 0), ("day", "Yesterday"), ("entry", 1)], 1))
        self.assertIsNone(sp([("entry", 1)], [("day", "Today"), ("entry", 0)], 1))
        sel = history.selection_after_rebuild
        new = [E("new", "n")]
        self.assertEqual(sel(listed[3], 3, new + listed), 4)
        self.assertEqual(sel(listed[0], 0, new + listed), 0)
        self.assertEqual(sel(listed[4], 4, listed[:2]), 0)
        self.assertEqual(sel(None, 0, []), 0)
        self.assertEqual(sel(listed[0], 0, new + listed, pinned=True), 1)
        saved = listed[0]._replace(text="a, edited")
        self.assertEqual(sel(saved, 0, new + [saved] + listed[1:], pinned=True), 1)
        self.assertEqual(sel(listed[2], 2, new, pinned=True), 0)

    def test_footer_and_empty(self):
        kl = history.kept_label
        self.assertEqual((kl(8, 20), kl(25, 20), kl(5, 0), kl(20, 20), kl(3, -1)),
                         ("8 of 20 kept", "25 kept", "History is off", "20 of 20 kept", "History is off"))
        self.assertEqual(history.empty_body(20),
                         "Hold your dictation hotkey and speak. Your last 20 dictations will show up here.")
        self.assertEqual(history.empty_body(1),
                         "Hold your dictation hotkey and speak. Your last dictation will show up here.")
        self.assertEqual(history.empty_body(0), "History is off (history-size : 0 in xhisperrc).")
        hints = lambda *a: [k + " " + t for k, t in history.footer_hints(*a)]
        self.assertEqual(hints("history", False, False, True), ["↑↓ Move", "↩ Paste", "⇥ Stats", "esc Close"])
        self.assertEqual(hints("history", False, False, False), ["↑↓ Move", "↩ Copy", "⇥ Stats", "esc Close"])
        self.assertEqual(hints("history", False, True, True), ["⇥ Stats", "esc Close"])
        self.assertEqual(hints("history", True, False, True), ["↩ Save", "⇧↩ New line", "esc Cancel"])
        self.assertEqual(hints("stats", False, False, True), ["⇥ History", "esc Close"])
        self.assertEqual(hints("stats", False, True, False), ["⇥ History", "esc Close"])
        self.assertEqual(history.footer_text("stats", 8, 20), "Counts only, never your text")
        self.assertEqual((history.footer_text("history", 8, 20), history.footer_text("history", 3, 0)),
                         ("8 of 20 kept", "History is off"))

    def test_actions_and_tabs(self):
        ra = history.rebuild_actions
        self.assertTrue(ra(True, False, False, False) and ra(False, True, False, False) and ra(False, False, True, True))
        self.assertFalse(ra(False, False, False, True) or ra(False, False, True, False))
        self.assertEqual((history.initial_tab(["--stats"]), history.initial_tab([])), ("stats", "history"))
        self.assertEqual((history.after_tab_key("history", False), history.after_tab_key("stats", False)),
                         ("stats", "history"))
        self.assertEqual(history.after_tab_key("history", True), "history")
        self.assertEqual((history.after_raise("history", "stats", False), history.after_raise("stats", "history", False)),
                         ("stats", "history"))
        self.assertEqual((history.after_raise("history", "stats", True), history.after_raise("stats", "stats", False)),
                         ("history", "stats"))
        self.assertEqual(history.TOAST_HOLDS, {"saved": 1.8, "learned": 3.5, "failed": 6, "unlearned": 1.8})


PARIS = None
try:
    from zoneinfo import ZoneInfo
    PARIS = ZoneInfo("Europe/Paris")
except Exception:  # no tz database
    pass
needs_tz = unittest.skipIf(PARIS is None, "no Europe/Paris zone")
FRI = datetime(2026, 12, 11, 10, 0, tzinfo=timezone(timedelta(hours=1)))


def L(time, outcome="pasted", words=10, raw=12, secs=5.0, app="", lang="", stp=1.0):
    """A dictation line as xhisper.sh writes it."""
    return json.dumps({"time": time, "event": "dictation", "outcome": outcome, "seconds": secs, "words": words,
                       "raw_words": raw, "app": app, "language": lang, "stop_to_paste": stp})


def Ev(time, event, count):
    """A learned / unlearned line as xhisper-learn writes it."""
    return json.dumps({"time": time, "event": event, "count": count})


def summ(lines, range_, now=FRI):
    return history.Summary([history.parse_stats_line(l) for l in lines if history.parse_stats_line(l)],
                           range_, now, PARIS)


@needs_gtk
class StatsStore(unittest.TestCase):
    """macos/tests/main.swift "StatsStore": stats.jsonl, counts only."""

    def test_read(self):
        good = history.parse_stats_line(L("2026-12-11T09:14:05+0100", words=31, raw=34, secs=12.4,
                                          app="com.google.Chrome", lang="en", stp=1.42))
        self.assertEqual((good.outcome, good.words, good.raw_words, good.seconds, good.app, good.stop_to_paste),
                         ("pasted", 31, 34, 12.4, "com.google.Chrome", 1.42))
        self.assertEqual((good.event, good.language, good.date),
                         ("dictation", "en", history.stamp_date("2026-12-11T09:14:05+0100")))
        self.assertEqual(history.parse_stats_line(Ev("2026-12-11T09:15:40+0100", "learned", 2)).count, 2)
        self.assertEqual(history.parse_stats_line(Ev("2026-12-11T09:15:40+0100", "unlearned", 1)).event, "unlearned")

    def test_bad_lines(self):
        t = '"time":"2026-12-11T09:14:05+0100"'
        for bad in ("not json", "{}", '{%s,"event":"dicta' % t,
                    '{"time":"garbage","event":"dictation","outcome":"pasted"}', '{%s,"event":"party"}' % t,
                    '{%s,"event":"dictation","outcome":"lost"}' % t, '{%s,"event":"dictation"}' % t,
                    '{"time":12,"event":"learned","count":1}', "[1,2]", ""):
            self.assertIsNone(history.parse_stats_line(bad), bad)

    def test_odd_values(self):
        t = '"time":"2026-12-11T09:14:05+0100"'
        odd = history.parse_stats_line('{%s,"event":"dictation","outcome":"pasted","words":-5,"raw_words":"12",'
                                       '"stop_to_paste":null,"text":"secret"}' % t)
        self.assertEqual((odd.words, odd.raw_words, odd.seconds, odd.stop_to_paste), (0, 0, 0, None))
        odd2 = history.parse_stats_line('{%s,"event":"dictation","outcome":"silent","seconds":true,"words":2.5,'
                                        '"raw_words":1e300,"app":7,"language":null}' % t)
        self.assertEqual((odd2.seconds, odd2.words, odd2.raw_words, odd2.app, odd2.language, odd2.stop_to_paste),
                         (0, 0, 0, "", "", None))
        self.assertEqual(history.parse_stats_line('{%s,"event":"learned","count":-3}' % t).count, 0)
        self.assertIsNone(history.parse_stats_line('{%s,"event":"dictation","outcome":"pasted","stop_to_paste":-1}'
                                                   % t).stop_to_paste)
        self.assertEqual(history.parse_stats_line('{%s,"event":"dictation","outcome":"pasted","language":"English"}'
                                                  % t).language, "english")

    def test_load(self):
        self.assertEqual(history.load_stats("/nonexistent/stats.jsonl"), [])
        d = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, d, True)
        path = os.path.join(d, "stats.jsonl")
        with open(path, "w", encoding="utf-8") as f:
            f.write("\n".join([L("2026-12-11T09:00:00+0100", words=1), '{"time":"2026-12-11T09:0', "",
                               Ev("2026-12-11T09:01:00+0100", "learned", 1), L("2026-12-10T09:00:00+0100", words=3)])
                    + "\n")
        loaded = history.load_stats(path)
        self.assertEqual([l.event for l in loaded], ["dictation", "learned", "dictation"])
        self.assertEqual((loaded[0].words, loaded[-1].words), (1, 3))

    @needs_tz
    def test_fixture(self):
        # The Mac's snapshot fixture: every line reads, counts only, every block.
        path = os.path.join(HERE, "..", "macos", "tests", "fixtures", "stats.jsonl")
        with open(path, encoding="utf-8") as f:
            text = f.read()
        lines = history.load_stats(path)
        self.assertTrue(len(lines) > 150 and len(lines) == len(text.split("\n")) - 1 and '"text"' not in text)
        s = history.Summary(lines, "all", FRI, PARIS)
        self.assertEqual((s.weeks, len(s.apps), s.apps[-1].key), (26, 5, ""))
        self.assertIn("Arabic", [x.key for x in s.languages])
        self.assertTrue(s.silent > 0 and s.failed > 0 and s.learned > 0)


@needs_gtk
@needs_tz
class Summary(unittest.TestCase):
    """macos/tests/main.swift "StatsSummary", "Shares", "Outcome copied"."""

    def test_ranges(self):
        self.assertEqual([history.RANGE_TITLES[r] for r in history.RANGES], ["7 days", "30 days", "All"])
        wk = summ([L("2026-12-11T09:00:00+0100", words=10), L("2026-12-11T09:30:00+0100", words=20),
                   L("2026-12-10T12:00:00+0100", words=5), L("2026-12-05T12:00:00+0100", words=7),
                   L("2026-12-04T12:00:00+0100", words=100)], "7")
        self.assertEqual((len(wk.buckets), wk.buckets[-1].words, wk.buckets[-1].dictations, wk.buckets[0].words),
                         (7, 30, 2, 7))
        self.assertEqual((wk.words, wk.dictations), (42, 4))  # the 8th day back is out
        self.assertEqual(wk.buckets[0].start, date(2026, 12, 5))
        self.assertTrue(all(b.days == 1 for b in wk.buckets) and wk.weeks == 0)
        self.assertEqual(len(summ([L("2026-12-04T12:00:00+0100", words=100)], "30").buckets), 30)
        self.assertEqual(history.chart_label(wk), "Words per day, the last 7 days: 42 in total, most 30.")

    def test_calendar_days(self):
        dst = summ([L("2026-10-25T23:30:00+0100", words=3), L("2026-10-26T00:10:00+0100", words=4)], "30",
                   datetime(2026, 10, 30, 11, 0, tzinfo=UTC))
        self.assertEqual(len({b.start for b in dst.buckets}), 30)
        self.assertEqual((dst.buckets[24].words, dst.buckets[25].words), (3, 4))  # a 25 hour day is one bar
        spring = summ([L("2026-03-29T00:30:00+0100", words=2), L("2026-03-29T23:30:00+0200", words=6)], "7",
                      datetime(2026, 3, 31, 10, 0, tzinfo=UTC))
        self.assertEqual((spring.buckets[4].words, spring.buckets[4].start), (8, date(2026, 3, 29)))
        self.assertEqual(summ([L("2026-12-12T09:00:00+0100", words=9)], "7").buckets[-1].words, 9)  # tomorrow: today
        far = summ([L("2031-01-01T09:00:00+0100", words=9)], "all")
        self.assertEqual((len(far.buckets), far.words), (1, 9))
        one = summ([L("2026-12-11T09:00:00+0100")], "all")
        self.assertEqual((len(one.buckets), one.weeks), (1, 1))
        self.assertEqual(len(summ([L("2026-06-13T12:00:00+0200")], "all").buckets), 26)
        old = summ([L("2024-12-11T12:00:00+0100")], "all")
        self.assertEqual((len(old.buckets), old.buckets[0].days, old.weeks), (35, 21, 105))
        self.assertEqual((old.buckets[0].words, old.buckets[-1].start), (10, date(2026, 11, 21)))
        self.assertEqual(summ([L("2026-12-11T09:00:00+0100", words=1), L("2024-12-11T12:00:00+0100", words=2)],
                              "all").weeks, 105)
        self.assertEqual(history.chart_label(old), "Words per 3 weeks, 105 weeks: 10 in total, most 10.")

    def test_outcomes(self):
        # Only delivered lines count words, time and shares; cancelled lines
        # are recorded but never shown; silent and failed only as such.
        mix = summ([L("2026-12-11T09:00:00+0100", words=31, raw=34, secs=12),
                    L("2026-12-11T09:01:00+0100", words=12, raw=10, secs=4),
                    L("2026-12-11T09:02:00+0100", "silent", words=0, raw=0, secs=3, stp=None),
                    L("2026-12-11T09:03:00+0100", "silent", words=0, raw=0, secs=3, stp=None),
                    L("2026-12-11T09:04:00+0100", "failed", words=0, raw=0, secs=2, stp=None),
                    L("2026-12-11T09:05:00+0100", "cancelled", words=0, raw=0, secs=1, stp=None),
                    Ev("2026-12-11T09:06:00+0100", "learned", 3), Ev("2026-12-11T09:07:00+0100", "unlearned", 1)], "7")
        self.assertEqual((mix.dictations, mix.silent, mix.failed, mix.seconds), (2, 2, 1, 16))
        self.assertEqual((mix.trimmed, mix.learned), (3, 2))
        self.assertEqual(summ([Ev("2026-12-11T09:07:00+0100", "unlearned", 5)], "7").learned, 0)
        self.assertEqual([("%s %s" % f) for f in history.figures(mix)],
                         ["2 dictations", "%d words a minute" % history.rounded(43 / (16 / 60)),
                          "1.0 s from stop to paste"])
        cancelled = summ([L("2026-12-11T09:00:00+0100", "cancelled", words=40, app="a", lang="en")], "7")
        self.assertEqual((cancelled.words, cancelled.dictations, cancelled.seconds, cancelled.apps,
                          cancelled.languages, cancelled.is_empty), (0, 0, 0, [], [], False))

    def test_median_and_empty(self):
        med = lambda v: summ([L("2026-12-11T09:0%d:00+0100" % i, stp=x) for i, x in enumerate(v)], "7").stop_to_paste
        self.assertEqual((med([0.8, 9.0, 1.4]), med([1.0, 2.0]), summ([], "7").stop_to_paste), (1.4, 1.5, None))
        self.assertTrue(summ([L("2026-11-01T09:00:00+0100")], "7").is_empty)
        self.assertFalse(summ([L("2026-11-01T09:00:00+0100")], "all").is_empty)
        self.assertTrue(summ([], "all").is_empty)
        self.assertFalse(summ([Ev("2026-12-11T09:07:00+0100", "learned", 1)], "7").is_empty)
        self.assertFalse(summ([L("2026-12-11T09:00:00+0100", "cancelled")], "7").is_empty)

    def test_shares(self):
        sh = lambda s: ["%s:%d" % x for x in s]
        self.assertEqual(sh(history.shares({"a": 584, "b": 233, "c": 119, "d": 46, "e": 10, "": 8}, 4)),
                         ["a:58", "b:23", "c:12", "d:5", ":2"])
        self.assertEqual(sh(history.shares({"a": 1, "b": 1, "c": 1}, 4)), ["a:34", "b:33", "c:33"])
        self.assertEqual((history.shares({"": 10}, 4), history.shares({}, 4), history.shares({"a": 0, "": 0}, 4)),
                         ([], [], []))
        self.assertEqual(sh(history.shares({"a": 5, "b": 0}, 4)), ["a:100"])
        by_app = summ([L("2026-12-11T09:00:00+0100", words=30, app="com.apple.TextEdit", lang="en"),
                       L("2026-12-11T09:01:00+0100", words=10, app="", lang="english"),
                       L("2026-12-11T09:02:00+0100", words=10, app="com.apple.Safari", lang="fr")], "7")
        self.assertEqual(sh(by_app.apps), ["com.apple.TextEdit:60", "com.apple.Safari:20", ":20"])
        self.assertEqual(sh(by_app.languages), ["English:80", "French:20"])
        plain = summ([L("2026-12-11T09:00:00+0100")], "7")
        self.assertEqual((plain.apps, plain.languages), ([], []))
        unknown = summ([L("2026-12-11T09:00:00+0100", words=30, lang="en"), L("2026-12-11T09:01:00+0100", words=70)],
                       "7")
        self.assertEqual(sh(unknown.languages), ["English:100"])
        not_pasted = summ([L("2026-12-11T09:00:00+0100", "silent", words=30, app="com.apple.TextEdit", lang="en"),
                           L("2026-12-01T09:00:00+0100", words=30, app="com.apple.Notes", lang="fr")], "7")
        self.assertEqual((not_pasted.apps, not_pasted.languages), ([], []))

    def test_copied_counts_like_pasted(self):
        line = history.parse_stats_line(L("2026-12-11T09:20:00+0100", "copied", words=7, raw=9, secs=3, app="c.d",
                                          lang="fr", stp=3.0))
        self.assertEqual((line.outcome, line.words, line.stop_to_paste), ("copied", 7, 3.0))
        self.assertEqual(history.DELIVERED, ("pasted", "copied"))
        both = summ([L("2026-12-11T09:00:00+0100", words=10, raw=12, secs=5, app="a.b", lang="en", stp=1.0),
                     L("2026-12-11T09:20:00+0100", "copied", words=7, raw=9, secs=3, app="c.d", lang="fr", stp=3.0)],
                    "7")
        self.assertEqual((both.words, both.dictations, both.seconds, both.trimmed, both.stop_to_paste),
                         (17, 2, 8, 4, 2.0))
        self.assertEqual((both.buckets[-1].words, both.buckets[-1].dictations), (17, 2))
        self.assertEqual(["%s:%d" % x for x in both.apps], ["a.b:59", "c.d:41"])
        self.assertEqual(["%s:%d" % x for x in both.languages], ["English:59", "French:41"])
        self.assertEqual((both.silent, both.failed), (0, 0))


@needs_gtk
class StatsFormat(unittest.TestCase):
    """macos/tests/main.swift "StatsFormat", "StatsChart"."""

    def test_words(self):
        n = history.group_number
        self.assertEqual((n(12345), n(999), n(0), n(1234567)), ("12,345", "999", "0", "1,234,567"))
        d = history.duration
        self.assertEqual((d(42), d(0), d(59.6), d(3540), d(3570), d(5000)),
                         ("42 s", "0 s", "1 min", "59 min", "1 h 0 min", "1 h 23 min"))
        h = history.headline
        self.assertEqual((h(12345, "30", 0), h(1, "7", 0)), ("12,345 words in the last 30 days", "1 word in the last 7 days"))
        self.assertEqual((h(500, "all", 26), h(500, "all", 1)), ("500 words in 26 weeks", "500 words in 1 week"))
        nb = lambda s: s.replace(" ", " ")
        sub = history.subline(5000, 12000, 40)
        self.assertEqual(nb(sub), "Said in 1 h 23 min. Typing them would have taken about 5 h 0 min.")
        self.assertIn("1 h 23 min.", sub)
        self.assertEqual(nb(history.subline(60, 80, 0)), "Said in 1 min. Typing them would have taken about 2 min.")
        self.assertEqual(history.subline(60, 80, -3), history.subline(60, 80, 40))
        self.assertEqual(history.subline(0, 0, 40), "Nothing pasted in this range.")
        self.assertEqual((history.words_per_minute(300, 120), history.words_per_minute(10, 0)), ("150", "–"))
        self.assertEqual((history.stop_to_paste_text(1.42), history.stop_to_paste_text(None)), ("1.4 s", "–"))
        ln = history.language_name
        self.assertEqual((ln("en"), ln("english"), ln("ar"), ln("")), ("English", "English", "Arabic", ""))
        self.assertEqual((ln("fr"), ln("french"), ln("haitian creole"), ln("ht")),
                         ("French", "French", "Haitian Creole", "Haitian Creole"))
        self.assertEqual((history.fallback_app_name("com.google.Chrome"), history.fallback_app_name("")), ("Chrome", ""))

    def test_buckets_and_blocks(self):
        sat = history.Bucket(date(2026, 12, 5), 1, 1204, 14)
        week = history.Bucket(date(2026, 12, 5), 7)
        fortnight = history.Bucket(date(2026, 11, 28), 14, 40, 1)
        self.assertEqual([history.bucket_label(b) for b in (sat, week, fortnight)],
                         ["Sat 5 Dec", "Week to 11 Dec", "2 weeks to 11 Dec"])
        self.assertEqual([history.tip_detail(b) for b in (sat, fortnight, week)],
                         ["1,204 words, 14 dictations", "40 words, 1 dictation", "nothing dictated"])
        self.assertEqual(history.axis([sat, sat], "7"), ("Sat 5 Dec", "Today"))
        self.assertEqual(history.axis([week], "all"), ("December", "This week"))
        self.assertEqual(history.axis([], "30"), ("", "Today"))
        self.assertEqual([history.empty_title(r) for r in ("all", "7", "30")],
                         ["No stats yet", "Nothing in the last 7 days", "Nothing in the last 30 days"])
        self.assertEqual(history.stats_empty_body(True),
                         "Dictate something and the counts show up here. Counts only, never your text.")
        self.assertEqual(history.stats_empty_body(False), "Stats are off (stats : false in xhisperrc).")
        self.assertEqual([history.percent_text(p) for p in (58, 100, 0)], ["58 %", "100 %", "<1 %"])
        self.assertEqual(history.language_key(history.Share("English", 81)), "English 81 %")
        self.assertEqual(history.language_key(history.Share("", 2)), "Other 2 %")
        an = history.share_app_name
        self.assertEqual(an(history.Share("", 2), lambda _k: "x"), "Other")
        self.assertEqual(an(history.Share("gedit,Gedit", 2), lambda _k: "Text Editor"), "Text Editor")
        self.assertEqual(an(history.Share("com.example.gone", 2), lambda _k: None), "gone")
        fg = lambda f: ["%s %s" % x for x in f]
        self.assertEqual(fg(history.did(1234, 1, 0, 2)),
                         ["1,234 words trimmed", "1 word learned", "0 silent takes dropped", "2 failed"])
        self.assertEqual(fg(history.did(1, 2, 1, 1)),
                         ["1 word trimmed", "2 words learned", "1 silent take dropped", "1 failed"])
        self.assertEqual(history.did(0, 0, 0, 0), [])

    @needs_tz
    def test_figures_without_time(self):
        s = summ([L("2026-12-11T09:00:00+0100", secs=0, stp=None)], "7")
        self.assertEqual(["%s %s" % f for f in history.figures(s)],
                         ["1 dictation", "– words a minute", "– from stop to paste"])

    def test_chart(self):
        self.assertEqual((history.chart_gap(7), history.chart_gap(26), history.chart_gap(30)), (6, 6, 4))
        self.assertEqual(history.bar_width(7, 344), 26)
        self.assertAlmostEqual(history.bar_width(30, 344), 7.6)
        self.assertEqual(history.bar_width(52, 100), 2)
        bh = history.bar_height
        self.assertEqual((bh(0, 100), bh(50, 100), bh(1, 1000), bh(5, 0), bh(100, 100)), (4, 90, 4, 4, 180))
        op = history.bar_opacity
        self.assertEqual((op(True, False, False), op(False, False, False), op(False, False, True), op(False, True, False),
                          op(True, True, False)), (1, 0.46, 1, 0.3, 1))
        col = history.chart_column
        self.assertEqual((col(172, 7, 344), col(2, 7, 344), col(63, 7, 344), col(280.9, 7, 344), col(281, 7, 344),
                          col(100, 0, 344)), (3, None, 0, 6, None, None))


@needs_gtk
class Paste(unittest.TestCase):
    def test_terminal_classes(self):
        for klass in ("tilix,Tilix", "gnome-terminal-server,Gnome-terminal", "kitty,kitty", "st,St"):
            self.assertTrue(history.is_terminal_class(klass), klass)
        for klass in ("gedit,Gedit", "google-chrome,Google-chrome", "", "code,Code"):
            self.assertFalse(history.is_terminal_class(klass), klass)

    def test_desktop_match(self):
        infos = [("google-chrome", "", "chrome"), ("org.gnome.TextEditor", "gnome-text-editor", "editor"),
                 ("org.gnome.Terminal", "", "terminal"), ("firefox_firefox", "firefox", "firefox")]
        m = lambda klass: (history.match_desktop(klass, infos) or (None, None, None))[2]
        self.assertEqual(m("google-chrome,Google-chrome"), "chrome")      # the desktop id
        self.assertEqual(m("gnome-text-editor,Gnome-text-editor"), "editor")  # StartupWMClass
        self.assertEqual(m("Navigator,firefox"), "firefox")               # the class before the instance
        self.assertEqual(m("terminal"), "terminal")                       # the id's last dotted part
        self.assertIsNone(m("gone,Gone"))
        self.assertIsNone(m(""))
        self.assertEqual(history.class_candidates("google-chrome,Google-chrome"), ["google-chrome"])
        self.assertEqual(history.class_candidates("Navigator,firefox"), ["firefox", "navigator"])

    def test_app_name(self):
        self.assertEqual(history.app_name("google-chrome,Google-chrome"), "Google Chrome")
        self.assertEqual(history.app_name("gedit"), "Gedit")
        self.assertEqual(history.app_name(""), "the app")


class Pill(unittest.TestCase):
    def test_handoff_round_trip(self):
        self.assertEqual(notify.decode_handoff(notify.encode_handoff("silent", 3500)), ("silent", 3500))
        self.assertEqual(notify.decode_handoff(notify.encode_handoff("done", 0)), ("done", 0))
        self.assertIsNone(notify.decode_handoff(""))
        self.assertTrue(notify.ack_accepted("error 1", "error"))
        self.assertFalse(notify.ack_accepted("error 0", "error"))
        self.assertIsNone(notify.ack_accepted("silent 1", "error"))  # another state's answer

    def test_accepts(self):
        self.assertTrue(notify.accepts("recording", "silent"))
        self.assertTrue(notify.accepts("editing", "done"))
        self.assertFalse(notify.accepts("learned", "silent"))
        self.assertFalse(notify.accepts("silent", "error"))

    def test_close_delay(self):
        self.assertAlmostEqual(notify.close_delay("silent", 3500), 3.18)
        self.assertEqual(notify.close_delay("cancelled", 0), 0.9)
        self.assertIsNone(notify.close_delay("recording", 0))
        self.assertEqual(notify.close_delay("error", 200), 0.1)

    def test_geometry(self):
        self.assertEqual(notify.BAR_BLOCK, 116)
        self.assertEqual(notify.LABEL_X, 144)
        chip = notify.chip_rect(310, 60)
        self.assertEqual(chip, (243, 7, 60, 24))
        self.assertEqual(notify.hit_rect(310, chip), (237, 0, 73, 38))

    def test_curves(self):
        for curve in (notify.CURVE_OUT, notify.CURVE_IN, notify.CURVE_STD):
            self.assertEqual(curve(0), 0)
            self.assertEqual(curve(1), 1)
            values = [curve(i / 20) for i in range(21)]
            self.assertEqual(values, sorted(values))
        self.assertGreater(notify.CURVE_OUT(0.2), 0.5)
        self.assertLess(notify.CURVE_IN(0.2), 0.1)

    def test_bars(self):
        self.assertEqual([notify.ridge(i) for i in range(9)], [4, 5, 6, 7, 8, 7, 6, 5, 4])
        self.assertEqual(notify.still_height("cancelled", 3), notify.MIN_BAR)
        for i in range(notify.NUM_BARS):
            self.assertTrue(8 <= notify.slow_wave(i, 0.3) <= 16)
            self.assertTrue(notify.MIN_BAR <= notify.live_height(1.0, i) <= notify.MAX_BAR)


class DoubleTap(unittest.TestCase):
    def test_second_tap_after_a_start(self):
        tap = hotkey.DoubleTap()
        self.assertFalse(tap.fired(10.0, recording_live=False))  # starts a recording
        self.assertTrue(tap.fired(10.4, recording_live=True))    # opens History

    def test_too_slow(self):
        tap = hotkey.DoubleTap()
        self.assertFalse(tap.fired(10.0, recording_live=False))
        self.assertFalse(tap.fired(10.6, recording_live=True))   # a normal stop

    def test_stop_then_start_records(self):
        tap = hotkey.DoubleTap()
        self.assertFalse(tap.fired(10.0, recording_live=True))   # stops a recording
        self.assertFalse(tap.fired(10.2, recording_live=False))  # starts the next one
        self.assertTrue(tap.fired(10.5, recording_live=True))

    def test_three_taps(self):
        tap = hotkey.DoubleTap()
        tap.fired(10.0, recording_live=False)
        self.assertTrue(tap.fired(10.2, recording_live=True))
        self.assertFalse(tap.fired(10.4, recording_live=False))  # a fresh start, not History again


if __name__ == "__main__":
    unittest.main()
