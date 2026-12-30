# kollektiv

A norns mod that splits one monome 256 or 128 into separate grids. Each part shows up
in norns as a grid of its own, with its own keys, LEDs, size and rotation, so a
script can use one part and a mod such as sidvagn another. A part can also map
controls: its keys then change params of the script that is running.

## Install

In maiden: `;install https://github.com/aktsom/kollektiv`. Or copy the `kollektiv` folder to `dust/code` (the folder must keep this name).
Turn it on in SYSTEM > MODS (E3 to the right) and restart norns.

## Settings

SYSTEM > MODS > KOLLEKTIV, K3 to enter. E2 scrolls, E3 changes, K3 opens
a row with >, K2 goes back. Changes work at once and are remembered. Every layout
keeps its own ports and rotation.

| setting | what it does |
| --- | --- |
| kollektiv | which connected grid is split, or off, see below |
| layout | for a 256: 2x128 top/bottom, 2x128 left/right, 128 top, bottom, left or right + 2x64, 4x64, whole. For a 128: 2x64, whole |
| brightness | of the whole grid, 10 % to 100 %, saved for each grid. For varibright grids, which get very bright |
| presets | save and load the whole setup, see below |
| grid N to | the norns grid port of this grid, none, or map controls |
| grid N rotate | 0, 90, 180, 270 |
| grid N leds | how brightness is shown, see below. E3 changes the mode, K3 opens the page |
| grid N pages | for scripts that are too big for the grid, see below. E3 changes the page, K3 opens the settings |
| grid N controls | for a grid that maps controls, right below grid N to: K3 opens the controls page. It says MAPPING while mapping is on |

**whole** is one grid the size of the real one. It keeps the LED settings and pages of
kollektiv, and a whole grid can map controls.

## Which grid

**kollektiv** is `auto` at first: the first 256 is split, and a 128 stays whole because
most scripts want it that way. Turn E3 to `off` to get the whole grid back without a
restart. Turn it the other way to choose another grid, or a 128 to split it into two 64s.
The choice is remembered by serial number. `missing grid` means that the chosen grid
is not connected.

In Verdandi (norns on a computer) the virtual grid can be split too. `auto` takes a real
256 first, and a virtual 256 when there is no real one.

## LEDs

Scripts draw with 16 levels (0 is off). Set this for each grid to fit your
hardware. The LED settings follow the script: a script keeps them in every layout and
when two grids swap ports. They are kept for each real grid.

- **off**: all levels go straight through. For grids with 16 steps.
- **4-step**: for the 2011 grids, which show off and three steps. low, mid and
  high each begin at a level you choose, and end where the next one begins.
  They start as 1-4, 5-11 and 12-15.
- **mono**: for grids that only have on and off. LEDs are on from the level you
  choose. This mode has not been tried on a real monobright grid.

## Pages

A 64 only shows the left half of a script that is made for a 128. With pages it can
show all of it, one piece at a time. K3 on **grid N pages** opens the settings:

- **acts as**: the size the script is told, 128 or 256. A 64 gets 2 or 4 pages, a 128
  that acts as a 256 gets 2. Pages are counted from left to right, then down.
- **page**: the page you see.
- **page button**: press K3 and then a button on a midi controller. It shows the next
  page, and the first one after the last. To remove it, turn E3 and press K3. Scripts
  still get the button too. One button can be used for several grids.

The setting follows the script. On a grid that is big enough it does nothing. A key that
you hold stays held when the page changes, so you can hold one on page 1 and press
another one on page 2.

## Map controls

New in 0.6, and tested on a 2011 256: every function, faders with range and length, saving per
script and going back to a port.

Set **grid N to** to `map controls`. Scripts don't see that grid any more: each key
changes a param of the script that is running. norns' own midi mapping works as
before. The mappings are saved for each script, and for each layout and grid, in
`dust/data/kollektiv/controls/<script>.lua`. The controls page shows the script in its
title and `saved: data/kol../controls/` at the bottom. **clear all** on that page clears
every mapping of the grid for this script and layout: K3, then K3 again.

To map:

1. K3 on **grid N controls**, then K3 on **start mapping**. The page says MAPPING GRID N
   and guides each step. Empty keys on the grid glow low. Keys change nothing while
   mapping, and other grids keep playing.
2. Press a key on the grid. It blinks. For a **step** pair, press the key right next to it
   (the first key is down, the second up, in a row or a column). For a **fader**, press a
   key further along the same row or column (the first key is the low end).
3. Choose the param in the list on the page: it shows the params as PARAMS does, with
   their groups. K3 on a group opens it, K3 on a param maps it, K2 goes back. A param that
   doesn't fit says so. Or go to PARAMS and turn the param (K3 for an on/off or a trigger).
4. Repeat for more keys. K2 lets go of a key that waits.
5. The bottom line of the page always says how to stop: K3 when nothing waits, or K2 back
   and then K3 while you choose a param. Mapping is also off after a restart.

Mapping is only started and stopped with K3, never with an encoder. Pressing keys never
changes a key that is mapped already: change it on its page.

The function is chosen from the param:

| param | function |
| --- | --- |
| on/off | toggle (momentary ones: momentary) |
| trigger | trigger |
| options | next value |
| number | set value: the value it had when it was mapped |

**Faders** go across or up and down, from 3 keys to the whole width or height, and turn
with the grid.

**Step** pairs are two keys next to each other. Each press is one click of E3 in PARAMS:
a number goes up or down by one, a list moves to the next or the one before, and it stops
at the ends. Hold a key to keep stepping. The keys are mid while resting, bright when
pressed. Both keys pulse, each one faster the closer the param is to its end, and a key at
its end is steady dark. On its page, **step size** sets
how many clicks one press moves (1 to 20), and **low** and **high** set the range it stays in.
Held longer, it steps faster.

**The controls page** (K3 on **grid N controls**): press a key on the grid to edit it.
While the page is on the screen, the key you edit plays when you press it again, so you
can try it there. Other keys are chosen for editing, and don't play. **param** and **function** are always the
first two rows and **clear** the last, so changing the function only changes the rows
below it. K2 goes back to the start of the page, and K2 again leaves it. Hold K3 while
turning E3 for fine steps, as in PARAMS.

- **length** (faders): in keys. E3 to the right is longer, to the left shorter. K3:
  press a new end key on the grid.
- **low** and **high** (faders): the values of the first key and the end key, in the
  units of the param. The keys between are spread along the param's own curve. A new
  fader starts with the whole range.
- **value** (set value): what the key sets.
- **function**: toggle, momentary, trigger, next value, set value, step or fader, as far as
  they fit the param. E3 picks one, shown with a `*`, and K3 gives it to the key. E2 to
  another row, another key or leaving the page keeps the old one. For fader, press the end key on the grid: its row and column glow. For step, press
  the key next to it that is up.
  Leaving the page stops it. If the fader covers other mappings, it asks first (replaces N mappings, K3).
- **clear**: K3, then K3 again.

**LEDs**: while playing, a key shows the state of its param: on is bright, off is low,
and a fader is lit up to its value (below its range only the first key, above it all). On a
varibright grid (LED mode off) a fader grows brighter along its length, and the key after it
shows the part between two keys. While mapping, steady keys are switches (toggle
bright, momentary mid), slow blinking keys are presses (trigger bright, next value mid, set
value low), and fast blinking keys have more than one key (faders bright, step pairs mid). The grid's LED mode sets the levels. On
mono, keys that are off and keys that only fire are dark, and while mapping only steady,
slow and fast are shown.

## When a grid is plugged in

kollektiv splits a grid half a second after it is plugged in, and only if it is still there.
The Verdandi plug-in drops a grid that is used right after it was found, so splitting at once
made it come and go every half second.

## The log

kollektiv writes what happens to the grids in `data/kollektiv/log.txt`: grids that come and
go, when it splits or ends a split, and the ports it gives. It keeps about the last 500
lines. Open it with a text editor when something with the grids looks wrong, for example
in the Verdandi plug-in, which has no maiden.

## Presets

A preset has the layout, the ports (map controls too), the rotation, the LED settings
and what the grids act as. Choose
**save new** and type a name. K3 on a preset opens load, save over, rename and
delete. Save over and delete ask for a second K3. A preset for a 256 can't be loaded on a
128, or the other way round.

## Good to know

- A script keeps its picture when the layout changes and its grid keeps the same
  size. Load the script again if the size changes, or after you turn it on or
  off: many scripts and mods only look for grids when a script starts.
- Another grid on a port that kollektiv needs moves to the next free port, and
  gets its own port back when kollektiv is off.
- Changes made to the parts in SYSTEM > DEVICES last until the next restart.
- A script can't change the overall brightness (intensity) of its part, because
  the hardware only has one setting for the whole grid.
- Only one grid is split at a time. Do not use it together with the combiner mod.
- Sending a part to a program on a PC is not in this version yet.

## Tests

`lua5.3 test/run.lua <norns>/lua <sidvagn folder>`, run from this folder.
