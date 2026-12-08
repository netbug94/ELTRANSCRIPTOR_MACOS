# ElTranscriptor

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

```bash
./scripts/install.sh
```

The app is signed locally, so macOS asks for the audio permission again after each rebuild.

## Check without the window

```bash
open -n -W --stdout /tmp/eltranscriptor.log /Applications/ElTranscriptor.app --args --check
```

## License

[PolyForm Noncommercial 1.0.0](LICENSE.md): noncommercial use only.
