<p align="center"><img src="assets/icon.svg" width="96" alt=""></p>

# Paxa Dictate (Unofficial)

Free Thai voice typing for macOS that runs **locally**. Hold Right Option, speak Thai or English, and the text is typed into the app you are using (any editor, IDE, terminal or chat box) while you speak.

พิมพ์ด้วยเสียงภาษาไทยบน Mac ฟรี ทำงานบนเครื่องทั้งหมด เสียงไม่ออกจากเครื่อง กด Right Option ค้างไว้แล้วพูด ข้อความจะพิมพ์ลงในแอปที่ใช้อยู่ทันที

> An unofficial app, not made by Paxa Labs. The speech model is [Paxa PoopeyASR](https://huggingface.co/paxalabs/paxa-poopeyasr-50m) by [Paxa Labs](https://paxalabs.com/th/thai-voice-typing).

<p align="center"><img src="docs/screenshot.png" width="560" alt="Paxa Dictate window with Thai text transcribed"></p>

## Why

[Yoyo](https://www.facebook.com/yoyoismee), my senior from Chula, [wrote](https://www.facebook.com/share/p/1Cbm4twUuc/) that he wanted a free Thai speech model that anyone can run locally. Paxa Labs released it as PoopeyASR, with a [free voice typing page](https://paxalabs.com/th/thai-voice-typing) in the browser.
I wanted it in every app I use every day, without opening a browser tab, so I made this Mac app around it.
Thank you, P'Yoyo and the Paxa Labs team, with love. ❤️

## Features

- **Hold to talk, anywhere:** hold Right Option and the words appear in the focused app as you speak. Release to finish.
- **Local and private:** the model runs on your Mac's CPU. Audio and text are never sent anywhere. After the first launch it works offline.
- **Thai and English:** including English words inside Thai sentences.
- **Special words:** list words like `AI, TPS` and they are spelled your way (`ใช้ AI เพิ่ม TPS` instead of `ใช้aiเพิ่มtps`).
- **Window mode:** click **เริ่มพูด** to dictate into the app's own text box, then copy.
- **Small model:** Paxa PoopeyASR-50M, 50.5M parameters, a 57 MB download. It scores 13.33% CER on the Thai ASR Leaderboard index, ahead of models many times its size ([model card](https://huggingface.co/paxalabs/paxa-poopeyasr-50m)).

Limits, from the model: no punctuation, numbers are written as words, and speak close to the microphone.

## Install

1. Download **[PaxaDictate.dmg](https://github.com/krist7599555/paxa-dictate/releases/latest/download/PaxaDictate.dmg)** from [Releases](https://github.com/krist7599555/paxa-dictate/releases).
2. Open it and drag **Paxa Dictate** to Applications.
3. The app is not notarized. The first time, right-click it → **Open** (or System Settings → Privacy & Security → **Open Anyway**).
4. Allow **Paxa Dictate** in System Settings → Privacy & Security: **Microphone**, **Accessibility** and **Input Monitoring**, then reopen it.

**Updates:** the menu bar icon shows the version and checks GitHub once a day (switch it off there, or press **Check for Updates…**). When a new version is out, click **Update to …**: the app downloads it, checks it, replaces itself and reopens, and keeps your permissions. Versions before 1.2.0 need the dmg once more.

Needs macOS 14 or newer on Apple silicon. The first launch downloads the 57 MB weights to `~/.cache/paxa-poopeyasr`.

## Build the app

```bash
npm install
npm run app        # -> dist/PaxaDictate.app and dist/PaxaDictate.dmg (drag the app to Applications)
```

It lives in the menu bar (hourglass while loading, mic when ready, filled mic while listening); Quit is in its menu.
A window opens at launch (again from the menu: **Open Paxa Dictate…**, ⌘O): click **เริ่มพูด** to dictate into its text box instead of the focused app, then copy the text. Closing the window keeps the app running.
The app is signed with a self-signed certificate made on the first build (see [CONTRIBUTING.md](CONTRIBUTING.md)), so a rebuild keeps its permissions.

## Develop

Needs Node 26.15.0 or newer (for `node --build-sea` and running `.ts` directly) and the Xcode command line tools (`swiftc`).

```bash
npm run build      # compiles helper.swift -> bin/helper
npm start          # runs from source; the permissions then belong to the terminal app
npm test && npm run typecheck
```

| Env | Default | |
|---|---|---|
| `DICTATE_KEY` | `61` | keycode of the hold key (61 Right Option, 62 Right Control, 54 Right Command) |
| `DICTATE_MODE` | `stream` | `stream` types as you speak; `final` types once, on release |

**Special words** (the window's field, or `~/.config/paxa-dictate/words.txt`, one per line): the model writes English it hears in lowercase and glued to the Thai (`ใช้aiเพิ่มtps`).
Each listed word is boosted, then written your way wherever it was heard (`ใช้ AI เพิ่ม TPS`); `a.i.` and `a i` match too, `email` does not.
For Thai the model writes instead, map it: `เอไอ=AI`. Thai and English are always spaced apart. Saving from the window drops `#` comments.
Start sound: `sounds/start.wav` (made for this project); done sound: macOS `Purr`.

## Contributing

Issues and pull requests are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md).

## Credits

- Speech recognition: [Paxa PoopeyASR](https://huggingface.co/paxalabs/paxa-poopeyasr-50m) by [Paxa Labs](https://paxalabs.com). The weights are CC BY-SA 4.0: credit "Paxa PoopeyASR by Paxa Labs" when sharing.
- The wish for a free local Thai model: [Yoyo](https://www.facebook.com/yoyoismee) ([post](https://www.facebook.com/share/p/1Cbm4twUuc/)).
- Inspired by [badgooooor/poopeyasr-dictation](https://github.com/badgooooor/poopeyasr-dictation).
- Logo: Paxa Labs, used with permission. This app is not an official Paxa Labs product.

## License

The code is [MIT](LICENSE). The model weights, downloaded at first launch, are CC BY-SA 4.0 by Paxa Labs.
