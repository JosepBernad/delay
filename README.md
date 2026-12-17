# delay (Jota Delay)

Audio Unit delay for macOS (Logic Pro, Ableton Live) that follows the tempo of the music it hears,
with a phone as the fader. No third-party code.

`Jota Delay.app` (host/) runs the same plugin on everything the Mac plays (Core Audio process tap,
macOS 14.2+), or on a music file, without a DAW.

- `./build.sh` builds (arm64 + Intel), installs for this user and runs Apple's `auval`.
- `./package.sh` also makes `build/Jota-Delay.zip` for another Mac (run `instala.sh` inside it).
- `src/Engine.h` tempo tracker and delay, `src/Plugin.mm` Audio Unit shell, `src/View.mm` window,
  `src/Server.h` + `src/phone.html` phone control, `test/engine_test.cpp` offline checks.
- Pro Tools needs an AAX build (Avid SDK and signing): not done. The engine has no macOS code, so it can be reused.
