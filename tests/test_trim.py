"""Tests for the silence cut before upload (cut_silence, stt_audio in
xhisper.sh).

Whisper decodes a long recording 30 s window by window; a stretch of silence
left after the last window gets a window of its own and comes back as words
nobody said ("Thank you.", "www.feyyaz.tv", 2026-12-14). A pause that fills a
whole window in the middle does the same (34, 45 and 65 s of silence,
2026-12-15). So a recording over 30 s is uploaded cut shortly after its last
spoken word, its long pauses shortened.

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
    """total seconds of faint noise (-65 dB); sounds = [(start, end[, amplitude])] of tone."""
    rnd = random.Random(1)
    tones = [(int(s[0] * RATE), int(s[1] * RATE), s[2] if len(s) > 2 else 9000) for s in sounds]
    values = [rnd.uniform(-30, 30) for _ in range(int(total * RATE))]
    for start, end, amplitude in tones:
        for i in range(start, min(end, len(values))):
            values[i] += amplitude * math.sin(2 * math.pi * 220 * i / RATE)
    with wave.open(path, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(struct.pack("<%dh" % len(values), *map(int, values)))


def read_wav(path):
    with wave.open(path, "rb") as w:
        return struct.unpack("<%dh" % w.getnframes(), w.readframes(w.getnframes()))


def speech(start, end):
    """Syllables: 0.4 s of sound, 0.1 s of gap."""
    out, t = [], start
    while t < end:
        out.append((t, min(t + 0.4, end)))
        t += 0.5
    return out


PRELUDE = ('silence_threshold=-50; min_speech_seconds=0.3; STT_TAIL_SECONDS=0.7; '
           'STT_PAUSE_SECONDS=5; STT_RECORDING="$D/stt.wav"; '
           'log_line() { printf "%s\\n" "$*" >> "$D/log"; }\n')


@needs_ffmpeg
class Trim(unittest.TestCase):
    def setUp(self):
        self.D = tempfile.mkdtemp()
        self.addCleanup(shutil.rmtree, self.D, True)
        self.wav = os.path.join(self.D, "rec.wav")
        self.cut = os.path.join(self.D, "stt.wav")

    def upload(self, total, sounds):
        """What stt_audio uploads for that recording: (path, seconds)."""
        write_wav(self.wav, total, sounds)
        r = subprocess.run([BASH, "-c", shell_functions("cut_silence", "stt_audio") + PRELUDE
                            + 'stt_audio "$D/rec.wav" "$T"'],
                           capture_output=True, text=True, env=dict(os.environ, D=self.D, T=str(total)))
        self.assertEqual((r.returncode, r.stderr), (0, ""))
        return r.stdout, len(read_wav(r.stdout)) / RATE

    def log(self):
        with open(os.path.join(self.D, "log")) as f:
            return f.read()

    def assertSpeechKept(self, level=1000):
        """No loud sample of the recording is missing from the upload."""
        def loud(path):
            return [v for v in read_wav(path) if abs(v) > level]
        self.assertEqual(loud(self.cut), loud(self.wav))

    # The end

    def test_silent_tail_is_cut_after_the_last_word(self):
        path, seconds = self.upload(45, speech(1, 29.5))
        self.assertEqual(path, self.cut)
        self.assertAlmostEqual(seconds, 29.4 + 0.7, delta=0.1)
        self.assertSpeechKept()
        self.assertRegex(self.log(), r"^Trimmed: 14\.\ds of silence after the last word\n$")

    def test_the_stop_key_click_at_the_end_is_not_speech(self):
        # The toggle's Alt then Ctrl: two short clicks in the last second.
        _, seconds = self.upload(32, speech(1, 29.5) + [(31.3, 31.38), (31.75, 31.83)])
        self.assertAlmostEqual(seconds, 29.4 + 0.7, delta=0.1)

    def test_a_short_word_at_the_end_is_kept(self):
        path, _ = self.upload(32, speech(1, 29.5) + [(31.2, 31.7)])
        self.assertEqual(path, self.wav)

    def test_speech_up_to_the_end_is_not_cut(self):
        path, _ = self.upload(31, speech(1, 31))
        self.assertEqual(path, self.wav)

    def test_nothing_voiced_is_not_cut(self):
        path, _ = self.upload(31, [])
        self.assertEqual(path, self.wav)

    def test_short_recording_is_uploaded_as_is(self):
        path, _ = self.upload(20, speech(1, 4) + speech(14, 16))
        self.assertEqual(path, self.wav)
        self.assertFalse(os.path.exists(self.cut))

    # The middle

    def test_long_pause_is_shortened_to_two_seconds(self):
        path, seconds = self.upload(60, speech(1, 10) + speech(50, 60))
        self.assertEqual(path, self.cut)
        self.assertAlmostEqual(seconds, 60 - 40.1 + 2, delta=0.1)
        self.assertSpeechKept()
        self.assertRegex(self.log(), r"^Trimmed: 38\.\ds of long pauses\n$")

    def test_every_long_pause_is_shortened(self):
        _, seconds = self.upload(60, speech(1, 10) + speech(25, 30) + speech(50, 60))
        self.assertAlmostEqual(seconds, 60 - 15.1 - 20.1 + 4, delta=0.1)
        self.assertSpeechKept()

    def test_short_pause_is_left_alone(self):
        path, _ = self.upload(34, speech(1, 10) + speech(14, 34))
        self.assertEqual(path, self.wav)

    def test_long_silence_before_the_first_word_is_shortened(self):
        _, seconds = self.upload(50, speech(40, 50))
        self.assertAlmostEqual(seconds, 10 + 2, delta=0.1)
        self.assertSpeechKept()

    def test_a_noise_in_the_pause_does_not_keep_the_silence_around_it(self):
        _, seconds = self.upload(60, speech(1, 10) + [(30, 30.2)] + speech(50, 60))
        self.assertAlmostEqual(seconds, 9 + 1 + 2 + 0.2 + 2 + 10, delta=0.2)

    def test_quiet_speech_in_the_pause_is_kept(self):
        # -55 dB: under the silence threshold, 10 dB over the room.
        path, _ = self.upload(40, speech(1, 10) + [(a, b, 82) for a, b in speech(10, 30)] + speech(30, 40))
        self.assertEqual(path, self.wav)

    def test_pause_and_tail_are_both_cut(self):
        _, seconds = self.upload(60, speech(1, 10) + speech(40, 50))
        self.assertAlmostEqual(seconds, 60 - 30.1 + 2 - 10.1 + 0.7, delta=0.15)
        self.assertSpeechKept()
        self.assertRegex(self.log(), r"^Trimmed: 9\.\ds of silence after the last word, 28\.\ds of long pauses\n$")


if __name__ == "__main__":
    unittest.main()
