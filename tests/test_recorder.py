"""Tests for a recorder whose microphone hangs (xhisper.sh).

2026-12-18: the USB mic stopped delivering after 2 s, `rec` got stuck in
CoreAudio and ignored SIGTERM, and a bare `wait` on it held the run, its lock
and the pill for minutes. stop_recorder() now kills it after 2 s, and the key
loop stops a recording whose file has stopped growing.

The functions are cut out of xhisper.sh by name; nothing records or pastes.

Run: python3 -m unittest discover -s tests -v   (or: make check)
"""
import os
import re
import subprocess
import tempfile
import threading
import time
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, "..", "xhisper.sh")
BASH = "/bin/bash" if os.path.exists("/bin/bash") else "bash"
# macOS /bin/bash is 3.2: no $EPOCHREALTIME.
NOW = "now() { python3 -c 'import time; print(time.time())'; }\n"


def shell_function(name):
    with open(SCRIPT, encoding="utf-8") as f:
        src = f.read()
    m = re.search(r"^%s\(\) \{\n.*?^\}\n" % re.escape(name), src, re.S | re.M)
    assert m, "no function %s in xhisper.sh" % name
    return m.group(0)


def key_loop_function():
    with open(SCRIPT, encoding="utf-8") as f:
        src = f.read()
    m = re.search(r"^wait_for_key_release\(\) \{\n.*?^PYEOF\n.*?^\}\n", src, re.S | re.M)
    assert m, "no wait_for_key_release in xhisper.sh"
    return m.group(0)


class StopRecorder(unittest.TestCase):
    def run_stop(self, recorder):
        script = (NOW + shell_function("stop_recorder")
                  + "REC_KILLED=0\n%s &\nPID=$!\nsleep 0.3\n" % recorder
                  + "S=$(now)\nstop_recorder $PID\n"
                  + "echo \"$REC_KILLED $(echo \"$(now) $S\" | awk '{print $1-$2}')\"\n"
                  + "kill -0 $PID 2>/dev/null && echo alive\n")
        out = subprocess.run([BASH, "-c", script], capture_output=True, text=True, timeout=10).stdout.split()
        return int(out[0]), float(out[1]), "alive" in out

    def test_a_recorder_that_stops_is_not_killed(self):
        killed, took, alive = self.run_stop("sleep 30")
        self.assertEqual(killed, 0)
        self.assertLess(took, 1.0)
        self.assertFalse(alive)

    def test_a_recorder_that_ignores_term_is_killed_after_two_seconds(self):
        killed, took, alive = self.run_stop("bash -c 'trap \"\" TERM; while :; do sleep 0.1; done'")
        self.assertEqual(killed, 1)
        self.assertGreater(took, 1.8)
        self.assertLess(took, 3.5)
        self.assertFalse(alive)


class StalledMicrophone(unittest.TestCase):
    def setUp(self):
        self.dir = tempfile.mkdtemp()
        self.wav = os.path.join(self.dir, "xhisper.wav")
        self.stop = os.path.join(self.dir, "xhisper.stop")

    def key_loop(self):
        env = dict(os.environ, XHISPER_RECORDING=self.wav, XHISPER_STOPFILE=self.stop,
                   XHISPER_HISTORYFLAG=os.path.join(self.dir, "xhisper.history"),
                   XHISPER_RUNTIME_DIR=self.dir)
        script = (NOW + key_loop_function()
                  + "max_recording_seconds=30\nTOGGLE_MODE=1\n"
                  + "S=$(now)\nwait_for_key_release\nRC=$?\n"
                  + "echo \"$RC|$KEY_REASON|$(echo \"$(now) $S\" | awk '{print $1-$2}')\"\n")
        out = subprocess.run([BASH, "-c", script], capture_output=True, text=True,
                             timeout=20, env=env).stdout.strip()
        rc, reason, took = out.split("|")
        if rc == "3":
            self.skipTest("cannot read the keyboard here: " + reason)
        return int(rc), reason, float(took)

    def test_a_file_that_stops_growing_ends_the_recording(self):
        with open(self.wav, "wb") as f:
            f.write(b"\0" * 66000)
        rc, reason, took = self.key_loop()
        self.assertEqual((rc, reason), (0, "microphone stopped sending sound"))
        self.assertGreater(took, 3.9)
        self.assertLess(took, 6)

    def test_no_file_at_all_ends_the_recording_too(self):
        rc, reason, _ = self.key_loop()
        self.assertEqual((rc, reason), (0, "microphone stopped sending sound"))

    def test_a_growing_file_keeps_recording(self):
        done = threading.Event()

        def grow():
            with open(self.wav, "ab") as f:
                for _ in range(26):  # 6.5 s, past the 4 s stall limit
                    f.write(b"\0" * 8000)
                    f.flush()
                    time.sleep(0.25)
            open(self.stop, "w").close()
            done.set()

        threading.Thread(target=grow, daemon=True).start()
        rc, reason, took = self.key_loop()
        self.assertEqual((rc, reason), (0, "stop requested (xhisper --stop or --toggle)"))
        self.assertGreater(took, 6)


if __name__ == "__main__":
    unittest.main()
