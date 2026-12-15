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

# Ad-hoc signature: fine on this Mac; another Mac needs right-click > Open (no notarization).
codesign --force -s - "$APP/Contents/MacOS/helper"
codesign --force -s - "$APP/Contents/MacOS/PaxaDictate"
codesign --force -s - "$APP"
echo "Built $APP"

# Disk image: the app plus an Applications link, so it installs by drag and drop.
mkdir -p dist/dmg && cp -R "$APP" dist/dmg/ && ln -s /Applications dist/dmg/Applications
hdiutil create -quiet -volname "Paxa Dictate" -srcfolder dist/dmg -format UDZO -ov dist/PaxaDictate.dmg
rm -rf dist/dmg
echo "Built dist/PaxaDictate.dmg"
