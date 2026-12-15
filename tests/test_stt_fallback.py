"""Tests for a transcription the provider refuses (xhisper.sh).

Groq's free tier stops after 100 transcriptions a day and model: two dictations
came back as Failed and their recordings were deleted (2026-12-15). Now: the
other Groq model, then whisper-cli on this machine (stt-local-model), and a
recording nobody could transcribe is kept for xhisper --retry.

The functions are cut out of xhisper.sh by name; the provider is 127.0.0.1 and
whisper-cli is a fake.

Run: python3 -m unittest discover -s tests -v   (or: make check)
"""
import http.server
import json
import os
import re
import shlex
import shutil
import stat
import subprocess
import tempfile
import threading
import time
import unittest
import wave

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, "..", "xhisper.sh")
BASH = "/bin/bash" if os.path.exists("/bin/bash") else "bash"
TURBO, LARGE = "whisper-large-v3-turbo", "whisper-large-v3"


def shell_functions(*names):
    with open(SCRIPT, encoding="utf-8") as f:
        src = f.read()
    out = []
    for name in names:
        m = re.search(r"^%s\(\) \{\n.*?^\}\n" % re.escape(name), src, re.S | re.M)
        assert m, "no function %s in xhisper.sh" % name
        out.append(m.group(0))
    return "".join(out)


class FakeGroq(http.server.BaseHTTPRequestHandler):
    texts = {}    # model -> text; a model not in it is over its limit
    asked = []

    def do_POST(self):
        body = self.rfile.read(int(self.headers.get("Content-Length", 0)))
        model = re.search(rb'name="model"\r\n\r\n(.*?)\r\n', body).group(1).decode()
        FakeGroq.asked.append(model)
        ok = model in FakeGroq.texts
        reply = json.dumps({"text": FakeGroq.texts[model], "language": "English", "segments": []} if ok
                           else {"error": {"message": "Rate limit reached for " + model}}).encode()
        self.send_response(200 if ok else 429)
        if not ok:
            self.send_header("Retry-After", "864")
        self.send_header("Content-Length", str(len(reply)))
        self.end_headers()
        self.wfile.write(reply)

    def log_message(self, *args):
        pass


@unittest.skipUnless(all(map(shutil.which, ("curl", "jq", "ffprobe"))), "curl, jq or ffmpeg not installed")
class Fallback(unittest.TestCase):
    def setUp(self):
        self.D = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.D, True)
        FakeGroq.texts, FakeGroq.asked = {}, []
        server = http.server.HTTPServer(("127.0.0.1", 0), FakeGroq)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        self.url = "http://127.0.0.1:%d" % server.server_address[1]
        self.wav(self.path("a.wav"))

    def path(self, *names):
        return os.path.join(self.D, *names)

    def wav(self, path):
        os.makedirs(os.path.dirname(path), exist_ok=True)
        with wave.open(path, "wb") as w:
            w.setnchannels(1)
            w.setsampwidth(2)
            w.setframerate(16000)
            w.writeframes(b"\0\0" * 16000)

    def read(self, name):
        with open(self.path(name), encoding="utf-8") as f:
            return f.read()

    def sh(self, body, settings="", names=()):
        functions = shell_functions(
            "log_line", "now_seconds", "elapsed_since", "logging_end_and_write_to_logfile", "get_duration",
            "cut_silence", "stt_audio", "curl_auth_config", "whisper_prompt", "strip_prompt_echo",
            "looks_foreign", "stt_request", "stt_logprob", "recheck_language", "response_language",
            "run_capped", "stt_failed", "stt_local", "transcribe", *names)
        prelude = (
            'stt_url="$U" stt_api_key=k stt_timeout=3 RETRY_SECONDS=1 transcription_prompt="coolify, TOSIAM" '
            'long_recording_threshold=1000 OS=$(uname) RUNTIME_DIR="$D" LOGFILE="$D/log" LANGUAGE_FILE="$D/lang" '
            'RECHECK_MARGIN=0.15 ENGLISH_HINT="Hello, this is an English dictation." '
            'TOOL_PATH="$D/bin:/usr/bin:/bin" FAILED_DIR="$D/state/failed" RECORDING="$D/a.wav" '
            'stt_model= language=en stats=true stt_local_model=\n')
        env = dict(os.environ, D=self.D, U=self.url, no_proxy="*", NO_PROXY="*")
        start = time.monotonic()
        r = subprocess.run([BASH, "-c", functions + prelude + settings + "\n" + body],
                           capture_output=True, text=True, env=env, timeout=40)
        self.seconds = time.monotonic() - start
        return r

    def transcribe(self, settings=""):
        r = self.sh('transcribe "$D/a.wav"; status=$?; exit $status', settings)
        return r.stdout, r.returncode

    def local(self, script):
        """A fake whisper-cli and its model; returns the setting that names it."""
        os.makedirs(self.path("bin"))
        with open(self.path("bin", "whisper-cli"), "w") as f:
            f.write("#!/bin/bash\nprintf '%%s\\n' \"$@\" > %s\n%s\n" % (shlex.quote(self.path("argv")), script))
        os.chmod(self.path("bin", "whisper-cli"), 0o755)
        open(self.path("model.bin"), "w").close()
        return 'stt_local_model="$D/model.bin"'

    # The other model

    def test_first_model_is_enough(self):
        FakeGroq.texts = {TURBO: " Hello there.", LARGE: "wrong"}
        self.assertEqual(self.transcribe(), ("Hello there.", 0))
        self.assertEqual(FakeGroq.asked, [TURBO])

    def test_other_model_when_the_first_is_over_its_limit(self):
        FakeGroq.texts = {LARGE: " Hello there."}
        self.assertEqual(self.transcribe(), ("Hello there.", 0))
        self.assertEqual(FakeGroq.asked, [TURBO, LARGE])
        self.assertLess(self.seconds, 4)
        self.assertIn("Rate limit reached for " + TURBO, self.read("log"))
        self.assertEqual(self.read("lang"), "en")

    def test_turbo_stands_in_for_large(self):
        FakeGroq.texts = {TURBO: " Hello there."}
        self.assertEqual(self.transcribe("long_recording_threshold=0"), ("Hello there.", 0))
        self.assertEqual(FakeGroq.asked, [LARGE, TURBO])

    def test_a_model_the_user_chose_is_the_only_one_asked(self):
        FakeGroq.texts = {LARGE: "wrong"}
        self.assertEqual(self.transcribe("stt_model=my-model"), ("", 1))
        self.assertEqual(FakeGroq.asked, ["my-model"])

    def test_nothing_heard_is_an_answer(self):
        FakeGroq.texts = {TURBO: ""}
        self.assertEqual(self.transcribe(self.local("echo wrong")), ("", 0))
        self.assertEqual(FakeGroq.asked, [TURBO])

    # This machine

    def test_local_when_both_models_are_over_their_limit(self):
        setting = self.local('printf "\\n Hello there.\\n How are you?\\n"')
        self.assertEqual(self.transcribe(setting), ("Hello there. How are you?", 0))
        self.assertEqual(FakeGroq.asked, [TURBO, LARGE])
        argv = self.read("argv").split("\n")
        self.assertEqual(argv[argv.index("-m") + 1], self.path("model.bin"))
        self.assertEqual(argv[argv.index("-l") + 1], "en")
        self.assertIn("coolify, TOSIAM", argv[argv.index("--prompt") + 1])

    def test_local_segment_times_are_asked_for_and_removed(self):
        # Without them (-nt) whisper-cli cuts at each 30 s and drops the words
        # there: 222 of 1008 on a 5 minute clip (2026-12-15).
        setting = self.local("""cat <<'OUT'

[00:00:00.000 --> 00:00:27.500]   We restarted the service [twice].
[00:00:27.500 --> 00:00:52.920]   [10:30] The response time went down.
[01:02:03.004 --> 01:02:05.000]   Bye.
OUT""")
        text = "We restarted the service [twice]. [10:30] The response time went down. Bye."
        self.assertEqual(self.transcribe(setting), (text, 0))
        argv = self.read("argv").split("\n")
        self.assertNotIn("-nt", argv)
        self.assertNotIn("--no-timestamps", argv)

    def test_local_detects_the_language_when_none_is_set(self):
        self.transcribe(self.local("echo Bonjour") + " language=")
        argv = self.read("argv").split("\n")
        self.assertEqual(argv[argv.index("-l") + 1], "auto")

    def test_no_network_goes_straight_to_local(self):
        text = self.transcribe(self.local("echo Hello") + " stt_url=http://127.0.0.1:9")
        self.assertEqual(text, ("Hello", 0))
        self.assertEqual(self.read("log").count("trying"), 1)

    def test_local_french_is_not_sent_to_the_recheck(self):
        setting = self.local("echo 'Est-ce que tu peux vérifier le déploiement avec les autres ?'")
        self.assertIn("déploiement", self.transcribe(setting)[0])
        self.assertEqual(FakeGroq.asked, [TURBO, LARGE])

    def test_local_failures(self):
        for script in ("echo broken; exit 3", "sleep 30 & sleep 30"):
            with self.subTest(script):
                shutil.rmtree(self.path("bin"), True)
                self.assertEqual(self.transcribe(self.local(script)), ("", 1))
                self.assertLess(self.seconds, 8)

    def test_local_model_file_missing(self):
        self.local("echo wrong")
        self.assertEqual(self.transcribe('stt_local_model="$D/none.bin"'), ("", 1))
        self.assertIn("none.bin", self.read("log"))

    def test_no_whisper_cli(self):
        open(self.path("model.bin"), "w").close()
        self.assertEqual(self.transcribe('stt_local_model="$D/model.bin"'), ("", 1))

    # Kept recordings

    def kept(self):
        return sorted(os.listdir(self.path("state", "failed"))) if os.path.isdir(self.path("state", "failed")) else []

    def test_a_recording_is_kept_private(self):
        self.sh("keep_recording", names=["keep_recording"])
        self.assertEqual(len(self.kept()), 1)
        self.assertFalse(os.path.exists(self.path("a.wav")))
        folder = self.path("state", "failed")
        self.assertEqual(stat.S_IMODE(os.stat(folder).st_mode), 0o700)
        self.assertEqual(stat.S_IMODE(os.stat(os.path.join(folder, self.kept()[0])).st_mode), 0o600)

    def test_only_the_last_ten_are_kept(self):
        for i in range(12):
            self.wav(self.path("state", "failed", "2026-01-%02d_000000.wav" % (i + 1)))
        self.sh("keep_recording", names=["keep_recording"])
        self.assertEqual(len(self.kept()), 10)
        self.assertEqual(self.kept()[0], "2026-01-04_000000.wav")

    RETRY = ['auto_edit=false; CLIP_COPY="tee $D/clip"; save_history() { printf "%s\\n" "$1" >> "$D/history"; }',
             ["retry_failed"]]

    def retry(self):
        return self.sh("retry_failed > $D/out; status=$?; exit $status", self.RETRY[0], self.RETRY[1])

    def test_retry_gives_the_text_and_drops_the_recordings(self):
        FakeGroq.texts = {TURBO: " Hello there."}
        for name in ("2026-01-01_000000.wav", "2026-01-02_000000.wav"):
            self.wav(self.path("state", "failed", name))
        self.assertEqual(self.retry().returncode, 0)
        self.assertEqual(self.kept(), [])
        self.assertEqual(self.read("clip"), "Hello there.\n\nHello there.")
        self.assertEqual(self.read("history"), "Hello there.\nHello there.\n")

    def test_retry_keeps_what_still_fails(self):
        self.wav(self.path("state", "failed", "2026-01-01_000000.wav"))
        r = self.retry()
        self.assertEqual(r.returncode, 1)
        self.assertIn("still", r.stderr)
        self.assertEqual(self.kept(), ["2026-01-01_000000.wav"])
        self.assertFalse(os.path.exists(self.path("clip")))

    def test_retry_with_nothing_kept(self):
        r = self.retry()
        self.assertEqual(r.returncode, 0)
        self.assertIn("No failed recording", r.stderr)


if __name__ == "__main__":
    unittest.main()
