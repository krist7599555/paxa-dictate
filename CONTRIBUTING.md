# Contributing

Thanks for helping. Bug reports, ideas and pull requests are all welcome.

## Setup

Needs macOS on Apple silicon, Node 26.15.0 or newer and the Xcode command line tools (`xcode-select --install`).

```bash
npm install
npm run build      # helper.swift -> bin/helper, and the window UI
npm start          # run from source (grant the permissions to your terminal app)
```

## Before a pull request

```bash
npm run typecheck && npm test
npm run app        # check the .app and .dmg still build
```

## Layout

- `src/main.ts`: the daemon (Effect): model, hotkey, typing, special words.
- `src/server.ts`, `src/ui/app.ts` and `src/ui/style.css`: the window (a local page in a WKWebView).
- `src/words.ts`: special-word matching, with tests in `src/words.test.ts`.
- `helper.swift`: the native helper: hotkey tap, microphone, typing, menu bar, window, updates.
- `scripts/build-app.sh`: builds and signs `dist/PaxaDictate.app` and `dist/PaxaDictate.dmg`. `release.sh`: builds and publishes a release.

## Releasing

Bump `version` in `package.json` and `package-lock.json`, commit, then run `./release.sh <version>`. It builds on this Mac (CI only checks the build), tags, pushes and publishes the release with the dmg. Apps from 1.2.0 on find it from the menu bar icon and install it.

Every build is signed with one self-signed certificate that `scripts/build-app.sh` makes in `~/.config/paxa-dictate/signing/` on the first run. **Back that folder up.** The app only installs an update signed by the same certificate, and macOS keeps the Microphone, Accessibility and Input Monitoring permissions only while the certificate stays the same. Releasing from another Mac without it means everyone installs from the dmg and allows the permissions again.
