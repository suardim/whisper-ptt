#!/bin/zsh
set -e
if [[ $# -lt 3 ]]; then
  echo "uso: scripts/build-app.sh <produto> <bundle-id> <destino.app> [nome]"
  exit 2
fi
PRODUCT=$1 ID=$2 APP=$3 NAME=${4:-$1}
cd "${0:A:h}/.."
swift build -c release --product $PRODUCT
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp .build/release/$PRODUCT "$APP/Contents/MacOS/$PRODUCT"
cat > "$APP/Contents/Info.plist" <<PLIST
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
codesign --force --options runtime --entitlements /dev/stdin --sign "whisper-ptt local" "$APP" <<ENT
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>com.apple.security.device.audio-input</key><true/></dict></plist>
ENT
codesign -dvvv "$APP" 2>&1 | grep -E "^(Identifier|CDHash|Authority)="
