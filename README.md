# El Transcriptor

Live transcript of whatever your Mac is playing, with optional translation. Everything runs on
the Mac. Needs macOS 26.4+ on Apple silicon.

- One box when no translation is chosen (or both languages are the same); two boxes side by side otherwise
  (the window doubles its width).
- Menu-bar icon: Pause, Spoken Language, Translate To, Listen To, Microphone, Identify Speakers, Auto-Save.
- Identify Speakers (on by default) marks who says what, each in their own color: Person 1, Person 2… up to 8 voices. It runs
  on the Mac after downloading a 200 MB voice model once. Clear starts again at Person 1. Very short
  replies, people talking at once and similar voices can be marked wrong.
- Add Mic (title bar, or Microphone in the menu) transcribes what you say into a box of its own, marked "Mic input", with its
  own language, Copy and Clear; it is never translated. Copy Both copies both sides in the order they
  were said. Without headphones the microphone also hears the others; what the Mac plays is subtracted from it
  (a 20 MB model, downloaded once), but headphones work best.
- Translate (top right) or Translate To in the menu adds the second box.
- Auto-Save (title bar or menu, off by default) keeps a Markdown file of the conversation up to date in the folder
  El Transcriptor on the Desktop: both sides in order, each turn's translation below it. Every launch and every
  Clear starts a new file, and so does editing the file while it is being saved; your edited one is left alone.
- Click the language above a box to change it.
- Each box has Copy (everything in it) at its bottom right; it follows new text unless you
  scroll up.
- The red Clear button, bottom left, needs a second click within 3 seconds.
- Messages show as cards above the box they are about; those about the whole app show at the top.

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

Add `--seconds N` to listen longer, `--no-text` to print word counts instead of words, or an audio file to
transcribe that.

## Code

- `Sources/TranscriptorCore`: no user interface. `Audio` captures sound and removes echo, `Speech` turns it into
  text, `Speakers` tells who said it, `Text` holds the transcripts, sentences and translation.
- `Sources/ElTranscriptor`: the app. `AppController` connects the window and menus to the two transcripts.
- `swift test` runs the tests. A few use Apple's English speech model.

## License

Voices are told apart and echo is removed with [FluidAudio](https://github.com/FluidInference/FluidAudio)
(Apache 2.0), using NVIDIA's Nemotron 3 Diarization model and the LocalVQE model.

[PolyForm Noncommercial 1.0.0](LICENSE.md): free for noncommercial use only. The software is
provided as is, without any warranty, and the authors are not liable for damages arising from it.
