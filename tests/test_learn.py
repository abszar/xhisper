"""Tests for xhisper-learn's word rules and field readers.

Run: python3 -m unittest discover -s tests -v   (or: make check)
"""
import importlib.machinery
import importlib.util
import json
import os
import re
import stat
import subprocess
import sys
import tempfile
import unittest

HERE = os.path.dirname(os.path.abspath(__file__))
CONFIG = tempfile.mkdtemp()
os.environ["XDG_CONFIG_HOME"] = CONFIG  # never touch the real dictionary
os.environ["XHISPER_STATS_FILE"] = os.path.join(tempfile.mkdtemp(), "state", "stats.jsonl")  # nor the real stats


def load():
    path = os.path.join(HERE, "..", "xhisper-learn")
    loader = importlib.machinery.SourceFileLoader("xhisper_learn", path)
    module = importlib.util.module_from_spec(importlib.util.spec_from_loader("xhisper_learn", loader))
    loader.exec_module(module)
    return module


learn = load()


def fixes(old, new):
    return learn.corrections(learn.tokenize(old), learn.tokenize(new))


class Rules(unittest.TestCase):
    """The shared learning rules, against this machine's word list."""

    def test_misheard_name(self):
        self.assertEqual(fixes("we deploy to to Ziam now", "we deploy to TOSIAM now"), ["TOSIAM"])

    def test_lowercase_real_change(self):
        self.assertEqual(fixes("deploy with Qulify today", "deploy with coolify today"), ["coolify"])

    def test_accent_fix_not_learned(self):
        self.assertEqual(fixes("la réunion est reporte", "la réunion est reportée"), [])

    def test_pure_insert_not_learned(self):
        self.assertEqual(fixes("ship it", "ship it TOSIAM"), [])

    def test_glued_slip_rejected(self):
        self.assertEqual(fixes("using QLIFY now", "usingcoolifyY now"), [])

    def test_split_word_joined(self):
        self.assertEqual(fixes("the graph QL api", "the GraphQL api"), ["GraphQL"])

    def test_english_word_not_learned(self):
        self.assertEqual(fixes("the hous is red", "the house is red"), [])

    def test_inflected_english_not_learned(self):
        self.assertEqual(fixes("two question here", "two Questions here"), [])

    def test_casing_fix(self):
        self.assertEqual(fixes("ask tosiam", "ask TOSIAM"), ["TOSIAM"])

    def test_long_rewrite_ignored(self):
        self.assertEqual(fixes("a b", "Alpha Beta Gamma Delta Epsilon"), [])


class English(unittest.TestCase):
    WORDS = {"use", "question", "deploy", "ship", "house", "do", "it", "study", "big", "quick", "can"}

    def test_inflections_on_mac(self):
        for w in ["using", "questions", "deployed", "shipping", "houses", "don't", "it's",
                  "studies", "bigger", "quickly", "can't", "Questions"]:
            self.assertTrue(learn.is_english(w, "darwin", self.WORDS), w)

    def test_not_english_on_mac(self):
        for w in ["coolify", "tosiam", "kubectl", "graphql", "TOSIAM"]:
            self.assertFalse(learn.is_english(w, "darwin", self.WORDS), w)

    def test_linux_uses_the_list_only(self):
        self.assertTrue(learn.is_english("use", "linux", self.WORDS))
        self.assertFalse(learn.is_english("using", "linux", self.WORDS))


class Config(unittest.TestCase):
    def write(self, text):
        os.makedirs(os.path.dirname(learn.CONFIG_FILE), exist_ok=True)
        with open(learn.CONFIG_FILE, "w") as f:
            f.write(text)

    def test_absent_key_gives_default(self):
        self.write("auto-edit : true\n")
        self.assertEqual(learn.config_value("learned-sound", "/x.aiff"), "/x.aiff")

    def test_empty_value_is_silent(self):
        self.write("learned-sound :\n")
        self.assertEqual(learn.config_value("learned-sound", "/x.aiff"), "")

    def test_comment_stripped(self):
        self.write("learned-sound : /y.aiff # why\n")
        self.assertEqual(learn.config_value("learned-sound", "/x.aiff"), "/y.aiff")

    def test_last_line_wins(self):
        self.write("stats : true\nstats : false\n")
        self.assertFalse(learn.stats_enabled())
        self.write("stats : false\nstats : true\n")
        self.assertTrue(learn.stats_enabled())

    def test_tab_before_comment(self):
        self.write("learned-sound : /y.aiff\t# why\n")
        self.assertEqual(learn.config_value("learned-sound", "/x.aiff"), "/y.aiff")

    def test_quoted_value_keeps_hash(self):
        self.write('learned-sound : "/a b#c.aiff" # why\n')
        self.assertEqual(learn.config_value("learned-sound", "/x.aiff"), "/a b#c.aiff")

    def test_hash_inside_word_kept(self):
        self.write("learned-sound : /a#b.aiff\n")
        self.assertEqual(learn.config_value("learned-sound", "/x.aiff"), "/a#b.aiff")

    def test_non_utf8_file_gives_default(self):
        self.write("")
        with open(learn.CONFIG_FILE, "wb") as f:
            f.write(b"learned-sound : /\xff\xfe.aiff\n")
        self.assertEqual(learn.config_value("learned-sound", "/x.aiff"), "/x.aiff")

    def test_commented_line_ignored(self):
        self.write("  # learned-sound : /z.aiff\n")
        self.assertEqual(learn.config_value("learned-sound", "/x.aiff"), "/x.aiff")

    def test_single_quotes_are_literal(self):
        self.write("stats : 'true'\n")
        self.assertFalse(learn.stats_enabled())  # xhisper.sh: "'true'" != "true"

    def test_line_without_colon_is_empty(self):
        self.write("stats\n")  # xhisper.sh: key "stats", value "" -> on
        self.assertEqual(learn.config_value("stats", "x"), "")
        self.assertTrue(learn.stats_enabled())
        self.write("stats : false\nstats\n")
        self.assertTrue(learn.stats_enabled())

    def test_same_cleaning_as_xhisper_sh(self):
        with open(os.path.join(HERE, "..", "xhisper.sh"), encoding="utf-8") as f:
            m = re.search(r"^clean_config_value\(\) \{\n.*?^\}\n", f.read(), re.S | re.M)
        self.assertTrue(m)
        bash = "/bin/bash" if os.path.exists("/bin/bash") else "bash"
        raws = ["", " ", " true", " true ", " /y.aiff\t# why", " /y.aiff # why", ' "/a b#c.aiff" # why',
                " /a#b.aiff", " 'true'", ' "open', ' ""', " a b  ", "\t\tx\t", " # only", " x#y #z"]
        for raw in raws:
            out = subprocess.run([bash, "-c", m.group(0) + 'clean_config_value "$RAW"'],
                                 capture_output=True, text=True, env=dict(os.environ, RAW=raw)).stdout
            self.assertEqual(learn.clean_config_value(raw), out, repr(raw))


FAKE_AX = r'''#!/usr/bin/python3
import json, sys
answers = [{"role": "AXTextArea", "text": "héllo wörld", "caret": 5}, {"gone": True}]
assert sys.argv[1:] == ["ax", "--follow"], sys.argv
for i, _ in enumerate(sys.stdin):
    print(json.dumps(answers[min(i, 1)]), flush=True)
'''


class AxReaderProtocol(unittest.TestCase):
    """AxReader against a fake `Xhisper ax --follow` (runs on any OS)."""

    def setUp(self):
        fd, self.fake = tempfile.mkstemp()
        with os.fdopen(fd, "w") as f:
            f.write(FAKE_AX)
        os.chmod(self.fake, stat.S_IRWXU)
        os.environ["XHISPER_APP"] = self.fake

    def tearDown(self):
        os.unlink(self.fake)
        del os.environ["XHISPER_APP"]

    def test_follow(self):
        reader = learn.AxReader()
        try:
            self.assertTrue(reader.attach())
            self.assertEqual(reader.role(), "AXTextArea")
            self.assertEqual(reader.before_caret(3), "llo")
            self.assertIsNone(reader.read())  # second answer: gone
        finally:
            reader.close()

    def test_missing_app(self):
        os.environ["XHISPER_APP"] = "/nonexistent/Xhisper"
        with self.assertRaises(ImportError):
            learn.AxReader()

    def test_denied(self):
        with open(self.fake, "w") as f:
            f.write("#!/usr/bin/env python3\n"
                    "import sys, json\n"
                    "for _ in sys.stdin:\n"
                    "    print(json.dumps({'denied': True}), flush=True)\n")
        reader = learn.AxReader()
        try:
            self.assertFalse(reader.attach())  # no text field readable
            self.assertTrue(reader.denied)
        finally:
            reader.close()

    def test_watch_logs_denied_hint(self):
        with open(self.fake, "w") as f:
            f.write("#!/usr/bin/env python3\nimport sys, json\n"
                    "for _ in sys.stdin:\n    print(json.dumps({'denied': True}), flush=True)\n")
        logged = []
        old, old_reader = learn.log, learn.open_reader
        learn.log = logged.append
        learn.open_reader = learn.AxReader  # watch() picks AT-SPI off macOS
        try:
            learn.watch("some dictated words")
        finally:
            learn.log, learn.open_reader = old, old_reader
        self.assertEqual(len(logged), 1)
        self.assertIn("lacks Accessibility", logged[0])
        self.assertNotIn("dictated", logged[0])

    def test_not_denied(self):
        reader = learn.AxReader()
        try:
            self.assertTrue(reader.attach())
            self.assertFalse(reader.denied)
        finally:
            reader.close()


class RuntimeDir(unittest.TestCase):
    """xhisper-learn finds the same runtime dir as xhisper.sh."""

    def fresh(self, **env):
        saved = {k: os.environ.pop(k, None) for k in ("XHISPER_RUNTIME_DIR", "XDG_RUNTIME_DIR")}
        os.environ.update(env)
        try:
            return load().RUNTIME_DIR
        finally:
            for k in ("XHISPER_RUNTIME_DIR", "XDG_RUNTIME_DIR"):
                os.environ.pop(k, None)
                if saved[k] is not None:
                    os.environ[k] = saved[k]

    def test_explicit_wins(self):
        self.assertEqual(self.fresh(XHISPER_RUNTIME_DIR="/x/y", XDG_RUNTIME_DIR="/z"), "/x/y")

    def test_xdg(self):
        self.assertEqual(self.fresh(XDG_RUNTIME_DIR="/run/user/1"), "/run/user/1/xhisper")

    @unittest.skipUnless(sys.platform == "darwin", "macOS per-user temp dir")
    def test_darwin_default(self):
        tmp = subprocess.check_output(["getconf", "DARWIN_USER_TEMP_DIR"], text=True).strip()
        self.assertEqual(self.fresh(), tmp.rstrip("/") + "/xhisper")


if __name__ == "__main__":
    unittest.main()


class Spacing(unittest.TestCase):
    """A dictation pasted right after a word gets one leading space."""

    def test_after_word_or_punctuation(self):
        for before in ("s", ".", "!", "9", ")", "é"):
            self.assertTrue(learn.needs_space(before, "Ok, now"), repr(before))

    def test_no_space(self):
        cases = [(" ", "Ok"), ("\n", "Ok"), ("\t", "Ok"), ("", "Ok"), ("(", "Ok"), ("[", "Ok"),
                 ('"', "Ok"), ("'", "Ok"), ("“", "Ok"), ("/", "Ok"),
                 ("s", ", and"), ("s", "."), ("s", "?"), ("s", ")"), ("s", " Ok"), ("s", "")]
        for before, text in cases:
            self.assertFalse(learn.needs_space(before, text), repr((before, text)))


class FakeNode:
    """A text accessible. `children` maps a U+FFFC offset to its link target;
    `kids` are the tree children focused_text_node() walks (links count too)."""

    def __init__(self, text, caret=-1, children=None, role="paragraph", states=(), kids=()):
        self.text, self.caret, self.children = text, caret, children or {}
        self.role, self.states = role, set(states)
        self.kids = list(kids) or list(self.children.values())

    def get_text_iface(self):
        return self

    def get_role_name(self):
        return self.role

    def get_state_set(self):
        return type("States", (), {"contains": lambda _, s: s in self.states})()

    def get_child_count(self):
        return len(self.kids)

    def get_child_at_index(self, i):
        return self.kids[i]

    def get_process_id(self):
        return 42


class FakeAtspi:
    """Just the AT-SPI calls focused_text_node() and char_before_caret()
    make, over FakeNode trees. get_desktop() is set per test."""

    class StateType:
        ACTIVE, FOCUSED = "ACTIVE", "FOCUSED"

    get_desktop = None

    class Text:
        get_caret_offset = staticmethod(lambda n: n.caret)
        get_character_count = staticmethod(lambda n: len(n.text))
        get_text = staticmethod(lambda n, start, end: n.text[start:end])

    class Hypertext:
        get_link_index = staticmethod(lambda n, offset: offset)

        @staticmethod
        def get_link(n, index):
            child = n.children.get(index)
            return type("Link", (), {"get_object": lambda self, i: child})() if child else None


def facts(role="", read="element", app="org.example.App", editable=False, children=0, atspi=True):
    return {"atspi": atspi, "read": read, "app": app, "role": role, "editable": editable, "children": children}


class FocusRules(unittest.TestCase):
    """xhisper-learn focus (clipboard fallback): field / nofield / unknown.
    Mirrors macos/tests/main.swift "FocusLogic"; every doubt is unknown."""

    def verdict(self, **kw):
        return learn.focus_verdict(facts(**kw))

    def test_field(self):
        for role in ("entry", "text", "password text", "paragraph", "section", "document web", "combo box"):
            self.assertEqual(self.verdict(role=role, editable=True), "field", role)
        self.assertEqual(self.verdict(role="terminal"), "field")

    def test_inert_controls(self):
        for role in ("push button", "toggle button", "check box", "radio button", "combo box", "slider",
                     "link", "image", "icon", "list", "list item", "tree", "tree table", "tree item", "table",
                     "table row", "page tab", "page tab list", "tool bar", "menu", "menu item", "menu bar"):
            self.assertEqual(self.verdict(role=role), "nofield", role)

    def test_containers_and_custom_apps_paste(self):
        for role in ("frame", "window", "panel", "filler", "scroll pane", "canvas", "drawing area",
                     "table cell", "label", "static", "unknown", "application", "layered pane", ""):
            self.assertEqual(self.verdict(role=role), "unknown", role)

    def test_web_page(self):
        self.assertEqual(self.verdict(role="document web", children=4), "nofield")
        self.assertEqual(self.verdict(role="document web"), "unknown")  # an empty tree proves nothing
        self.assertEqual(self.verdict(role="document frame", children=2), "nofield")

    def test_file_manager(self):
        for role in ("scroll pane", "filler", "table cell", ""):
            self.assertEqual(self.verdict(role=role, app="org.gnome.Nautilus"), "nofield", role)
        self.assertEqual(self.verdict(read="none", app="org.gnome.Nautilus"), "nofield")
        self.assertEqual(self.verdict(role="text", editable=True, app="org.gnome.Nautilus"), "field")  # rename

    def test_doubt(self):
        self.assertEqual(self.verdict(atspi=False, role="push button"), "unknown")
        self.assertEqual(self.verdict(read="failed", role="push button"), "unknown")
        self.assertEqual(self.verdict(read="failed", app="org.gnome.Nautilus"), "unknown")
        self.assertEqual(self.verdict(read="noapp", app=""), "unknown")  # Electron / Chrome without a tree
        self.assertEqual(self.verdict(read="none"), "unknown")  # a window, nothing focused in its tree
        self.assertEqual(self.verdict(read="none", role="push button"), "unknown")

    def test_no_window(self):
        self.assertEqual(self.verdict(read="nowindow", app=""), "nofield")

    def test_line(self):
        self.assertEqual(learn.focus_line("nofield", "push button", "org.gnome.Nautilus"),
                         "nofield push_button org.gnome.Nautilus")
        self.assertEqual(learn.focus_line("unknown", "", ""), "unknown - -")

    def test_active_window(self):
        parse = learn.parse_active_window
        self.assertEqual(parse("_NET_ACTIVE_WINDOW: window id # 0x2a00007\n"), 0x2a00007)
        self.assertEqual(parse("_NET_ACTIVE_WINDOW: window id # 0x0\n"), 0)
        self.assertIsNone(parse("_NET_ACTIVE_WINDOW:  not found.\n"))
        self.assertEqual(parse("_NET_ACTIVE_WINDOW = 0\n"), 0)
        self.assertIsNone(parse(""))
        self.assertEqual(learn.parse_cardinal("_NET_WM_PID = 4242\n"), 4242)
        self.assertIsNone(learn.parse_cardinal("_NET_WM_PID:  not found.\n"))


class ActiveWindow(unittest.TestCase):
    """active_window_or_none(): "nowindow" only on a positive answer from X."""

    def run_with(self, answers):
        calls = []

        def fake(argv):
            calls.append(argv[:2])
            return answers.get(tuple(argv[:2]) if argv[0] == "xdotool" else (argv[0], argv[-1]))
        old_call, old_env = learn.x_call, dict(os.environ)
        learn.x_call = fake
        os.environ.update(DISPLAY=":0", XDG_SESSION_TYPE="x11")
        try:
            return learn.active_window_or_none()
        finally:
            learn.x_call = old_call
            os.environ.clear()
            os.environ.update(old_env)

    NONE = {("xprop", "_NET_ACTIVE_WINDOW"): "_NET_ACTIVE_WINDOW: window id # 0x0\n",
            ("xdotool", "getwindowfocus"): "65011716\n"}

    def test_wm_owned_focus_is_nowindow(self):
        answers = {**self.NONE, ("xprop", "WM_CLASS"): "WM_CLASS:  not found.\n"}
        self.assertEqual(self.run_with(answers), ("nowindow", None))

    def test_client_focus_is_doubt(self):
        answers = {**self.NONE, ("xprop", "WM_CLASS"): 'WM_CLASS(STRING) = "a", "A"\n'}
        self.assertEqual(self.run_with(answers), ("failed", None))

    def test_failed_class_read_is_doubt(self):
        # xprop timed out, BadWindow, or missing: never "nothing has the keys".
        self.assertEqual(self.run_with({**self.NONE, ("xprop", "WM_CLASS"): None}), ("failed", None))

    def test_failed_reads(self):
        self.assertEqual(self.run_with({}), ("failed", None))
        self.assertEqual(self.run_with({("xprop", "_NET_ACTIVE_WINDOW"): "_NET_ACTIVE_WINDOW: window id # 0x0\n"}),
                         ("failed", None))

class FocusAtspi(FakeAtspi):
    class StateType:
        ACTIVE, FOCUSED, EDITABLE = "ACTIVE", "FOCUSED", "EDITABLE"


class FocusSearch(unittest.TestCase):
    """find_focus(): the focused node of the app's active window."""

    def desktop(self, *apps):
        root = FakeNode("", kids=apps)
        FocusAtspi.get_desktop = staticmethod(lambda i: root)
        return FocusAtspi

    def app(self, *windows, name="org.example.App"):
        node = FakeNode("", role="application", kids=windows)
        node.get_name = lambda: name
        return node

    def test_field_over_stale_document(self):
        field = FakeNode("", role="entry", states=("FOCUSED", "EDITABLE"))
        stale = FakeNode("", role="document web", states=("FOCUSED",), kids=[FakeNode("")])
        win = FakeNode("", role="frame", states=("ACTIVE",), kids=[stale, field])
        read, app, node = learn.find_focus(self.desktop(self.app(win)), 42)
        self.assertEqual((read, app, node), ("element", "org.example.App", field))

    def test_document(self):
        page = FakeNode("", role="document web", states=("FOCUSED",), kids=[FakeNode("")])
        win = FakeNode("", role="frame", states=("ACTIVE",), kids=[page])
        self.assertEqual(learn.find_focus(self.desktop(self.app(win)), 42)[2], page)

    def test_none_and_noapp(self):
        win = FakeNode("", role="frame", states=("ACTIVE",), kids=[FakeNode("")])
        self.assertEqual(learn.find_focus(self.desktop(self.app(win)), 42)[:2], ("none", "org.example.App"))
        self.assertEqual(learn.find_focus(self.desktop(self.app(win)), 7)[:2], ("noapp", ""))
        inactive = FakeNode("", role="frame", kids=[FakeNode("", states=("FOCUSED",))])
        self.assertEqual(learn.find_focus(self.desktop(self.app(inactive)), 42)[:2], ("noapp", ""))

class AtspiCaretState(unittest.TestCase):
    """The character before the caret through AT-SPI, browser rich editors
    included (runs on any OS: the tree is faked, open_reader is patched)."""

    def state(self, root):
        class Reader(learn.AtspiReader):
            def __init__(self):
                self.Atspi, self.node = FakeAtspi, None

            def attach(self):
                self.node = root
                return True

        saved = learn.open_reader
        learn.open_reader = Reader
        try:
            return learn.caret_state()
        finally:
            learn.open_reader = saved

    def editor(self, caret, second, second_caret):
        """Chrome's contenteditable: one U+FFFC per paragraph in the focused node."""
        o = learn.OBJECT_CHAR
        return FakeNode(o + o, caret, {0: FakeNode("First line."), 1: FakeNode(second, second_caret)})

    def test_plain_field(self):
        self.assertEqual(self.state(FakeNode("the text goes.", 14)), "C.")

    def test_empty_new_paragraph(self):
        self.assertEqual(self.state(self.editor(1, "", 0)), "C")

    def test_after_text_in_a_paragraph(self):
        self.assertEqual(self.state(self.editor(1, "job finished?", 13)), "C?")

    def test_caret_reported_after_the_placeholder(self):
        self.assertEqual(self.state(self.editor(2, "job finished?", 13)), "C?")

    def test_empty_editor(self):
        root = FakeNode(learn.OBJECT_CHAR, 0, {0: FakeNode("", 0)})
        self.assertEqual(self.state(root), "C")

    def chrome(self, composer):
        """claude.ai in Chrome as AT-SPI showed it live: the page document no
        longer FOCUSED, the composer FOCUSED 17 levels down, and a second,
        empty document in the same window that keeps FOCUSED."""
        o = learn.OBJECT_CHAR
        node = composer
        for _ in range(16):
            node = FakeNode(o, 0, {0: node}, role="section")
        page = FakeNode(o * 4, 0, role="document web", kids=[node])
        stale = FakeNode(o, -1, role="document web", states={"FOCUSED"})
        window = FakeNode(o, 0, role="frame", states={"ACTIVE"},
                          kids=[FakeNode(o * 4, 0, role="panel", kids=[page, stale])])
        app = FakeNode("", -1, role="application", kids=[window])
        return FakeNode("", -1, role="desktop", kids=[app])

    def chrome_state(self, paragraph):
        o = learn.OBJECT_CHAR
        composer = FakeNode(o, 0, {0: paragraph}, role="entry", states={"FOCUSED"})
        desktop = self.chrome(composer)
        saved = learn.open_reader, learn.active_window_pid, FakeAtspi.get_desktop

        class Reader(learn.AtspiReader):
            def __init__(self):
                self.Atspi, self.node = FakeAtspi, None

        learn.open_reader, learn.active_window_pid = Reader, lambda: 42
        FakeAtspi.get_desktop = staticmethod(lambda i: desktop)
        try:
            return learn.caret_state()
        finally:
            learn.open_reader, learn.active_window_pid, FakeAtspi.get_desktop = saved

    def test_claude_ai_after_text_skips_a_stale_document(self):
        self.assertEqual(self.chrome_state(FakeNode("finished?", 9)), "C?")

    def test_claude_ai_empty_composer(self):
        # tiptap's empty paragraph holds its trailing <br> as "\n", caret before it
        self.assertEqual(self.chrome_state(FakeNode("\n", 0)), "C")

    def test_a_focused_document_alone_is_still_found(self):
        o = learn.OBJECT_CHAR
        doc = FakeNode("the text goes.", 14, role="document web", states={"FOCUSED"})
        window = FakeNode(o, 0, role="frame", states={"ACTIVE"}, kids=[doc])
        desktop = FakeNode("", -1, role="desktop", kids=[FakeNode("", -1, role="application", kids=[window])])
        saved = learn.active_window_pid, FakeAtspi.get_desktop
        learn.active_window_pid = lambda: 42
        FakeAtspi.get_desktop = staticmethod(lambda i: desktop)
        try:
            self.assertIs(learn.focused_text_node(FakeAtspi), doc)
        finally:
            learn.active_window_pid, FakeAtspi.get_desktop = saved

    def test_object_without_text_is_a_boundary(self):
        root = FakeNode("word " + learn.OBJECT_CHAR, 6, {5: FakeNode("", -1)})
        self.assertEqual(self.state(root), "C")


class PasteTimeDifferences(unittest.TestCase):
    """Only edits made after the paste are learned, not how it landed."""

    class FakeReader:
        def __init__(self, texts):
            self.texts = list(texts)

        def read(self):
            text = self.texts.pop(0) if len(self.texts) > 1 else self.texts[0]
            return text, len(text)

    def setUp(self):
        self.saved = {k: getattr(learn, k) for k in
                      ("POLL_SECONDS", "SETTLE_SECONDS", "WATCH_SECONDS", "add_words", "announce", "log")}
        learn.POLL_SECONDS, learn.SETTLE_SECONDS, learn.WATCH_SECONDS = 0.005, 0.03, 0.4
        self.learned = []
        learn.add_words = lambda words: self.learned.extend(words) or list(words)
        learn.announce = lambda words: None
        learn.log = lambda message: None

    def tearDown(self):
        for k, v in self.saved.items():
            setattr(learn, k, v)

    def test_glued_paste_not_learned(self):
        dictation = "Ok, now I'm trying the push to talk."
        reader = self.FakeReader(["Trying the tool to see if the text goes.Ok, now I'm trying the push to talk."])
        learn.follow(reader, learn.tokenize(dictation))
        self.assertEqual(self.learned, [])

    def test_later_fix_still_learned(self):
        dictation = "Ok, now I'm trying the push to talk."
        reader = self.FakeReader(["goes. Ok, now I'm trying the push to talk.",
                                  "goes. Ok, now I'm trying the ZORBIX to talk."])
        learn.follow(reader, learn.tokenize(dictation))
        self.assertEqual(self.learned, ["ZORBIX"])


class SpacingFallback(unittest.TestCase):
    """Unreadable fields (cmux) fall back on xhisper's own last paste."""

    LAST = {"time": 1000.0, "app": "com.cmuxterm.app", "last": "."}

    def decide(self, state, terminal=False, app="com.cmuxterm.app", last=LAST, now=1030.0, text="Ok, now"):
        return learn.leading_space(state, text, terminal, app, last, now)

    def test_readable_field_uses_the_real_character(self):
        self.assertTrue(self.decide("C."))
        self.assertFalse(self.decide("C "))
        self.assertFalse(self.decide("C", last=self.LAST))  # caret at the start of a readable field

    def test_empty_readable_field_is_trusted(self):
        self.assertFalse(self.decide("E", terminal=False))

    def test_unreadable_uses_last_paste(self):
        self.assertTrue(self.decide("U"))
        self.assertTrue(self.decide("", terminal=True))      # read timed out
        self.assertTrue(self.decide("E", terminal=True))     # terminal exposing no text (cmux)

    def test_fallback_limits(self):
        self.assertFalse(self.decide("U", app="com.apple.TextEdit"))          # another app
        self.assertFalse(self.decide("U", now=1000.0 + 121))                   # too old
        self.assertFalse(self.decide("U", last=None))                          # nothing pasted yet
        self.assertFalse(self.decide("U", last=dict(self.LAST, last=" ")))     # ended with a space
        self.assertFalse(self.decide("U", text=", and"))                       # starts with punctuation


class Stats(unittest.TestCase):
    """Learned and unlearned words are counted in stats.jsonl, never named."""

    def setUp(self):
        self.clean()

    def tearDown(self):
        self.clean()

    def clean(self):
        # Every test starts with no dictionary, no stats file and no xhisperrc
        # (class Config writes the same file), so the order never matters.
        for path in (learn.DICTIONARY_FILE, learn.STATS_FILE, learn.CONFIG_FILE):
            try:
                os.unlink(path)
            except FileNotFoundError:
                pass

    def lines(self):
        try:
            with open(learn.STATS_FILE) as f:
                return [json.loads(l) for l in f if l.strip()]
        except FileNotFoundError:
            return []

    def run_main(self, *args, stdin=""):
        from unittest import mock
        import io
        with mock.patch.object(sys, "argv", ["xhisper-learn", *args]), \
                mock.patch.object(sys, "stdin", io.StringIO(stdin)), \
                mock.patch.object(sys, "stdout", io.StringIO()):
            learn.main()

    def write_config(self, text):
        os.makedirs(os.path.dirname(learn.CONFIG_FILE), exist_ok=True)
        with open(learn.CONFIG_FILE, "w") as f:
            f.write(text)

    def test_learned_line(self):
        learn.record_stat("learned", 2)
        [line] = self.lines()
        self.assertEqual(sorted(line), ["count", "event", "time"])
        self.assertEqual((line["event"], line["count"]), ("learned", 2))
        self.assertRegex(line["time"], r"^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d[+-]\d{4}$")
        self.assertEqual(stat.S_IMODE(os.stat(learn.STATS_FILE).st_mode), 0o600)
        self.assertEqual(stat.S_IMODE(os.stat(os.path.dirname(learn.STATS_FILE)).st_mode), 0o700)

    def test_zero_writes_nothing(self):
        learn.record_stat("learned", 0)
        self.assertFalse(os.path.exists(learn.STATS_FILE))

    def test_disabled(self):
        self.write_config("stats : false\n")
        learn.record_stat("learned", 1)
        self.assertFalse(os.path.exists(learn.STATS_FILE))

    def test_other_value_disables(self):
        self.write_config("stats : no\n")
        learn.record_stat("learned", 1)
        self.assertFalse(os.path.exists(learn.STATS_FILE))

    def test_absent_or_empty_enables(self):
        self.write_config("stats :\n")
        self.assertTrue(learn.stats_enabled())
        self.write_config("auto-edit : true\n")
        self.assertTrue(learn.stats_enabled())
        self.write_config("stats : true # counts only\n")
        self.assertTrue(learn.stats_enabled())

    def test_never_raises(self):
        saved = learn.STATS_FILE
        try:
            learn.STATS_FILE = "/dev/null/nope/stats.jsonl"
            learn.record_stat("learned", 1)
        finally:
            learn.STATS_FILE = saved

    def test_diff_counts(self):
        self.run_main("diff", stdin=json.dumps({"old": "we use Zorblacks", "new": "we use Zorblax"}))
        [line] = self.lines()
        self.assertEqual((line["event"], line["count"]), ("learned", 1))

    def test_remove_counts(self):
        self.run_main("add", "Zorblax")
        self.run_main("remove", "Zorblax")
        [line] = self.lines()
        self.assertEqual((line["event"], line["count"]), ("unlearned", 1))
        self.run_main("remove", "Nothere")
        self.assertEqual(len(self.lines()), 1)

    def test_add_not_counted(self):
        self.run_main("add", "Zorblax")
        self.assertEqual(self.lines(), [])

    def test_no_word_in_file(self):
        self.run_main("diff", stdin=json.dumps({"old": "we use Zorblacks", "new": "we use Zorblax"}))
        self.assertIn("Zorblax", learn.load_dictionary())
        with open(learn.STATS_FILE) as f:
            self.assertNotIn("Zorblax", f.read())

    def test_follow_counts(self):
        saved = {k: getattr(learn, k) for k in ("POLL_SECONDS", "SETTLE_SECONDS", "WATCH_SECONDS", "announce", "log")}
        try:
            learn.POLL_SECONDS, learn.SETTLE_SECONDS, learn.WATCH_SECONDS = 0.005, 0.03, 0.4
            learn.announce = lambda words: None
            learn.log = lambda message: None
            reader = PasteTimeDifferences.FakeReader(["goes. Ok, now I'm trying the push to talk.",
                                                      "goes. Ok, now I'm trying the ZORBIX to talk."])
            learn.follow(reader, learn.tokenize("Ok, now I'm trying the push to talk."))
        finally:
            for k, v in saved.items():
                setattr(learn, k, v)
        [line] = self.lines()
        self.assertEqual((line["event"], line["count"]), ("learned", 1))
