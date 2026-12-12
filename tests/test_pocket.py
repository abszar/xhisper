"""The pill's app icon pocket and bar colours on Linux (xhisper-notify): the
Python mirrors of the Swift vectors in macos/tests/main.swift, "Pill pocket"
and "IconPalette" (spec docs/superpowers/specs/2026-12-11-pill-app-icon-design.md).

Run: python3 -m unittest discover -s tests -v   (or: make check)
"""
import importlib.machinery
import importlib.util
import os
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))


def load(name):
    path = os.path.join(HERE, "..", name)
    module_name = name.replace("-", "_")
    loader = importlib.machinery.SourceFileLoader(module_name, path)
    module = importlib.util.module_from_spec(importlib.util.spec_from_loader(module_name, loader))
    loader.exec_module(module)
    return module


notify = load("xhisper-notify")
try:
    import cairo
except ImportError:
    cairo = None
needs_cairo = unittest.skipIf(cairo is None, "pycairo not installed")


@needs_cairo
class Outline(unittest.TestCase):
    """PillPocket.outline, checked with cairo's own fill test."""

    def path(self, rise, width=310):
        surface = cairo.ImageSurface(cairo.FORMAT_ARGB32, 1, 1)
        cr = cairo.Context(surface)
        notify.pocket_path(cr, rise, width)
        return cr

    def test_constants(self):
        self.assertEqual((notify.POCKET_CENTRE_X, notify.POCKET_HEIGHT, notify.POCKET_WIDTH), (74, 22, 36))
        self.assertEqual((notify.top_inset(False), notify.top_inset(True)), (30, 52))

    def test_full_pocket(self):
        cr = self.path(22)
        x1, y1, x2, y2 = cr.fill_extents()
        self.assertAlmostEqual(x1, 0, delta=0.01)
        self.assertAlmostEqual(x2, 310, delta=0.01)
        self.assertAlmostEqual(y1, -22, delta=0.01)
        self.assertAlmostEqual(y2, 38, delta=0.01)
        self.assertTrue(cr.in_fill(74, -21) and cr.in_fill(155, 19))
        self.assertFalse(cr.in_fill(74, -23) or cr.in_fill(2, 2))
        # top corners radius 12
        self.assertFalse(cr.in_fill(57, -21.5))
        self.assertTrue(cr.in_fill(60, -18))
        # concave fillets radius 7 on both sides
        self.assertTrue(cr.in_fill(55, -1) and cr.in_fill(93, -1))
        self.assertFalse(cr.in_fill(51, -5) or cr.in_fill(97, -5))

    def test_half_and_down(self):
        cr = self.path(10)
        self.assertTrue(cr.in_fill(74, -9))
        self.assertFalse(cr.in_fill(74, -11) or cr.in_fill(56.5, -9.5))
        cr = self.path(0.4)
        self.assertAlmostEqual(cr.fill_extents()[1], 0, delta=0.01)
        self.assertFalse(cr.in_fill(74, -0.2))


class Pocket(unittest.TestCase):
    def test_icon_rect(self):
        self.assertEqual(notify.icon_rect(22), (63, -20, 22, 22))
        self.assertEqual(notify.icon_rect(0)[1], 2)
        x, y, w, h = notify.icon_rect(22, 0.8)
        self.assertAlmostEqual(x + w / 2, 74)
        self.assertAlmostEqual(y + h / 2, -9)
        self.assertAlmostEqual(w, 17.6)

    def test_icon_alpha(self):
        self.assertEqual([notify.icon_alpha(r) for r in (22, 14, 6, 3)], [1, 0.5, 0, 0])

    def test_pill_point(self):
        # The pocket is outside the pill's rect and the chip's hit area.
        x, y = 74, -10
        self.assertFalse(notify.in_rect((0, 0, 310, 38), x, y))
        self.assertFalse(notify.in_rect(notify.hit_rect(310, notify.chip_rect(310, 60)), x, y))
        # Window y of the pill's top: the top inset.
        self.assertEqual(notify.pill_y(100, notify.top_inset(True)), 48)
        self.assertEqual(notify.pill_y(100, notify.top_inset(False)), 70)

    def test_rise(self):
        rise = notify.pocket_rise(100, 100, False)
        self.assertEqual(rise.value(100), 0)
        self.assertEqual(rise.value(100.25), 0)
        self.assertEqual(rise.value(100.6), 22)
        self.assertGreater(rise.value(100.41), 11)
        late = notify.pocket_rise(100, 103, False)
        self.assertEqual(late.value(103), 0)
        self.assertEqual(late.value(103.31), 22)
        self.assertEqual(notify.pocket_rise(100, 100, True).value(100), 22)

    def test_exit_delay(self):
        self.assertEqual(notify.exit_delay(22, False), 0.2)
        self.assertEqual(notify.exit_delay(9, False), 0.2)
        self.assertEqual(notify.exit_delay(0.3, False), 0)
        self.assertEqual(notify.exit_delay(22, True), 0)
        rise = notify.pocket_rise(100, 100, False)
        sink = rise.retarget(0, 100.35, notify.POCKET_SINK_SECONDS, notify.CURVE_IN)
        self.assertEqual(sink.value(100.35), rise.value(100.35))
        self.assertEqual(sink.value(100.56), 0)

    def test_icon_swap(self):
        start, mid = notify.icon_swap(0, False), notify.icon_swap(0.12, False)
        self.assertEqual(start, (1, True))
        self.assertAlmostEqual(mid[0], 0.8)
        self.assertFalse(mid[1])
        self.assertEqual(notify.icon_swap(0.3, False), (1, False))
        self.assertEqual(notify.icon_swap(0, True), (1, False))

    def test_config(self):
        on = notify.pocket_enabled
        self.assertTrue(on(None) and on("") and on("true"))
        self.assertFalse(on("false") or on("0"))

    def test_states(self):
        shows = notify.pocket_shows
        self.assertTrue(shows("recording") and shows("error") and shows("cancelled"))
        self.assertFalse(shows("learned"))
        uses = notify.uses_palette
        self.assertTrue(uses("recording") and uses("transcribing") and uses("editing"))
        self.assertFalse(uses("error") or uses("silent") or uses("cancelled"))

    def test_late_look(self):
        # A look that lands after done / copied must not raise the pocket again.
        takes = notify.takes_app_look
        self.assertTrue(takes("recording", "shown") and takes("editing", "shown"))
        self.assertFalse(takes("transcribing", "sinking") or takes("error", "closing"))
        self.assertFalse(takes("copied", "shown") or takes("recording", "launching"))

    def test_next_app(self):
        own = notify.is_own_app
        nxt = lambda cur, front: notify.next_app(cur, front)
        self.assertEqual(nxt(None, "Google-chrome"), "Google-chrome")
        self.assertIsNone(nxt("Google-chrome", "Google-chrome"))
        self.assertIsNone(nxt("Google-chrome", None))
        self.assertIsNone(nxt("Google-chrome", ""))
        self.assertIsNone(nxt("Google-chrome", "Xhisper-history"))
        self.assertTrue(own("Xhisper-history") and own("xhisper-notify"))
        self.assertFalse(own("Tilix"))

    def test_wm_class(self):
        out = 'WM_CLASS(STRING) = "google-chrome", "Google-chrome"\n'
        self.assertEqual(notify.parse_wm_class(out), ("google-chrome", "Google-chrome"))
        self.assertEqual(notify.parse_wm_class("WM_CLASS:  not found.\n"), (None, None))
        self.assertEqual(notify.desktop_names("google-chrome", "Google-chrome"),
                         ["google-chrome.desktop", "Google-chrome.desktop"])
        self.assertEqual(notify.desktop_names("tilix", "Tilix"), ["tilix.desktop", "Tilix.desktop"])

    def test_net_wm_icon(self):
        # 2 x 1 then 3 x 3: the largest is picked; ARGB -> straight RGBA.
        values = [2, 1, 0xFF0000FF, 0xFF00FF00, 3, 3] + [0x80FF0000] * 9
        w, h, rgba = notify.pick_net_wm_icon(values)
        self.assertEqual((w, h), (3, 3))
        self.assertEqual(rgba[:4], bytes([255, 0, 0, 0x80]))
        self.assertIsNone(notify.pick_net_wm_icon([5, 5, 1]))  # truncated
        self.assertEqual(notify.parse_xprop_cardinals("_NET_WM_ICON = 2, 1, 4278190335, 4278255360\n"),
                         [2, 1, 4278190335, 4278255360])


def icon_bytes(f):
    return bytes(v for y in range(24) for x in range(34) for v in f(x, y))


RED, BLUE, GREY, GREEN = (255, 0, 0, 255), (0, 0, 255, 255), (128, 128, 128, 255), (0, 255, 0, 255)
RED_BAR, BLUE_BAR = (254, 119, 118), (148, 147, 252)
SEAM_A, SEAM_B = (222, 128, 158), (170, 141, 224)
CLAUDE_BAR = (221, 138, 109)


class Palette(unittest.TestCase):
    sample = staticmethod(lambda b: notify.sample_palette(b))

    def test_solid(self):
        self.assertEqual(self.sample(icon_bytes(lambda x, y: RED)), [RED_BAR] * 17)
        self.assertIsNone(self.sample(icon_bytes(lambda x, y: GREY)))
        self.assertIsNone(self.sample(icon_bytes(lambda x, y: (255, 0, 0, 0))))
        self.assertIsNone(self.sample(icon_bytes(lambda x, y: (255, 0, 0, 199))))
        self.assertEqual(self.sample(icon_bytes(lambda x, y: (255, 0, 0, 200)))[0], RED_BAR)
        self.assertIsNone(self.sample(icon_bytes(lambda x, y: (69, 0, 0, 255))))
        self.assertIsNotNone(self.sample(icon_bytes(lambda x, y: (70, 0, 0, 255))))

    def test_columns(self):
        self.assertIsNone(self.sample(icon_bytes(lambda x, y: RED if x < 8 else GREY)))
        self.assertEqual(self.sample(icon_bytes(lambda x, y: RED if x < 10 else GREY)), [RED_BAR] * 17)
        self.assertEqual(self.sample(icon_bytes(lambda x, y: RED if y < 14 else GREEN)), [RED_BAR] * 17)
        self.assertEqual(self.sample(icon_bytes(lambda x, y: RED if y < 10 else GREEN))[0], (26, 253, 25))
        self.assertIsNone(self.sample(icon_bytes(lambda x, y: RED if x % 2 == 0 and y < 5 else GREY)))
        self.assertEqual(self.sample(icon_bytes(lambda x, y: RED if x % 2 == 0 and y < 6 else GREY))[0], RED_BAR)

    def test_seam(self):
        split = self.sample(icon_bytes(lambda x, y: RED if x < 16 else BLUE))
        self.assertEqual(split[:7], [RED_BAR] * 7)
        self.assertEqual(split[7:9], [SEAM_A, SEAM_B])
        self.assertEqual(split[9:], [BLUE_BAR] * 8)
        gapped = self.sample(icon_bytes(lambda x, y: RED if x < 6 else (BLUE if x >= 28 else GREY)))
        self.assertEqual(gapped[7:11], [RED_BAR, SEAM_A, SEAM_B, BLUE_BAR])

    def test_colours(self):
        self.assertEqual(self.sample(icon_bytes(lambda x, y: (255, 200, 0, 255)))[0], (254, 203, 17))
        self.assertEqual(self.sample(icon_bytes(lambda x, y: (217, 119, 87, 255)))[0], CLAUDE_BAR)
        self.assertIsNone(self.sample(bytes([255, 0, 0, 255])))
        self.assertIsNone(self.sample(b""))

    def test_bar_color(self):
        ink, coral = notify.INK255, notify.CORAL255
        bar = notify.bar_color
        self.assertEqual(bar(CLAUDE_BAR, CLAUDE_BAR, 1, 1, 1), coral)
        self.assertEqual(bar(ink, CLAUDE_BAR, 0.4, 0.7, 1), coral)
        self.assertEqual(bar(CLAUDE_BAR, CLAUDE_BAR, 1, 0, 0), ink)
        self.assertEqual(bar(ink, CLAUDE_BAR, 1, 1, 0), CLAUDE_BAR)
        self.assertEqual(bar((0, 0, 0), (100, 200, 50), 0.5, 1, 0), (50, 100, 25))


class CopiedPill(unittest.TestCase):
    """Pill state copied (clipboard fallback): macos/tests/main.swift, "Pill state copied"."""

    def test_in_place(self):
        for frm in ("recording", "transcribing", "editing"):
            self.assertTrue(notify.accepts(frm, "copied"))
        self.assertFalse(notify.accepts("copied", "done"))
        self.assertFalse(notify.accepts("learned", "copied"))
        self.assertFalse(notify.accepts("silent", "copied"))
        self.assertIn("copied", notify.ACKED_STATES)
        self.assertIn("copied", notify.IN_PLACE_STATES)
        self.assertIn("copied", notify.HISTORY_STATES)

    def test_timing(self):
        self.assertEqual(notify.close_delay("copied", 0), 3)
        self.assertEqual(notify.close_delay("copied", 3320), 3)
        self.assertEqual(notify.bar_alpha("copied"), 0)
        self.assertEqual(notify.transition_seconds("copied"), (0.18, 0.18))

    def test_message(self):
        self.assertTrue(notify.shows_message("copied"))
        self.assertFalse(notify.shows_message("recording") or notify.shows_message("learned"))
        self.assertEqual(notify.STATE_LABELS["copied"], "Copied. Paste it anywhere")
        self.assertEqual(notify.copied_text_x(12), 36)
        self.assertEqual(notify.copied_text_x(0), 16)
        chip = notify.chip_rect(310, 60)  # x 243, as the Swift vector's pillChip
        self.assertEqual(notify.copied_text_width(310, chip, 12), 195)
        self.assertEqual(notify.copied_text_width(310, None, 12), 258)

    def test_no_pocket(self):
        self.assertFalse(notify.pocket_shows("copied"))
        self.assertFalse(notify.uses_palette("copied"))


if __name__ == "__main__":
    unittest.main()
