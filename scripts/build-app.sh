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
for V in "$PRODUCT" "$ID" "$NAME"; do
  if [[ $V == *[\&\<\>]* ]]; then
    echo "caracteres inválidos (& < >): $V"
    exit 2
  fi
done
cd "${0:A:h}/.."
swift build -c release --product $PRODUCT
TMP=$(mktemp -d "${APP:h}/.build-app.XXXXXX")
trap 'rm -rf "$TMP"' EXIT
NEW="$TMP/${APP:t}"
mkdir -p "$NEW/Contents/MacOS"
cp .build/release/$PRODUCT "$NEW/Contents/MacOS/$PRODUCT"
cat > "$NEW/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>$ID</string>
  <key>CFBundleName</key><string>$NAME</string>
  <key>CFBundleExecutable</key><string>$PRODUCT</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>CFBundleVersion</key><string>$(date +%Y%m%d%H%M%S)</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSMicrophoneUsageDescription</key><string>O whisper-ptt grava a tua voz para a transcrever.</string>
</dict>
</plist>
PLIST
codesign --force --options runtime --entitlements /dev/stdin --sign "whisper-ptt local" "$NEW" <<ENT
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>com.apple.security.device.audio-input</key><true/></dict></plist>
ENT
rm -rf "$APP"
mv "$NEW" "$APP"
codesign -dvvv "$APP" 2>&1 | grep -E "^(Identifier|CDHash|Authority)="
