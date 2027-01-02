# kollektiv

A norns mod that splits one monome grid into smaller grids. Split a 256 into two 128s,
for example, and give one half to your script and the other to a mod such as sidvagn.
Any part can also become a set of controls: its keys then change params of the script
that is running.

## Install

In maiden: `;install https://github.com/aktsom/kollektiv`

Then turn it on in SYSTEM > MODS (E3 to the right) and restart norns.

## Quick start

1. Plug in your grid and go to SYSTEM > MODS > KOLLEKTIV (K3 to enter).
2. A 256 is split into two 128s right away: grid 1 on port 1, grid 2 on port 2.
3. Load a script. It plays on grid 1. A second grid port, used by sidvagn for example,
   plays on grid 2.

E2 scrolls, E3 changes a setting, K3 opens a row with `>`, and K2 goes back. Every change
works at once and is remembered.

## Settings

| setting | what it does |
| --- | --- |
| kollektiv | the grid that is split, `auto`, or `off` for the whole grid |
| layout | how the grid is split, see below |
| brightness | the brightness of the whole grid, 10 % to 100 % |
| presets | save and load your whole setup |
| grid N to | the port this part goes to, none, or `map controls` |
| grid N controls | for a part that maps controls: opens the controls page |
| grid N rotate | 0, 90, 180 or 270 |
| grid N leds | how LED levels are shown, see LEDs |
| grid N pages | lets a small part show a bigger script, see Pages |

**Layouts** for a 256: two 128s (top and bottom, or left and right), one 128 and two 64s
(the 128 at the top, bottom, left or right), four 64s, or `whole`. For a 128: two 64s or
`whole`. `whole` keeps the grid in one piece, with kollektiv's LEDs, pages and controls.

With `auto`, kollektiv splits the first 256 it finds and leaves a 128 whole. Turn the row
to choose another grid. `missing grid` means the chosen grid isn't connected.

## Map controls

Set **grid N to** to `map controls`. Scripts don't see that part any more, and each key
you map changes a param of the script. norns' own MIDI mapping works as before.

**To map:**

1. K3 on **grid N controls**, then K3 on **start mapping**.
2. Press a key on the grid. It blinks.
   - For a **step pair**, also press the key right next to it. The first key steps down,
     the second up.
   - For a **fader**, also press a key further along the same row or column. The first key
     is the low end.
3. Choose the param in the list (it's ordered like PARAMS). K3 maps it.
4. Repeat for more keys. The bottom line of the screen always says how to stop.

You can also go to PARAMS while mapping and turn the param you want instead.

**What a key does** is chosen from the param, and you can change it on its page:

| function | what it does |
| --- | --- |
| toggle | switches on and off (chosen for on/off params) |
| momentary | on while held |
| trigger | fires once (chosen for triggers) |
| next value | steps to the next option, and round again (chosen for lists) |
| set value | jumps to one value you choose (chosen for numbers) |
| step | a pair of keys that step down and up, one E3 click per press |
| fader | a row or column of keys, from 3 keys to the whole grid |

**Editing:** open **grid N controls** and press a key on the grid. Its page shows the
param and the function (K3 on **param** picks another param for the same keys), and
for faders and step pairs:

- **length** of a fader, in keys.
- **low** and **high**: the range of a fader or a step pair.
- **step size**: how many clicks a step key moves per press.
- **slew** (faders): how long the fader takes from low to high, so it glides to the key
  you press. Off by default. **sync** sets it in seconds (0.1 s to 5 min) or in beats of
  the norns clock (1/16 to 64 bars), which follows the tempo.
- **cycle** (faders with slew): the fader moves back and forth between low and high,
  like an LFO. The slew time is then one full cycle; in beats it starts on a bar line.
  Pressing a key jumps it there, and it cycles on.
- **clear**: K3, then K3 again.

While the page is open, pressing that key again lets you try it. Hold K3 while turning
E3 for fine steps. **clear all** on the start of the page clears every mapping of that
part.

**Saved:** mappings are saved for each script, layout and part, in
`dust/data/kollektiv/controls/`. They come back when you load the script again.

**On the grid:** a toggle is bright when on and low when off, a fader is lit up to its
value, and the other keys light up when you press them. A step pair pulses, faster the
closer the param is to that key's end, and the key at an end goes steady dark. Near
the middle (47 to 53 %) both keys pulse together. A fader with slew or cycle shows
where it is as it moves. While mapping, keys blink to show what they are: steady for switches, slow for single presses,
fast for faders and step pairs.

## Notes

A map-controls part can also have one rectangle of keys that plays notes, like a
keyboard, to a MIDI port, an nb voice, or both. The rest of the part can still be mapped.

**To make it:** start mapping, press the key that will be the lower-left corner (it plays
the root), choose `notes` at the top of the list, then press the top-right key. K2 goes
back. Doing it again moves the notes and keeps their settings.

Notes go up by scale steps from left to right, and each row up starts a row step higher.
Roots are lit, and a key is full while it plays.

**Settings** are in PARAMS, in the group **kollektiv notes**, under **grid N notes**.
They can be MIDI mapped, or mapped to keys of kollektiv itself (a step pair on octave,
say). They are saved by kollektiv for each script, layout and part, not in PSETs.

- **voice**: an installed nb voice, or off.
- **midi out**: a port from SYSTEM > DEVICES > MIDI, or off. With both on, each note
  plays on both.
- **channel**: for midi out.
- **scale**: 20 scales, from chromatic and the modes to pentatonics, blues and more
  (default dorian).
- **root** (default C) and **octave** (default 3, so the root plays C3, MIDI note 60).
- **row step**: continue, 3rd, 4th (default), 5th or octave.
- **high**, **low** and **spread**: velocity. At 0 % spread every note plays at high,
  at 100 % it is random between low and high.

**nb voices:** the settings of the voice follow right after the kollektiv group. If the
script or another mod uses nb too, the voice settings are theirs and saved in their
PSETs; otherwise kollektiv saves them. A voice used by both plays notes from both, with
one set of settings.

While a key is held, the other keys with the same note light up too.

To clear the notes, open **grid N controls**, press a key of the notes, and K3 twice
on **clear**.

Changing a setting, moving the notes, changing the layout or the script ends every
note that plays, so nothing hangs.

## LEDs

Set **grid N leds** to match your grid:

- **off**: all 16 levels as the script draws them. For varibright grids.
- **4-step**: for the 2011 grids with four levels. K3 opens a page where you choose
  where low, mid and high begin.
- **mono**: for grids that are only on or off. LEDs light from the level you choose.

For a map-controls part, **pulse** sets how slowly step pairs pulse: 1x, 2x, 3x
(default), 4x, 6x, 8x, or steady (no pulse; a key still goes dark at its end).

## Pages

A 64 can only show half of a script made for a 128. With pages it shows all of it, one
piece at a time. On **grid N pages**:

- **acts as**: the size the script sees, 128 or 256.
- **page**: the page you see.
- **page button**: press K3, then a button on a MIDI controller. That button shows the
  next page.

## Presets

A preset saves the layout, where each part goes, rotation, LEDs and pages. Choose **save
new** and type a name. K3 on a preset to load, save over, rename or delete it. Save over
and delete ask for a second K3.

## Good to know

- Some scripts only look at the grid when they load (ndls picks its layout then). If
  the grid is split while such a script loads, or just after, kollektiv loads the
  script once more, 2 seconds after it started. If a script still doesn't find its
  grid, load it again.
- Another grid on a port kollektiv uses moves to the next free port, and gets its port
  back when kollektiv is off.
- Don't use kollektiv together with the combiner mod.
- If something with the grids looks wrong, `dust/data/kollektiv/log.txt` shows what
  happened to them.
