#!/bin/zsh
set -e
NAME="whisper-ptt local"
KC=~/Library/Keychains/login.keychain-db
if security find-identity -v -p codesigning | grep -q "\"$NAME\""; then
  echo "já existe: $NAME"
  exit 0
fi
D=$(mktemp -d)
trap 'rm -rf $D' EXIT
if ! security find-certificate -c "$NAME" $KC >/dev/null 2>&1; then
  /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 3650 -subj "/CN=$NAME" \
    -addext "basicConstraints=critical,CA:false" \
    -addext "keyUsage=critical,digitalSignature" \
    -addext "extendedKeyUsage=critical,codeSigning" \
    -keyout $D/key.pem -out $D/cert.pem
  P=$(uuidgen)
  /usr/bin/openssl pkcs12 -export -inkey $D/key.pem -in $D/cert.pem -name "$NAME" -passout pass:$P -out $D/id.p12
  security import $D/id.p12 -k $KC -P $P -T /usr/bin/codesign
fi
security find-certificate -c "$NAME" -p $KC > $D/cert.pem
security add-trusted-cert -r trustRoot -p codeSign -k $KC $D/cert.pem
security find-identity -v -p codesigning | grep "\"$NAME\""
