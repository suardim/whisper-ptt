#!/bin/bash
set -euo pipefail
SRC=$(cd "$(dirname "$0")/.." && pwd)
DATA=${WP_DATA:-$HOME/Library/Application Support/whisper-ptt}
AGENTS=${WP_AGENTS:-$HOME/Library/LaunchAgents}
PY=/Users/user/.pyenv/versions/3.11.9/bin/python3
ID=com.suardim.whisper-ptt
UIDN=$(id -u)
START="$SRC/start.command"
PLIST="$AGENTS/$ID.plist"
[ "$(git -C "$SRC" rev-parse --git-dir)" = "$(git -C "$SRC" rev-parse --git-common-dir)" ] || { echo "corre a partir do clone principal, não de um worktree" >&2; exit 1; }

launchctl bootout "gui/$UIDN/$ID" 2>/dev/null || true
rm -f "$PLIST"
echo "LaunchAgent descarregado e removido"

if pgrep -x WhisperPTT >/dev/null; then
  osascript -e "tell application id \"$ID\" to quit"
  for _ in $(seq 20); do
    pgrep -x WhisperPTT >/dev/null || break
    sleep 0.5
  done
  if pgrep -x WhisperPTT >/dev/null; then
    echo "a app não saiu; fecha-a e corre de novo" >&2
    exit 1
  fi
fi
pkill -f push-to-talk.py || true
trap 'pgrep -f push-to-talk.py >/dev/null || (cd "$SRC" && nohup "$PY" push-to-talk.py --model large >/dev/null 2>&1 &)' EXIT
pkill -f 'rec -q .*ptt_recording.wav' || true

for F in vocabulary.txt history.txt; do
  if [ -e "$DATA/$F" ]; then
    cp "$DATA/$F" "$SRC/$F"
    mv "$DATA/$F" "$DATA/$F.devolvido-$(date +%Y%m%d%H%M%S)-$$" || echo "aviso: não consegui arquivar $DATA/$F; apaga-o antes de reinstalar" >&2
    echo "devolvido ao repo: $F"
  fi
done

if LOGIN=$(osascript -e 'tell application "System Events" to get path of every login item'); then
  case "$LOGIN" in
    *"$START"*) ;;
    *) osascript -e "tell application \"System Events\" to make login item at end with properties {path:\"$START\", hidden:false}" || echo "aviso: não consegui repor start.command nos Login Items; junta-o à mão" >&2 ;;
  esac
else
  echo "aviso: sem acesso aos Login Items; junta start.command à mão" >&2
fi

(cd "$SRC" && nohup "$PY" push-to-talk.py --model large >/dev/null 2>&1 &)
echo "ok: Python a arrancar a partir de $SRC"
