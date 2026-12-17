#!/usr/bin/env python3
"""
Push-to-Talk Whisper Dictation — macOS Menu Bar App
Hold Right ⌘ to record. Release to transcribe.
Result is copied to clipboard and typed into active window.

Usage: python3 push-to-talk.py [--model small] [--key cmd_r] [--no-type]

Requires: mlx-whisper, sox, pynput, rumps
"""

import argparse
import atexit
import difflib
import json
import urllib.request
import subprocess
import tempfile
import threading
import os
import re
import time
import datetime
import rumps
import objc
from AppKit import (
    NSImage, NSImageSymbolConfiguration, NSStatusBar, NSMakeSize, NSColor,
)
from PyObjCTools import AppHelper
from pynput import keyboard

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
HISTORY_FILE = os.path.join(SCRIPT_DIR, "history.txt")
VOCAB_FILE = os.path.join(SCRIPT_DIR, "vocabulary.txt")
def sf_symbol(name, size=13):
    """Create an NSImage from an SF Symbol, sized for the menu bar."""
    config = NSImageSymbolConfiguration.configurationWithPointSize_weight_(size, 0)
    img = NSImage.imageWithSystemSymbolName_accessibilityDescription_(name, None)
    if img:
        img = img.imageWithSymbolConfiguration_(config)
        img.setTemplate_(True)
        img.setSize_(NSMakeSize(size, size))
    return img
tmp_wav = os.path.join(tempfile.gettempdir(), "ptt_recording.wav")

# Model repo mapping
MODEL_REPOS = {
    "tiny": "mlx-community/whisper-tiny",
    "base": "mlx-community/whisper-base-mlx",
    "small": "mlx-community/whisper-small-mlx",
    "medium": "mlx-community/whisper-medium-mlx",
    "large": "mlx-community/whisper-large-v3-turbo",
}

# Whisper hallucination phrases to strip
HALLUCINATIONS = [
    "thank you.", "thanks for watching.", "thank you for watching.",
    "subscribe.", "like and subscribe.", "so.", "you.",
    "the end.", "bye.", "goodbye.",
]


def collapse_repetitions(text, run_limit=4):
    """Drop runs of the same word repeated run_limit+ times in a row.

    Whisper hallucinates degenerate output like "de de de de ..." (often when
    the audio is silent/truncated). Such a run is removed entirely while any
    surrounding real speech is preserved. Legitimate short repeats (e.g.
    "no no no") are kept.
    """
    words = text.split()
    out, i, n = [], 0, len(words)
    while i < n:
        key = words[i].lower().strip(".,!?;:¿¡\"'()[]…")
        j = i
        while j < n and words[j].lower().strip(".,!?;:¿¡\"'()[]…") == key:
            j += 1
        # Drop the run only if it's a real word repeated past the limit.
        if not (key and (j - i) >= run_limit):
            out.extend(words[i:j])
        i = j
    return " ".join(out)


def clean_text(text):
    """Remove Whisper hallucinations and clean up output."""
    text = text.strip()
    lower = text.lower().strip()
    if lower in HALLUCINATIONS:
        return ""
    for phrase in HALLUCINATIONS:
        if lower.endswith(phrase):
            text = text[:len(text) - len(phrase)].strip()
    text = collapse_repetitions(text)
    text = re.sub(r' +', ' ', text)
    return text.strip()


def beep(sound="Tink"):
    """Play a macOS system sound."""
    subprocess.Popen(
        ["afplay", f"/System/Library/Sounds/{sound}.aiff"],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
    )


def kill_stale_recordings():
    """Kill any orphan `rec` process left writing to our temp wav.

    `rec` is spawned as a child; on macOS a child is NOT killed when its parent
    dies. If a previous instance crashed (the status-bar AppKit assertions
    below used to do this), the `rec` child is reparented to launchd and keeps
    the microphone open forever — the menu bar shows the orange "in use" dot
    and the app appears to be permanently listening. Clean those up on launch.

    The pattern is anchored on "rec -q <wav>" so it can never match our own
    Python process or the mlx_whisper transcription subprocess.
    """
    try:
        subprocess.run(
            ["pkill", "-f", f"rec -q {tmp_wav}"],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )
    except Exception:
        pass


def load_vocabulary():
    """Load vocabulary words from file (skip comments and blanks)."""
    if not os.path.exists(VOCAB_FILE):
        return ""
    words = []
    with open(VOCAB_FILE) as f:
        for line in f:
            line = line.strip()
            if line and not line.startswith("#"):
                words.append(line)
    return ", ".join(words)


def get_recent_history(n=5):
    """Get last N *clean* transcriptions as context.

    Repetition hallucinations are stripped and degenerate/empty entries are
    skipped so they can never feed back into the Whisper prompt (which would
    prime even more repetition — a self-poisoning loop).
    """
    if not os.path.exists(HISTORY_FILE):
        return ""
    with open(HISTORY_FILE) as f:
        lines = f.readlines()
    texts = []
    for line in lines:
        match = re.match(r'\[.*?\] (.+)', line.strip())
        if not match:
            continue
        cleaned = collapse_repetitions(match.group(1)).strip()
        # Skip anything that collapsed to nothing or has no real content.
        if len(cleaned.split()) < 2:
            continue
        if not texts or texts[-1] != cleaned:  # drop consecutive duplicates
            texts.append(cleaned)
    return " ".join(texts[-n:])


def build_initial_prompt():
    """Build Whisper initial_prompt from vocabulary + recent history."""
    parts = []
    vocab = load_vocabulary()
    if vocab:
        parts.append(vocab)
    history = get_recent_history(5)
    if history:
        parts.append(history)
    prompt = ". ".join(parts)
    # Whisper initial_prompt has a ~224 token limit, keep it reasonable
    return prompt[:500] if prompt else ""


# Optional LLM clean-up (second hotkey). Local Qwen via Ollama.
OLLAMA_URL = "http://localhost:11434/api/chat"
REFINE_MODEL = "qwen3.5:2b"
REFINE_LOG = os.path.join(SCRIPT_DIR, "refine-log.txt")
# ponytail: word-overlap guard, not a meaning check. Catches translations and
# rewrites; small word swaps still get through. Raise it if Qwen drifts.
REFINE_MIN_SIMILARITY = 0.8
REFINE_PROMPT = """És um corretor de texto ditado. Recebes uma transcrição de voz e devolves o MESMO texto, limpo.
Regras:
- Mantém a língua original. Nunca traduzas.
- Mantém o sentido e as palavras. Não resumas, não acrescentes, não respondas ao conteúdo.
- Corrige pontuação e maiúsculas.
- Remove só hesitações e repetições sem sentido ("hã", "é...", palavras repetidas).
Devolve apenas o texto corrigido, sem comentários."""


def word_similarity(a, b):
    """Word-sequence similarity 0..1, ignoring case and punctuation."""
    wa, wb = re.findall(r"\w+", a.lower()), re.findall(r"\w+", b.lower())
    return difflib.SequenceMatcher(None, wa, wb).ratio()


def refine_text(raw, timeout=8):
    """Clean `raw` with Qwen. Returns (text, similarity, used_llm).

    Falls back to `raw` when Ollama is down or the output drifts too far from
    what was said, so this can never make the dictation worse than Whisper's.
    """
    body = json.dumps({
        "model": REFINE_MODEL, "stream": False, "think": False, "keep_alive": "60m",
        "options": {"temperature": 0},
        "messages": [
            {"role": "system", "content": REFINE_PROMPT},
            {"role": "user", "content": raw},
        ],
    }).encode()
    try:
        req = urllib.request.Request(OLLAMA_URL, body, {"Content-Type": "application/json"})
        out = json.load(urllib.request.urlopen(req, timeout=timeout))["message"]["content"].strip()
    except Exception:
        return raw, 0.0, False
    sim = word_similarity(raw, out)
    if not out or sim < REFINE_MIN_SIMILARITY:
        return raw, sim, False
    return out, sim, True


# Hard ceiling on a single recording. A fail-safe only: if pynput ever drops
# the hotkey-release event, recording would otherwise run forever ("stuck
# listening"). Generous so it never cuts off real dictation.
MAX_RECORD_SECONDS = 300


class PushToTalkApp(rumps.App):
    def __init__(self, model="small", hotkey=keyboard.Key.cmd_r, auto_type=True,
                 refine_key=keyboard.Key.alt_r):
        super().__init__("", quit_button=None)
        # Clean up any recorder orphaned by a previous crash before we start.
        kill_stale_recordings()
        # Set the SF Symbol icon ONCE, but DEFERRED: at __init__ time rumps
        # hasn't created the NSStatusItem yet (self._nsapp doesn't even exist),
        # so setting it now silently falls back to showing the text "mic".
        # callAfter runs it on the main run loop once the status item exists.
        # We never swap the image afterwards — mutating the NSStatusItem button
        # image re-lays out the status bar and trips AppKit assertions
        # (!_hasCachedVisibleRect / _enumeratingSubviews) that crash the
        # process. State is shown via icon tint color instead.
        AppHelper.callAfter(self._set_sf_icon, "mic")
        self.model = model
        self.model_repo = MODEL_REPOS.get(model, MODEL_REPOS["small"])
        self.hotkey = hotkey
        self.refine_key = refine_key
        self.active_key = None  # which hotkey started the current recording
        self.refine = False     # this dictation goes through Qwen
        self.auto_type = auto_type
        self.recording = False
        self.rec_process = None
        self.transcribing = False
        self._rec_watchdog = None
        # rec is a child process and won't die with us on a clean quit.
        atexit.register(self._cleanup_recording)

        # Menu items
        self.status_item = rumps.MenuItem("Ready — Hold Right ⌘ to record")
        self.status_item.set_callback(None)
        self.last_text_item = rumps.MenuItem("Last: (nothing yet)")
        self.last_text_item.set_callback(None)
        self.type_toggle = rumps.MenuItem(
            f"Auto-Type: {'On' if self.auto_type else 'Off'}",
            callback=self.toggle_type,
        )
        self.model_item = rumps.MenuItem(f"Model: {self.model}")
        self.model_item.set_callback(None)
        self.refine_item = rumps.MenuItem(f"Right ⌥: Whisper + {REFINE_MODEL}")
        self.refine_item.set_callback(None)
        self.edit_vocab_item = rumps.MenuItem(
            "Edit Vocabulary...",
            callback=self.edit_vocabulary,
        )
        self.view_history_item = rumps.MenuItem(
            "View History...",
            callback=self.view_history,
        )
        self.open_folder_item = rumps.MenuItem(
            "Open App Folder...",
            callback=self.open_folder,
        )
        self.quit_item = rumps.MenuItem("Quit", callback=self.quit_app)

        self.menu = [
            self.status_item,
            self.last_text_item,
            None,
            self.type_toggle,
            self.model_item,
            self.refine_item,
            None,
            self.edit_vocab_item,
            self.view_history_item,
            self.open_folder_item,
            None,
            self.quit_item,
        ]

        # Start keyboard listener
        self.listener = keyboard.Listener(
            on_press=self.on_press, on_release=self.on_release
        )
        self.listener.daemon = True
        self.listener.start()
        # Load Qwen into memory now so the first refined dictation isn't slow.
        threading.Thread(target=refine_text, args=("teste",), daemon=True).start()

    def on_press(self, key):
        if key in (self.hotkey, self.refine_key) and not self.recording and not self.transcribing:
            self.active_key = key
            self.refine = key == self.refine_key
            self.start_recording()
        elif self.recording and self.refine and key != self.refine_key:
            # Right ⌥ + another key is typing a character (US-Intl layout),
            # not dictation. Drop the clip silently.
            if self._rec_watchdog:
                self._rec_watchdog.cancel()
                self._rec_watchdog = None
            self._watchdog_abort()

    def on_release(self, key):
        if key == self.active_key and self.recording:
            self.stop_and_transcribe()

    def start_recording(self):
        self.recording = True
        if os.path.exists(tmp_wav):
            os.remove(tmp_wav)
        self.rec_process = subprocess.Popen(
            ["/opt/homebrew/bin/rec", "-q", tmp_wav, "rate", "16k", "channels", "1"],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        # Fail-safe against a dropped key-release leaving us recording forever.
        self._rec_watchdog = threading.Timer(MAX_RECORD_SECONDS, self._watchdog_abort)
        self._rec_watchdog.daemon = True
        self._rec_watchdog.start()
        beep("Tink")
        self._ui(state="recording", status="Recording... release to stop")

    def stop_and_transcribe(self):
        self.recording = False
        self.transcribing = True
        if self._rec_watchdog:
            self._rec_watchdog.cancel()
            self._rec_watchdog = None
        if self.rec_process:
            self.rec_process.terminate()
            self.rec_process.wait()
            self.rec_process = None
        beep("Pop")
        self._ui(state="transcribing", status="Transcribing...")
        threading.Thread(target=self.transcribe, daemon=True).start()

    def _watchdog_abort(self):
        """Recording ran past the ceiling — almost certainly a missed key
        release. Abort cleanly so we never get stuck "always listening"."""
        if not self.recording:
            return
        self.recording = False
        if self.rec_process:
            try:
                self.rec_process.terminate()
                self.rec_process.wait(timeout=2)
            except Exception:
                pass
            self.rec_process = None
        self._ui(state="idle", status="Ready — Hold Right ⌘ to record")

    def _cleanup_recording(self):
        """Terminate the rec child on exit (atexit / quit)."""
        if self.rec_process:
            try:
                self.rec_process.terminate()
                self.rec_process.wait(timeout=2)
            except Exception:
                pass
            self.rec_process = None

    def transcribe(self):
        if not os.path.exists(tmp_wav):
            self.finish("No audio recorded")
            return
        try:
            prompt = build_initial_prompt()
            # Escape single quotes for the inline python command
            safe_prompt = prompt.replace("'", "\\'")

            # condition_on_previous_text=False stops Whisper from looping on
            # its own output within a clip (another repetition source).
            if safe_prompt:
                whisper_cmd = f"import mlx_whisper; r = mlx_whisper.transcribe('{tmp_wav}', initial_prompt='{safe_prompt}', condition_on_previous_text=False, path_or_hf_repo='{self.model_repo}'); print(r['text'])"
            else:
                whisper_cmd = f"import mlx_whisper; r = mlx_whisper.transcribe('{tmp_wav}', condition_on_previous_text=False, path_or_hf_repo='{self.model_repo}'); print(r['text'])"

            result = subprocess.run(
                ["/Users/user/.pyenv/versions/3.11.9/bin/python3", "-c", whisper_cmd],
                capture_output=True, text=True, timeout=60,
            )
            text = clean_text(result.stdout)

            if not text:
                self.finish("No speech detected")
                return

            if self.refine:
                self._ui(status=f"Refining with {REFINE_MODEL}...")
                raw, t0 = text, time.time()
                text, sim, used = refine_text(raw)
                with open(REFINE_LOG, "a") as f:
                    f.write(
                        f"[{datetime.datetime.now():%Y-%m-%d %H:%M:%S}] "
                        f"{time.time() - t0:.2f}s sim={sim:.2f} "
                        f"{'QWEN' if used else 'FALLBACK'}\n"
                        f"  whisper: {raw}\n  final:   {text}\n"
                    )

            # Copy to clipboard
            subprocess.run(["pbcopy"], input=text.encode(), check=True)

            # Auto-type (Quartz CGEvents are thread-safe; OK off the main thread)
            if self.auto_type:
                self.type_text(text)

            # Save to history
            self.save_history(text)

            # All AppKit UI updates must happen on the main thread.
            AppHelper.callAfter(self._on_transcribed, text)

        except subprocess.TimeoutExpired:
            self.finish("Transcription timed out")
        except Exception as e:
            self.finish(f"Error: {e}")

    def _on_transcribed(self, text):
        """Main-thread UI updates after a successful transcription."""
        self.last_text_item.title = (
            f"Last: {text[:60]}{'...' if len(text) > 60 else ''}"
        )
        # Reset state FIRST. Everything below is best-effort and must never be
        # able to leave `transcribing` stuck True (which freezes the app after
        # the first dictation — the hotkey is then ignored forever).
        self.finish("Ready — Hold Right ⌘ to record")
        # rumps.notification raises RuntimeError when the app isn't a real .app
        # bundle (no CFBundleIdentifier) — which is the case when run as a
        # script. Best-effort: the text is already typed, copied and logged.
        try:
            rumps.notification(
                "Transcribed",
                f"{'Typed + ' if self.auto_type else ''}Copied to clipboard",
                text,
            )
        except Exception:
            pass

    def type_text(self, text):
        """Simulate Cmd+V using Quartz CGEvents (no osascript needed)."""
        time.sleep(0.2)
        try:
            from Quartz import (
                CGEventCreateKeyboardEvent, CGEventSetFlags,
                CGEventPost, kCGHIDEventTap, kCGEventFlagMaskCommand,
            )
            # Key code 9 = 'v'
            cmd_down = CGEventCreateKeyboardEvent(None, 9, True)
            cmd_up = CGEventCreateKeyboardEvent(None, 9, False)
            CGEventSetFlags(cmd_down, kCGEventFlagMaskCommand)
            CGEventSetFlags(cmd_up, kCGEventFlagMaskCommand)
            CGEventPost(kCGHIDEventTap, cmd_down)
            CGEventPost(kCGHIDEventTap, cmd_up)
        except Exception:
            # Fallback to osascript
            subprocess.run(
                ["/usr/bin/osascript", "-e",
                 'tell application "System Events" to keystroke "v" using command down'],
                capture_output=True, timeout=5,
            )

    def save_history(self, text):
        timestamp = datetime.datetime.now().strftime("%Y-%m-%d %H:%M:%S")
        with open(HISTORY_FILE, "a") as f:
            f.write(f"[{timestamp}] {text}\n")

    def finish(self, status):
        self.transcribing = False
        self._ui(state="idle", status=status)

    def _ui(self, state=None, status=None):
        """Schedule a UI update on the main thread.

        AppKit objects (the status item, its button/image) may only be touched
        from the main thread. on_press/on_release run on the pynput listener
        thread and transcribe() runs on a worker thread, so every UI mutation
        is marshalled here via the main run loop.
        """
        AppHelper.callAfter(self._apply_ui, state, status)

    def _apply_ui(self, state, status):
        if state is not None:
            self._set_state_tint(state)
        if status is not None:
            self.status_item.title = status

    # State → icon tint. None = default (template) color, i.e. idle.
    _STATE_COLORS = {
        "recording": "systemRedColor",
        "transcribing": "systemOrangeColor",
    }

    def _set_state_tint(self, state):
        """Reflect state by tinting the (static) icon, not by swapping the
        image. Changing contentTintColor only triggers a redraw — it does not
        resize the button, so it never re-lays out the status bar and never
        hits the AppKit assertions that crashed the app on every icon swap."""
        selector = self._STATE_COLORS.get(state)
        color = getattr(NSColor, selector)() if selector else None
        try:
            self._nsapp.nsstatusitem.button().setContentTintColor_(color)
        except Exception:
            pass

    def _set_sf_icon(self, symbol_name):
        """Set the menu bar icon to an SF Symbol. Called once, after launch."""
        img = sf_symbol(symbol_name)
        if img:
            try:
                self._nsapp.nsstatusitem.button().setImage_(img)
            except Exception:
                # Don't fall back to a text title — showing the raw symbol name
                # ("mic") as text is worse than briefly showing nothing.
                pass

    def toggle_type(self, sender):
        self.auto_type = not self.auto_type
        sender.title = f"Auto-Type: {'On' if self.auto_type else 'Off'}"

    def edit_vocabulary(self, _):
        """Open vocabulary file in default text editor."""
        subprocess.Popen(["open", "-e", VOCAB_FILE])

    def view_history(self, _):
        """Open history file in default text editor."""
        # Create if doesn't exist
        if not os.path.exists(HISTORY_FILE):
            open(HISTORY_FILE, "w").close()
        subprocess.Popen(["open", "-e", HISTORY_FILE])

    def open_folder(self, _):
        """Open the app folder in Finder."""
        subprocess.Popen(["open", SCRIPT_DIR])

    def quit_app(self, _):
        if self._rec_watchdog:
            self._rec_watchdog.cancel()
        self._cleanup_recording()
        rumps.quit_application()


def main():
    parser = argparse.ArgumentParser(description="Push-to-Talk Whisper Dictation")
    parser.add_argument("--model", default="small",
                        help="Whisper model: tiny, base, small, medium, large")
    parser.add_argument("--key", default="cmd_r",
                        help="Hotkey: cmd_r, f8, option_r, option_l, ctrl_r")
    parser.add_argument("--no-type", action="store_true",
                        help="Only copy to clipboard, don't auto-type")
    args = parser.parse_args()

    key_map = {
        "option_r": keyboard.Key.alt_r,
        "option_l": keyboard.Key.alt_l,
        "ctrl_r": keyboard.Key.ctrl_r,
        "cmd_r": keyboard.Key.cmd_r,
        "f8": keyboard.Key.f8,
        "f18": keyboard.Key.f18,
        "f19": keyboard.Key.f19,
    }
    hotkey = key_map.get(args.key, keyboard.Key.cmd_r)

    app = PushToTalkApp(
        model=args.model,
        hotkey=hotkey,
        auto_type=not args.no_type,
    )
    app.run()


if __name__ == "__main__":
    main()
