# El Transcriptor

Live transcript of whatever your Mac is playing, with optional translation. Everything runs on
the Mac. Needs macOS 26.4+ on Apple silicon.

- One box when no translation is chosen (or both languages are the same); two boxes side by side otherwise
  (the window doubles its width).
- Menu-bar icon: Pause, Spoken Language, Translate To, Listen To.
- Each box has Copy (everything in it) at its bottom right; it follows new text unless you
  scroll up.
- The red Clear button, bottom left, needs a second click within 3 seconds.
- All messages show as stacked cards at the top.

## Install

Needs a Mac with Apple silicon on macOS 26.4 or later.

1. Download the `.dmg` from the
   [latest release](https://github.com/netbug94/ELTRANSCRIPTOR-MACOS/releases/latest).
2. Open it and drag **El Transcriptor** onto **Applications**.
3. Open El Transcriptor. macOS will block it the first time, because the app is not notarized
   by Apple. Go to **System Settings → Privacy & Security**, scroll down and click
   **Open Anyway**.
4. When asked, allow it to record system audio. The first time you use a language, macOS may
   download its model.

If the window says only silence is arriving, turn El Transcriptor on under **System Settings →
Privacy & Security → Screen & System Audio Recording**, then quit and reopen it.

## Build from source

Needs Xcode.

```bash
./scripts/install.sh
```

builds the app and puts it in Applications.

```bash
./scripts/make-dmg.sh
```

makes the download in `build/`. The app is signed locally, so macOS asks for the audio
permission again after each new build.

## Check without the window

```bash
open -n -W --stdout /tmp/eltranscriptor.log "/Applications/El Transcriptor.app" --args --check
```

## License

[PolyForm Noncommercial 1.0.0](LICENSE.md): free for noncommercial use only. The software is
provided as is, without any warranty, and the authors are not liable for damages arising from it.
