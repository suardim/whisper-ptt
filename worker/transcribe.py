import json
import sys

import mlx_whisper
import numpy as np

REPO = "mlx-community/whisper-large-v3-turbo"


def invented(segment):
    return segment["end"] - segment["start"] >= 20 and len(segment["text"].split()) <= 3


def transcribe(audio, prompt=None, language=None, fast=False):
    seconds = min(len(audio) / 16000, 30)
    options = {"temperature": 0.0} if fast else {}
    r = mlx_whisper.transcribe(
        audio,
        path_or_hf_repo=REPO,
        initial_prompt=prompt or None,
        language=language,
        condition_on_previous_text=False,
        sample_len=min(224, int(32 + 10 * seconds)),
        **options,
    )
    spoken = [s for s in r["segments"] if not invented(s)]
    return {
        "text": "".join(s["text"] for s in spoken).strip(),
        "language": r.get("language"),
        "segments": [
            {"start": s["start"], "end": s["end"], "text": s["text"].strip()}
            for s in spoken
        ],
    }


def main():
    out = sys.stdout
    sys.stdout = sys.stderr

    def send(msg):
        out.write(json.dumps(msg, ensure_ascii=False) + "\n")
        out.flush()

    transcribe(np.zeros(16000, dtype=np.float32))
    send({"ready": True})
    for line in sys.stdin:
        try:
            req = json.loads(line)
            rid = req["id"]
        except Exception as e:
            send({"id": None, "error": f"pedido inválido: {e}"})
            continue
        try:
            audio = np.fromfile(req["audio"], dtype="<f4")
            send({"id": rid, **transcribe(audio, req.get("prompt"), req.get("language"), bool(req.get("fast")))})
        except Exception as e:
            send({"id": rid, "error": str(e)})


if __name__ == "__main__":
    main()
