# Taste

What Josep likes in the look of apps and plugins, to read before proposing or changing the window or the phone page.
It grows with every reference he sends and every verdict he gives. Videos and reels have their own file, in moments.

How to use it:
- Take mechanisms from here (what is big, what is dark, how a value is shown), never a whole design: he has already
  turned down a copy that was too literal.
- "Josep" is what he said or did. Everything else is Claude's reading: a trait he has not confirmed is a guess.
- A discarded version of ours says nothing against the reference it came from, unless he says so.

How to add a reference: Claude does the whole analysis alone, and his comments only correct it.
1. Save the image in `taste/` (git ignores it: the repo is public and the images belong to others).
2. Crop it to the interface and run `python3 taste/measure.py image`. Look at it again at full size.
3. Write down where it comes from, the date, the numbers, why it works, what to take and what not to take. The notes
   must be enough without the image.
4. Move the best mechanisms to "Ideas to use".

How to check a proposal: render the window (`"build/Jota Delay.app/Contents/MacOS/JotaDelay" --shot out.png music.wav`),
measure it next to the references, and read the rules below again. The numbers show a distance, they are not a goal:
Josep decides. Then write his verdict under "Our versions".

## Rules confirmed by Josep

- The window reflects the look and feel of his hardware, the four-fader controller, but not as a literal copy.
  (2026-12-26 and 2026-12-27)
  The controller (`taste/controller.webp`, the photo he pasted): white plate with rounded corners on a metal box, four
  metal toggles in a row, and below them four faders with thin black slots, dark blue frames and short ticks. The fader
  caps are black, tall and curved like a saddle for the finger, with a white line across.
- The white tone. (2026-12-27)
- The delay is shaped with an EQ like Pro-Q 3: a curve with points to drag. (2026-12-17)
- 3D: controls and panel that look like real objects with volume. He sent Notonik only for this, not for its colour or
  its design. (2026-12-31)
- The fader is the controller's, with the black cap: approved after five rounds. The mockup is `taste/fader.html` (only on
  his Mac, it can be dragged) and it is the model for the real one. What it has: a black cap 94 wide and 63 long with two
  round humps, a U hollow, fine grooves on the far slope and one white line from side to side, without the value; a thin
  slot, black below the cap and with a bright steel strip above it, in place of the yellow it had at first; short marks,
  thick and thin in turn; a thin dark blue frame printed on the plate; no soft shadow, no glow, no sunken channel. (2026-12-31)
- The switch is the controller's metal toggle, in 3D and without screws: approved. The mockup is `taste/switch.html` (only
  on his Mac, it can be clicked) and it is the model for the real one. What it has: washer, hex nut, threaded neck and a
  bat lever 50 long that leans 25 degrees, left for off and right for on; a thin dark blue frame; only the number the lever
  points to, 0 or 1, and none while it is in the middle. (2026-12-31)
- The switch moves like a real one, and fast: about 115 ms in all. The lever drops into the middle, shakes a little and
  stops there for a moment (30 ms), then snaps to the other side and knocks on the stop. (2026-12-31)
- Controls look like real pieces: no added colours that the controller does not have. He took the yellow out of the fader
  and the switch because it is "neither natural nor realistic". The position of the cap and of the lever says the value.
  Nothing the maker did not put there either: he said no to an LED on the switch and to a printed 0 to 10 scale on the
  fader, "the maker has neither". To make something easier to read, work with the pieces the controller has. Two exceptions, both picked
  by him: the steel strip in the slot, the same metal as the switches, and the switch that shows only one number, 0 or 1.
  (2026-12-31)

## Ideas to use

Claude's proposals. The numbers do not change: new ideas go at the end. None has been used or confirmed by Josep
unless it says so.

1. **One control much bigger than the rest.** Size says what matters, so colour does not have to. Here, Delay.
   (White modules, Voxes)
2. **Dark only where you read.** A few near black pieces on a pale panel, and the eye goes to them first. Here, the
   tempo display, and maybe the cap of the Delay fader. (White modules, Voxes)
3. **The value inside the control.** The number is on the knob itself, big, and not in a line below. Here, inside the
   Delay fader. (Voxes; Josep said no for the fader on 2026-12-31)
4. **Depth from light, not from borders.** Soft shadows and slight gradients in place of a 1 px line around
   everything. Josep's rule about 3D backs this one. (White modules, Voxes, Notonik)
5. **Ticks and the meter in the fader's slot.** Fine marks at the sides and the level moving inside it, so the two
   level bars of the tempo card are not needed. (White modules; Voxes has the marks)
6. **A calm graph.** One thin dark line, a grey fill, five dB marks at most and four or five frequencies. The bands keep
   a colour only on their points, or only the band picked does. (White modules, Voxes)
7. **Advanced things behind a switch.** The first look has only what is played live; types, slopes and Q come out when
   asked for. (White modules)
8. **Colour as an event.** With an almost colourless panel, one yellow says "on" from far away, and nothing else uses
   it. White modules and Voxes do not do this: it comes from joining them with our yellow. (Josep said no for the fader and
   the switch on 2026-12-31)
9. **Controls with height.** The cap is drawn a little above its base and covers part of what is behind it, as if seen
   slightly from above. That overlap gives more volume than any shadow. Here, tall fader caps with a lit top, a darker
   front side and the slot disappearing under them. (Notonik)
10. **Three levels: raised, surface, sunken.** Caps stand out, the panel is the surface, and slots, displays and the EQ go
    in, with a dark inner edge at the top and a thin light one at the bottom. The level says what is touched and what is
    only read. (Notonik)
11. **One light for everything.** The same direction for every highlight and shadow, a dark contact line where a piece
    touches the panel, then a wide soft shadow, and a hint of the panel's tone on the metal. (Notonik)
12. **Caps with the curve of the real ones.** The saddle shape of the controller's caps, first in a light colour and in the
    end in black (see the rules), with only the line in the hollow. The shape is what makes the hardware recognisable, so the
    rest does not have to copy it. (Controller; used in the approved fader)
13. **The four metal toggles, in 3D, above the faders.** From the controller too, but without its screws. The blue
    frames were out too, but the approved fader has one. (Controller; Josep said yes on 2026-12-31)

What White modules and Voxes have in common: practically no colour, about half of the surface with soft shading, one dominant control,
dotted scales, and short wide capitals.

## References

### White modules, audio plugin
- `taste/white-modules.webp`, pasted in the chat on 2026-12-31. No link, author not known.
- Numbers: colour 0.0 %, white 12 %, light 68 %, dark 8 %, hard edges 5.0 %, soft shading 50 %.
- What it is: a wide window like one white object. Two tall cards on each side (CLEAN, ROOM, TAPE, ANALOG) in a shallow
  tray, and a centre with the power button, a huge LEVEL knob and the IN and OUT faders.
- Details: each card has a near black screen with a glowing line icon, its name, arrows and three dots. Knobs are smooth,
  with one short mark and a ring of ticks, darker up to the value. Faders are thin slots with a small dark cap and the
  meter inside. The spectrum is a grey sunken screen with one line. An ADV switch at the bottom of each card.
- Why it works: every card has the same skeleton, there is a lot of empty space, and the black screens are the only
  heavy thing.
- Take: ideas 1, 2, 4, 5, 6 and 7.
- Do not take: small pale grey text, hard to read in a dark booth; switches that look nearly the same on and off; knobs
  where the controller has faders.
- Josep: asked to add it, no other opinion yet.

### Voxes, vocal plugin
- `taste/voxes.webp`, pasted in the chat on 2026-12-31. The name on it is VOXES, "Intelligent vocal enhancement".
- Numbers (panel only): colour 0.1 %, white 7 %, light 78 %, middle 12 %, dark 2 % (the knobs are charcoal, not black),
  hard edges 6.0 %, soft shading 47 %.
- What it is: one tall plate in warm cream (about #e8e8d8), not pure white. A big MID knob in the centre with LOW and HIGH
  smaller below it, a column on the right for dynamics and output, and three EQ graphs in a row at the bottom.
- Details: charcoal knobs with the value in the middle, a ring that fills with white, and dots around. The meter is a
  capsule with a dark frame, segments, and its number in a black tag on top. Each graph has its name, one line, a grey
  fill and a single button with the shape of the filter. Only the middle graph has points to drag.
- Why it works: the size and the darkness of the three knobs say in which order to touch them. The cream feels like an
  object and not like a web page. Reading and touching happen in the same place.
- Take: ideas 1, 2, 3, 4 and 6; a filter button that shows the shape in use, in place of the row of six.
- Do not take: the logo and slogan, which take the best place; ornaments that do nothing (the star, the dotted lines);
  one graph per band, because the delay has one curve for all; the garden behind it.
- Josep: asked to add it, no other opinion yet.

### Notonik, synth
- `taste/notonik.webp`, pasted in the chat on 2026-12-31. The name on it is NOTONIK.
- Josep: not for the colour or the design, but for the 3D. So only the 3D counts here.
- Numbers (whole image, seen at an angle, so not to compare with a window): hard edges 10.0 %, soft shading 50 %.
- What it is: a render of a panel as a real object, cut in diagonal pieces over a black metal mesh, on a white
  background with relief.
- Details: the knobs are tall cones with a flat pale cap, a short black mark and a satin side that goes from light to
  dark. Each one stands in a black ring with white dots, and the cap hides part of the ring behind it. The preset name
  and the small slider are sunken slots with a dark upper edge. The panels have visible thickness, with a thin bright line
  on the cut. The surface has a very fine grain, and the caps catch a cold light while the sides take the warm tone of
  the panel.
- Why it works: things cover each other, have thickness and share one light, so the eye believes the object. The
  black ring under each knob separates it from the panel without needing a big shadow.
- Take: ideas 4, 9, 10 and 11; the fine grain, hardly visible.
- Do not take: the pink and green, the diagonal cut, the mesh and the cables (Josep: not the design); the tilted view of
  the whole window, because faders have to be straight to be used; the thin pale text on a pale panel.

## Our versions

- **0.3.0, aluminium panel that imitates the controller.** Josep: too literal a copy; he likes the white tone.
  (2026-12-27)
- **0.3.1, white and flat.** Josep: he likes it, approved. (2026-12-27)
  Numbers: colour 14.5 %, white 63 %, light 24 %, dark 9 %, hard edges 6.8 %, soft shading 17 %. Next to the references
  it has far more colour and pure white, and much less depth.
- **3D Delay fader, prototype outside the plugin.** Josep: he likes it, with the light cap and not the dark one.
  (2026-12-31)
- **Three cap shapes (saddle, bridge, ramp).** Josep: none picked as drawn. He tuned the saddle himself and asked for it to
  be very similar to the MIDI controller. His values: cap 94 wide and 63 long, 11 high in the hollow, curve 18, cream
  tone at 80 % of the first one, and shadow, channel depth and yellow glow all at 0. So: no soft shadows and no sunken
  channel around the fader, a printed plate like the real one. (2026-12-31)
- **Fader after the controller, first round.** Josep: without the value on the cap, only the line. This drops idea 3.
  (2026-12-31)
- **Fader after the controller, black cap.** Josep: approved, "black cap and done". Next, the rest of the window.
  (2026-12-31)
- **Metal switch next to the fader, first round** (`taste/switch.html`, only on his Mac). Washer, hex nut, neck and a bat
  lever that leans left for 0 and right for 1, in a thin dark blue frame. Josep: "it's cool", but without the yellow, neither
  behind the 1 nor in the slot of the fader. (2026-12-31)
- **Longer lever that leans more** (62 long and 34 degrees, to tell 0 from 1 at a glance). Josep: no, back to the one before,
  50 long and 25 degrees. (2026-12-31)
- **Steel strip in the slot of the fader, to do the job of the yellow** (`taste/slots.html`, only on his Mac). Five versions
  side by side: steel below the cap and black above, the opposite, a darker and thinner steel for each, and light below with
  dark above. Out first: both discreet ones and the one with steel on both sides. Then Josep picked bright steel above
  and black below, so the black grows with the value. It is now in `taste/fader.html`. (2026-12-31)
- **Ways to tell on from off on the switch, first round.** Three versions next to the current one:
  a small steel and black slot between 0 and 1, like the fader's; the lever moving up and down in place of sideways; and
  both together. Josep: he does not like any of them. (2026-12-31)
- **Only one number on the switch, second round** (`taste/switches.html`, only on his Mac). Josep's idea: show the 0 or the 1,
  not both. He picked the number on the side the lever points to, 0 on the left and 1 on the right, over a single number in
  the middle. It is now in `taste/switch.html`. (2026-12-31)
- **Movement of the switch.** Rounds: straight across in 90 ms; a dry 40 ms stop in the middle (not natural); no stop at all
  (he wants the stop); dropping into the middle and shaking a little, first 320 ms in all, then 270, 175 and 115. Josep:
  approved at 115 ms. The window redraws 30 times a second, so it has to redraw faster while the lever moves. (2026-12-31)
- **Four faders with a switch above each one, first round** (`taste/four.html`, only on his Mac). The approved pieces at
  their size, in a window 676 high in place of 560. Josep: the names in English: Tempo lock, Ping-pong, Tail and Dry over
  Low cut, High cut, Feedback and Delay. The layout has no verdict yet. (2026-12-31)
