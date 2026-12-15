"""Tests for a provider that says "too many requests" (xhisper.sh).

curl --retry sleeps for as long as the answer's Retry-After says, and
--max-time does not count that wait: with Groq's daily limit used up
(Retry-After: ~15 min) a dictation stayed on "Editing" for minutes, holding the
lock (2026-12-15). A long wait must give up at once; a short one is worth it.
With llm-fallback : claude, the Claude Code command then cleans the text.

The functions are cut out of xhisper.sh by name and talk to 127.0.0.1.

Run: python3 -m unittest discover -s tests -v   (or: make check)
"""
import http.server
import json
import os
import re
import shlex
import shutil
import subprocess
import tempfile
import threading
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, "..", "xhisper.sh")
BASH = "/bin/bash" if os.path.exists("/bin/bash") else "bash"
RAW = "um so send the invoice to the accountant today"
EDITED = "Send the invoice to the accountant today."


def shell_functions(*names):
    with open(SCRIPT, encoding="utf-8") as f:
        src = f.read()
    out = []
    for name in names:
        m = re.search(r"^%s\(\) \{\n.*?^\}\n" % re.escape(name), src, re.S | re.M)
        assert m, "no function %s in xhisper.sh" % name
        out.append(m.group(0))
    return "".join(out)


class FakeProvider(http.server.BaseHTTPRequestHandler):
    retry_after = 0   # sent with a 429 to the first request
    hits = 0

    def do_POST(self):
        self.rfile.read(int(self.headers.get("Content-Length", 0)))
        FakeProvider.hits += 1
        limited = FakeProvider.hits == 1
        reply = ({"error": {"message": "Rate limit reached"}} if limited else
                 {"text": EDITED, "choices": [{"message": {"content": EDITED}}]})
        body = json.dumps(reply).encode()
        self.send_response(429 if limited else 200)
        if limited:
            self.send_header("Retry-After", str(FakeProvider.retry_after))
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass


@unittest.skipUnless(shutil.which("curl") and shutil.which("jq"), "curl or jq not installed")
class RateLimit(unittest.TestCase):
    fallback = ""

    def setUp(self):
        self.D = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.D, True)
        FakeProvider.hits = 0
        server = http.server.HTTPServer(("127.0.0.1", 0), FakeProvider)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        self.url = "http://127.0.0.1:%d" % server.server_address[1]

    def run_shell(self, names, body, retry_after):
        """(stdout, seconds taken)"""
        FakeProvider.retry_after = retry_after
        prelude = (
            'now_seconds() { echo 0; }; build_edit_prompt() { echo clean; }; '
            'log_line() { printf "%s\\n" "$*" >> "$D/log"; }; logging_end_and_write_to_logfile() { :; }\n'
            'llm_url="$U"; stt_url="$U"; llm_api_key=k; stt_api_key=k; llm_model=m; '
            'llm_timeout=30; LLM_RETRY_SECONDS=5; stt_timeout=3; LLM_SYSTEM_FILE="$D/sys"; LLM_REQUEST="$D/req"; RUNTIME_DIR="$D"; '
            'llm_fallback="$F"; CLAUDE_MODEL=sonnet; CLAUDE_TIMEOUT=2; CLAUDE_PATH="$D/bin:/usr/bin:/bin"\n')
        start = time.monotonic()
        r = subprocess.run([BASH, "-c", shell_functions("curl_auth_config", *names) + prelude + body],
                           capture_output=True, text=True, timeout=25,
                           env=dict(os.environ, D=self.D, U=self.url, RAW=RAW, F=self.fallback,
                                    ANTHROPIC_API_KEY="pay-per-use"))
        self.assertEqual(r.returncode, 0, r.stderr)
        return r.stdout, time.monotonic() - start

    def edit(self, retry_after):
        return self.run_shell(["word_overlap", "llm_request_body", "run_capped", "claude_edit", "auto_edit_text"],
                              'auto_edit_text "$RAW" ""', retry_after)

    def stt(self, retry_after):
        open(os.path.join(self.D, "a.wav"), "w").close()
        return self.run_shell(["stt_request"], 'stt_request "$D/a.wav" m "" "" ""', retry_after)

    def test_auto_edit_gives_up_on_a_long_wait(self):
        text, seconds = self.edit(12)
        self.assertEqual(text, RAW)
        self.assertLess(seconds, 4)
        with open(os.path.join(self.D, "log")) as f:
            self.assertIn("Rate limit reached", f.read())

    def test_auto_edit_still_retries_after_a_short_wait(self):
        self.assertEqual(self.edit(1)[0], EDITED)

    def test_transcription_gives_up_on_a_long_wait(self):
        text, seconds = self.stt(12)
        self.assertIn("Rate limit reached", text)
        self.assertLess(seconds, 4)

    def test_transcription_still_retries_after_a_short_wait(self):
        self.assertIn(EDITED, self.stt(1)[0])

    def test_claude_is_not_used_unless_asked(self):
        self.claude("printf %s " + shlex.quote(EDITED))
        self.assertEqual(self.edit(12)[0], RAW)
        self.assertFalse(os.path.exists(os.path.join(self.D, "argv")))

    def claude(self, script):
        """A fake claude command that notes how it was called, then runs script."""
        os.makedirs(os.path.join(self.D, "bin"))
        path = os.path.join(self.D, "bin", "claude")
        with open(path, "w") as f:
            f.write("#!/bin/bash\nD=%s\n" % shlex.quote(self.D)
                    + 'printf "%s\\n" "$@" > "$D/argv"; cat > "$D/stdin"; env > "$D/env"; pwd > "$D/cwd"\n'
                    + 'while [ $# -gt 0 ]; do [ "$1" = --system-prompt-file ] && cat "$2" > "$D/system"; shift; done\n'
                    + script + "\n")
        os.chmod(path, 0o755)

    def noted(self, name):
        with open(os.path.join(self.D, name)) as f:
            return f.read()


class ClaudeFallback(RateLimit):
    """llm-fallback : claude, the provider refusing (a long Retry-After)."""
    fallback = "claude"

    def test_claude_is_not_used_unless_asked(self):
        self.skipTest("asked here")

    def test_claude_cleans_the_text_when_the_provider_refuses(self):
        self.claude("printf %s " + shlex.quote(EDITED))
        text, seconds = self.edit(12)
        self.assertEqual(text, EDITED)
        self.assertLess(seconds, 4)
        self.assertEqual(self.noted("stdin"), "<transcript>\n%s\n</transcript>" % RAW)
        self.assertEqual(self.noted("system"), "clean")

    def test_claude_is_left_alone_when_the_provider_answers(self):
        self.claude("printf nope")
        self.assertEqual(self.edit(1)[0], EDITED)
        self.assertFalse(os.path.exists(os.path.join(self.D, "argv")))

    def test_nothing_private_in_the_arguments_and_the_subscription_pays(self):
        self.claude("printf %s " + shlex.quote(EDITED))
        self.edit(12)
        self.assertNotIn("invoice", self.noted("argv"))
        self.assertNotIn("clean", self.noted("argv"))
        self.assertNotIn("pay-per-use", self.noted("env"))

    def test_a_slow_claude_is_stopped(self):
        # The child keeps the output open: it has to go too.
        self.claude("sleep 20 & sleep 20")
        text, seconds = self.edit(12)
        self.assertEqual(text, RAW)
        self.assertLess(seconds, 5)

    def test_an_error_printed_by_claude_is_never_pasted(self):
        self.claude('echo "Not logged in"; exit 1')
        self.assertEqual(self.edit(12)[0], RAW)
        self.assertIn("Not logged in", self.noted("log"))

    def test_no_claude_command(self):
        self.assertEqual(self.edit(12)[0], RAW)

    def test_an_answer_from_claude_is_rejected(self):
        self.claude('echo "I cannot do that for you, but here is some helpful advice instead."')
        self.assertEqual(self.edit(12)[0], RAW)

    def test_the_prompt_files_are_removed(self):
        self.claude("printf %s " + shlex.quote(EDITED))
        self.edit(12)
        self.assertFalse(os.path.exists(os.path.join(self.D, "sys")))
        self.assertFalse(os.path.exists(os.path.join(self.D, "req")))


if __name__ == "__main__":
    unittest.main()
