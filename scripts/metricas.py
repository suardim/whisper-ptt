#!/usr/bin/env python3
import csv
import re
import statistics
import sys
from pathlib import Path

dados = Path(sys.argv[1] if len(sys.argv) > 1 else "~/Library/Application Support/whisper-ptt").expanduser()
linhas = list(csv.DictReader((dados / "timings.csv").open(encoding="utf-8")))
for tecla, limite in (("cmd", 1000), ("opt", 2000)):
    ultimos = [l for l in linhas if l["tecla"] == tecla][-20:]
    totais = [int(l["total_ms"]) for l in ultimos if l["total_ms"]]
    mediana = f"{statistics.median(totais):.0f} ms (limite {limite} ms)" if totais else "sem dados"
    print(f"{tecla}: {len(ultimos)} ditados, {len(totais)} com total_ms, mediana total_ms {mediana}")

opcao = [l["ditado"] for l in linhas if l["tecla"] == "opt"][-20:]
log = dados / "refine-log.txt"
prazo = {m.group(1) for m in re.finditer(r"PRAZO ditado=(\S+)", log.read_text(encoding="utf-8"))} if log.exists() else set()
print(f"opt: {sum(d in prazo for d in opcao)} de {len(opcao)} ditados com PRAZO (limite 3)")
