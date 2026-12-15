#!/bin/bash
# Builds on this Mac and publishes a GitHub release: ./release.sh 1.2.0 (bump "version" in package.json first)
set -euo pipefail
cd "$(dirname "$0")"
V=${1:?usage: ./release.sh <version>}
[ "$(node -p 'require("./package.json").version')" = "$V" ] || { echo "package.json is not at $V" >&2; exit 1; }
npm run typecheck && npm test && npm run app
git tag "v$V" 2>/dev/null || true
git push -q origin main "v$V"
gh release create "v$V" dist/PaxaDictate.dmg -R krist7599555/paxa-dictate --title "Paxa Dictate $V" --notes "Not notarized: after dragging the app to Applications, right-click it and choose Open, or run \`xattr -dr com.apple.quarantine /Applications/PaxaDictate.app\`.

Apps from 1.2.0 update themselves from the menu bar icon. Earlier versions: install this dmg once, and allow the permissions again."
