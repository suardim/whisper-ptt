#!/bin/zsh
set -e
if [[ $# -lt 3 ]]; then
  echo "uso: scripts/build-app.sh <produto> <bundle-id> <destino.app> [nome]"
  exit 2
fi
PRODUCT=$1 ID=$2 APP=${3:a} NAME=${4:-$1}
if [[ $APP != *.app ]]; then
  echo "destino tem de acabar em .app: $APP"
  exit 2
fi
if [[ -e $APP && ! -f $APP/Contents/Info.plist ]]; then
  echo "destino existe e não é uma app: $APP"
  exit 2
fi
for V in "$PRODUCT" "$ID" "$NAME"; do
  if [[ $V == *[[:cntrl:]]* ]]; then
    echo "caracteres de controlo não permitidos: $V"
    exit 2
  fi
done
cd "${0:A:h}/.."
swift build -c release --product $PRODUCT
TMP=$(mktemp -d "${APP:h}/.build-app.XXXXXX")
trap 'rm -rf "$TMP"' EXIT
NEW="$TMP/new.app"
mkdir -p "$NEW/Contents/MacOS"
cp .build/release/$PRODUCT "$NEW/Contents/MacOS/$PRODUCT"
P="$NEW/Contents/Info.plist"
plutil -create xml1 "$P"
plutil -insert CFBundleIdentifier -string "$ID" "$P"
plutil -insert CFBundleName -string "$NAME" "$P"
plutil -insert CFBundleExecutable -string "$PRODUCT" "$P"
plutil -insert CFBundlePackageType -string APPL "$P"
plutil -insert CFBundleShortVersionString -string 0.1 "$P"
plutil -insert CFBundleVersion -string "$(date +%Y%m%d%H%M%S)" "$P"
plutil -insert LSMinimumSystemVersion -string 14.0 "$P"
plutil -insert LSUIElement -bool true "$P"
plutil -insert NSMicrophoneUsageDescription -string "O whisper-ptt grava a tua voz para a transcrever." "$P"
plutil -lint "$P"
codesign --force --options runtime --entitlements /dev/stdin --sign "whisper-ptt local" "$NEW" <<ENT
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>com.apple.security.device.audio-input</key><true/></dict></plist>
ENT
if [[ -e $APP ]]; then
  mv "$APP" "$TMP/old.app"
fi
if ! mv "$NEW" "$APP"; then
  [[ -e $TMP/old.app ]] && mv "$TMP/old.app" "$APP"
  echo "falhou ao instalar; destino anterior reposto"
  exit 1
fi
codesign -dvvv "$APP" 2>&1 | grep -E "^(Identifier|CDHash|Authority)="
