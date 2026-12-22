import json
import os
import subprocess
import sys
import tempfile
import unittest

import numpy as np

WORKER = os.environ.get(
    "PTT_WORKER", os.path.join(os.path.dirname(__file__), "..", "worker", "transcribe.py")
)
PYTHON = os.environ.get("PTT_PYTHON", sys.executable)


class WorkerProtocol(unittest.TestCase):
    def test_ready_invalid_then_valid(self):
        env = dict(os.environ, HF_HUB_OFFLINE="1")
        p = subprocess.Popen(
            [PYTHON, WORKER], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL, text=True, env=env,
        )
        try:
            self.assertEqual(json.loads(p.stdout.readline()), {"ready": True})
            p.stdin.write("isto não é json\n")
            p.stdin.flush()
            bad = json.loads(p.stdout.readline())
            self.assertIsNone(bad["id"])
            self.assertIn("error", bad)
            with tempfile.NamedTemporaryFile(suffix=".f32", delete=False) as f:
                np.zeros(16000, dtype="<f4").tofile(f)
            p.stdin.write(json.dumps({"id": 7, "audio": f.name, "prompt": ""}) + "\n")
            p.stdin.flush()
            ok = json.loads(p.stdout.readline())
            self.assertEqual(ok["id"], 7)
            self.assertNotIn("error", ok)
            self.assertIsInstance(ok["segments"], list)
            p.stdin.write(json.dumps({"id": 9, "audio": f.name, "prompt": "", "fast": True}) + "\n")
            p.stdin.flush()
            fast = json.loads(p.stdout.readline())
            os.unlink(f.name)
            self.assertEqual(fast["id"], 9)
            self.assertNotIn("error", fast)
            self.assertIsInstance(fast["text"], str)
            self.assertIsInstance(fast["segments"], list)
            p.stdin.write(json.dumps({"id": 8, "audio": "/nao/existe.f32"}) + "\n")
            p.stdin.flush()
            missing = json.loads(p.stdout.readline())
            self.assertEqual(missing["id"], 8)
            self.assertIn("error", missing)
        finally:
            p.stdin.close()
            self.assertEqual(p.wait(timeout=30), 0)


class InventedText(unittest.TestCase):
    def test_drops_only_short_text_over_flat_sound(self):
        sys.path.insert(0, os.path.dirname(os.path.abspath(WORKER)))
        import transcribe as worker

        audio = np.random.default_rng(0).normal(0, 0.0008, 150 * 16000).astype("<f4")
        audio[118 * 16000:119 * 16000] *= 100
        segments = [
            {"start": 0.0, "end": 19.9, "text": " Bom dia."},
            {"start": 30.0, "end": 60.0, "text": " E aí"},
            {"start": 60.0, "end": 90.0, "text": " Uma frase dita devagar."},
            {"start": 90.0, "end": 119.0, "text": " Pode avançar."},
            {"start": 160.0, "end": 190.0, "text": " E aí"},
        ]
        original = worker.mlx_whisper.transcribe
        worker.mlx_whisper.transcribe = lambda *a, **k: {"text": "x", "language": "pt", "segments": segments}
        try:
            r = worker.transcribe(audio)
        finally:
            worker.mlx_whisper.transcribe = original
        self.assertEqual(r["text"], "Bom dia. Uma frase dita devagar. Pode avançar.")
        self.assertEqual([s["end"] for s in r["segments"]], [19.9, 90.0, 119.0])


if __name__ == "__main__":
    unittest.main()
