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

## Design rule: two buttons AND a full controller (user, 2026-12-10)

Every game must work with **just the two kiosk buttons** (green left, red right) **and** with a
**full Bluetooth game controller**, detected automatically (mpv `--input-gamepad`, SDL, hot-plug).
Neither is the "real" game with the other a crippled port: the two-button game is complete and fun
on its own; the controller makes it richer (finer, faster, more at once), never different.

- **One input layer, in arcade.lua.** Games ask for intents, not keys: `left` / `right` (always),
  plus what a controller adds (analog steer/throttle, pads, shoulders). Without a controller those
  extras simply never arrive and the game uses its two-button rule.
- **Two buttons get their range from time, not from more buttons:** short press, hold, hold
  longer, both together, both held (3 s = back to the menu: fixed, every game). WAAIER: short =
  move over, hold = power. POLDERPRIX: hold = steer, both = brake.
- **Say what the buttons do, on screen, in the mode you are in** (green/red hints with two
  buttons; the controller's own labels with one). Switching mid-game must just work.
- **Controller-first games keep a two-button fallback where they can** (the user, same day): it
  may be clumsy or limited (techno with two buttons: left = next part, right = change it, hold
  right = deeper, both = break; perhaps only preset patterns). Not every player has a controller.
- **Truly controller-dependent games are allowed**: if an interface really needs a game controller,
  the game declares `needs = "controller"` and is simply left out on two-button machines (the menu
  lists it only on a player with a controller). Use this only when a fallback would be pointless.
- If the controller goes away mid-game: a game with a fallback carries on in its two-button mode;
  a controller-dependent one pauses ("sluit de controller aan") and returns to the menu after the
  usual timeout.

**How it's built** (arcade.lua + gamemode.py): mpv `--input-gamepad` (config `gamepad`, default on;
SDL's mapping database makes most pads one layout, and handles hot-plug). The D-pad, left stick,
shoulders and triggers ARE the two buttons, so every game plays with a pad unchanged; other pad
buttons reach `game.pad(name, event)` first (return true = handled); Back/Start = `game-back` (a
game -> the menu -> out). Pad play sends `game-active` so the arcade's timeout doesn't fire.
gamemode.py finds controllers in /proc/bus/input/devices (a js handler or gamepad buttons; USB and
Bluetooth alike, no udev or by-id), tells games (`arcade-pad`, `A.has_pad()`: hints in the pad's
words) and leaves `NEEDS_CONTROLLER` games out of the menu without one.

## First: proof-of-concept games

Simple arcade games playable with two buttons, to learn what Lua + mpv can carry on a Pi 4
(the museum players: 4 cores, 2 GB, mpv 0.37):

- `breakout.lua` - two buttons = left / right (hold).
- `snake.lua` - two buttons = turn left / turn right (as the snake sees it).
- `invasie.lua` - marching-formation shooter, own name and art: left / right, fires by itself
  (holds fire under its own shields).
- `water.lua` - ONDER WATER, the Waterlinie as a puzzle: sluices (left = next, right = open/close)
  to get the polders in front of the fort knee-deep before the enemy comes; the town stays dry.
- `schootsveld.lua` - SCHOOTSVELD: keep the fort's field of fire clear (Kringenwet 1853: in the
  first ring only wooden buildings). Left = next, right = demolish yes/no.
- `seinpost.lua` - SEINPOST: send words in Morse from the fort's lamp (left = short, right = long).
- Pinball (`pinball.lua` + `pinball_themes.lua`, one `flipper_<theme>.lua` each): the table full
  height in the middle, score / bonus / messages left, high scores (kept on disk) and the theme's
  rules right. Two buttons = the flippers; the ball launches by itself (a press: sooner).
  Themes: SPITSUUR (a motorway with live traffic, see below), WINTERWEER
  (snow, gusts of wind push the ball, black ice), KERSTFLIPPER (baubles, lights, the chimney:
  3x = multiball), DE KERSTDIEF (an own thief walks the table stealing presents; hit him).
  The layout is data: `games/tables/<theme>.json`, written by `tools/pinball_layout.py` (the
  tables are Python there, with helpers: mirror, spread, drop banks, lane rows, slings). Only
  the base is fixed (walls, arch, shooter lane, guides, the two flippers); a theme puts bumpers,
  posts, slings, drop banks, multi-hit targets, lanes, holes, teleports, spinners, ramps, zones
  (ice, drag, magnet, wind, sensor), movers, turntables, extra flippers, kickbacks and gates
  anywhere. `pinball_layout.py check` measures every gap (0-2 px closed, >= 36 px passes,
  anything between wedges the ball), the flippers' sweep, the drain gap, the launch path;
  `preview` draws it with the problems circled.
  Physics: a 6.5 degree table (a rolling ball: ~0.8 m/s2), rolling resistance, 1000 px = 1 m.
  Simulation: `script-message pinball-sim <balls>` plays balls with the (fallible) robot on its
  own clock (~35x real time) and logs hits per element, stuck balls, drains, ball life and the
  speed mix - that is how unreachable elements and endless loops are found.
  Art: `tools/pinball_art.py request|peek|fetch|build` - homeAI renders (spec in
  `games/art/pinball_art.json`), picked on the homeAI page, composed into one paused 1920x1080
  backdrop per theme (panels, playfield cut to the table, static element art baked in place);
  only moving things are overlay-add sprites.
  SPITSUUR is a motorway: 5.5 lanes (2 down on the left, 3 up on the right, a hard shoulder with
  roadworks), live traffic that keeps its distance and never crashes by itself (`T.tick`), the ball
  against turned boxes (`T.collide`, a hook in the engine's collide). A hit car spins off the road
  and may take others with it (chain); a car that comes to rest on the road straightens into a lane
  and drives on, one off the road is towed. The red car has a job: up the right carriageway on the
  lane lines, overtaking either side and shoving a car that blocks it out of the way, past the gantry
  and round the table's curved top (in sight), down the left one and under the viaduct, a round out
  of sight (2 s, the ball can't hit it there), back up on the right = a lap (RONDJE: 1000 + 250 per lap, up to
  2500). It can't be knocked off the road, only pushed around (see below).
  Four road-number lanes at the top carry a road's name (A12, N234, A4, ...; a shorter name leaves
  the outer lanes empty: `blank`, not drawn, counted as done); all rolled over = "<ROAD> VRIJ!", and
  another road comes up.
  The orange pickup drives the same round but behaves (lane centres, keeps its distance, never
  shoves). Hit it empty: the ball goes in its bed (held, carried, hidden under the viaduct), a new
  ball is launched, and it takes the ball to the pothole on the left carriageway (it changes into
  that lane when there's room). Hit it empty again while the pothole holds a ball: it loads this
  one and the pothole lets its ball go. Multiball without a limit. Hit full, it only gets bumped.
  No ball loose on the table: the pothole's (else the pickup's) ball comes back into play.
  The bus lane (the ramp) is no place for a ball: on it, the ball slows down (ride 430 px/s, not
  650+; the engine's `b.rv_min`), and a police car comes up behind it, lights flashing, on its tail
  all the way, keeping ~195 px back (drawn in `draw_fg`, over the ramp). Off the end: ONTSNAPT,
  +1000, and the police car drives on onto the road and hunts the nearest of the red car and the
  pickup (siren on, shoving traffic aside, gives up after 25 s). The red car caught: NAAR DE BAJES,
  hitched behind the police car and dragged off under the viaduct, back after 7 s without a lap.
  The pickup caught: a 2 s check, then it may go on, honking (DOOR! TOET TOET!). Now and then one
  of the cars in the traffic is a police car (never two at once); the red car touching it gets
  a fine (BEKEURING, -1000, never below 0), and that police car puts its lights on.
  Balls on the table are drawn under the ramp, a ball riding it over it.
  Below the viaduct (2026-12-12): the special vehicles (red car, pickup, police) no longer vanish
  under it. They drive round the bottom in sight: down the far left outside the sling, under the
  guide rail, along the bottom edge under the flippers, up the far right, back into an up lane
  (drawn in the engine's new `T.draw_under` hook, under the rails and slings). Under the drain
  (y > 1000) a vehicle saves the ball: a hard kick back up and a lifebuoy burst, +250. Elsewhere
  below the viaduct the ball just bounces off them. Two parking bays in the dead corners under the
  guide rails (P sign): left = the red car's (30 % of its rounds) and its jail, right = the pickup's
  (35 %, empty only) and the police's (50 %). The police car tows a caught red car down to the
  jail's turn-off; the red car drives into the left bay, bars come down for 8 s, then it drives on
  (no lap for that round). After a check, or giving up, the police car goes round the bottom
  (maybe parking) and then up the road and away under the gantry.
  The red car: hit from behind = green wave (all
  traffic x1.9, points x2, 8 s), head-on = jam (traffic x0.12, km grow), from the side it slides,
  and shoving a car off the road = BUMP BONUS. Matrix signs on the gantry: red cross over a lane
  with a wreck, 50 in a jam, green arrows in a green wave. The playfield is drawn to the exact
  lanes by `tools/pinball_road.py` (not homeAI). Test/demo: `script-message pinball-test
  wave|jam|bump|pickup|cop|ramp|patrol|arrest|park|rescue`, or keys g / j / x / p / c / r / k / a / v / d
  (not b: that is both buttons; patrol = the police car off the ramp now, arrest = one that only
  wants the red car, park = red car and pickup into their bays, rescue = a ball dropped on the red car
  under the drain).
  Sound: `A.sound(name)` plays `games/sfx/<name>.wav` (paplay, else aplay) - only for a person
  playing, never in attract mode (`script-message pinball-sound on` for a demo). The effects are
  synthesised by `tools/make_sfx.py` (boost, jam, crash, honk, bonus).
- `chess.lua` - SCHAAK (user's design, 2026-12-12): chess against the computer (Stockfish; on
  screen only "de computer", the engine credited in small print bottom right). **Optional**: only
  listed when the player finds stockfish (catalog `needs`; `apt install stockfish`, ~1 MB plus its
  network file; Debian 12: 15.1, Ubuntu 24.04: 16). The engine does every rule: legal moves
  (`go perft 1`), the position (`d`: FEN, check, key), its own move (`UCI_LimitStrength`), and
  your five best moves (MultiPV 5, shuffled: always taking the first plays a mediocre game).
  Each turn is a short subprocess (Threads 1, Hash 16 MB), nothing keeps running. Two buttons:
  right runs through the five twice, then through every legal move (left the same backwards); a
  long press or both together plays the move shown; both held ~1 s = options: go on, offer a
  draw (taken when the computer isn't better, after move 15, or when it is lost), resign, start
  again, close. Mate, stalemate, threefold repetition, fifty moves and bare kings end it by
  themselves. Saved after every move per tag (`game:chess` on a tag: kioskgames/chess-<tag>.json;
  from the arcade menu: chess-arcade.json): walk away to think, come back later. Soft Elo per tag:
  starts at `chess-elo` (1650; shown only in the small print), +50 when you win, -50 when you lose (1350..2850). The pieces: the Cburnett set (Wikimedia Commons, BSD licence) traced to vector
  layers by `tools/trace_pieces.py` into `games/chess_pieces.lua` (no chess font needed; ~2000
  points for the 12). Moves are animated: yours slides (0.4 s), the computer's blinks its squares,
  slides and pulses a dot (~2 s); a knight swings round the corner of its L, castling moves the
  rook along. Colours swap
  each game. The arcade waits 5 min for a press here (TIMEOUT_S), both held 8 s leaves.
- `retroscoop.lua` - RETROSCOOP, the story game: hack the kiosk, reach satellite KWARTEL-1 (via
  Dwingeloo), find an alien probe behind the Moon (primes), take its quantum line to planet Ooglo
  354 light years away and look through their telescope at the Earth as it was today minus 354
  years (2026: 1672, the Waterlinie). Nobody playing: a trailer. Playing: two-button choices that
  never fail (a poor choice gets a remark and the story works round it). The lesson: a world
  354 light years away sees the Earth of 354 years ago - right now (the quantum line is the
  sci-fi that lets us look over Ziezo's shoulder). Also the Wow! signal, the 1672 coast
  (Zuiderzee, no Flevoland), an almanac per month of 1672-1674 (to check with the museum).
  Globe from Natural Earth (`tools/retroscoop_world.py` -> `retroscoop_world.lua`); paintings
  from homeAI (`ART_SPEC=games/art/retroscoop_art.json tools/pinball_art.py request|fetch`),
  loaded as the paused file and zoomed by mpv; vector stand-ins without them.
  Pick your own time: `retroscoop_content.json` lists what there is to see, tagged by year (Romans,
  Dorestad, the 1421 flood, the Eighty Years' War, the new Waterlinie, 1953, the Moon race). The game
  finds the real star that sees it now (HYG catalogue, `tools/retroscoop_stars.py` ->
  `retroscoop_stars.lua`: named stars visible from Holland, with distance, colour, constellation) and
  the player walks the star map nearer/further - each star shows its name, distance and the year it
  sees. Add an item to the JSON and it is in the game. Test: `script-message retroscoop-test RRRRL 1`.
- `polderprix.lua` - POLDERPRIX: a pseudo-3D race over the Waterlinie dikes. Left / right steer,
  both = brake (both held 6 s, not 3, goes back to the menu: `HOLD_BACK_S` in gamemode.py).
  Time runs down, a checkpoint gives 22 s; tractors, cyclists, cars and a bus to pass.
  Road parts in one ASS event per colour (no overlap: each segment cut at the hill in front),
  sprites scaled in Lua into colour buckets, cut off below the hill in Lua, and dropped when off
  screen or so near they would be thousands of px (that one thing cost 60-850 ms a frame on a real
  display; headless it hides). borg display: ~4 ms draw, 60 fps. `script-message polderprix-skip
  sky|road|grass|sprites` leaves a layer out, to measure.
- `waaier.lua` - WAAIER: a crosswind stage in the POLDERPRIX chase view. Short press = try to move
  over (a bike's width), hold = power (left less, right more; start 75% FTP). Apparent wind (wind +
  own speed), shelter downwind behind a rider (diagonal in a crosswind; drawn as shadows on the road),
  an 8 m road the echelon has to fit on, an energy reserve (W') above FTP; 4 teams of 5 that follow
  wheels, take turns, attack in crosswinds, sprint. The true wind is fixed: the ROAD turns between
  sections, so it bends there and the horizon slides. Riders are drawn in overlap layers (colour
  buckets per layer, layers far to near): correct occlusion at ~25 events instead of ~75.
- `polderdraw.lua` - the scenery sprites, colour-bucketed sprite drawing and horizon both polder games share.
- `arcade.lua` - what they share: the screen, the two buttons, the meter, errors caught.

Each plays itself when nobody touches it (attract mode, "DRUK OP EEN KNOP"); any button
starts a game, and 45 s without a press hands it back to the robot.

Run one (any machine with mpv):

    mpv --idle=yes --force-window=yes --no-osc --script=games/breakout.lua

Keys: LEFT / RIGHT (the two buttons; also `a` / `l`), `F` = frame-time meter.
Breakout only: `S` = stress test (adds 50 balls each press, `Shift+S` clears them).

## Apps: another program on the screen (appmode.py, 2026-12-12)

Some things are better built outside mpv: GPU drawing, real 2.5D, custom apps. LÖVE is the likely
first one. These apps get **their own demos**: no code is shared with the mpv games, though borrowing
from them to start is fine. What matters is the **handover**: zero uncertainty, a working screen at
every moment.

- **Optional.** An app is a catalogue entry with an `app` block. It's only offered when its program is
  installed, as with chess and stockfish, and only by its own tag (`game:<name>`). It's not in the
  arcade menu. A player without the program behaves exactly as before.
- **mpv never leaves.** It stays full-screen underneath, paused on the idle backdrop. When the app's
  window goes, for any reason, the screen is already there.
- **The player keeps everything it owns:** tag readers, buttons, schedules, the admin tag, the room
  link. The app gets the buttons over a local socket, and nothing else. A tag while the app is open
  is handled as always (another game, the admin screen, the film), and the app is stopped.
- **The player supervises.** The app runs in its own process group. It's stopped when it says
  `done`, exits, sends no `hello` within 10 s, misses its heartbeat for 3 s, passes its `max_s`
  (never more than 30 min), or the player leaves it (both buttons held, nobody playing, a tag).
  Stopping means a `stop` message, then SIGTERM to the group after 0.8 s, then SIGKILL after 1.5 s.
  This runs in the background, so the film never waits.
- **If the player dies, the app goes too.** It gets a parent-death signal, and the contract says the
  app quits when its socket closes. A restarted player also kills whatever its pidfile
  (`/tmp/kioskplayer-app.pid`) names.
- **The protocol** is JSON, one object a line, over 127.0.0.1, with the port and token in
  `KIOSK_APP_PORT`/`KIOSK_APP_TOKEN`:
  - app to player: `hello` (with the token, first), `alive` (at least every 3 s; 0.5-1 s is good),
    `active` (resets the idle timeout), `result` (logged), `done`;
  - player to app: `button` (`side` left|right, `down`), `stop`.
- **Protocol `none`** is for a program that can't speak it. Only the process is watched, with `max_s`.
  Buttons don't reach it; both buttons held, the idle timeout or a tag end it.
- **Example:** `games/apps/lovetest` is a LÖVE app of about 60 lines that speaks the protocol.
- **Tests:** `tools/test_appmode.py` runs real processes against `tools/fakeapp.py`, misbehaving every
  way it can: exits, silence, a wrong token, hangs (SIGSTOP), ignoring SIGTERM, grandchildren, the
  maximum time, the player killed -9, a leftover from a dead player. All pass.
- **Still to prove on real screens:** window stacking (the app on top of mpv; openbox and X11 first,
  then labwc, which loses full-screen on a display power cycle) and the black moment at the switch.
  Rule: a working screen within 3 s, every time.

## Ideas, not built yet

### LEGPUZZEL: a cooperative jigsaw (user, 2026-12-11), parked: multiplayer/stage needs coordination

- One engine, many images (any picture becomes a puzzle: Waterlinie paintings, museum photos,
  homeAI art). Piece count per puzzle; 1000 is the top end but plausible on 1080p (40 x 25 pieces
  of ~40 px), smaller ones (100-300) for a quick go.
- Simple interface: pick up any piece, put it anywhere. The middle of the screen is the puzzle;
  the borders all round are the work area where loose pieces lie and people sort them. A piece
  laid in the middle at its right place (near enough) snaps in and stays there.
- The point is co-op: several people on the same puzzle at once. That is the open part (several
  controllers on one screen, and/or several screens on one puzzle as a "stage" - shared state
  between players, who holds which piece). Decide that before building.
- Technical question first: mpv's overlay can't draw pictures in vector shapes, and bitmap overlays
  are few and costly (Findings). Likely route: compose the picture of the puzzle in Python and hand
  mpv one full-screen bitmap, redrawn only when a piece moves; the moving piece and cursors as
  overlays on top.

### HACKERSPOOR: the junior hacker's trail through the museum (user, 2026-12-11)

The young-hacker story above, spread over the building, with RETROSCOOP as the endgame.

- A junior gets a tag (a hacker tag, or the visitor wristband they already have) and is
  "allowed" to hack our system. At a terminal the tag starts a short hack (a mini-game or a
  prefab animation); the result points them to another terminal, either random or a specific
  one, where the next step waits. The last step unlocks RETROSCOOP.
- This is the full-museum tag hunt in game form. Its limits stay: progress per tag lives on
  the server (track's tag registry), not on a player, so any terminal knows where this tag is;
  a station that can only play video (BrightSign) gets a step of the "play this clip for this
  tag" kind; and only Pis with a reader can be a hacking terminal.
- Open: the steps (which mini-games, how many terminals to a round), how a terminal names the
  next one (its number, a symbol on the case, a place in the museum), what happens offline,
  and whether two juniors on one trail meet (co-op, as with the jigsaw).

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

Measured in the games (borg): Breakout ~110 objects, Snake ~50, INVASIE ~360 (55 aliens as
pixel art + 4 crumbling shields): all 60 fps, under 1 ms per frame in Lua. INVASIE draws each
alien row as one cached path moved with `\pos`, so the marching costs nothing.

### What mpv can do for a game (games/probe.sh, borg, 2026-12-07)

Frames that really reach the screen (x11grab at 60 fps, unique frames counted):

| situation | on screen | mpv CPU |
|--|--|--|
| ASS game at 60 Hz, `--idle` (no file) | 60 fps | 4 % |
| ASS game over a still / stream, **paused** | 60 fps | 5 % |
| ASS game over a 5 fps stream, playing | ~41 fps | 4 % |
| ASS game over a **playing video** (25 fps) | **25 fps** | 11 % |
| 20 bitmap sprites (overlay-add) at 60 Hz, paused | 60 fps | 21 % |
| 60 bitmap sprites at 60 Hz, paused | 60 fps | ~100 % |

- **A game needs the video paused, or nothing loaded.** While a video plays, mpv repaints
  the overlay only when the video has a new frame. A paused frame or a still makes a fine backdrop.
- **Shapes and text: ASS.** Vector shapes, any font size, outlines, alpha. Hundreds of objects are
  cheap if each colour is one event. Pixel-art (invaders) can be drawn as ASS squares.
- **Bitmaps: `overlay-add`.** At most 63 ids. Each update repaints the whole screen and costs CPU
  (60 sprites at 60 Hz = one core), and the image must be a raw BGRA file (themes.py makes those).
  Fine for a few big sprites (a ship, a logo, a photo); not for a swarm.
- **Input:** key bindings with `complex = true` give down / up / repeat: hold-to-move works.
  The GPIO buttons and the tag reader can reach the game as key presses (`keydown`/`keyup`
  over IPC) or as script-messages.
- **Sound:** no mixer in Lua. A subprocess per effect (`paplay` / `aplay` / `mpv --no-video`) is
  non-blocking (spawn < 0.1 ms in Lua), fine for blips. The video's own audio track = music.
  Unknown yet: do the museum players have their audio on?
- **Network:** Lua has no sockets, but `mp.command_native_async` + `curl` fetches JSON without
  blocking (local server: 50 ms), and `utils.parse_json` reads it. mpv plays http(s) video and
  images straight from a URL.
- **Files:** `io.open` + `utils.format_json` work (high scores). Careful: `format_json` refuses
  some tables (returned nil on a bare array of tables here), always check its result.
- **Robustness:** one Lua error kills the whole script (the game stops, mpv plays on).
  Handlers should be wrapped in `pcall` and the player should notice a dead game.
- **Hand-over:** the player can load a game at run time (`load-script` over IPC) and talk to it
  with `script-message`; what the game sends with `mp.commandv("script-message", ...)` arrives at
  the player's IPC connection as a `client-message` event. Tested both ways.

### In the player: the arcade (gamemode.py, menu.lua)

A staff tag switches a screen into an arcade (STAFF_TAGS.md):

    "admin_tags": {"0008215582": "arcade:toggle"}   the arcade menu; the tag again: back to normal
    "admin_tags": {"0008215583": "game:snake"}      straight to that game

The menu (`games/menu.lua`) lists `games` (those with a file): left / right scroll, both
buttons together = start (A.menu_buttons), with the chosen game's miniature beside the list
(`games/thumbs/<game>.jpg`, 640x360, made by `tools/shoot_thumbs.py` on a desktop box: each game
a few seconds into its attract mode; gamemode.py turns them into raw BGRA at the screen's pixel
size once, in /tmp, and menu.lua shows one as a bitmap overlay); the last line, STOPPEN, goes back. It gets the list as script-opts
(`arcade-games=a+b+c`, `arcade-pick=<played last>`), set before it loads, and answers
`script-message game-pick <name>` ("" = stop). In the arcade the video stops, the backdrop is paused
(60 fps), themes are hidden, and the two GPIO buttons go to the game as
`script-message arcade-button left|right down|up` (`games_keys`: subtitle = LEFT, play = RIGHT;
not mpv's keydown/keyup: mpv lets one emulated key be down at a time, so both together never
arrived). Back to normal: the tag again, STOPPEN,
`games_timeout_s` (90) without a press, both buttons held 3 s in the menu (in a game: back to the
menu), or **any visitor's tag** (the screen is theirs; their language is then chosen). The tag
again and STOPPEN start the film at once: on from where it was if the arcade opened over it
(`loadfile ... start=`), else from the start; the time-out goes back to what was there (the film
where it was, or the idle screen).

The end of a played game (not the robot's): the game calls `A.game_over(again)` and arcade.lua
puts its end screen over the last picture (the game plays on 1.2 s, then stands still): green
(left) = `again()`, red (right) = back to the menu (`game-back`). A press counts only when it
starts after those 1.2 s (the last flipper press mustn't choose); both together = nothing; no
choice in 20 s = `game.reset()`, the robot plays.

The games a player knows: `games/catalog.json` (name, title, line, colour, kind; the menu and
the admin screen read it). `kind: "arcade"` = in the arcade menu; anything else (a later puzzle)
only by a tag of its own, `game:<name>`. A game started by its own tag is solo (`arcade-solo=1`):
no menu around it, so red on its end screen, Back and both buttons held 3 s stop it, and the
same tag again stops it; another game's tag switches.

Sound: off when the arcade opens (`gamemode.begin()` sets the script-opt `arcade-sound=off`); the
menu's GELUID line switches it (every script reads the option live, `A.sound`). The admin screen
beeps regardless (`A.always_sound`).
The game says `game-started` and `game-result {...}` (logged now; later: per tag to a server).
Tests: `python3 tools/test_gamemode.py` (no mpv); `python3 tools/e2e_games.py <repo> <empty dir>`
(real mpv, no display needed).

### The admin screen (admin.lua)

The same pattern for staff: `admin:toggle` opens `games/admin.lua`; the player sends each tag
read as `script-message admin-card <json>`, the screen answers `admin-set <json>` (pending until a
staff tag approves it, see STAFF_TAGS.md), and gets the player's state as `admin-info <json>`
(asked with `admin-hello`): the video, the volume, themes. Buttons as in the menu.

### 'Cloud' / personalised content: what it would take

The Python player stays in charge; the game only draws and reads buttons.

1. **A new screen use, switched by a tag.** Admin tags already run actions (`App.do_action`:
   themes, arcade, game, power). Add e.g. `games` / `play:<name>` / `show:<url>`. The player pauses its
   video, `load-script`s the game and sends `game-start {tag, game, settings}`. On `game-over`,
   or after a time-out, it unloads the game and goes back to its own loop.
2. **Per tag, from the server.** The tag registry (`tag_registry_url`, already live) answers
   per tag. It can also say what the tag *does*: a language (today), a game, a puzzle step, a
   video URL. The puzzle idea is then: tag → registry → "play this clip / open this game".
3. **Content cache.** Fetch JSON and media in Python, keep a local copy and play from disk.
   Then a slow or missing network doesn't stall a game or a screen in the museum.
4. **Results back.** Game → `script-message game-result {...}` → player → server (score, puzzle
   step solved, per tag). Only tag ids, no names on the server unless the museum wants it.
5. **Buttons:** the player passes GPIO presses on as `keydown` / `keyup` while a game runs,
   instead of short / long.
