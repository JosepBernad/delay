# delay (Jota Delay)

Audio Unit delay for macOS (Logic Pro, Ableton Live) that follows the tempo of the music it hears,
with a phone as the fader. No third-party code.

`Jota Delay.app` (host/) runs the same plugin on everything the Mac plays (Core Audio process tap,
macOS 14.2+), or on a music file, without a DAW.

## Install (any Mac, macOS 11 or later)

Paste this in Terminal:

```bash
curl -fsSL https://github.com/JosepBernad/delay/releases/latest/download/install.sh | bash
```

Or download `Jota-Delay.zip` from the [latest release](https://github.com/JosepBernad/delay/releases/latest)
and double click `Instal·la Jota Delay.command` (its `LLEGEIX-ME.txt` explains the macOS warning).
The plugin goes to `~/Library/Audio/Plug-Ins/Components`, the app to `~/Applications`.

## Develop

- `./build.sh` builds (arm64 + Intel), installs for this user and runs Apple's `auval`.
- `./package.sh` also makes `build/Jota-Delay.zip` and `build/install.sh`, the two assets of a GitHub release
  (`gh release create vX.Y.Z build/Jota-Delay.zip build/install.sh`). Keep those asset names: `install.sh` downloads `latest`.
- `src/Engine.h` tempo tracker, delay and the six-band EQ in its feedback loop (`designBand` is the one place the band
  formulas live; `src/phone.html` mirrors them in JS to draw the curve), `src/Plugin.mm` Audio Unit shell, `src/View.mm` window,
  `src/Server.h` + `src/phone.html` phone control, `test/engine_test.cpp` offline checks.
- `src/Midi.h` MIDI messages, assignments and fader takeover (checked by `test/midi_test.cpp`), `src/Midi.mm` the Mac's MIDI input
  and the default map. Assignments are saved per user and device name (`defaults read com.josepbernad.jotadelay.midi`), and every
  Jota Delay that is open follows the controller.
- `TASTE.md` what Josep likes in interfaces: read it before changing the window or the phone page. `taste/measure.py` compares the look of
  a reference with a render of the window.
- Pro Tools needs an AAX build (Avid SDK and signing): not done. The engine has no macOS code, so it can be reused.
