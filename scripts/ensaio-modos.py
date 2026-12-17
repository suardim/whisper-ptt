import difflib
import json
import os
import re
import statistics
import subprocess
import sys
import tempfile
import time

import numpy as np

SR = 16000
ROOT = os.path.join(os.path.dirname(__file__), "..")
WORKER = os.path.join(ROOT, "worker", "transcribe.py")


def load_wav(path):
    from mlx_whisper.audio import load_audio
    return np.asarray(load_audio(path), dtype=np.float32)


def prompt_text():
    terms = []
    for line in open(os.path.join(ROOT, "vocabulary.txt"), encoding="utf-8"):
        line = line.strip()
        if line and not line.startswith("#") and "=>" not in line:
            terms.append(line)
    p = ", ".join(terms)
    if len(p) <= 500:
        return p
    tail = p[-500:]
    return tail[tail.find(" ") + 1:]


def words(t):
    return re.findall(r"\w+", t.lower())


def similarity(a, b):
    return difflib.SequenceMatcher(None, words(a), words(b)).ratio()


class Worker:
    def __init__(self, python):
        self.p = subprocess.Popen(
            [python, WORKER], stdin=subprocess.PIPE, stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL, text=True, env=dict(os.environ, HF_HUB_OFFLINE="1"),
        )
        assert json.loads(self.p.stdout.readline()) == {"ready": True}
        self.n = 0

    def run(self, audio, prompt, language, fast=False):
        self.n += 1
        with tempfile.NamedTemporaryFile(suffix=".f32", delete=False) as f:
            audio.astype("<f4").tofile(f)
        t0 = time.perf_counter()
        self.p.stdin.write(json.dumps({"id": self.n, "audio": f.name, "prompt": prompt, "language": language, "fast": fast}) + "\n")
        self.p.stdin.flush()
        r = json.loads(self.p.stdout.readline())
        elapsed = time.perf_counter() - t0
        os.unlink(f.name)
        assert r["id"] == self.n and "error" not in r, r
        return r, elapsed


def absolute_segments(segments, origin):
    return [(s["text"], origin + round(s["end"] * SR)) for s in segments if s["text"]]


def closed_segments(prev, cur, origin, sent_len):
    cur = absolute_segments(cur, origin)
    closed = []
    for i, (text, end) in enumerate(cur[:-1]):
        if end > origin + sent_len or i >= len(prev):
            break
        ptext, pend = prev[i]
        if ptext != text or abs(pend - end) > 0.3 * SR:
            break
        closed.append((text, end))
    return closed, cur[len(closed):]


def simulate(worker, audio, prompt):
    dur = len(audio)
    start, committed, junctions = 0, [], []
    prev, language, espera = [], None, 0.0
    t = SR
    while t < dur:
        r, e = worker.run(audio[start:t], prompt, language, fast=True)
        if language is None and r["text"] and t - start >= 5 * SR:
            language = r["language"]
        if language is None:
            closed, prev = [], absolute_segments(r["segments"], start)
        else:
            closed, prev = closed_segments(prev, r["segments"], start, t - start)
        if closed:
            committed += [c[0] for c in closed]
            start = closed[-1][1]
            junctions.append(len(words(" ".join(committed))))
        t_done = t + int(e * SR)
        if t_done > dur:
            espera = (t_done - dur) / SR
            break
        t = max(t_done, t + SR)
    r_tail, e_tail = worker.run(audio[start:], prompt, language)
    cauda = " ".join(committed + [r_tail["text"]]).strip()
    r_full, e_full = worker.run(audio, prompt, language)
    integral = r_full["text"]
    return {
        "espera_ms": round(espera * 1000),
        "cauda_ms": round(e_tail * 1000),
        "integral_ms": round(e_full * 1000),
        "cauda_s": round((dur - start) / SR, 1),
        "similarity": round(similarity(cauda, integral), 3),
        "juncoes": len(junctions),
        "erros_juncao": junction_errors(cauda, integral, junctions),
    }


def junction_errors(cauda, integral, junctions):
    a, b = words(cauda), words(integral)
    ops = [op for op in difflib.SequenceMatcher(None, a, b).get_opcodes() if op[0] in ("insert", "delete")]
    return sum(1 for j in junctions for op in ops if op[1] - 3 <= j <= op[2] + 3)


def median(xs):
    return round(statistics.median(xs))


def main():
    python, reps, wavs = sys.argv[1], int(sys.argv[2]), sys.argv[3:]
    worker = Worker(python)
    prompt = prompt_text()
    for path in wavs:
        audio = load_wav(path)
        runs = [simulate(worker, audio, prompt) for _ in range(reps)]
        for r in runs:
            print(json.dumps({"dur_s": round(len(audio) / SR, 1), **r}), flush=True)
        print(json.dumps({
            "dur_s": round(len(audio) / SR, 1),
            "mediana_cauda_total_ms": median([r["espera_ms"] + r["cauda_ms"] for r in runs]),
            "mediana_integral_total_ms": median([r["espera_ms"] + r["integral_ms"] for r in runs]),
            "min_similarity": min(r["similarity"] for r in runs),
            "erros_juncao": sum(r["erros_juncao"] for r in runs),
        }), flush=True)


if __name__ == "__main__":
    main()
