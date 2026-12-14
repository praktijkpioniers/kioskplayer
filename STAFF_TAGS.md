# Staff (admin) tags

A staff tag does a config action when shown to a player's tag reader, instead of choosing a language.
They are a batch of their own (ordered separately, so they can't be confused with the museum's visitor
wristbands). René, 2026-12-03, after the demo.

## Where a tag's action comes from

**Track first** (René 2026-12-13: staff tags are system-wide, and harmless enough: they change the
video and some settings, never reach the system).

1. **The tag registry** (track, `GET /api/tags/<id>`): every tag is looked up there first. A staff tag
   crafted at the language phone's staff menu comes back as `{"tag": .., "action": "themes:toggle",
   "fixed": true}`, a visitor's as `{"lang": ..}`. Every player then knows it with no config change,
   and the registry may give **any** action (no allow-list since 2026-12-13). (The player reads
   `action`; track's side and the phone's staff menu are to do.)
2. **The player's own config** (`config.json`, `admin_tags` / `rfid_tags`): used when track answers
   404 (doesn't know the tag) or can't be reached (`tag_registry_timeout_s`, 2 s), so a screen keeps
   working when track or the Wi-Fi is down:

       "admin_tags": {"0004123456": "themes:toggle", "0004123457": "themes:off", "0004123458": "themes:on"}

   Ids are compared the way the registry stores them (an EM4100's lower 32 bits as 10 digits; leading
   zeros, Wiegand-26 and hex readers all map to it).

The look-up runs in a thread, so the main loop never waits; a tag acts when track answers, or after
the time-out with the local coupling. Without `tag_registry_url` only the local config counts.

An admin tag wins over a language, isn't sent round as an `rfid/scan` with a language, and is noted
on the web page's tag list as `admin <action>`.

## Actions (`<area>:<verb>`)

| action | what it does |
|---|---|
| `themes:on` / `off` / `toggle` | seasonal theming (off also ends a forced preview, `themes_force`); shared with the room |
| `arcade:on` / `off` / `toggle` | the arcade menu (`games` = `arcade:toggle`): left / right scroll, both buttons together = start |
| `game:<name>` | that game alone, at once (any game in `games/catalog.json` with a file, also ones not in the arcade menu, e.g. a later puzzle); the same tag again: stop. No menu around it: its end screen says STOPPEN, and Back / both buttons held 3 s stop it too |
| `admin:toggle` | the admin screen (below) |
| `power:on` / `off` / `toggle` | the screen off: video and arcade stopped, blanked (in hardware when `blank_mode` can), buttons and visitors' tags ignored, kept in config.json (`power_on`) over a restart |
| `button:red` / `green` / `ok` | a tag as a button, for players without buttons (2026-12-13): a short press of the green (play, left) button, the red (subtitle, right) one, or both together (`ok`, also `button:enter` / `button:confirm`: a menu's choose). Works everywhere a button does: the film, the arcade, the admin screen. Short presses only: a tag lying on the reader acts once, so "hold" (both held 3 s) needs the real buttons or the staff tag |

Theming is saved in config.json and, with `themes_scope: room`, shared with the room the way the web
page's theme settings are: one scan switches every screen in the room. The screen says
"Seizoensthema: aan/uit" for 2.5 s (not while it is off). An unknown action is logged
(`ADMIN ... unknown action`) and does nothing. While the screen is off only staff tags work
(`power`, `themes`); an arcade tag is ignored.

The arcade: the staff tag opens a menu of the games (`games` in config.json, those with a .lua
file). Back to the player: the tag again, the menu's last line STOPPEN, `games_timeout_s` (90)
without a press, both buttons held 3 s in the menu (in a game: back to the menu), or any visitor's
tag. The arcade is only reachable with a staff tag (or the control port below). The tag again and
STOPPEN start the film at once, on from where it was; the time-out goes back to what was there.

## A keyboard as the buttons (`keyboard_buttons`)

Any keyboard that isn't a tag reader stands in for the two buttons: `KEY_LEFT` / `KEY_G` = play
(green, left), `KEY_RIGHT` / `KEY_R` = subtitle (red, right; swapped 2026-12-14 to match the
museum's buttons), and `KEY_DOWN` / `KEY_B` = **both at once** (a
menu's choose, chess: held = its options). Over remote desktop (RustDesk) two held keys don't
arrive together, hence the one key. A config.json from before "both" gets its keys added, unless
it already uses them. In a desktop mpv window (games run with `--script`) arcade.lua binds the
same: LEFT / a, RIGHT / l, DOWN / b.

## The admin screen (`admin:toggle`)

A staff tag with `admin:toggle` opens it (the registry's or this player's own). Drawn by mpv
(`games/admin.lua`); the player feeds it. With only a tag reader: the admin tag opens it, the
`button:red` / `green` tags scroll, `button:ok` chooses, the admin tag again approves.

- Hold any tag to the reader: its card shows the id, what this screen couples it to (a language
  or a staff function; for what the tag *does*, the registry goes first), what the registry says (looked up,
  "niet bekend", "niet bereikbaar"), and when it was last seen. A visitor's tag here only shows.
- Couple it: a language (nl, en, de, fr and the languages this screen has), a staff function
  (themes, arcade, power, admin, or "Eén spel ..." = one game: `game:<name>`, the list from
  `games/catalog.json`, every kind, those this player has), or nothing. A language and a function exclude each other.
- **The rule: every change waits for the OK, a staff tag shown again** (`admin:*`; a fresh read, not the same tag still lying on the reader; within
  60 s). A screen left open only shows things. Reading another tag drops the choice.
  The player's own settings go through the same pending -> approve -> apply: the volume (new
  setting `volume`, 0-100) and which video plays. Themes on/off, the arcade and screen off are
  done at once from its menu, as their staff tags would.
- Layout (2026-12-12, René): top half = what plays now (the video, the volume, seasonal themes)
  on the left and a menu to change it on the right (Volume, Video kiezen, Seizoensthema,
  Arcade openen, Scherm uit, Sluiten); bottom half = "Tags instellen: houd een tag voor de lezer"
  - a tag held to the reader shows its card and its choices there (optional).
- Buttons: left / right scroll, both together = choose (on letting go); while a choice waits for
  the staff tag, both = cancel. The bar at the bottom says so. It closes by itself after
  `games_timeout_s` (90) without a button or a tag, with a staff tag when nothing is pending,
  Sluiten, or both buttons held 3 s.
- Changes are saved in config.json only (`rfid_tags` / `admin_tags`); writing to the registry
  waits for track's write side (above). An `admin:*` or `button:*` tag itself can't be inspected there (it
  is the OK key / a button); edit those on the web page.

## One entry for all sources (and later Home Assistant)

A tag, the web page and anything else go through the same `App.do_action()`:

- **control port**: `action <a>` as a UDP line to 127.0.0.1:9999 (what webcontrol uses).
- **webcontrol API** (the web page's login, basic auth):
  `POST /api/action` with `{"action": "power:toggle"}` (or `action=...` as a form) -> 202;
  `GET /api/state` -> `{"power": "on", "themes": "on", "arcade": "off", "game": "", "state": "IDLE", "ts": ...}`.
  The player writes that state to `rfid_state_dir/player_state.json` on every change.
  That pair is what a Home Assistant RESTful switch needs (`resource` /api/state, `body_on`
  `{"action":"power:on"}`, `is_on_template` on `power`), so the player needs nothing new for HA.
  Until then track can call the same API.

## Later (ideas, not built)

`bug:report` (tell the admins which screen was tagged: through track now, HA later), reboot,
subtitles on/off/default, start/stop behaviour (`rfid_mode`), the default language, a theme
preview (`themes_force`) for a day. A new action: `App.ADMIN_AREAS`, a branch in `App.do_action`, `ACTION_RE` in webcontrol.py, a test in
`tools/test_admin_tags.py`.

## Agreed with museumphone (2026-12-03), parked until René picks it up again

- Registry record: {"v","node","ts","src":"staff","tag","action","fixed":true,"at"}. action and lang are exclusive (both: 422).
  Removal = the unfix path ({"tag","fixed":false}); after it track answers 404.
- Allow-list on track and in the player. Registry-crafted tags only get harmless actions (themes, subtitles):
  EM 125 kHz tags clone trivially, so disruptive ones (screen off, reboot) stay in the player's offline admin_tags.
- Debounce (2026-12-09, made short 2026-12-12 after René's test: 5-10 s felt broken): a staff tag shown again counts
  after `admin_debounce_s` (1 s). A reader that re-sends a lying tag does so machine-regularly; three equal gaps
  (within 5 %, 0.3-5 s) from ANY tag teach the player that reader's interval (`rfid_state_dir/reader_timing.json`),
  after which reads within 1.5x of it are the tag still lying there: it acts once, never flips back. Below that,
  tagreader drops the same tag within 1.5 s (readers that stream a tag continuously).
- Built 2026-12-10: the player refused a registry action outside `REGISTRY_SAFE` (themes, arcade, game).
  **Dropped 2026-12-13 (René):** staff tags are system-wide; cloning one needs the actual tag (or a guess), and
  they can't reach the system. The registry now goes first and may give any action.
- Phone: staff menu key -> 2-digit action code (table in the phone's config) -> scan the tag; a staff tag scanned
  at the phone only says "staff tag". Local copy in fixed.json.
