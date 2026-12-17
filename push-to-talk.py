#!/usr/bin/env python3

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
    config = NSImageSymbolConfiguration.configurationWithPointSize_weight_(size, 0)
    img = NSImage.imageWithSystemSymbolName_accessibilityDescription_(name, None)
    if img:
        img = img.imageWithSymbolConfiguration_(config)
        img.setTemplate_(True)
        img.setSize_(NSMakeSize(size, size))
    return img
tmp_wav = os.path.join(tempfile.gettempdir(), "ptt_recording.wav")

MODEL_REPOS = {
    "tiny": "mlx-community/whisper-tiny",
    "base": "mlx-community/whisper-base-mlx",
    "small": "mlx-community/whisper-small-mlx",
    "medium": "mlx-community/whisper-medium-mlx",
    "large": "mlx-community/whisper-large-v3-turbo",
}

HALLUCINATIONS = [
    "thank you.", "thanks for watching.", "thank you for watching.",
    "subscribe.", "like and subscribe.", "so.", "you.",
    "the end.", "bye.", "goodbye.",
]


def collapse_repetitions(text, run_limit=4):
    words = text.split()
    out, i, n = [], 0, len(words)
    while i < n:
        key = words[i].lower().strip(".,!?;:¿¡\"'()[]…")
        j = i
        while j < n and words[j].lower().strip(".,!?;:¿¡\"'()[]…") == key:
            j += 1
        if not (key and (j - i) >= run_limit):
            out.extend(words[i:j])
        i = j
    return " ".join(out)


def clean_text(text):
    text = text.strip()
    lower = text.lower().strip()
    if lower in HALLUCINATIONS:
        return ""
    for phrase in HALLUCINATIONS:
        lower = text.lower()
        if lower.endswith(phrase) and (len(lower) == len(phrase) or lower[-len(phrase) - 1].isspace()):
            text = text[:len(text) - len(phrase)].strip()
    text = collapse_repetitions(text)
    text = re.sub(r' +', ' ', text)
    return text.strip()


def beep(sound="Tink"):
    subprocess.Popen(
        ["afplay", f"/System/Library/Sounds/{sound}.aiff"],
        stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
    )


def kill_stale_recordings():
    try:
        subprocess.run(
            ["pkill", "-f", f"rec -q {tmp_wav}"],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
        )
    except Exception:
        pass


def load_vocabulary():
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
        if len(cleaned.split()) < 2:
            continue
        if not texts or texts[-1] != cleaned:
            texts.append(cleaned)
    return " ".join(texts[-n:])


def build_initial_prompt():
    parts = []
    vocab = load_vocabulary()
    if vocab:
        parts.append(vocab)
    history = get_recent_history(5)
    if history:
        parts.append(history)
    prompt = ". ".join(parts)
    return prompt[:500] if prompt else ""


OLLAMA_URL = "http://localhost:11434/api/chat"
REFINE_MODEL = "qwen3.5:2b"
REFINE_LOG = os.path.join(SCRIPT_DIR, "refine-log.txt")
REFINE_MIN_SIMILARITY = 0.8
REFINE_PROMPT = """És um corretor de texto ditado. Recebes uma transcrição de voz e devolves o MESMO texto, limpo.
Regras:
- Mantém a língua original. Nunca traduzas.
- Mantém o sentido e as palavras. Não resumas, não acrescentes, não respondas ao conteúdo.
- Corrige pontuação e maiúsculas.
- Remove só hesitações e repetições sem sentido ("hã", "é...", palavras repetidas).
Devolve apenas o texto corrigido, sem comentários."""


def word_similarity(a, b):
    wa, wb = re.findall(r"\w+", a.lower()), re.findall(r"\w+", b.lower())
    return difflib.SequenceMatcher(None, wa, wb).ratio()


def refine_text(raw, timeout=8):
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


MAX_RECORD_SECONDS = 300


class PushToTalkApp(rumps.App):
    def __init__(self, model="small", hotkey=keyboard.Key.cmd_r, auto_type=True,
                 refine_key=keyboard.Key.alt_r):
        super().__init__("", quit_button=None)
        kill_stale_recordings()
        AppHelper.callAfter(self._set_sf_icon, "mic")
        self.model = model
        self.model_repo = MODEL_REPOS.get(model, MODEL_REPOS["small"])
        self.hotkey = hotkey
        self.refine_key = refine_key
        self.active_key = None
        self.refine = False
        self.auto_type = auto_type
        self.recording = False
        self.rec_process = None
        self.transcribing = False
        self._rec_watchdog = None
        atexit.register(self._cleanup_recording)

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

        self.listener = keyboard.Listener(
            on_press=self.on_press, on_release=self.on_release
        )
        self.listener.daemon = True
        self.listener.start()
        threading.Thread(target=refine_text, args=("teste",), daemon=True).start()

    def on_press(self, key):
        if key in (self.hotkey, self.refine_key) and not self.recording and not self.transcribing:
            self.active_key = key
            self.refine = key == self.refine_key
            self.start_recording()
        elif self.recording and self.refine and key != self.refine_key:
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
            safe_prompt = prompt.replace("'", "\\'")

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

            subprocess.run(["pbcopy"], input=text.encode(), check=True)

            if self.auto_type:
                self.type_text(text)

            self.save_history(text)

            AppHelper.callAfter(self._on_transcribed, text)

        except subprocess.TimeoutExpired:
            self.finish("Transcription timed out")
        except Exception as e:
            self.finish(f"Error: {e}")

    def _on_transcribed(self, text):
        self.last_text_item.title = (
            f"Last: {text[:60]}{'...' if len(text) > 60 else ''}"
        )
        self.finish("Ready — Hold Right ⌘ to record")
        try:
            rumps.notification(
                "Transcribed",
                f"{'Typed + ' if self.auto_type else ''}Copied to clipboard",
                text,
            )
        except Exception:
            pass

    def type_text(self, text):
        time.sleep(0.2)
        try:
            from Quartz import (
                CGEventCreateKeyboardEvent, CGEventSetFlags,
                CGEventPost, kCGHIDEventTap, kCGEventFlagMaskCommand,
            )
            cmd_down = CGEventCreateKeyboardEvent(None, 9, True)
            cmd_up = CGEventCreateKeyboardEvent(None, 9, False)
            CGEventSetFlags(cmd_down, kCGEventFlagMaskCommand)
            CGEventSetFlags(cmd_up, kCGEventFlagMaskCommand)
            CGEventPost(kCGHIDEventTap, cmd_down)
            CGEventPost(kCGHIDEventTap, cmd_up)
        except Exception:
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
        AppHelper.callAfter(self._apply_ui, state, status)

    def _apply_ui(self, state, status):
        if state is not None:
            self._set_state_tint(state)
        if status is not None:
            self.status_item.title = status

    _STATE_COLORS = {
        "recording": "systemRedColor",
        "transcribing": "systemOrangeColor",
    }

    def _set_state_tint(self, state):
        selector = self._STATE_COLORS.get(state)
        color = getattr(NSColor, selector)() if selector else None
        try:
            self._nsapp.nsstatusitem.button().setContentTintColor_(color)
        except Exception:
            pass

    def _set_sf_icon(self, symbol_name):
        img = sf_symbol(symbol_name)
        if img:
            try:
                self._nsapp.nsstatusitem.button().setImage_(img)
            except Exception:
                pass

    def toggle_type(self, sender):
        self.auto_type = not self.auto_type
        sender.title = f"Auto-Type: {'On' if self.auto_type else 'Off'}"

    def edit_vocabulary(self, _):
        subprocess.Popen(["open", "-e", VOCAB_FILE])

    def view_history(self, _):
        if not os.path.exists(HISTORY_FILE):
            open(HISTORY_FILE, "w").close()
        subprocess.Popen(["open", "-e", HISTORY_FILE])

    def open_folder(self, _):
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
