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
- `helper.swift`: the native helper: hotkey tap, microphone, typing, menu bar, window.
- `scripts/build-app.sh`: builds `dist/PaxaDictate.app` and `dist/PaxaDictate.dmg`.

## Releasing

Bump `version` in `package.json`, run `npm run app`, then attach `dist/PaxaDictate.dmg` to a GitHub release tagged `v<version>`.
