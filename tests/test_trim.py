"""Tests for the silent tail cut before upload (speech_end, stt_audio in
xhisper.sh).

Whisper decodes a long recording 30 s window by window; a stretch of silence
left after the last window gets a window of its own and comes back as words
nobody said ("Thank you.", "www.feyyaz.tv", 2026-12-14). So a recording over
30 s is uploaded cut shortly after its last spoken word.

The functions are cut out of xhisper.sh by name; the audio is synthetic
(tone bursts over faint noise), nothing reaches the network.

Run: python3 -m unittest discover -s tests -v   (or: make check)
"""
import math
import os
import random
import re
import shutil
import struct
import subprocess
import tempfile
import unittest
import wave

HERE = os.path.dirname(os.path.abspath(__file__))
SCRIPT = os.path.join(HERE, "..", "xhisper.sh")
BASH = "/bin/bash" if os.path.exists("/bin/bash") else "bash"
RATE = 16000

needs_ffmpeg = unittest.skipUnless(shutil.which("ffmpeg") and shutil.which("ffprobe"),
                                   "ffmpeg not installed")


def shell_functions(*names):
    with open(SCRIPT, encoding="utf-8") as f:
        src = f.read()
    out = []
    for name in names:
        m = re.search(r"^%s\(\) \{\n.*?^\}\n" % re.escape(name), src, re.S | re.M)
        assert m, "no function %s in xhisper.sh" % name
        out.append(m.group(0))
    return "".join(out)


def write_wav(path, total, sounds):
    """total seconds of faint noise; sounds = [(start, end)] of loud tone."""
    rnd = random.Random(1)
    n = int(total * RATE)
    loud = [(int(a * RATE), int(b * RATE)) for a, b in sounds]
    frames = bytearray()
    for i in range(n):
        v = rnd.uniform(-30, 30)
        if any(a <= i < b for a, b in loud):
            v += 9000 * math.sin(2 * math.pi * 220 * i / RATE)
        frames += struct.pack("<h", int(v))
    with wave.open(path, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(bytes(frames))


def speech(start, end):
    """Syllables: 0.4 s of sound, 0.1 s of gap."""
    out, t = [], start
    while t < end:
        out.append((t, min(t + 0.4, end)))
        t += 0.5
    return out


PRELUDE = ('silence_threshold=-50; min_speech_seconds=0.3; STT_TAIL_SECONDS=0.7; '
           'STT_RECORDING="$D/stt.wav"; log_line() { printf "%s\\n" "$*" >> "$D/log"; }\n')


@needs_ffmpeg
class SpeechEnd(unittest.TestCase):
    def setUp(self):
        self.D = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.D, True)
        self.wav = os.path.join(self.D, "rec.wav")

    def sh(self, names, body):
        r = subprocess.run([BASH, "-c", shell_functions(*names) + PRELUDE + body],
                           capture_output=True, text=True, env=dict(os.environ, D=self.D))
        self.assertEqual(r.returncode, 0, r.stderr)
        return r.stdout.strip()

    def end(self):
        out = self.sh(["speech_end"], 'speech_end "$D/rec.wav"')
        return float(out) if out else None

    def test_silent_tail_is_cut_after_the_last_word(self):
        write_wav(self.wav, 32, speech(1, 29.5))
        self.assertAlmostEqual(self.end(), 29.4 + 0.7, delta=0.1)

    def test_the_stop_key_click_at_the_end_is_not_speech(self):
        # The toggle's Alt then Ctrl: two short clicks in the last second.
        write_wav(self.wav, 32, speech(1, 29.5) + [(31.3, 31.38), (31.75, 31.83)])
        self.assertAlmostEqual(self.end(), 29.4 + 0.7, delta=0.1)

    def test_a_short_word_at_the_end_is_kept(self):
        write_wav(self.wav, 32, speech(1, 29.5) + [(31.2, 31.7)])
        self.assertIsNone(self.end())

    def test_speech_up_to_the_end_is_not_cut(self):
        write_wav(self.wav, 31, speech(1, 31))
        self.assertIsNone(self.end())

    def test_nothing_voiced_is_not_cut(self):
        write_wav(self.wav, 31, [])
        self.assertIsNone(self.end())

    def test_long_recording_is_uploaded_cut(self):
        write_wav(self.wav, 45, speech(1, 29.5))
        path = self.sh(["get_duration", "speech_end", "stt_audio"], 'stt_audio "$D/rec.wav" 45')
        self.assertEqual(path, os.path.join(self.D, "stt.wav"))
        dur = subprocess.run(["ffprobe", "-v", "error", "-show_entries", "format=duration",
                              "-of", "csv=p=0", path], capture_output=True, text=True).stdout
        self.assertAlmostEqual(float(dur), 30.1, delta=0.15)  # ffmpeg 6 cuts ~0.1 s later
        with open(os.path.join(self.D, "log")) as f:
            self.assertRegex(f.read(), r"Trimmed: 14\.\ds of silence after the last word")

    def test_short_recording_is_uploaded_as_is(self):
        write_wav(self.wav, 20, speech(1, 10))
        path = self.sh(["get_duration", "speech_end", "stt_audio"], 'stt_audio "$D/rec.wav" 20')
        self.assertEqual(path, self.wav)
        self.assertFalse(os.path.exists(os.path.join(self.D, "stt.wav")))


if __name__ == "__main__":
    unittest.main()
