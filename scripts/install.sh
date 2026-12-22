#!/bin/bash
set -Eeuo pipefail
SRC=$(cd "$(dirname "$0")/.." && pwd)
APPS=${WP_APPS:-$HOME/Applications}
AGENTS=${WP_AGENTS:-$HOME/Library/LaunchAgents}
DATA=${WP_DATA:-$HOME/Library/Application Support/whisper-ptt}
PY=/Users/user/.pyenv/versions/3.11.9/bin/python3
ID=com.suardim.whisper-ptt
UIDN=$(id -u)
PLIST="$AGENTS/$ID.plist"
GD=$(git -C "$SRC" rev-parse --git-dir)
GC=$(git -C "$SRC" rev-parse --git-common-dir)
[ "$GD" = "$GC" ] || { echo "corre a partir do clone principal, não de um worktree" >&2; exit 1; }
START="$SRC/start.command"
case "$APPS" in *[\&\<\>]*) echo "caminho com & < >: $APPS" >&2; exit 1 ;; esac

quit_app() {
  if pgrep -x WhisperPTT >/dev/null; then
    osascript -e "tell application id \"$ID\" to quit"
    for _ in $(seq 20); do
      pgrep -x WhisperPTT >/dev/null || return 0
      sleep 0.5
    done
    echo "a app não saiu; fecha-a e corre de novo" >&2
    rollback
    exit 1
  fi
}

MODEL=$(sed -n 's/^REPO = "\(.*\)"$/\1/p' "$SRC/worker/transcribe.py")
HF_HUB_OFFLINE=1 "$PY" -I -c 'import sys, mlx_whisper; from huggingface_hub import snapshot_download as s; import pathlib; p = pathlib.Path(s(sys.argv[1], local_files_only=True)); assert any(w.is_file() and w.stat().st_size for w in p.glob("weights.*")), "faltam os pesos"' "$MODEL"
echo "ok: $PY importa mlx_whisper e $MODEL está em cache"

mkdir -p "$APPS" "$AGENTS" "$DATA"
TMPD=$(mktemp -d "$APPS/.wp-install.XXXXXX")
trap 'rm -rf "$TMPD"' EXIT
zsh "$SRC/scripts/build-app.sh" WhisperPTT "$ID" "$TMPD/WhisperPTT.app"
codesign --verify --strict "$TMPD/WhisperPTT.app"
echo "ok: app montada e assinada em $TMPD"

osascript -e "tell application \"System Events\" to delete (every login item whose path is \"$START\")"
echo "ok: start.command fora dos Login Items"

COPIED=()
rollback() {
  for F in ${COPIED[@]+"${COPIED[@]}"}; do rm -f "$DATA/$F"; done
  osascript -e "tell application \"System Events\" to make login item at end with properties {path:\"$START\", hidden:false}" || true
  (cd "$SRC" && nohup "$PY" push-to-talk.py --model large >/dev/null 2>&1 &)
  echo "falhou: Python reposto" >&2
}
trap rollback ERR

launchctl bootout "gui/$UIDN/$ID" 2>/dev/null || true
quit_app
pkill -f push-to-talk.py || true
pkill -f 'rec -q .*ptt_recording.wav' || true

for F in vocabulary.txt history.txt; do
  if [ ! -e "$DATA/$F" ] && [ ! -L "$DATA/$F" ] && [ -e "$SRC/$F" ]; then
    COPIED+=("$F")
    cp "$SRC/$F" "$DATA/$F"
    echo "copiado para dados: $F"
  fi
done

if [ -e "$APPS/WhisperPTT.app" ]; then
  BACKUP="$APPS/WhisperPTT.app.$(date +%Y%m%d%H%M%S).noindex"
  mv "$APPS/WhisperPTT.app" "$BACKUP"
  echo "anterior movida para $BACKUP"
fi
mv "$TMPD/WhisperPTT.app" "$APPS/WhisperPTT.app"
echo "ok: app instalada em $APPS/WhisperPTT.app"

cat > "$PLIST" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$ID</string>
  <key>ProgramArguments</key>
  <array><string>$APPS/WhisperPTT.app/Contents/MacOS/WhisperPTT</string></array>
  <key>RunAtLoad</key><true/>
  <key>ProcessType</key><string>Interactive</string>
  <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
</dict>
</plist>
PLIST
plutil -lint "$PLIST"
launchctl bootstrap "gui/$UIDN" "$PLIST"
echo "ok: LaunchAgent $ID carregado"
