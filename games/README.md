# mpv as a small game engine (experiment, branch `mpv-games`)

Kept apart from the player and the themes on purpose: nothing here is loaded by kioskplayer yet.

## The big idea: the young hacker

A mostly passive story the visitor steers with two buttons (or a tag):

1. We hack this very computer (the kiosk).
2. On to a space agency (NASA / a made-up "JSX"), then into an experimental satellite.
3. The satellite spots an alien object (a UFO); we hack that too.
4. Its tech has a quantum link to its home planet, around a star ~350 light years away.
5. From their UFO centre we take over a telescope there that is aimed at Earth.
6. The light reaching it now left Earth ~350 years ago: super-zoom in and we watch, "live",
   e.g. 1672 (rampjaar - the Waterlinie under water).
7. Pick another star, another distance, another year, another event.

It teaches light speed (distance = how far back you see), a touch of quantum entanglement
(the hand-wave that gets the picture back instantly) and history. Each step could be a short
prefab animation or a small hacking mini-game.

## First: proof-of-concept games

Simple arcade games playable with two buttons, to learn what Lua + mpv can carry on a Pi 4
(the museum players: 4 cores, 2 GB, mpv 0.37):

- `breakout.lua` - two buttons = left / right. Plays itself when nobody touches it (attract mode).

Run one (any machine with mpv):

    mpv --idle=yes --force-window=yes --no-osc --script=games/breakout.lua

Keys: LEFT / RIGHT (the two buttons; also `a` / `l`), `F` = frame-time meter,
`S` = stress test (adds 50 balls each press, `Shift+S` clears them).

## Findings (filled in as we measure)

- Rendering: one ASS overlay (`mp.create_osd_overlay`), 1920x1080 virtual, redrawn on a timer.
  Shapes of one colour go in one ASS event (a drawing may hold many closed shapes).
- Text: plain ASS text, any size, outlined; cheap.
- `--idle` with no file: screenshots fail (no video frame). Run over a still/video or
  `av://lavfi:color=c=0x101018:s=1920x1080:r=5`; in the kiosk the game would sit over the video.
- 2026-12-07, borg (desktop x86, mpv 0.37, 1280x720 window), bouncing balls (`breakout-stress N`):

  | objects | one event per colour | one event per object |
  |--:|--|--|
  | ~100 (the game) | 60 fps, 8 % CPU | 60 fps, 8 % |
  | ~300 | 60 fps, 23 % | 60 fps, 28 % |
  | ~1100 | 60 fps, 67 % | 60 fps, 109 % |
  | ~3100 | 55 fps, 139 % | 22 fps, 132 % |

  Lua itself is cheap (physics 1.3 ms for 1000 balls); the cost is building the ASS string and
  libass rasterising it. Merging shapes into few events is the big lever (3000: 55 vs 22 fps).
  Still to do: the same on a Pi 4 (museum player hardware), expect a few times slower.
