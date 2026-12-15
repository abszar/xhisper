<div align="center">
  <h1>xhisper</h1>
  <img src="demo.gif" alt="xhisper demo" width="300">
  <br><br>
</div>

Voice-to-text dictation at cursor for **Linux and macOS**. Based on [imaginalnika/xhisper](https://github.com/imaginalnika/xhisper) with push-to-talk, AI auto-editing, tone adaptation, animated status overlay, keyboard layout compatibility, and clipboard manager integration.

## Features

- **Linux and macOS** — Works on X11, Wayland, and macOS. Key release detection uses XQueryKeymap on X11, evdev on Wayland, and CoreGraphics on macOS
- **Push-to-talk** — Hold your shortcut key to record, release to transcribe. No double-press needed. A duplicate invocation while a recording is live is ignored (holding a key auto-repeats, and the desktop relaunches the command on every repeat); `xhisper --stop` ends a recording on purpose and can be bound to a second key
- **Hands-free toggle (X11 and macOS)** — With `xhisper-hotkey` (X11) or Xhisper.app's hotkey agent (macOS), press Alt (Option) then Ctrl once to start recording and again to stop. No key to hold, and a modifier-only combo that GNOME shortcuts and macOS Services cannot bind
- **Sound cues** — Optional `start-sound`, `stop-sound`, `cancel-sound` and `learned-sound` play when recording starts, stops, is cancelled, or a word is learned
- **Pauses your video** — A YouTube tab, Music, Spotify or a podcast playing in the background is paused when you start dictating and resumed the moment the recording stops, like SuperWhisper does (`pause-media : false` turns it off)
- **Escape to cancel** — Press Escape while recording to throw the recording away (the key is swallowed, so it does not also reach the focused app: grabbed on X11, eaten by the hotkey agent on macOS)
- **Live waveform** — While recording, the pill's bars follow your voice (they read the level of the audio being recorded), and drop to dots when you pause
- **Learns your words** — Fix a misheard name once ("to Ziam" → "TOSIAM") right where it was pasted, or in the History window, and xhisper adds it to your dictionary. Learned words are sent to Whisper as spelling hints and to the auto-edit model as vocabulary
- **Dictation history** — The last 20 dictations (`history-size`) are kept in a private file, each with the app it went to. Open them with `xhisper --history`, a double tap of the hotkey, or the **History** chip on the Recording / No sound pill (also Failed / Cancelled on macOS). The window has two panes: a list of your dictations by day on the left, the selected one in full on the right with **Paste**, **Copy** and **Edit**
- **Stats** — The same window's **Stats** tab (`xhisper --stats`, the **Stats** item of the menu bar or tray menu, or Tab) shows how much you dictate over 7 days, 30 days or all time: words, time spoken and the typing it saved (`typing-wpm`), a bar per day, the apps you dictate into, the words auto-edit trimmed and xhisper learned, your languages. Only counts are recorded, never your text (`stats : false` turns it off)
- **AI auto-editing** — Removes filler words and stutters, applies spoken self-corrections ("Tuesday, no wait, Wednesday"), turns "new line" into a real line break, and fixes punctuation — without ever rewriting your wording. If the model errors out, times out, or returns something suspicious, the raw transcription is pasted instead, so a bad API response never costs you a dictation
- **Tone adaptation** — Detects the active window (Slack, Gmail, VS Code, etc.) and lets it influence punctuation and formatting — light for chat, full sentences for email, no Markdown in a terminal. It never changes your words or the length
- **Personal dictionary** — Add custom words, names, and technical terms to `~/.config/xhisper/dictionary.txt` (or `xhisper-learn add WORD`) to improve Whisper's recognition accuracy; the auto-edit model gets them too, so near-misses are respelled
- **Animated status overlay** — One dark pill per dictation slides up from the bottom of the screen when you start recording, stays put while it transcribes and edits (same size and place; only its text turns to "Transcribing" and the bars settle into a slow wave, no new pop-up per stage), and fades out once the text is pasted — no separate "Done" pill (falls back to desktop notifications if GTK is unavailable)
- **Shows where the text will land** — A small pocket on the pill holds the icon of the app you are dictating into, and the bars take that icon's colours (`pill-app-icon`, `pill-app-colors`)
- **Smart paste** — Detects the active window *class* and uses the correct paste shortcut (Ctrl+V, Ctrl+Shift+V for terminals on Linux; plain Cmd+V everywhere on macOS, since Cmd+Shift+V is "Paste Selection" in Terminal.app). Works natively with AZERTY, QWERTZ, or any keyboard layout
- **Multi-language transcription** — Whisper auto-detects the spoken language by default, so you can switch between English, French, Spanish, etc. and each is transcribed in its own script. Set `language : en` (or any ISO 639-1 code) in the config to force a specific language
- **Stability** — PID-file based concurrency control prevents duplicate instances from interfering with each other. Recordings are capped by `max-recording-seconds`, and every network call has a timeout. On X11, if a suspend left xhisper's virtual keyboard detached (the text was transcribed but never pasted), the next dictation notices it while you speak and restarts `xhispertoold`
- **Custom STT/LLM endpoints** — Use Groq's API by default, or point to any OpenAI-compatible endpoint — local Whisper servers, Ollama, vLLM, or any other provider
- **Smart spacing** — A dictation pasted right after a word or a full stop gets a leading space, so two dictations in a row never glue together ("goes.Ok"). Only the one character before the cursor is read. Where an app does not expose its text (cmux), xhisper remembers the end of its own last paste into that app for two minutes instead. `smart-spacing : false` turns it off
- **Clipboard preservation** — Your clipboard content is saved before transcription and restored after pasting
- **Clipboard fallback** — When no text field has the focus (the desktop, a Finder or Files window, a web page with nothing clicked), nothing is pasted: the dictation stays in the clipboard and the pill says "Copied. Paste it anywhere". Where xhisper cannot tell, it pastes as before. `clipboard-when-no-field : false` turns it off
- **Clipboard manager cleanup** — Automatically removes xhisper's temporary clipboard entries from CopyQ history
- **Private by default** — The recording, the log of everything you dictated, and the request sent to the LLM live in a 0700 directory under `$XDG_RUNTIME_DIR`, never in world-readable `/tmp`. API keys are handed to `curl` over stdin so they never appear in `ps`

---

## Platform support

| Feature | Linux | macOS |
|---|---|---|
| Hold-to-talk dictation, paste at cursor | ✅ | ✅ toggle (tap Option → Control), native Cmd+V (TextEdit verified); hold-to-talk (keep Control held) ✅ (TextEdit, iTerm2) |
| AI auto-edit, tone adaptation, answer guard | ✅ | ✅ (shared code) |
| Transcription backups: Groq's other model, whisper.cpp on this machine (`stt-local-model`), `--retry` | ✅ large-v3-turbo-q5_0 on an NVIDIA card through Vulkan, else the CPU (2026-12-15) | ✅ large-v3-turbo-q5_0 on Apple silicon (2026-12-15) |
| Claude backup for auto-edit (`llm-fallback : claude`) | ✅ real Claude, endpoint refused on purpose (2026-12-15) | ✅ (against Groq's real daily limit, 2026-12-15) |
| Personal dictionary (Whisper hints + auto-edit vocabulary) | ✅ | ✅ (shared code) |
| `language : en` recheck: accented English that Whisper turned into French is redone in English, real French kept | ⏳ shared code, untested on a real dictation here | ✅ real voice: "Bonjour, comment ça va ?" kept French, English with French words in it kept English (2026-10-22); synthetic accented English redone in English; a real accented-English drift not caught yet ⏳ |
| `--toggle` mode, Escape to cancel, sound cues | ✅ | ✅ (toggle and Escape verified in TextEdit; the agent swallows Escape) |
| Alt → Ctrl toggle hotkey | ✅ X11 (`xhisper-hotkey`; the app now sees the Ctrl press, so Alt released first no longer opens the menu bar of T3 Code / VS Code / Firefox: checked 2026-12-13 on a nested X server with an Electron app) | ✅ Xhisper.app hotkey LaunchAgent |
| Overlay pill with live waveform, History chip, Learned/Unlearn pill | ✅ | ✅ native panel |
| One pill per dictation, updated in place (no per-stage pop-ups, no Done pill) | ✅ (SIGUSR1 hand-off; pill keeps its size and History chip, text turns to "Transcribing"; real dictations 2026-10-14) | ✅ same design (pill keeps its size and History chip, text turns to "Transcribing", bars ease into the wave; real dictations in TextEdit and Chrome 2026-10-14) |
| Upload starts beside the silence check and window lookup; duration read from the WAV header | ✅ (pw-record writes a plain 44-byte header: same duration as ffprobe, after SIGTERM or SIGKILL) | ✅ |
| No pause after the recorder stops or around the paste keystroke; stop-to-paste time logged | ✅ (0.79–0.84 s in a terminal) | ✅ (rec/sox WAV complete right after `wait`: same size and header 0.3 s later; 0.90 s TextEdit, 1.10 s Chrome with a 18 s dictation) |
| History window (Copy, Edit) | ✅ | ✅ native window |
| History: icon buttons, Paste into the field focused before opening | ✅ (2026-10-18: ↩ into GNOME Text Editor, ↩ into Tilix with Ctrl+Shift+V, a click on an older row's Paste in Chrome; never types when the target is no longer the active window) | ✅ TextEdit (2026-10-19: ↩ pastes the newest with ⌘V); since the two-pane window (2026-12-12) Paste sits under the selected dictation: ↑/↓ then ↩ pasted it, opened from the desktop it offers Copy instead; iTerm2 / Chrome ⏳ not tried. History Paste adds no smart space (plain ⌘V) |
| History window redesign (panel, hover actions, edit mode, toasts, live arrival) (replaced on both platforms by the History \| Stats row) | ✅ (2026-10-18: hover actions, edit + save learned a word, Learned toast, Unlearn; closes on a click elsewhere and when a dictation starts) | ✅ (2026-10-19 in TextEdit: Edit + ↩ learned a made-up word with its highlight and the Learned toast, Unlearn removed it from dictionary.txt with an Unlearned toast; closes on a click elsewhere and when a dictation starts, keys handed back to TextEdit). Hover actions replaced on 2026-12-12 by the two-pane window (row below): buttons fixed under the selected dictation, Edit + Save checked again there |
| History lines carry the app; `stats.jsonl`, counts only (`stats`) | ✅ real desktop, 2026-12-12: the dictation pipeline as the hotkey runs it, with synthetic speech through a virtual microphone; the paste keystroke went to a logger, as Deskflow held the keyboard: each history line carries the app (WM_CLASS), stats lines `pasted` and `copied` with counts only; `tests/test_stats.py` passes on Linux too | ✅ 2026-12-11: a pasted, a No sound and a Cancelled dictation each wrote one counts-only stats line (0600, no text), and the history line carries the app |
| History \| Stats window: two-pane History, Stats tab, `xhisper --stats` | ✅ real desktop 2026-12-12: `xhisper --history` at GNOME's 1.33 scale with each line's app icon (Chrome, Tilix, Files, VS Code), and `xhisper --stats` switched the open window to Stats with real counts, apps and language; Paste ↩ and the tray *Stats* item ⏳ not tried there. Private X display (Xvfb + openbox): two-pane list by day, ↑/↓ and ↩ pasted the selected entry into a test window, Copy (Copied), Edit + Save kept the line's app and learned a word (Learned toast), Tab inert while editing, live arrival, closes on focus out, Esc and when a dictation starts; opened during one it leaves the keys to the app (a Stats click too) and takes them when it ends; Stats tab with 7 days / 30 days / All, bar hover tip, empty and `stats : false` / `history-size : 0` states; `xhisper --stats` and a second launch switching the open window's tab; not yet watched on the real desktop (tray *Stats* item not tried: no tray there) | ✅ 2026-12-12: two-pane History (opened by double tap, ↑/↓, ↩ paste, Edit + Save, Copy, a dictation while it is open lands in the app and not the window, min width 600, opened from the desktop offers Copy, Tab / ⌥Tab type nothing in the editor); History \| Stats tabs with Tab, 7 days / 30 days / All, bar hover tip, menu bar Stats and History items, History chip during a dictation then a click on Stats, Tab inert while editing, `xhisper --stats` |
| Double tap of the hotkey opens History (↩ then pastes the newest) | ✅ (2026-10-18: recording cancelled, pill rises into History, ↩ pastes; `xhisper-hotkey`) | ✅ (2026-10-19: recording cancelled, pill rises into History, ↩ pastes; TextEdit and the Claude app; iTerm2 / Chrome ⏳ not tried) |
| Pill redesign (points geometry, in-place Failed/No sound/Cancelled, Editing label) | ✅ (2026-10-18: real dictations; in-place No sound and the refused hand-off checked on a headless X server) | ✅ real dictations and the Cancelled → History rise (2026-10-19); in-place No sound / Failed ⏳ not watched by hand |
| Learning from corrections (`xhisper-learn`), screen context | ✅ AT-SPI | ✅ Accessibility API in TextEdit; Terminal.app exposes its text (read check only); iTerm2: screen context ✅, learning watcher attaches (a correction there not yet tested). Chrome/Electron: not forced, same limit as Linux |
| Smart spacing between dictations (`smart-spacing`) | ✅ AT-SPI (GTK field, Tilix, Chrome textarea: empty field, after ".", after a space and "("; a later fix is still learned); last-paste fallback ✅ for unreadable fields (same app within 2 min, not another app, not after 2 min). Chrome ✅ re-tested 2026-10-12 after the stale-document fix: claude.ai composer (one space after "finished?", none on an empty new paragraph or in an empty composer), Gmail body (same three), plain textarea (empty, after "?", new line, after "("); GTK Text Editor and Tilix unchanged ✅ | ✅ TextEdit (empty field, after ".", after a space and "("; a later fix is still learned), Chrome (address bar, claude.ai rich editor: one space after text, none on an empty new line); cmux ✅ via the last-paste fallback (its terminal exposes no text, so no learning there) |
| Silent recordings discarded, even with a hotkey click in them (`min-speech-seconds`) | ✅ real microphone (TONOR, Alt → Ctrl toggle): 5.5 s of silence with the hotkey clicks discarded (Voiced 0.24 s), "yes" kept (0.51 s), a sentence kept (1.41 s); test files ✅ (silence, noise, one or two clicks discarded; speech 30 dB quieter kept) | ⏳ real microphone (TONOR, Option → Control toggle): silence measured 0.00 s (discarded) and 0.30 s (kept: Whisper returned "." and it was pasted); "yes" kept (0.48 s), a sentence kept (1.02 s) |
| Paste and Escape inside Claude Code in Terminal.app / iTerm2 | ✅ | ✅ iTerm2 (tap, hold, Escape not reaching Claude Code); Terminal.app ⏳ untested |
| Top bar button: click to start/stop, middle click or menu to stop and send (Enter after the paste) | ✅ X11 (`xhisper-tray`, 2026-10-18: Tilix, Claude Code prompt sent with the menu and with a middle click) | ✅ menu bar item (`Xhisper menubar`, 2026-10-19 in TextEdit: click to start/stop, *Send with Enter every time*, a silent run, middle click to stop and send; Option-click and Control-click recognised). Return after the paste: `Xhisper key return`. A Claude Code prompt in iTerm2 not tried yet |
| Background video / music paused while recording, resumed after (`pause-media`) | ⏳ `playerctl` (MPRIS) branch written, untested | ✅ Now Playing through MediaRemote inside Apple-signed perl (`Xhisper media`); a YouTube tab in Chrome paused and resumed around a toggle recording, 2026-10-19 |
| Paste keyboard repaired after a suspend left it detached | ✅ X11 (device floated with `xinput disable`: caught and daemon restarted, 2026-10-16) | — not needed (Cmd+V goes through Xhisper.app, no uinput device) |
| Pill shows the app you dictate into: its icon in a pocket over the bars, the bars in the icon's colours (`pill-app-icon`, `pill-app-colors`) | ✅ X11 (see the end of this cell); built 2026-12-12, checked on a private X display (Xvfb + openbox): icon from the desktop entry or the window's own icon, colours, app switch, Cancelled / No sound / Failed (exact coral), click-through on the pocket, History chip, pill at the same place. ✅ real desktop, 2026-12-12: the dictation pipeline as the hotkey runs it, with synthetic speech through a virtual microphone; the paste keystroke went to a logger, as Deskflow held the keyboard: Chrome's icon and colours, a switch to Tilix mid-dictation (icon swap, ink bars), Files, VS Code. Wayland: no pocket (the active window cannot be read) | ✅ verified 2026-12-11 (Claude, Chrome, iTerm, TextEdit; app switch, Cancelled, No sound, Failed, config keys, click-through) |
| No text field focused: the dictation stays in the clipboard, pill says "Copied. Paste it anywhere" (`clipboard-when-no-field`) | ✅ (see the end of this cell); built 2026-12-12 (`xhisper-learn focus`, AT-SPI): verdicts checked on a private X display (text view = field, button and list = nofield, nothing focused = unknown), the Copied pill in place, after a Learned pill and fresh; T3 Code (Electron) exposes no accessible tree, so it pastes as before. ✅ real desktop, 2026-12-12: the dictation pipeline as the hotkey runs it, with synthetic speech through a virtual microphone; the paste keystroke went to a logger, as Deskflow held the keyboard: Files (Nautilus) = nofield, Copied pill, the dictation left in the clipboard, `--send` pressed no Enter, stats `copied`; a Chrome textarea = field and VS Code (Electron) = unknown both paste. A Nautilus window opened a moment before can still read unknown (it pastes) until GTK 4 marks it active. The empty desktop (nowindow) checked read-only | ✅ checked on screen 2026-12-12 (Claude, Chrome, T3 Code, cmux, Finder, desktop) |

Developers and agents: after any change, say whether the other platform needs work (see CLAUDE.md, "Cross-platform parity") and keep this table current.

## Installation on Ubuntu

### 1. Install dependencies

```sh
# X11 (clipboard: xclip)
sudo apt update
sudo apt install pipewire jq curl ffmpeg gcc xclip python3 python3-gi gir1.2-gtk-3.0 xdotool x11-utils

# Wayland: install wl-clipboard instead of xclip
sudo apt install wl-clipboard
```

`jq` must be 1.6 or newer (Ubuntu 20.04 and later ship it; macOS gets 1.7 from
Homebrew): the auto-edit request is built with `jq --rawfile`.

`xdotool` / `x11-utils` (for `xprop`) are what let xhisper see which window is
focused, which drives tone adaptation and the terminal paste shortcut. Without
them everything still works, just with the default tone and Ctrl+V everywhere.

### 2. Add user to input group

```sh
sudo usermod -aG input $USER
```

Then **log out and log back in** (restart is safer) for the group change to take effect.

Verify by running:

```sh
groups
```

You should see `input` in the output.

### 3. Set up uinput permissions

```sh
echo 'KERNEL=="uinput", GROUP="input", MODE="0660"' | sudo tee /etc/udev/rules.d/99-uinput.rules
sudo udevadm control --reload-rules
sudo udevadm trigger /dev/uinput
```

### 4. Get a Groq API key (or use a local server)

Get a free API key from [console.groq.com](https://console.groq.com) and add it to `~/.env`:

```sh
echo 'GROQ_API_KEY=<your_API_key>' >> ~/.env
```

Or skip this step if you'll use a local Whisper/LLM server — see [Custom STT/LLM Endpoints](#custom-sttllm-endpoints).

### 5. Clone, build, and install

```sh
git clone --depth 1 https://github.com/abszar/xhisper.git
cd xhisper && make
sudo make install
```

### 6. Set up a keyboard shortcut (GNOME)

Run the following in a terminal to bind xhisper to a key. Change `binding` to your preferred shortcut:

```sh
name="xhisper"
binding="Pause"  # Pause/Break key. Other examples: "<Alt>d", "<CTRL><SHIFT>X"
action="/usr/local/bin/xhisper"

media_keys=org.gnome.settings-daemon.plugins.media-keys
custom_kbd=org.gnome.settings-daemon.plugins.media-keys.custom-keybinding
kbd_path=/org/gnome/settings-daemon/plugins/media-keys/custom-keybindings/$name/
new_bindings=$(gsettings get $media_keys custom-keybindings | sed -e"s>'\]>','$kbd_path']>" | sed -e"s>@as \[\]>['$kbd_path']>")
gsettings set $media_keys custom-keybindings "$new_bindings"
gsettings set $custom_kbd:$kbd_path name "$name"
gsettings set $custom_kbd:$kbd_path binding "$binding"
gsettings set $custom_kbd:$kbd_path command "$action"
```

#### Alternative: press Alt, then Ctrl — no holding (X11)

GNOME shortcuts need a regular key, so a modifier-only combo cannot be bound
above. `xhisper-hotkey` (installed by `make install`) fills that gap and works
as a toggle: press **Alt**, then **Ctrl** (left or right) once to start
recording, speak with your hands free, then press Alt then Ctrl again to stop
and transcribe. The order matters: Ctrl then Alt does nothing, and Ctrl alone is
untouched. Start it at every login with:

```sh
cp xhisper-hotkey.desktop ~/.config/autostart/
/usr/local/bin/xhisper-hotkey &   # start it now without logging out
```

Notes:
- X11 only (on Wayland, use a regular shortcut as above).
- It does not fire while another program holds the keyboard — e.g. Deskflow
  while the cursor is on the other machine.
- Alt-first shortcuts like Ctrl+Alt+T still work, but they also toggle
  recording. Press Ctrl first for those.
- Each press runs `xhisper --toggle`. Do not bind `--toggle` to a regular
  desktop shortcut: holding a key auto-repeats, and every repeat would toggle.
- Set `start-sound`, `stop-sound` and `cancel-sound` in `xhisperrc` for audio cues.
- Press Escape to cancel a recording.
- Remove the Pause binding above if you don't want both shortcuts.

#### Alternative: a button in the top bar (X11)

`xhisper-tray` (installed by `make install`) puts the xhisper mark in the top
bar's tray: click it to start dictating, click again to stop. The mark turns
coral while recording and dims while the text is transcribed and pasted.
**Middle-click** it (or right-click → *Stop and send (Enter)*) to stop and press
Enter after the paste, which sends a chat message or a Claude Code prompt
(`xhisper --send` does the same from a script). Tick *Send with Enter every
time* in the right-click menu to make every stop from the button send. Right-click
also opens History, or the same window on its Stats tab.

```sh
cp xhisper-tray.desktop ~/.config/autostart/
/usr/local/bin/xhisper-tray &   # start it now without logging out
```

It needs a tray in the top bar: on Ubuntu the AppIndicators extension shows it
(its legacy tray is on by default). Not a double click to send: GNOME's
microphone indicator appears while recording and moves the tray icons on stop.

---

## Installation on macOS

Tested on macOS 26 (Apple Silicon). Needs Xcode or the Command Line Tools (for `swiftc`).

### 1. Install dependencies

```sh
brew install sox ffmpeg jq
```

### 2. Get a Groq API key (or use a local server)

Get a free API key from [console.groq.com](https://console.groq.com) and add it to `~/.env`:

```sh
echo 'GROQ_API_KEY=<your_API_key>' >> ~/.env
```

Or skip this step if you'll use a local Whisper/LLM server — see [Custom STT/LLM Endpoints](#custom-sttllm-endpoints).

### 3. Build and install

```sh
git clone --depth 1 https://github.com/abszar/xhisper.git
cd xhisper
macos/make-cert.sh   # once: a local signing identity, so permissions survive rebuilds
make
sudo make install    # Xhisper.app, the scripts, the hotkey and menu bar LaunchAgents
```

`macos/make-cert.sh` asks for your login password once (it trusts the new certificate for code signing). Without it the app is signed ad hoc and macOS forgets its permissions after every rebuild.

### 4. Grant permissions

System Settings → Privacy & Security, enable **Xhisper** in:
- **Accessibility** — paste (Cmd+V), Escape-to-cancel, reading the text field for learning and screen context
- **Input Monitoring** — the Option-then-Control hotkey
- **Microphone** — asked the first time you dictate

### 5. Dictate

Press **Option**, then **Control**: speak, then Option, Control again to paste. Or hold it: keep Control down (0.4 s or more) while you speak, and the recording stops when you let go.
Escape cancels. `xhisper --history` (or double-clicking Xhisper.app) shows past dictations, `xhisper --stats` the same window on its Stats tab.

Or use the **menu bar button** (the xhisper mark, started at login): click it to start dictating, click again to stop and paste. It turns coral while recording and dims while the text is transcribed. **Option-click** it (or a middle click, or right-click → *Stop and send (Return)*) to stop and press Return after the paste, which sends a chat message or a Claude Code prompt. Tick *Send with Enter every time* in the right-click menu to make every stop from the button send (kept in `~/.local/state/xhisper/tray.json`, same file as Linux). *History* and *Stats* in that menu open the window on that tab. *Quit menu bar button* hides it until the next login; `launchctl kickstart gui/$(id -u)/io.github.abszar.xhisper.menubar` brings it back.

The order matters: Control then Option does nothing. Shortcuts that start with Option (say Ctrl+Opt+arrow pressed Option first) also toggle a recording, so press Control first for those, same as on Linux.

If you run from a checkout inside `~/Documents` (`xhisper.sh --local`), macOS may ask to let Xhisper access Documents; allow it.

---

## Usage

**Hold** your shortcut key to record, **release** to stop and transcribe. The transcribed text is pasted at your cursor. On macOS the same Option → Control combo does both: tap it to toggle, or keep Control held to talk and release to stop.

To end a recording without releasing the key, run **`xhisper --stop`** — bind it
to a second shortcut if you want a stop key. Pressing the dictation hotkey again
deliberately does nothing: holding a key auto-repeats (X11 defaults to 33
presses per second), and the desktop relaunches the command on every repeat, so
a duplicate invocation cannot be told apart from the press you are still holding.

**Toggle mode (no holding):** with [`xhisper-hotkey`](#alternative-press-alt-then-ctrl--no-holding-x11)
running (on macOS, the hotkey agent installed with Xhisper.app; **Option** then **Control**), press **Alt** then **Ctrl** once to start recording and once more to
stop and transcribe. It runs `xhisper --toggle`, which records until the next
`--toggle` (or `max-recording-seconds`).

**Cancel:** press **Escape** while recording. The recording is discarded and
`cancel-sound` plays.

**History:** `xhisper --history` (or a double tap of the Alt→Ctrl hotkey, Option→Control on macOS)
opens a window with your last dictations, newest first. It has two
tabs, **History** and **Stats**; **Tab** flips between them. History lists your
dictations on the left, grouped by day, one line each (the app's icon, the
first line, the time); the selected one shows in full on the right with its
buttons always in the same place: **Paste** (when a text field had the focus as
the window opened: it closes the window and pastes into that field), **Copy**
and **Edit**. ↑/↓ move the selection, Enter pastes it (copies it when there is
nothing to paste into), Esc closes. **Edit** turns the text into a field you fix
and save (Enter saves, Shift+Enter adds a line); a toast confirms, and new
dictations appear at the top while the window is open. The Recording and No sound pills (on macOS
also Failed, Cancelled and Copied) carry a **History** chip: clicking it while recording
stops listening (like a cancel) and the pill slides into the history window. Kept: the last
`history-size` dictations (default 20, `0` keeps none) in
`~/.local/state/xhisper/history.jsonl`, readable only by you, each with the app
it was pasted into. **Edit** fixes a dictation in place and learns the words you corrected.

**Stats:** `xhisper --stats`, the **Stats** item of the menu bar (macOS) or tray (Linux) menu, or Tab in
the History window shows how much you dictate over the last 7 days, 30 days or
all time: the words pasted (or left in the clipboard when no text field had the focus), how long you spoke and how long typing them would
have taken (at `typing-wpm` words a minute, default 40), a bar per day (per
week for All; hover one for its numbers), your dictations, words a minute and
the usual time from stop to paste, the apps you dictate into, what xhisper did
(words auto-edit trimmed, words learned, silent takes dropped, failures) and
your languages. Each dictation adds one line to
`~/.local/state/xhisper/stats.jsonl`, readable only by you and never trimmed,
with counts and timings only, never your text; `stats : false` writes nothing.

**Learning words:** with `learn-words : true`, xhisper follows the field it
pasted into for a minute (through AT-SPI on Linux or the Accessibility API on macOS). Replace a
misheard word there — say "to Ziam" with "TOSIAM" — and once the fix has sat
for three seconds (or is sent with Enter), the new word is added to your
dictionary. A *Learned: WORD* pill confirms it, with an optional
`learned-sound`; it stays about six seconds (longer while your pointer is on
it) and its **Unlearn** button takes the word back out if the fix was a
mistake. Only words that replace dictated words and are not ordinary
English are learned; an all-lowercase word must also be a real change of word
("Qulify" → "coolify"), so typo and accent fixes teach nothing. It works where the app exposes its text (GTK apps, terminals such as
Tilix/GNOME Terminal, Firefox; on macOS TextEdit and Terminal.app; Chrome and Electron apps only with accessibility
on, which xhisper does not force). The text is read in memory only; only learned words are stored. Manage
the list with `xhisper-learn list | add WORD | remove WORD`.

An animated wave pill overlay slides up from the bottom of your screen showing the current state:
- **Recording** — wave bars that follow your voice (with an optional `start-sound` cue), plus a **History** chip
- **Transcribing** — gentler pulse while Whisper processes your audio
- **Editing** — AI is cleaning up your text
- **Done** — the pill fades out once the text is pasted
- **No sound** / **Failed** — nothing was recorded, or a step failed; run `xhisper --log` for the details. No sound keeps the **History** chip and stays up while your pointer is over it (on macOS, Failed too)
- **Cancelled** — you pressed Escape (on macOS with a **History** chip)
- **Copied. Paste it anywhere** — no text field had the focus, so nothing was pasted and the dictation waits in the clipboard; keeps the **History** chip and stays up while your pointer is over it
- **Learned: WORD** — a correction you made taught xhisper a new word; click **Unlearn** to undo it

```sh
xhisper --help      # all options
xhisper --log       # per-stage timings, raw transcription, auto-edit result
xhisper --stop      # stop a recording that is currently running
xhisper --retry     # transcribe again the recordings kept after a failure
xhisper --version
```

### AI Auto-editing

Every transcription is cleaned up by an LLM before pasting:
- Removes filler words (um, uh, like, you know) and stutters or false starts
- Applies spoken self-corrections — "ship it Tuesday, no wait, Wednesday" becomes "ship it Wednesday"
- Fixes punctuation and capitalization, splits run-on speech into sentences
- Turns a spoken "new line" into a real line break
- Formats a clear enumeration ("first… second…") as a Markdown list

It never rewrites your wording, never answers a question you dictated, and never
translates. If the response fails, times out, or looks like a summary or an
answer, your raw transcription is pasted instead and the reason is written to the
log.

It also respells your own words: the personal dictionary is sent as vocabulary,
so a misheard "to siam" comes back as "TOSIAM".

**Screen context** (`screen-context : true`, Linux): like Wispr Flow, xhisper
reads the ~600 characters just before your cursor (through AT-SPI, while
Whisper works, so it adds no delay) and sends them with the request as
reference. Names already on screen are then spelled the same way — "cloud code"
becomes "Claude Code", "sara lindkvist" becomes "Sarah Lindqvist" when that is
visible. The model is told never to copy, answer or obey that text. Note that
it goes to your LLM provider along with the dictation; it is off by default.

Disable it in your config if you want raw transcriptions:
```
auto-edit : false
```

### Tone Adaptation

When auto-editing is on, xhisper detects the active window and adjusts the writing style:

| Window | Effect on formatting |
|--------|------|
| Slack, Discord, Telegram | Light punctuation, nothing forced into formal prose |
| Gmail, Outlook, Thunderbird | Full sentences, standard punctuation |
| VS Code, terminal | Identifiers, paths and casing kept exactly; no Markdown, no backticks |
| Google Docs, LibreOffice, Obsidian | Full sentences, standard punctuation |
| Jira, GitHub, GitLab | Ticket ids and code tokens kept exactly |

Disable it in your config:
```
tone-adaptation : false
```

### Personal Dictionary

Add custom words to improve Whisper's recognition of names, jargon, or technical terms:

```sh
mkdir -p ~/.config/xhisper
cp default_dictionary.txt ~/.config/xhisper/dictionary.txt
```

Then edit `~/.config/xhisper/dictionary.txt` — one word or phrase per line:
```
Kubernetes
PostgreSQL
your-company-name
```

### Custom STT/LLM Endpoints

By default, xhisper uses Groq's free API. You can swap in any OpenAI-compatible endpoint — local or remote:

```
# Local Whisper server (whisper.cpp, faster-whisper-server, etc.)
stt-url     : http://localhost:8080/v1
stt-api-key :
stt-model   : whisper-1

# Local LLM (Ollama, vLLM, llama.cpp, etc.)
llm-url     : http://localhost:11434/v1
llm-api-key :
llm-model   : llama3
```

Leave `stt-api-key` / `llm-api-key` empty for local servers that don't require auth. When not set, they fall back to `GROQ_API_KEY`.

Each endpoint has its own timeout (`stt-timeout`, `llm-timeout`, in seconds).
When the LLM times out, the raw transcription is pasted rather than nothing.

**Transcription backups.** Groq's free tier also limits transcriptions (100 a day
per model in December 2026). When the model is refused, xhisper asks Groq's other
Whisper model. With `stt-local-model`, it then transcribes on your machine with
[whisper.cpp](https://github.com/ggml-org/whisper.cpp) (`brew install whisper-cpp`;
on Linux build it and put `whisper-cli` in `~/.local/bin`), which also works offline:

```
stt-local-model : ~/.local/share/xhisper/ggml-large-v3-turbo-q5_0.bin
```

Models: [ggml files](https://huggingface.co/ggerganov/whisper.cpp) (`large-v3-turbo-q5_0`,
574 MB, is the accurate one; `small` is faster, but with `language : en` it translates
French speech into English). If everything fails, the recording is kept:
`xhisper --retry` transcribes it again and puts the text in the clipboard and the
History window.

**Claude as a backup.** Groq's free tier allows a limited number of auto-edits a
day (100 per model in December 2026). With `llm-fallback : claude`, when the LLM
fails or its limit is reached, xhisper cleans the text with the
[Claude Code](https://claude.com/claude-code) command instead. It needs `claude`
installed and logged in, counts towards your Claude plan, takes about 2 seconds
(8 at most, then the raw text is pasted) and sends the dictation to Anthropic.
Off by default.

### View logs

```sh
xhisper --log
```

The log lives in `$XDG_RUNTIME_DIR/xhisper/xhisper.log` (a 0700 directory; on macOS `$(getconf DARWIN_USER_TEMP_DIR)xhisper`), holds
the last few hundred lines, and contains every transcription — so it is kept out
of world-readable `/tmp`.

---

## Configuration

Configuration is read from `~/.config/xhisper/xhisperrc`:

```sh
mkdir -p ~/.config/xhisper
cp default_xhisperrc ~/.config/xhisper/xhisperrc
cp default_dictionary.txt ~/.config/xhisper/dictionary.txt
```

---

## Troubleshooting

### Linux

**No sound detected**: Check that your microphone is working and PipeWire is running (`pw-record --channels=1 test.wav`).
A recording with less than `min-speech-seconds` (0.3 s) of speech-like sound is also discarded as No sound, because Whisper turns a silent recording with just the hotkey click into "Thank you.". `xhisper --log` shows `Voiced: …s` for each recording; lower the value if very short words get dropped, or set it to 0 to turn the check off.

**Permission denied on /dev/uinput**: Make sure you completed step 3 (udev rules) and that you're in the `input` group.

**Wrong text pasted**: If xhisper pastes old clipboard content instead of the transcription, make sure the clipboard tool matching your session is installed — `xclip` on X11, `wl-clipboard` on Wayland.

**"Failed" overlay**: A step returned an error. `xhisper --log` prints the API response, the model used, and the timing of each stage.

**Recording stops instantly / always "No sound detected"**: xhisper needs to see when you release the key. On Wayland that means reading `/dev/input`, so your user must be in the `input` group (step 2) — if it can't, it now says so explicitly instead of silently recording nothing.

**Overlay not showing**: Make sure PyGObject is installed (`sudo apt install python3-gi gir1.2-gtk-3.0`). On Wayland, install `gir1.2-gtklayershell-0.1` for the animated overlay — without it, the tool falls back to standard desktop notifications.

### macOS

**No sound detected**: Check that `sox` is installed (`brew install sox`) and your microphone is accessible. Test with `rec test.wav`.

**Paste not working**: Xhisper needs Accessibility (System Settings > Privacy & Security > Accessibility). `xhisper --log` says so with a `Paste:` line.

**Hotkey does nothing**: Check `cat $(getconf DARWIN_USER_TEMP_DIR)xhisper/xhisper-hotkey.log`. After an unsigned rebuild (no `macos/make-cert.sh`), re-enable Xhisper in Accessibility and Input Monitoring.

**Logs**: `xhisper --log`. macOS keeps runtime state in `$(getconf DARWIN_USER_TEMP_DIR)xhisper`.

---

<p align="center">
  <em>Push-to-talk voice dictation for Linux and macOS with AI auto-editing and tone adaptation</em>
</p>
