# Staff (admin) tags

A staff tag does a config action when shown to a player's tag reader, instead of choosing a language.
They are a batch of their own (ordered separately, so they can't be confused with the museum's visitor
wristbands). René, 2026-12-03, after the demo.

## Where a tag's action comes from

1. **The player's own config** (`config.json`, `admin_tags`): checked first and without the network,
   so it works when track or the Wi-Fi is down:

       "admin_tags": {"0004123456": "themes:toggle", "0004123457": "themes:off", "0004123458": "themes:on"}

   Ids are compared the way the registry stores them (an EM4100's lower 32 bits as 10 digits; leading
   zeros, Wiegand-26 and hex readers all map to it).
2. **The tag registry** (track, `GET /api/tags/<id>`): a staff tag crafted at the language phone's staff
   menu comes back as `{"tag": .., "action": "themes:toggle", "fixed": true}`. Every player then knows it
   with no config change. (The player reads `action`; track's side and the phone's staff menu are to do.)

An admin tag wins over a language, isn't sent round as an `rfid/scan` with a language, and is noted
on the web page's tag list as `admin <action>`.

## Actions (`<area>:<verb>`)

| action | what it does |
|---|---|
| `themes:on` | seasonal theming on |
| `themes:off` | seasonal theming off (also ends a forced preview, `themes_force`) |
| `themes:toggle` | on <-> off |

Theming is saved in config.json and, with `themes_scope: room`, shared with the room the way the web
page's theme settings are: one scan switches every screen in the room. The screen says
"Seizoensthema: aan/uit" for 2.5 s. An unknown action is logged (`ADMIN ... unknown action`) and does
nothing.

## Later (ideas, not built)

Screen off/on, reboot, subtitles on/off/default, start/stop behaviour (`rfid_mode`), the default
language, a theme preview (`themes_force`) for a day. New actions go in `App.ADMIN_ACTIONS` and
`App._admin_action`, with a test in `tools/test_admin_tags.py`.

## Agreed with museumphone (2026-12-03), parked until René picks it up again

- Registry record: {"v","node","ts","src":"staff","tag","action","fixed":true,"at"}. action and lang are exclusive (both: 422).
  Removal = the unfix path ({"tag","fixed":false}); after it track answers 404.
- Allow-list on track and in the player. Registry-crafted tags only get harmless actions (themes, subtitles):
  EM 125 kHz tags clone trivially, so disruptive ones (screen off, reboot) stay in the player's offline admin_tags.
- Debounce (done 2026-12-09): a band lying on the reader re-fires every ~3.5 s, so a staff tag is ignored on a reader
  until it has been away `admin_debounce_s` (10) seconds since its last read; it acts once, never flips back.
- Phone: staff menu key -> 2-digit action code (table in the phone's config) -> scan the tag; a staff tag scanned
  at the phone only says "staff tag". Local copy in fixed.json.
