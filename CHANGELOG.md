# Changelog

## [0.3.1] - 2026-12-27
### Changed
- Window: white and flat instead of imitating the controller. It keeps the controller's order, four switches over four faders, and the tempo and the EQ are light too.

## [0.3.0] - 2026-12-27
### Added
- MIDI controllers: faders, knobs, switches and pads move the plugin in the app, Logic and Ableton. The MIDI button assigns any control by clicking it and moving the hardware; the assignments are kept for the user, not in the session.
- The Toplionace four-fader controller works from the start: from left to right the faders move low cut, high cut, Repeticions and Delay, and the switches Fixa tempo, Ping-pong, Deixa cua and So original.
- Faders take over a value only when they reach it, so nothing jumps. A dashed cap shows where the hardware fader is.
### Changed
- Window: it looks like the Toplionace controller, an aluminium panel with four toggles over four faders in the same order as the hardware (low cut, high cut, Repeticions, Delay), and dark displays for the tempo and the EQ. The Fixa tempo switch replaces the Auto button.
- Phone: the Delay fader is now to the right of Repeticions.
### Fixed
- The phone control works as soon as the window opens. It used to say "Sense wifi" until some audio had played.

## [0.2.1] - 2026-12-22
### Added
- Icon for the Jota Delay app: a white serif letter (Sedan) on black, shared by all of Josep's tools.

## [0.2.0] - 2026-12-17
### Added
- GitHub release with a one-line installer for any Mac (`install.sh`), and a double-click installer with instructions inside the zip.
### Changed
- The high pass, low pass and the three tone knobs are now one parametric EQ of six bands (bell, low and high shelf, low and high cut at 12, 24 or 48 dB/oct, notch), inside the feedback loop: each repeat goes through it once more. Boosts never make the echoes grow.
- Plugin window: EQ curve with points to drag over a live analyzer of the music and the echoes. Double click adds a band, the wheel or Option changes the Q, right click picks the type.
- Phone: the So panel shows the same curve, with points to drag and the selected band's controls.
- Sessions saved with 0.1.0 open with their filters and tone settings turned into bands.

## [0.1.0] - 2026-12-17
### Added
- Jota Delay Audio Unit for Logic Pro and Ableton Live (Mac): delay that follows the tempo of the music it hears, with tap tempo, a visual click on every echo, filters, EQ and pre-delay.
- Phone control from the plugin window's QR code, on the same wifi.
- Jota Delay app: the same delay on everything the Mac plays (macOS 14.2+), or on a music file.
- `package.sh` builds a zip with an installer for other Macs.
