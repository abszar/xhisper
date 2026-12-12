"""Tests for the clipboard fallback in xhisper.sh (macOS and Linux): where a
finished dictation goes (paste_destination), the focus probe (probe_focus)
and the no-field branch (leave_in_clipboard).

The functions are cut out of xhisper.sh by name and run in bash with a
throwaway dir $S and fake helpers, so nothing records, pastes or reaches the
network, and the real clipboard, history and stats are never touched.

Run: python3 -m unittest discover -s tests -v   (or: make check)
"""
import os
import re
import shutil
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from test_stats import run, SCRIPT, last, needs_jq  # noqa: E402


def dest(os_name, enabled, terminal, focus):
    r = run(["paste_destination"], 'paste_destination "$A" "$B" "$C" "$D"',
            {"A": os_name, "B": enabled, "C": terminal, "D": focus})
    return r.stdout


def fake(path, body):
    with open(path, "w", encoding="utf-8") as f:
        f.write("#!/bin/bash\n" + body + "\n")
    os.chmod(path, 0o755)


class PasteDestination(unittest.TestCase):
    def test_nofield_on_mac(self):
        self.assertEqual(dest("Darwin", "true", "0", "nofield"), "clipboard")

    def test_field(self):
        self.assertEqual(dest("Darwin", "true", "0", "field"), "paste")

    def test_unknown(self):
        self.assertEqual(dest("Darwin", "true", "0", "unknown"), "paste")

    def test_no_or_odd_answer(self):
        for focus in ("", "NOFIELD", "nofield2", "usage: Xhisper"):
            self.assertEqual(dest("Darwin", "true", "0", focus), "paste", focus)

    def test_terminal(self):
        self.assertEqual(dest("Darwin", "true", "1", "nofield"), "paste")

    def test_key_off(self):
        for enabled in ("false", "", "yes", "1"):
            self.assertEqual(dest("Darwin", enabled, "0", "nofield"), "paste", enabled)

    def test_linux(self):
        self.assertEqual(dest("Linux", "true", "0", "nofield"), "clipboard")
        for focus in ("field", "unknown", ""):
            self.assertEqual(dest("Linux", "true", "0", focus), "paste", focus)
        self.assertEqual(dest("Linux", "true", "1", "nofield"), "paste")
        self.assertEqual(dest("Linux", "false", "0", "nofield"), "paste")

    def test_other_systems(self):
        self.assertEqual(dest("FreeBSD", "true", "0", "nofield"), "paste")


class Dir(unittest.TestCase):
    def setUp(self):
        self.S = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.S, True)

    def p(self, name):
        return os.path.join(self.S, name)


PROBE = ["paste_destination", "probe_focus", "log_line", "now_seconds", "elapsed_since"]


class ProbeFocus(Dir):
    def probe(self, answer="", exit_code=0, pre="", app=None):
        fake(self.p("app"), 'touch "$S/ran"\n[ -n "$ANSWER" ] && printf \'%s\\n\' "$ANSWER"\nexit ' + str(exit_code))
        body = ('OS=Darwin clipboard_when_no_field=true IS_TERMINAL=0 LOGFILE="$S/log" '
                'XHISPER_APP="${APP:-$S/app}"\n' + pre +
                '\nprobe_focus\nprintf \'%s|%s|%s\' "$FOCUS" "$FOCUS_ROLE" "$FOCUS_APP"')
        env = {"S": self.S, "ANSWER": answer}
        if app:
            env["APP"] = app
        r = run(PROBE, body, env)
        self.assertEqual(r.returncode, 0, r.stderr)
        return r.stdout

    def log(self):
        with open(self.p("log"), encoding="utf-8") as f:
            return f.read().splitlines()

    def test_three_words(self):
        self.assertEqual(self.probe("nofield AXList com.apple.finder"), "nofield|AXList|com.apple.finder")
        log = self.log()
        self.assertEqual(len(log), 1, log)
        self.assertRegex(log[0], r"^Focus: nofield \(AXList, com\.apple\.finder\), \d+\.\d+s$")

    def test_silent_binary(self):
        self.assertEqual(self.probe("", exit_code=1), "||")
        log = self.log()
        self.assertEqual(len(log), 1, log)
        self.assertRegex(log[0], r"^Focus: unknown \(-, -\), \d+\.\d+s$")

    def test_not_run_when_it_cannot_matter(self):
        for pre in ("IS_TERMINAL=1", "clipboard_when_no_field=false", "OS=FreeBSD"):
            self.assertEqual(self.probe("nofield AXList com.apple.finder", pre=pre), "||", pre)
            self.assertFalse(os.path.exists(self.p("ran")), pre)
            self.assertFalse(os.path.exists(self.p("log")), pre)

    def test_missing_binary(self):
        self.assertEqual(self.probe("nofield AXList com.apple.finder", app="/nonexistent"), "||")
        self.assertFalse(os.path.exists(self.p("log")))

    def test_stale_answer_cleared(self):
        self.assertEqual(self.probe("nofield AXList com.apple.finder",
                                    pre="FOCUS=nofield FOCUS_ROLE=AXList FOCUS_APP=x IS_TERMINAL=1"), "||")


@unittest.skipUnless(shutil.which("timeout"), "needs coreutils timeout (Linux branch)")
class ProbeFocusLinux(Dir):
    """Linux: xhisper-learn focus, capped at 0.5 s by the shell."""

    def probe(self, script, learn=None):
        fake(self.p("learn"), script)
        body = ('OS=Linux clipboard_when_no_field=true IS_TERMINAL=0 LOGFILE="$S/log" '
                'XHISPER_LEARN="${LEARN:-$S/learn}" XHISPER_APP=/nonexistent\n'
                'probe_focus\nprintf \'%s|%s|%s\' "$FOCUS" "$FOCUS_ROLE" "$FOCUS_APP"')
        env = {"S": self.S}
        if learn:
            env["LEARN"] = learn
        r = run(PROBE, body, env)
        self.assertEqual(r.returncode, 0, r.stderr)
        return r.stdout

    def log(self):
        with open(self.p("log"), encoding="utf-8") as f:
            return f.read().splitlines()

    def test_answer(self):
        out = self.probe('[ "$1" = focus ] && echo "nofield push_button org.gnome.Nautilus"')
        self.assertEqual(out, "nofield|push_button|org.gnome.Nautilus")
        self.assertRegex(self.log()[0], r"^Focus: nofield \(push_button, org\.gnome\.Nautilus\), \d+\.\d+s$")

    def test_slow_probe_is_unknown(self):
        self.assertEqual(self.probe("sleep 3; echo nofield x y"), "||")
        line = self.log()[0]
        self.assertTrue(line.startswith("Focus: unknown (-, -), "), line)
        self.assertLess(float(line.rsplit(" ", 1)[1].rstrip("s")), 1.5)

    def test_missing_learn(self):
        self.assertEqual(self.probe("echo nofield x y", learn="/nonexistent/xhisper-learn"), "||")
        self.assertFalse(os.path.exists(self.p("log")))


T = 'Hello there.\n- second "line"'
LEAVE = ["leave_in_clipboard", "log_line", "now_seconds", "elapsed_since", "count_words", "write_stats"]


@needs_jq
class LeaveInClipboard(Dir):
    def leave(self, submit=False):
        fake(self.p("clip"), 'cat > "$S/clip.out"')
        fake(self.p("app"), 'touch "$S/ran-app"')
        fake(self.p("learn"), 'touch "$S/ran-learn"')
        with open(self.p("lang"), "w", encoding="utf-8") as f:
            f.write("en")
        if submit:
            open(self.p("submit"), "w").close()
        body = ('LOGFILE="$S/log" STATS_FILE="$S/xhisper/stats.jsonl" stats=true STATS_DONE=0 OS=$(uname) '
                'RUNTIME_DIR="$S"\n'
                # A function, so the copy sees the shell's SAVED_CLIPBOARD at that moment.
                'clipfn() { printf \'%s\' "$SAVED_CLIPBOARD" > "$S/saved-at-copy"; "$S/clip"; }\n'
                'CLIP_COPY=clipfn\n'
                'show_status() { printf \'%s\\n\' "$*" >> "$S/status"; }\n'
                'XHISPER_APP="$S/app" XHISPER_LEARN="$S/learn"\n'
                'TRANSCRIPTION="$T" RAW_WORDS=6 ACTIVE_CLASS=com.apple.finder RECORDING_DURATION=4.2 '
                'LANGUAGE_FILE="$S/lang"\n'
                'STOP_TIME=$(now_seconds) SAVED_CLIPBOARD=old SUBMITFILE="$S/submit" FINAL_OVERLAY=0\n'
                'leave_in_clipboard; printf \'[%s][%s]\' "$SAVED_CLIPBOARD" "$FINAL_OVERLAY"')
        r = run(LEAVE, body, {"S": self.S, "T": T})
        self.assertEqual(r.returncode, 0, r.stderr)
        return r.stdout

    def log(self):
        with open(self.p("log"), encoding="utf-8") as f:
            return f.read()

    def test_clipboard_gets_the_plain_text(self):
        self.leave()
        with open(self.p("clip.out"), "rb") as f:
            self.assertEqual(f.read(), T.encode("utf-8"))

    def test_previous_clipboard_not_restored(self):
        self.assertEqual(self.leave(), "[][1]")

    def test_saved_clipboard_dropped_before_the_copy(self):
        # A SIGTERM between the copy and the reset must not restore the old clipboard.
        self.leave()
        with open(self.p("saved-at-copy"), encoding="utf-8") as f:
            self.assertEqual(f.read(), "")

    def test_no_enter_for_send(self):
        self.leave(submit=True)
        self.assertFalse(os.path.exists(self.p("submit")))
        self.assertIn("Send: skipped, nothing was pasted", self.log().splitlines())

    def test_no_send_line_without_send(self):
        self.leave()
        self.assertNotIn("Send:", self.log())

    def test_log_has_no_text(self):
        self.leave()
        log = self.log()
        self.assertIn("Paste: no text field focused, left in the clipboard", log.splitlines())
        self.assertTrue(any(re.match(r"^Stop to clipboard: \d+\.\d+s$", l) for l in log.splitlines()), log)
        self.assertNotIn("Hello", log)

    def test_stats_line(self):
        self.leave()
        line = last(self.p("xhisper/stats.jsonl"))
        self.assertEqual(line["outcome"], "copied")
        self.assertEqual(line["words"], 4)
        self.assertEqual(line["raw_words"], 6)
        self.assertEqual(line["app"], "com.apple.finder")
        self.assertEqual(line["language"], "en")
        self.assertEqual(line["seconds"], 4.2)
        self.assertIsInstance(line["stop_to_paste"], (int, float))

    def test_pill(self):
        self.leave()
        with open(self.p("status"), encoding="utf-8") as f:
            self.assertEqual(f.read(), "copied --timeout 3320\n")

    def test_nothing_else_runs(self):
        lp = self.p("last-paste.json")
        with open(lp, "w", encoding="utf-8") as f:
            f.write('{"time": 1, "app": "x", "last": "."}')
        with open(lp, "rb") as f:
            before = f.read()
        self.leave()
        with open(lp, "rb") as f:
            self.assertEqual(f.read(), before)
        self.assertFalse(os.path.exists(self.p("ran-app")))
        self.assertFalse(os.path.exists(self.p("ran-learn")))


class Wiring(unittest.TestCase):
    def test_probe_sits_between_history_and_spacing(self):
        with open(SCRIPT, encoding="utf-8") as f:
            src = f.read()
        saved = src.index('\nsave_history "$TRANSCRIPTION"')
        probe = src.index('\nprobe_focus\n')
        spacing = src.index('\nPASTE_TEXT="$TRANSCRIPTION"')
        self.assertTrue(saved < probe < spacing)
        branch = src[probe:spacing]
        self.assertIn('leave_in_clipboard', branch)
        self.assertIn('exit 0', branch)


if __name__ == "__main__":
    unittest.main()
