"""Tests for the data xhisper.sh writes for the History | Stats window: the app
on each history line, stats.jsonl (counts only, never text), the spoken
language, and the dictation kept out of jq's argv.

The functions are cut out of xhisper.sh by name and run in bash with a
throwaway state dir, so nothing records, pastes or reaches the network (the
Language tests answer on 127.0.0.1).

Run: python3 -m unittest discover -s tests -v   (or: make check)
"""
import http.server
import json
import os
import re
import shutil
import stat
import subprocess
import tempfile
import threading
import unittest
import wave

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, "..", "xhisper.sh")
BASH = "/bin/bash" if os.path.exists("/bin/bash") else "bash"   # 3.2 on macOS


def shell_functions(*names):
    with open(SCRIPT, encoding="utf-8") as f:
        src = f.read()
    out = []
    for name in names:
        m = re.search(r"^%s\(\) \{\n.*?^\}\n" % re.escape(name), src, re.S | re.M)
        assert m, "no function %s in xhisper.sh" % name
        out.append(m.group(0))
    return "".join(out)


def run(names, body, env=None):
    return subprocess.run([BASH, "-c", shell_functions(*names) + body], capture_output=True,
                          text=True, env=dict(os.environ, **(env or {})))


def last(path):
    with open(path, encoding="utf-8") as f:
        return json.loads(f.read().splitlines()[-1])


def lines(path):
    with open(path, encoding="utf-8") as f:
        return f.read().splitlines()


HAS_JQ = shutil.which("jq") is not None
needs_jq = unittest.skipUnless(HAS_JQ, "jq not installed")


class StateDir(unittest.TestCase):
    """A fresh $S per test; PRELUDE sets the variables the functions read."""

    def setUp(self):
        self.S = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.S, True)
        self.hist = os.path.join(self.S, "xhisper", "history.jsonl")
        self.stats = os.path.join(self.S, "xhisper", "stats.jsonl")

    def sh(self, names, body, env=None, prelude=None):
        pre = prelude if prelude is not None else (
            'STATS_FILE="$S/xhisper/stats.jsonl"; HISTORY_FILE="$S/xhisper/history.jsonl"; '
            'history_size=20; stats=true; STATS_DONE=0\n')
        r = run(names, pre + body, dict({"S": self.S}, **(env or {})))
        self.assertEqual(r.returncode, 0, r.stderr)
        return r


class CountWords(unittest.TestCase):
    def words(self, text):
        return run(["count_words"], 'count_words "$T"', {"T": text}).stdout.strip()

    def test_plain(self):
        self.assertEqual(self.words("one two  three\nfour"), "4")

    def test_list_markers(self):
        self.assertEqual(self.words("- one\n* two\n\u2022 three"), "3")

    def test_arabic(self):
        self.assertEqual(self.words("السلام عليكم، هل"), "3")

    def test_empty(self):
        self.assertEqual(self.words(""), "0")


@needs_jq
class SaveHistory(StateDir):
    def test_app_key(self):
        self.sh(["save_history"], 'save_history "hello" "com.apple.TextEdit"')
        self.assertEqual(list(last(self.hist)), ["time", "text", "app"])
        self.assertEqual(last(self.hist)["app"], "com.apple.TextEdit")
        self.assertEqual(last(self.hist)["text"], "hello")

    def test_no_app(self):
        self.sh(["save_history"], 'save_history "hello" ""')
        self.assertEqual(list(last(self.hist)), ["time", "text"])

    def test_trim(self):
        self.sh(["save_history"], 'history_size=2; save_history one ""; save_history two ""; '
                'save_history three ""')
        self.assertEqual([json.loads(l)["text"] for l in lines(self.hist)], ["two", "three"])

    def test_mode(self):
        self.sh(["save_history"], 'save_history "hello" ""')
        self.assertEqual(stat.S_IMODE(os.stat(self.hist).st_mode), 0o600)

    def test_text_roundtrip(self):
        T = 'a "q" \\ b\n- c  é ع $(x) `y`'
        self.sh(["save_history"], 'save_history "$T" ""', {"T": T})
        self.assertEqual(last(self.hist)["text"], T)


class NoTranscriptInArgv(StateDir):
    def test_no_arg_text(self):
        # The dictation must never be a jq argument (visible in ps).
        with open(SCRIPT, encoding="utf-8") as f:
            self.assertNotRegex(f.read(), r"--arg (text|system)\b")

    @needs_jq
    def test_request_body(self):
        with open(os.path.join(self.S, "sys"), "w", encoding="utf-8") as f:
            f.write('SYS "x"\nline2')
        r = self.sh(["llm_request_body"],
                    'printf \'<transcript>\\nhi "there"\\n</transcript>\' | llm_request_body "$S/sys" m1')
        body = json.loads(r.stdout)
        self.assertEqual(body, {"model": "m1", "temperature": 0, "messages": [
            {"role": "system", "content": 'SYS "x"\nline2'},
            {"role": "user", "content": '<transcript>\nhi "there"\n</transcript>'}]})


@needs_jq
class WriteStats(StateDir):
    def test_pasted_line(self):
        self.sh(["write_stats"], 'write_stats pasted 12.4 31 34 com.google.Chrome en 1.42')
        line = last(self.stats)
        self.assertRegex(line.pop("time"), r"^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d[+-]\d{4}$")
        self.assertEqual(line, {"event": "dictation", "outcome": "pasted", "seconds": 12.4, "words": 31,
                                "raw_words": 34, "app": "com.google.Chrome", "language": "en",
                                "stop_to_paste": 1.42})

    def test_copied_line(self):
        self.sh(["write_stats"], 'write_stats copied 4.2 7 9 com.apple.finder en 0.93')
        line = last(self.stats)
        line.pop("time")
        self.assertEqual(line, {"event": "dictation", "outcome": "copied", "seconds": 4.2, "words": 7,
                                "raw_words": 9, "app": "com.apple.finder", "language": "en", "stop_to_paste": 0.93})

    def test_silent_line(self):
        self.sh(["write_stats"], 'write_stats silent 3.071234 0 0 "" "" ""')
        line = last(self.stats)
        self.assertEqual(line["outcome"], "silent")
        self.assertEqual(line["seconds"], 3.07)
        self.assertEqual((line["words"], line["raw_words"]), (0, 0))
        self.assertEqual((line["app"], line["language"]), ("", ""))
        self.assertIsNone(line["stop_to_paste"])

    def test_bad_numbers(self):
        self.sh(["write_stats"], 'write_stats failed "" abc "" "" "" ""')
        line = last(self.stats)
        self.assertEqual((line["seconds"], line["words"], line["raw_words"]), (0, 0, 0))

    def test_once_per_run(self):
        self.sh(["write_stats"], 'write_stats cancelled 1 0 0 "" "" ""; write_stats failed 1 0 0 "" "" ""')
        self.assertEqual(len(lines(self.stats)), 1)
        self.assertEqual(last(self.stats)["outcome"], "cancelled")

    def test_disabled(self):
        self.sh(["write_stats"], 'stats=false; write_stats pasted 1 1 1 "" "" ""')
        self.assertFalse(os.path.exists(self.stats))

    def test_modes(self):
        self.sh(["write_stats"], 'write_stats pasted 1 1 1 "" "" ""')
        self.assertEqual(stat.S_IMODE(os.stat(self.stats).st_mode), 0o600)
        self.assertEqual(stat.S_IMODE(os.stat(os.path.dirname(self.stats)).st_mode), 0o700)


class FakeWhisper(http.server.BaseHTTPRequestHandler):
    bodies = []
    reply = {"text": " hello world", "language": "English", "segments": []}

    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        FakeWhisper.bodies.append(body)
        reply = json.dumps(FakeWhisper.reply).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(reply)))
        self.end_headers()
        self.wfile.write(reply)

    def log_message(self, *args):
        pass


TRANSCRIBE = ["log_line", "now_seconds", "elapsed_since", "logging_end_and_write_to_logfile",
              "get_duration", "cut_silence", "stt_audio", "curl_auth_config", "whisper_prompt", "strip_prompt_echo",
              "looks_foreign", "stt_request", "stt_logprob", "recheck_language",
              "response_language", "stt_failed", "transcribe"]


@unittest.skipUnless(HAS_JQ and shutil.which("curl"), "curl and jq needed")
class Language(StateDir):
    def setUp(self):
        super().setUp()
        FakeWhisper.bodies = []
        FakeWhisper.reply = {"text": " hello world", "language": "English", "segments": []}
        self.server = http.server.HTTPServer(("127.0.0.1", 0), FakeWhisper)
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.addCleanup(self.server.server_close)
        self.addCleanup(self.server.shutdown)
        with wave.open(os.path.join(self.S, "a.wav"), "wb") as w:
            w.setnchannels(1)
            w.setsampwidth(2)
            w.setframerate(16000)
            w.writeframes(b"\0\0" * 16000)

    def transcribe(self, settings):
        prelude = (
            'stt_url=http://127.0.0.1:%d stt_api_key=k stt_timeout=5 RETRY_SECONDS=5 stt_local_model= transcription_prompt= '
            'long_recording_threshold=1000 OS=$(uname) RUNTIME_DIR=$S LOGFILE=$S/log '
            'LANGUAGE_FILE=$S/lang RECHECK_MARGIN=0.15 '
            'ENGLISH_HINT="Hello, this is an English dictation."\n' % self.server.server_port)
        env = {"no_proxy": "*", "NO_PROXY": "*", "http_proxy": "", "HTTP_PROXY": "",
               "all_proxy": "", "ALL_PROXY": ""}
        r = self.sh(TRANSCRIBE, settings + '\ntranscribe "$S/a.wav"', env, prelude)
        lang_path = os.path.join(self.S, "lang")
        lang = ""
        if os.path.exists(lang_path):
            with open(lang_path, encoding="utf-8") as f:
                lang = f.read()
        asked = any(b'name="response_format"' in b for b in FakeWhisper.bodies)
        return r.stdout, asked, lang

    def test_auto_model_asks_verbose(self):
        out, asked, lang = self.transcribe("stt_model= language= stats=true")
        self.assertEqual(out, "hello world")
        self.assertTrue(asked)
        self.assertEqual(lang, "english")

    def test_custom_model_untouched(self):
        out, asked, lang = self.transcribe("stt_model=whisper-1 language= stats=true")
        self.assertEqual(out, "hello world")
        self.assertFalse(asked)
        self.assertEqual(lang, "")

    def test_forced_language(self):
        out, asked, lang = self.transcribe("stt_model= language=en stats=true")
        self.assertEqual(out, "hello world")
        self.assertFalse(asked)
        self.assertEqual(lang, "en")

    def test_recheck_kept_as_heard(self):  # language=en, French text: the recheck's language
        FakeWhisper.reply = {"text": " bonjour et merci", "language": "French", "segments": []}
        out, asked, lang = self.transcribe("stt_model= language=en stats=true")
        self.assertEqual(out, "bonjour et merci")
        self.assertEqual(lang, "french")

    def test_recheck_english(self):  # auto-detect says English: the forced-en text, "en"
        FakeWhisper.reply = {"text": " bonjour et merci", "language": "english", "segments": []}
        out, asked, lang = self.transcribe("stt_model= language=en stats=true")
        self.assertEqual(lang, "en")

    def test_stats_off(self):
        out, asked, lang = self.transcribe("stt_model= language= stats=false")
        self.assertEqual(out, "hello world")
        self.assertFalse(asked)


class Usage(unittest.TestCase):
    def test_help_lists_stats(self):
        # The script sources ~/.env and creates its runtime dir before --help
        # exits: point both at a throwaway dir, never the real home.
        tmp = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, tmp, True)
        env = dict(os.environ, HOME=tmp, XHISPER_RUNTIME_DIR=os.path.join(tmp, "run"),
                   XDG_STATE_HOME=os.path.join(tmp, "state"), XDG_CONFIG_HOME=os.path.join(tmp, "config"))
        r = subprocess.run([BASH, SCRIPT, "--help"], capture_output=True, text=True, env=env)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertIn("--stats", r.stdout)


if __name__ == "__main__":
    unittest.main()
