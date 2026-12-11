# Coordination between players: a design (draft, 2026-12-11)

How players, staff tools and games talk to each other beyond one screen. Written for three
example scenarios; nothing here is built yet. Decisions for René are at the end.

## The scenarios and what they need

| scenario | what moves | how fast | must survive |
|---|---|---|---|
| **Administration** (staff tags, web page, HA): power, themes, arcade, "bug report", is a player alive | commands to one player, a room or all; each player's state | seconds | a player reboot; the network being down (local tags keep working) |
| **LEGPUZZEL stage**: several screens/controllers on one jigsaw | piece grabbed/moved/placed, cursors | 10-20 Hz per player, < 100 ms | a player leaving mid-game; two people grabbing one piece |
| **HACKERSPOOR**: a junior's tag hacks terminal after terminal | per tag: which step, which terminal next; which terminals are on line and can host a step | seconds | reboots, days, the server restarting; a terminal being off |

Three different kinds of traffic hide in there:

1. **Records**: what a tag is and how far it got. Durable, queried by id, kept for days.
2. **Presence, state and commands**: who is on line, what they show, "do this". Live, small,
   latest value matters, nobody needs history.
3. **Sessions**: a game shared by several screens for a few minutes. Fast, ordered, one referee.

No single tool is right for all three. The proposal gives each its own.

## Proposal

### 1. Records stay with a server and an HTTP API (as now)

Track's tag registry already answers "what is this tag" on every scan. Per-tag game progress is a
record of the same kind. It does not belong on a message bus (MQTT keeps only the last message
per topic, and nobody can query it) and not on the players (they reboot, and the next terminal
must know).

Game logic (which step, which terminal next) should not live in track either: track is the tag
registry and administration. A small separate service, the **spelleider** (game master): Python,
SQLite, on the broker's host. It knows the tag only by its registry id.

### 2. Presence, state and commands: one MQTT broker on site

A plain Mosquitto. This is what MQTT is made for, and it gives things we would otherwise build:

- **Presence for free**: each player connects with a last will (`kiosk/<node>/online` = `false`,
  retained). The broker publishes it the moment a player drops off. "Which terminals are on
  line" is one subscription, for the spelleider, for HA and for a staff page.
- **Retained state**: a newly started listener gets every player's current state at once.
- **Across subnets and the tailnet**: UDP broadcast (the room bus now) stops at the subnet.
- **Home Assistant speaks it natively** (MQTT discovery): a player appears in HA as a device with
  switches (power, themes, arcade) and sensors, without HA-specific code in the player. That is
  the "basic administration" HA is for, and nothing more.
- **Access control per client**: a player may write only its own topics and the game sessions it
  is in; staff tools may command; HA may command power/themes only.

Commands are the action strings that already exist (`App.do_action`: `power:off`, `themes:on`,
`game:waaier`), so a tag, the web page, the UDP control port and MQTT stay one entry point.

### 3. Sessions: MQTT as the wire, one player as the referee

A shared jigsaw needs one authority, or two players will both "win" the same piece. MQTT has no
locks and the room bus's "newest write wins" is wrong for this. So:

- The screen that starts the puzzle is the **host** of the session. The others are guests.
- Guests send **intents** (`grab 417`, `move 417 x y`, `drop 417 x y`). The host decides, numbers
  each change and publishes the outcome (`417 held by B`, `417 placed`). Everyone draws what the
  host says.
- If the host goes away (last will), the guest with the lowest id takes over from the last
  published snapshot, which the host keeps retained (1000 pieces x position/state is ~20 KB).
- Cursors are fire-and-forget at 15 Hz (QoS 0); grab/drop are QoS 1.
- Pictures never go over the bus: every screen loads the same image file by name.

This works on one screen with several controllers too (the host is then the only member), so
the single-screen co-op version is the same code.

### The room bus stays, as the no-infrastructure fallback

`roombus.py` already has a transport layer, and PROTOCOL.md already names MQTT as a carrier. Add
an MQTT transport; with a broker configured the room's messages travel over it (and so cross
subnets); without one, UDP broadcast as now. Room language sharing and the ESP32 selector keep
working when the broker is down.

### HA is one client of the broker, not the broker (René, 2026-12-11)

The broker is plumbing; applications talk over it about anything (game sessions, the trail, room
state) without HA knowing or caring. HA is one client with a small, fixed job: administration -
power on/off, themes, the default video, alive or not. Its account may only see `kiosk/+/state`,
`kiosk/+/online`, `homeassistant/#` and write `kiosk/+/cmd` and `group/+/cmd` (the admin actions);
no new interaction ever needs an HA change.

**One broker, never two to keep in sync.** HA's MQTT integration talks to exactly one broker, so
two brokers would mean bridging topics between them - a moving part we don't want. So:

- If the museum's HA already runs the Mosquitto add-on (on an always-on box), that is the broker,
  and the kiosk accounts and ACLs are added to it. The add-on is its own container: restarting
  HA itself doesn't touch it; only an HA OS/add-on update restarts it, and then players simply
  reconnect (nothing essential waits on the broker, see Failure rules).
- If HA has no broker yet, we run one where it suits us and point HA's MQTT integration at it.
- A bridge only if HA's broker exists but can't be used (someone else's, locked down).

## The museum as it is (phidget docs, 2026-12-11; ~/waterlinie-migration/TRANSITION-PLAN.md)

- **Final root broker: role A**, an on-site always-on box with MQTT + HA + rules and a UPS
  (Jordey's, planned for January, nothing ordered). Until then there is no good root.
- **HA today is off site** (office network 192.168.178.0/24, container, 7 MQTT devices from the
  TRACK players, no automations): it and its broker hang on the WAN link. Not a root for games.
- **MP01, the museum NUC** (NUC7PJYHN2, J5005, 8 GB; 10.0.0.103 on the wired AV LAN 10.0.0.0/24),
  now Windows playing the WWI film; from Monday 2026-12-14 on a test SSD: Ubuntu, mpv kiosk,
  Tailscale, a writable /state, and a **test broker + HA test instance**. The interim root (or
  the AV LAN's edge). Caveat: it is in the opening-hours power group (hard cut ~17:00), so as a
  broker it needs an always-on or longer schedule.
- **waterlinie-monitor stays a monitor** (René): no broker on it; at most a read-only subscriber.
- **Network**: the kiosk players are on Wi-Fi subnets (192.168.231.x) and one on the office LAN
  172.16.44.0/22, not on the AV LAN: they need a route + firewall rule to the broker, or an edge
  broker on their side. Wi-Fi client isolation unknown.

So the tree, now and later:

```
now (test):   MP01 test broker  <- fons-lab / borg test players (over Tailscale), HA test instance
January:      role A broker (root)  <- bridge from an AV-LAN edge (MP01) if needed
                                    <- Wi-Fi players direct (route + rule) or via a Wi-Fi edge
```

**One namespace with the exhibit plan.** The migration plan already uses `wlm/<station>/scan`
`{tag, reader_serial, usb_port, ts}` and `wlm/<station>/cmd`. Kioskplayers join that tree rather
than starting their own: `wlm/<node>/scan` instead of a tag event under `kiosk/`, the same `cmd`,
plus `online`, `state`, `caps`, `event`; games under `wlm/game/<session>/...`, the trail under
`wlm/spel/...`. (The topic list below is to be renamed to that once agreed.)

Agreed with phidget docs (pending René): `game` and `spel` are reserved at the second level
(never node names; theirs are like `sbc-44`, `mp01`, `tel-23`); a scan keeps `usb_port` and
`reader_serial` (one SBC serves up to 4 readers, rules key on node + port); `online` (last will),
`state` and `caps` the same way for their wlm-agent.

**Open: one source for a visitor tag's language.** Today kioskplayers ask track's tag registry
(`tag_registry_url`), deFine keeps its own; the exhibit plan makes HA (or a registry behind it)
the lookup. Every exhibit must agree on a visitor's language, so there should be one lookup,
published retained or asked on request - agree the interface when it is built.

**Who decides what a scan does.** Three places, each with its own job:
1. the player itself: its own staff tags and languages (offline, always);
2. HA rules: exhibit automation, replacing deFine (scan at a station -> play that film);
3. the spelleider: games (the trail). HA never holds game logic.

## Topics

```
kiosk/<node>/online        retained, last will: true/false
kiosk/<node>/state         retained: {power, themes, arcade, game, lang, version, ts}
kiosk/<node>/caps          retained: {reader, buttons, controller, screen, place, symbol, games:[...]}
kiosk/<node>/cmd           an action string (+ args), as App.do_action takes it
kiosk/<node>/event         tag scans, game-started, game-result, bug:report
room/<room>/...            the room bus's messages (when carried over MQTT)
group/<name>/cmd           one command to several players (all, a floor, a room)
game/<session>/hello|intent|state|snapshot|cursor
spel/<node>/show           the spelleider asks a terminal to show something (a step, a clue)
homeassistant/...          discovery config, published by each player
```

## The scenarios walked through

**Staff turns a room's themes off from HA.** HA publishes `themes:off` on `group/room-1/cmd`.
Each player runs it as if the tag had been shown, and publishes its new `state`. Without the
broker: the staff tag still works on each player, the room bus still shares it in the room.

**Bug report tag.** The player publishes `kiosk/fons-vii/event` `{bug:report, tag}`. HA (or the
spelleider, or a mail bridge) is subscribed and notifies the admins with the player and the time.

**LEGPUZZEL on three screens.** Screen A opens puzzle "linie1672" with 300 pieces: it publishes
`game/<id>/hello`. B and C see it (a "join" line in their menu). A deals the pieces and publishes
the snapshot; B and C load the same picture. B grabs piece 17: intent to A; A answers "17 held
by B"; C's grab of 17 a moment later is refused. A leaves: B takes over from the snapshot.

**HACKERSPOOR.** A junior scans a tag at terminal A.
1. A publishes the scan on `kiosk/A/event` (and keeps doing its own registry lookup).
2. The spelleider looks up the tag's progress (SQLite) and sends A `spel/A/show` `{step 2}`.
   A runs the step's hack mini-game.
3. The result comes back as `game-result` on `kiosk/A/event`. The spelleider records it and
   chooses the next terminal: one that is on line (`online`), can host the next step (`caps`:
   reader, the game) and isn't this one; random or fixed per step. A shows "go to <place>
   <symbol>".
4. At terminal B the same tag gets step 3. The last step unlocks RETROSCOOP.

A video-only station (BrightSign) can't read tags, but it can be a *clue* station: the answer a
step needs is in its film. Offline (broker or spelleider gone): A says the hackers' network is
down and offers a stand-alone hack game, so the junior still gets to play.

## Failure rules

- A player's own job (video, languages, its local staff tags) never waits on the broker, the
  spelleider or track. Those only add things.
- The player reconnects on its own with back-off; it publishes its state again on reconnect.
- The broker keeps no game logic; restarting it loses nothing but live sessions in progress.

## Security

- One broker account per player (password in config.json, like the registry token), per staff
  tool and for HA, with an ACL per account. No anonymous access.
- Inside the museum network only; TLS if it ever crosses the internet or the tailnet.
- Tags clone trivially (EM 125 kHz): a disruptive action (power, reboot) still only works from a
  player's own `admin_tags`, never because a message on the bus said "this tag is staff".

## What we leave out on purpose

- Not HA as the brain: it only gets switches and sensors.
- Not track as a game server: it stays the registry.
- Not a custom WebSocket server: that is a worse broker we would have to maintain.
- Not peer-to-peer UDP for sessions: it doesn't cross subnets, has no presence and no ordering.

## Decisions for René

1. **MQTT yes or no.** The proposal says yes, as the live layer for both administration and
   games; records stay HTTP.
2. **Where the broker runs on site**: an always-on box in the museum (not a player that visitors
   can switch off, not plexus or borg at home). One broker for everything: HA's Mosquitto add-on if
   it has one, otherwise ours with HA pointed at it.
3. **Progress records**: the spelleider's own SQLite (proposed) or track.
4. **Is the room bus replaced by MQTT later**, or does it stay as the fallback (proposed)?

## Build order (when we start)

1. Mosquitto on fons-lab's host for testing; the player publishes `online`/`state`/`caps` and
   takes `cmd`. HA discovery. (Small; useful on its own for administration.)
2. LEGPUZZEL single screen, then the host/guest session on two VMs.
3. The spelleider and a three-terminal HACKERSPOOR on fons-lab plus two simulated terminals.
