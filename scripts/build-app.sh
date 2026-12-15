#!/bin/bash
# Builds dist/PaxaDictate.app: the Effect daemon as a Node single executable, plus the Swift helper.
set -euo pipefail
cd "$(dirname "$0")/.."

APP=dist/PaxaDictate.app
rm -rf dist && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc -O -target arm64-apple-macos14 helper.swift -o "$APP/Contents/MacOS/helper"
# The banner gives bundled CommonJS (undici) a require() for Node built-ins.
npx esbuild src/main.ts --bundle --platform=node --format=esm --log-level=warning --outfile=dist/main.mjs \
  --banner:js='import { createRequire as __bannerRequire } from "node:module"; const require = __bannerRequire(import.meta.url);'
cat > dist/sea.json <<'EOF'
{ "main": "main.mjs", "output": "PaxaDictate", "mainFormat": "module", "disableExperimentalSEAWarning": true }
EOF
(cd dist && node --build-sea sea.json >/dev/null)
mv dist/PaxaDictate "$APP/Contents/MacOS/"
cp sounds/start.wav assets/AppIcon.icns "$APP/Contents/Resources/"
npx esbuild src/ui/app.ts --bundle --format=esm --minify --loader:.svg=dataurl --loader:.css=text --log-level=warning --outfile="$APP/Contents/Resources/app.js"

cat > "$APP/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Paxa Dictate</string>
  <key>CFBundleIdentifier</key><string>local.paxa-dictate</string>
  <key>CFBundleExecutable</key><string>PaxaDictate</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSMicrophoneUsageDescription</key><string>Paxa Dictate listens while you hold the hotkey and types what you say.</string>
  <key>NSHumanReadableCopyright</key><string>Unofficial app, not made by Paxa Labs. Speech recognition: Paxa PoopeyASR by Paxa Labs (CC BY-SA 4.0)</string>
</dict>
</plist>
EOF
plutil -replace CFBundleShortVersionString -string "$(node -p 'require("./package.json").version')" "$APP/Contents/Info.plist"

# One self-signed certificate signs every build, so macOS keeps the Microphone, Accessibility and Input Monitoring grants across
# updates (an ad-hoc signature changes with each build) and the app only accepts updates signed by the same certificate.
# It is made once, in its own keychain next to the password that unlocks it. Back up that folder: with a new certificate everyone
# must install from the dmg and allow the permissions again. Another Mac, or CI, makes its own, good for a test build only.
# Not notarized: another Mac needs right-click > Open.
KEYS="${PAXA_SIGNING_DIR:-$HOME/.config/paxa-dictate/signing}"
KC="$KEYS/sign.keychain-db"
if [ ! -f "$KC" ]; then
  mkdir -p "$KEYS" && chmod 700 "$KEYS"
  T=$(mktemp -d)
  cat > "$T/c.cnf" <<'EOF'
[req]
distinguished_name=dn
x509_extensions=v3
prompt=no
[dn]
CN=Paxa Dictate Signing
[v3]
basicConstraints=critical,CA:false
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
EOF
  # /usr/bin/openssl: its .p12 is one macOS can import
  /usr/bin/openssl rand -hex 16 > "$KEYS/password" && chmod 600 "$KEYS/password"
  /usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -days 7300 -config "$T/c.cnf" -keyout "$T/k.pem" -out "$T/c.pem" 2>/dev/null
  /usr/bin/openssl pkcs12 -export -inkey "$T/k.pem" -in "$T/c.pem" -out "$T/c.p12" -passout "pass:$(cat "$KEYS/password")"
  security create-keychain -p "$(cat "$KEYS/password")" "$KC"
  security unlock-keychain -p "$(cat "$KEYS/password")" "$KC"
  security import "$T/c.p12" -k "$KC" -P "$(cat "$KEYS/password")" -T /usr/bin/codesign >/dev/null
  security set-key-partition-list -S apple-tool:,apple: -s -k "$(cat "$KEYS/password")" "$KC" >/dev/null
  rm -rf "$T"
  echo "Made the signing certificate in $KEYS (back it up)"
fi
security unlock-keychain -p "$(cat "$KEYS/password")" "$KC"
SIGN=(codesign --force -s "Paxa Dictate Signing" --keychain "$KC")
"${SIGN[@]}" "$APP/Contents/MacOS/helper"
"${SIGN[@]}" "$APP/Contents/MacOS/PaxaDictate"
"${SIGN[@]}" "$APP"
echo "Built $APP"

# Disk image: the app plus an Applications link, so it installs by drag and drop.
mkdir -p dist/dmg && cp -R "$APP" dist/dmg/ && ln -s /Applications dist/dmg/Applications
hdiutil create -quiet -volname "Paxa Dictate" -srcfolder dist/dmg -format UDZO -ov dist/PaxaDictate.dmg
rm -rf dist/dmg
echo "Built dist/PaxaDictate.dmg"
