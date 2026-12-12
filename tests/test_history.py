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
from datetime import datetime, timedelta, timezone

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


@needs_gtk
class Times(unittest.TestCase):
    now = datetime(2026, 10, 18, 15, 0, 0, tzinfo=timezone(timedelta(hours=2)))

    def describe(self, delta):
        stamp = (self.now - delta).strftime("%Y-%m-%dT%H:%M:%S%z")
        return history.describe_time(stamp, now=self.now)

    def test_relative(self):
        self.assertEqual(self.describe(timedelta(seconds=20)), "Just now")
        self.assertEqual(self.describe(timedelta(seconds=-30)), "Just now")  # clock skew
        self.assertEqual(self.describe(timedelta(minutes=12)), "12 min ago")
        self.assertEqual(self.describe(timedelta(hours=2, minutes=59)), "2 h ago")

    def test_calendar(self):
        # astimezone() turns the stamp into local time; compare in that zone.
        local = lambda d: (self.now - d).astimezone()
        when = local(timedelta(hours=7))
        if when.date() == self.now.astimezone().date():
            self.assertEqual(self.describe(timedelta(hours=7)), "Today " + when.strftime("%H:%M"))
        self.assertTrue(self.describe(timedelta(days=1, hours=1)).startswith(("Yesterday ", "Today ")))
        self.assertRegex(self.describe(timedelta(days=3)), r"^(Mon|Tue|Wed|Thu|Fri|Sat|Sun) \d\d:\d\d$")
        self.assertRegex(self.describe(timedelta(days=9)), r"^\d\d [A-Z][a-z]{2} \d\d:\d\d$")

    def test_unparsable(self):
        self.assertEqual(history.describe_time("yesterday-ish"), "yesterday-ish")


@needs_gtk
class Lines(unittest.TestCase):
    def test_bullets(self):
        self.assertEqual(history.display_lines("- a\n* b\n\u2022 c\n12. d\nplain"),
                         [("\u2022", "a"), ("\u2022", "b"), ("\u2022", "c"), ("12.", "d"), (None, "plain")])

    def test_not_bullets(self):
        self.assertEqual(history.display_lines("-a\n1.5 kg"), [(None, "-a"), (None, "1.5 kg")])

    def test_rtl(self):
        self.assertTrue(history.is_rtl("مرحبا world"))
        self.assertTrue(history.is_rtl("12, שלום"))
        self.assertFalse(history.is_rtl("hello مرحبا"))
        self.assertFalse(history.is_rtl("123 !"))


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

    def test_history_size_matches_the_shell(self):
        # xhisper.sh keeps history when `[ "$history_size" -gt 0 ]` holds.
        for value in ("20", "0", "lots", "", "5.0", "-3", "+7", "007"):
            shell = subprocess.run(["bash", "-c", '[ "$1" -gt 0 ] 2>/dev/null', "_", value]).returncode == 0
            self.rc("history-size : %s\n" % value)
            self.assertEqual(history.history_size() > 0, shell, value)


@needs_gtk
class Paste(unittest.TestCase):
    def test_terminal_classes(self):
        for klass in ("tilix,Tilix", "gnome-terminal-server,Gnome-terminal", "kitty,kitty", "st,St"):
            self.assertTrue(history.is_terminal_class(klass), klass)
        for klass in ("gedit,Gedit", "google-chrome,Google-chrome", "", "code,Code"):
            self.assertFalse(history.is_terminal_class(klass), klass)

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
