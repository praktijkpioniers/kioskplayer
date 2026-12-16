#!/usr/bin/env python3
"""Staff (admin) tags: a scan does a config action instead of choosing a language.
    python3 tools/test_admin_tags.py      (no mpv, no network)"""
import json, tempfile, queue, sys, tempfile
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import kioskplayer as kp

tmp = Path(tempfile.mkdtemp())
kp.CONFIG_PATH = tmp / "config.json"
logs = []; kp.log = logs.append
shown, shared, configured, threads = [], [], [], []

class Ipc:
    def show_text(self, t, ms=0): shown.append(t)
class Renderer: ipc = Ipc()
class Themes:
    def configure(self, cfg): configured.append(cfg.get("themes_enabled"))
class Room:
    def set(self, key, value, src=""): shared.append((key, value["themes_enabled"], src))

def app(cfg, room=True):
    a = object.__new__(kp.App)
    a.cfg = dict(kp.DEFAULT_CONFIG, **cfg)
    a.renderer, a.themes = Renderer(), Themes()
    a.room = Room() if room else None
    a.room_bus = None
    a.state = "IDLE"
    a.rfid_tags = a._load_rfid_tags(a.cfg)
    a.admin_tags = a._load_admin_tags(a.cfg)
    a.rfid_state_dir = tmp
    a._tag_q = queue.Queue()
    a.chosen = []
    a._tag_action = lambda lang: a.chosen.append(lang)
    return a

fails = 0
def check(what, got, want):
    global fails
    ok = got == want; fails += not ok
    print(("ok  " if ok else "FAIL"), what, "" if ok else f"got {got!r} want {want!r}")

# debounce: off for the rapid scans below, tested on its own at the end
kp.DEFAULT_CONFIG = dict(kp.DEFAULT_CONFIG, admin_debounce_s=0)
TAGS = {"0000000101": "themes:toggle", "102": "themes:off", "0000000103": "Themes:On", "0000000104": "screen:fly"}
a = app({"admin_tags": TAGS, "rfid_tags": {"0000000101": "de"}, "themes_enabled": True,
         "tag_registry_url": "http://127.0.0.1:9/api/tags"})
reader = {"name": "test reader", "id": "1a86:dd01"}

def scan(x, tag, inf=None):
    """A read as the player does it: the registry look-up (a thread) comes back through _tag_q."""
    x._handle_tag(tag, dict(inf or reader))
    try:
        t, i = x._tag_q.get(timeout=5)
        x._handle_tag(t, i)
    except queue.Empty:
        pass

scan(a, "0000000101")
check("toggle: off", a.cfg["themes_enabled"], False)
check("saved in config.json", json.loads(kp.CONFIG_PATH.read_text())["themes_enabled"], False)
check("engine reconfigured", configured[-1], False)
check("shared with the room", shared[-1], ("themes", False, "admin-tag"))
check("said on screen", shown[-1], "Seizoensthema: uit")
check("an admin tag wins over a language", a.chosen, [])
scan(a, "101")                  # leading zeros don't matter
check("toggle again: on", (a.cfg["themes_enabled"], shown[-1]), (True, "Seizoensthema: aan"))
scan(a, "0000000102")           # config key without zeros
check("off tag", a.cfg["themes_enabled"], False)
scan(a, "0000000102")
check("off tag twice: stays off", a.cfg["themes_enabled"], False)
scan(a, "0000000103")
check("on tag (case-insensitive action)", a.cfg["themes_enabled"], True)
a.cfg["themes_force"] = "sinterklaas"
scan(a, "0000000102")
check("off clears a forced preview", (a.cfg["themes_enabled"], a.cfg["themes_force"]), (False, ""))
n = len(shown)
scan(a, "0000000104")
check("unknown action: nothing changes", (a.cfg["themes_enabled"], len(shown)), (False, n))
check("unknown action logged", any("unknown action" in l for l in logs), True)
scan(a, "12523582")             # Wiegand-26 typing of 0008215582: not an admin tag
check("hex/wiegand readers map to the same id", a._load_admin_tags({"admin_tags": {"0008215582": "themes:on"}}),
      {"0008215582": "themes:on"})
seen = json.loads((tmp / "rfid_seen.json").read_text())
check("noted for the web page", [s["lang"] for s in seen if s["tag"] == "0000000102"], ["admin themes:off"])

# a staff tag made at the phone: the registry answers {"action": ...}
b = app({"themes_enabled": True})
b._handle_tag("0000000200", dict(reader, _registry={"lang": "", "fallback": "", "action": "themes:toggle"}))
check("registry action", b.cfg["themes_enabled"], False)
b._handle_tag("0000000201", dict(reader, _registry={"lang": "en", "fallback": ""}))
check("registry language still works", b.chosen, ["en"])

# track first: its answer beats this player's own config; local only for a 404 or no answer
r = app({"admin_tags": {"0000000210": "themes:toggle"}, "rfid_tags": {"0000000211": "de"},
         "themes_enabled": True, "tag_registry_url": "http://127.0.0.1:9/api/tags"})
r._handle_tag("0000000210", dict(reader))
check("a tag first goes to the registry", (r.cfg["themes_enabled"], r._tag_q.get(timeout=5)[0]), (True, "0000000210"))
r._handle_tag("0000000210", dict(reader, _registry={"lang": "en", "fallback": "", "status": "ok"}))
check("registry language beats a local admin tag", (r.cfg["themes_enabled"], r.chosen), (True, ["en"]))
r._handle_tag("0000000211", dict(reader, _registry={"lang": "", "fallback": "", "action": "themes:off", "status": "ok"}))
check("registry action beats a local language", (r.cfg["themes_enabled"], r.chosen), (False, ["en"]))
r._handle_tag("0000000210", dict(reader, _registry={"lang": "", "fallback": "", "status": "unknown"}))
check("registry 404: the local admin tag", r.cfg["themes_enabled"], True)
r._handle_tag("0000000211", dict(reader, _registry={"lang": "", "fallback": "", "status": "error"}))
check("track unreachable: the local language", r.chosen, ["en", "de"])

# a screen on its own (fons-xi): no room
c = app({"admin_tags": {"0000000101": "themes:toggle"}, "themes_enabled": True, "themes_scope": "screen"})
k = len(shared)
c._handle_tag("0000000101", dict(reader))
check("alone: off, nothing shared", (c.cfg["themes_enabled"], len(shared)), (False, k))


# debounce: a tag left on the reader re-fires every ~3.5 s; it must act once, not flip back
clock = [1000.0]; kp.time.monotonic = lambda: clock[0]
d = app({"admin_tags": {"0000000101": "themes:toggle"}, "themes_enabled": True, "admin_debounce_s": 10})
for _ in range(6):                                  # lying there for ~20 s
    d._handle_tag("0000000101", dict(reader)); clock[0] += 3.5
check("lying on the reader: toggled once", d.cfg["themes_enabled"], False)
clock[0] += 10
d._handle_tag("0000000101", dict(reader))
check("taken away 10 s, shown again: toggles", d.cfg["themes_enabled"], True)
d._handle_tag("0000000101", dict(reader, id="other:reader"))
check("another reader is its own", d.cfg["themes_enabled"], False)

# short by default: shown again after 2 s counts; a reader that re-sends a lying tag is learned
d = app({"admin_tags": {"0000000101": "themes:toggle"}, "themes_enabled": True, "admin_debounce_s": 1.0})
d.rfid_state_dir = Path(tempfile.mkdtemp())
d._handle_tag("0000000101", dict(reader)); clock[0] += 2.0
d._handle_tag("0000000101", dict(reader))
check("default: shown again after 2 s toggles back", d.cfg["themes_enabled"], True)
clock[0] += 0.5
d._handle_tag("0000000101", dict(reader))
check("but not within a second", d.cfg["themes_enabled"], True)
vis = {"name": "Repeater", "id": "aaaa:0001"}
for _ in range(5):                                  # a wristband lying on it: re-sent every 3 s
    d._handle_tag("0000000999", dict(vis)); clock[0] += 3.0
check("reader interval learned from any tag", d._reader_periods().get("aaaa:0001 Repeater"), 3.0)
clock[0] += 20
for _ in range(5):                                  # now a staff tag lying on that reader
    d._handle_tag("0000000101", dict(vis)); clock[0] += 3.0
check("lying staff tag on a learned reader: toggled once", d.cfg["themes_enabled"], False)
check("interval kept on disk", json.loads((d.rfid_state_dir / "reader_timing.json").read_text()), {"aaaa:0001 Repeater": 3.0})

# the action names: one form, whatever the source (tag, control port, later Home Assistant)
check("normal forms", [kp.App.admin_action(x) for x in ("Games", "arcade", "POWER:Off", "power", "game:flipper_verkeer", "screen:fly", "power:maybe", "game:../x")],
      ["arcade:toggle", "arcade:toggle", "power:off", "power:toggle", "game:flipper_verkeer", "", "", ""])

# arcade and power: the screen's side stubbed (no mpv)
class Blanker:
    def __init__(self, hw): self.hw = hw
    def is_hardware_mode(self): return self.hw
def screen(cfg, hw=True):
    e = app(cfg)
    e.power_on = bool(e.cfg.get("power_on", True))
    e.calls = []
    e.blanker = Blanker(hw)
    e._sleep_soft_phase = False
    def to(st, what):
        def f(*_a): e.calls.append(what); e.state = st
        return f
    def enter_game(name, opts=None, solo=False):
        e.calls.append(f"game {name}" + (" solo" if solo else "")); e.state = "GAME"
        e.games.name, e.games.solo = name, solo
    e.enter_game = enter_game
    e.leave_game, e.enter_idle = to("IDLE", "leave"), to("IDLE", "idle")
    e._sleep_display, e._wake_display = to("SLEEP", "sleep"), lambda: e.calls.append("wake")
    e._enter_hardware_powersave = lambda: e.calls.append("hw off")
    e._enter_soft_black = lambda: e.calls.append("black")
    e.renderer.stop_video = lambda: e.calls.append("stop video")
    class G:
        name, solo = None, False
        def catalog(self): return [{"name": "snake", "title": "SNAKE", "kind": "arcade"},
                                   {"name": "legpuzzel", "title": "LEGPUZZEL", "kind": "puzzle"}]
        def title(self, n): return {"snake": "SNAKE", "legpuzzel": "LEGPUZZEL"}.get(n, n.upper())
    e.games = G()
    return e

ARC = {"0000000301": "arcade:toggle", "0000000302": "power:toggle", "0000000303": "games"}
f = screen({"admin_tags": ARC, "rfid_tags": {"0000000399": "de"}})
f._handle_tag("0000000301", dict(reader))
check("arcade tag: the menu", (f.state, f.calls), ("GAME", ["game None"]))
f._handle_tag("0000000303", dict(reader, id="r2"))
check("again (old 'games' name): off", (f.state, f.calls[-1]), ("IDLE", "leave"))
st = json.loads((tmp / "player_state.json").read_text())
check("state published", (st["arcade"], st["power"]), ("off", "on"))
f._handle_tag("0000000301", dict(reader, id="r3"))
f._handle_tag("0000000399", dict(reader))
check("a visitor's tag ends the arcade", (f.state, f.chosen), ("IDLE", ["de"]))

# a tag for one game: that game alone (no menu around it); the same tag again: out
GT = {"0000000311": "game:snake", "0000000312": "game:legpuzzel"}
g1 = screen({"admin_tags": GT})
g1._handle_tag("0000000311", dict(reader))
check("game tag: that game, alone", (g1.state, g1.calls), ("GAME", ["game snake solo"]))
g1._handle_tag("0000000311", dict(reader, id="r2"))
check("the same game tag again: out", (g1.state, g1.calls[-1]), ("IDLE", "leave"))
g1._handle_tag("0000000311", dict(reader, id="r3"))
g1._handle_tag("0000000312", dict(reader, id="r4"))
check("another game's tag during it: that game instead", (g1.state, g1.calls[-1]), ("GAME", "game legpuzzel solo"))

f.state, f.calls, f.chosen = "PLAYING", [], []
f._handle_tag("0000000302", dict(reader))
check("power off: video stopped, screen off in hardware", (f.power_on, f.calls), (False, ["stop video", "sleep", "hw off"]))
check("power kept in config.json", json.loads(kp.CONFIG_PATH.read_text())["power_on"], False)
check("state says off", json.loads((tmp / "player_state.json").read_text())["power"], "off")
f._handle_tag("0000000399", dict(reader))
check("off: a visitor's tag does nothing", (f.chosen, f.state), ([], "SLEEP"))
f._handle_tag("0000000301", dict(reader, id="r4"))
check("off: no arcade", f.state, "SLEEP")
n = len(shown)
f.do_action("themes:toggle", "control")
check("off: themes still switch, silently", (f.cfg["themes_enabled"], len(shown)), (False, n))
f.calls = []
f.do_action("power:toggle", "control")
check("power on (control port): woken, idle, said", (f.power_on, f.calls, shown[-1]), (True, ["wake", "idle"], "Scherm aan"))
f.calls = []
f.do_action("power:on", "control")
check("power on twice: nothing more", f.calls, [])
check("unknown on the control port: False", f.do_action("reboot:now", "control"), False)

g = screen({"admin_tags": {"0000000302": "power:off"}}, hw=False)
g._handle_tag("0000000302", dict(reader))
check("blank_mode without hardware: black", g.calls, ["sleep", "black"])

# staff tags are system-wide (René 2026-12-13): the registry may do any action, power too
h = screen({})
h._handle_tag("0000000400", dict(reader, _registry={"lang": "", "fallback": "", "action": "power:off"}))
check("registry power: done", h.power_on, False)
h._handle_tag("0000000400", dict(reader, _registry={"lang": "", "fallback": "", "action": "power:on"}))
h._handle_tag("0000000401", dict(reader, _registry={"lang": "", "fallback": "", "action": "arcade:on"}))
check("registry arcade: fine", h.state, "GAME")


# the admin screen: tags are its subject; a choice is saved only when a staff tag is shown again
sent = []
class AdminIpc(Ipc):
    def command(self, *a): sent.append(a)
def cards(): return [json.loads(a[2]) for a in sent if a[:2] == ("script-message", "admin-card")]
m = screen({"admin_tags": {"0000000500": "admin:toggle", "0000000501": "power:toggle"},
            "rfid_tags": {"0000000600": "de"}, "admin_debounce_s": 5})
m.renderer.ipc = AdminIpc()
m.games.last_press = 0
m.enter_game = lambda name, opts=None, solo=False: (m.calls.append(f"game {name}"), setattr(m, "state", "GAME"), setattr(m.games, "name", name))
m.subtitle_lang_prefer = ["nl", "en", "it"]
m._handle_tag("0000000500", dict(reader))
check("admin tag: the admin screen", (m.state, m.games.name), ("GAME", "admin"))
m._handle_tag("0000000600", dict(reader))
c = cards()[-1]
check("a visitor's tag: its card, not a language", (m.state, m.chosen, c["lang"], c["registry"]["status"]), ("GAME", [], "de", "off"))
seen_before = c["seen"]
m._handle_tag("0000000600", dict(reader)); m._handle_tag("0000000600", dict(reader))
check("lying on the reader: 'last seen' not overwritten by this screen", cards()[-1]["seen"], seen_before)
check("languages offered", [l for l, _ in c["langs"]], ["nl", "en", "de", "fr", "it"])
m._handle_tag("0000000501", dict(reader))
check("a power tag on the admin screen: shown, not done", (m.power_on, cards()[-1]["action"]), (True, "power:toggle"))
m._handle_tag("0000000600", dict(reader))
m._admin_set(json.dumps({"tag": "0000000600", "lang": "fr"}))
check("a choice: pending, nothing saved", (cards()[-1]["pending"], m.rfid_tags.get("600")), ("Taal: Français" if "Fran" in kp.mlang.label("fr") else cards()[-1]["pending"], "de"))
clock[0] += 3
m._handle_tag("0000000500", dict(reader))
check("the staff tag lying on the reader does not approve", (m.state, m.rfid_tags.get("600")), ("GAME", "de"))
clock[0] += 6
m._handle_tag("0000000500", dict(reader))
check("shown again (away 5 s): saved, screen stays", (m.state, m.rfid_tags.get("600"), json.loads(kp.CONFIG_PATH.read_text())["rfid_tags"]),
      ("GAME", "fr", {"0000000600": "fr"}))
check("said so", cards()[-1]["saved"].startswith("Taal"), True)
m._admin_set(json.dumps({"tag": "0000000600", "action": "arcade:toggle"}))
clock[0] += 6
m._handle_tag("0000000500", dict(reader))
cfgf = json.loads(kp.CONFIG_PATH.read_text())
check("a function replaces the language", (cfgf["rfid_tags"], cfgf["admin_tags"].get("0000000600")), ({}, "arcade:toggle"))
check("the card offers every game the player has, puzzles too", cards()[-1]["games"],
      [["game:snake", "SNAKE"], ["game:legpuzzel", "LEGPUZZEL"]])
m._admin_set(json.dumps({"tag": "0000000600", "action": "game:snake"}))
check("a game for a tag: waits", cards()[-1]["pending"], "Functie: Spel: SNAKE")
clock[0] += 6
m._handle_tag("0000000500", dict(reader))
cfgf = json.loads(kp.CONFIG_PATH.read_text())
check("approved: the tag starts that game", (cfgf["admin_tags"].get("0000000600"), cards()[-1]["action_label"]),
      ("game:snake", "Spel: SNAKE"))
m._admin_set(json.dumps({"tag": "0000000600", "action": "game:nosuchgame"}))
check("a game this player hasn't: refused", m._admin_pending, None)
m._admin_set(json.dumps({"tag": "0000000501", "clear": True}))
m._handle_tag("0000000600", dict(reader, id="r9"))
clock[0] += 6
m._handle_tag("0000000500", dict(reader))
check("another tag read drops the pending choice; the staff tag then closes", (m.state, "0000000501" in json.loads(kp.CONFIG_PATH.read_text())["admin_tags"]), ("IDLE", True))
m._handle_tag("0000000500", dict(reader, id="r10"))
m._admin_set(json.dumps({"tag": "0000000600", "clear": True}))
clock[0] += 61
kp.time.time = lambda: clock[0]
m._admin_pending = (clock[0] - 61, m._admin_pending[1])
m._handle_tag("0000000500", dict(reader, id="r10"))
check("too late: not saved", ("0000000600" in json.loads(kp.CONFIG_PATH.read_text())["admin_tags"], cards()[-1]["saved"]), (True, "Te laat: niet opgeslagen"))
m._admin_set(json.dumps({"tag": "0000000600", "lang": "../etc"}))
check("a bad choice is refused", m._admin_pending, None)
m.state, m._admin_pending = "IDLE", None
m._admin_set(json.dumps({"tag": "0000000600", "lang": "nl"}))
check("no admin screen: nothing pends", m._admin_pending, None)

# tags as buttons, for players without buttons: green = play (left), red = subtitle (right), ok = both
class Q:
    def __init__(self): self.q = queue.Queue()
def presses(x):
    import time; time.sleep(0.3)                     # the ups come from a timer
    out = []
    for name, io in (("green", x.io), ("red", x.sub_io)):
        while not io.q.empty():
            out.append((name, io.q.get().kind))
    return out
for verb, want in (("red", [("red", "down"), ("red", "up")]), ("green", [("green", "down"), ("green", "up")]),
                   ("ok", [("green", "down"), ("green", "up"), ("red", "down"), ("red", "up")])):
    check(f"'{verb}' is a staff action", kp.App.admin_action(verb), f"button:{verb}")
    x = app({"admin_tags": {"0000000700": f"button:{verb}"}})
    x.io, x.sub_io = Q(), Q()
    x._handle_tag("0000000700", dict(reader))
    check(f"button:{verb} tag: a short press", presses(x), want)
x = app({"admin_tags": {"0000000700": "button:ok"}})
x.io, x.sub_io = Q(), Q()
x._handle_tag("0000000700", dict(reader))
check("OK: both downs before any up (the loop drains red first)",
      [io.q.get_nowait().kind for io in (x.io, x.sub_io) for _ in range(io.q.qsize())], ["down", "down"])
presses(x)
check("button:confirm = ok", kp.App.admin_action("button:confirm"), "button:ok")
check("button:blue: not an action", kp.App.admin_action("button:blue"), "")
x = app({})
x.io, x.sub_io = Q(), Q()
x._handle_tag("0000000701", dict(reader, _registry={"lang": "", "fallback": "", "action": "button:red", "status": "ok"}))
check("a button tag from the registry", presses(x), [("red", "down"), ("red", "up")])
m.state, m.games.name = "GAME", "admin"
m.io, m.sub_io = Q(), Q()
m.admin_tags["0000000702"] = "button:ok"
n = len(cards())
m._handle_tag("0000000702", dict(reader))
check("on the admin screen: OK chooses, no card", (presses(m), len(cards())),
      ([("green", "down"), ("green", "up"), ("red", "down"), ("red", "up")], n))
check("the admin screen offers the buttons to couple", [a for a, _ in m.ADMIN_SCREEN_ACTIONS if a.startswith("button:")],
      ["button:red", "button:green", "button:ok"])
m.state, m._admin_pending = "IDLE", None

# the admin screen's settings: volume and video wait for a staff tag too; themes etc. at once
def infos(): return [json.loads(a[2]) for a in sent if a[:2] == ("script-message", "admin-info")]
m.state, m.games.name, m._admin_pending = "GAME", "admin", None
m.videos = [Path("/v/Een film.mp4"), Path("/v/Andere film.mp4")]; m.active_video = 0
set_calls = []
m.renderer.ipc.set_property = lambda k, v: set_calls.append((k, v))
m._admin_set(json.dumps({"setting": "volume", "value": 60}))
check("volume: pending, not applied", (infos()[-1]["pending"], m.cfg.get("volume", 100), set_calls), ("Volume 60 %", 100, []))
# 2026-12-14 on fons-xi-1: a visitor's tag shown while a setting waits ended the player (KeyError 'tag')
m._handle_tag("0000000777", dict(reader))
check("a tag while the volume waits: shown, the volume still waits", (cards()[-1]["id"], m._admin_pending is not None), ("0000000777", True))
clock[0] += 6; kp.time.time = lambda: clock[0]
m._handle_tag("0000000500", dict(reader))
check("volume approved: saved and set", (m.cfg["volume"], json.loads(kp.CONFIG_PATH.read_text())["volume"], set_calls[-1], infos()[-1]["saved"]),
      (60, 60, ("volume", 60), "Volume 60 %"))
m._admin_set(json.dumps({"setting": "video", "value": 1}))
clock[0] += 6
m._handle_tag("0000000500", dict(reader))
check("video approved: the active video", (m.active_video, infos()[-1]["video"]), (1, "Andere film"))
m._admin_set(json.dumps({"setting": "volume", "value": 400}))
check("a bad volume is refused", m._admin_pending, None)
th = m.cfg.get("themes_enabled", True)
m._admin_set(json.dumps({"do": "themes:toggle"}))
check("themes from the menu: at once", (m.cfg.get("themes_enabled"), infos()[-1]["themes"]), (not th, not th))
m._admin_set(json.dumps({"do": "admin:toggle"}))
check("only themes/arcade/power from the menu", m.state, "GAME")

# leaving the arcade: the film again, on from where it was (enter_game / leave_game for real,
# the screen stubbed)
class PlayIpc:
    def __init__(self): self.cmds, self.named = [], []
    def command(self, *a): self.cmds.append(a)
    def command_named(self, c): self.named.append(c)
    def show_text(self, *a): pass
    def set_property(self, *a): pass
    def get_property(self, name, timeout_s=1.0): return 123.4 if name == "time-pos" else None
class PlayRenderer(kp.MpvRenderer):
    def __init__(self):
        self.ipc, self.loads = PlayIpc(), []
    def load_idle(self, *a, **k): self.loads.append("idle")
    def apply_color_from_cfg(self): pass
class PlayGames:
    name, timed_out = None, False
    def __init__(self): self.calls = []
    def begin(self): self.calls.append("begin")
    def start(self, n, o=None): return True
    def open_menu(self): self.calls.append("menu"); return True
    def stop(self): self.calls.append("stop")
def player(state):
    a = app({})
    a.renderer, a.games, a.state = PlayRenderer(), PlayGames(), state
    film = tmp / "film.mp4"; film.write_bytes(b"")
    a._current_video_path = lambda: film
    a._scan_videos = lambda: [film]; a._scan_images = lambda: []
    a._is_slideshow_mode = lambda: False
    a._wake_display = lambda: None
    a._render_idle = lambda: None
    a.loop_mode, a.passkey_buf = "SINGLE", ""
    a._preferred_language_active = lambda t: ""
    a._set_state = lambda st: setattr(a, "state", st)
    a._bg_path = lambda: tmp / "bg.png"
    return a, film
a, film = player("PLAYING")
a.enter_game(None)
check("the arcade opens quiet", a.games.calls[:2], ["begin", "menu"])
a.leave_game("play")
check("staff tag out: the film on from where it was", (a.state, a.renderer.ipc.named),
      ("PLAYING", [{"name": "loadfile", "url": str(film), "flags": "replace", "options": "start=123.40"}]))
a, film = player("IDLE")
a.enter_game(None); a.leave_game("play")
check("staff tag out from idle: the film from the start", (a.state, a.renderer.ipc.named, ("loadfile", str(film), "replace") in a.renderer.ipc.cmds),
      ("PLAYING", [], True))
a, film = player("IDLE")
a.enter_game(None); a.leave_game("back")
check("nobody played, opened from idle: idle again", a.state, "IDLE")
a, film = player("PLAYING")
a.enter_game(None); a.leave_game("back")
check("nobody played, opened over the film: the film on", (a.state, len(a.renderer.ipc.named)), ("PLAYING", 1))
a, film = player("PLAYING")
a.enter_game(None); a.leave_game("none")
check("a visitor's tag / power off: nothing started here", a.state, "IDLE")

# disabled_features (MP01: themes and arcade strictly off, whatever a tag or the registry says)
w = screen({"disabled_features": ["themes", "arcade"], "themes_enabled": False, "themes_scope": "screen"})
w.calls = []
check("disabled: the arcade refused", (w.do_action("arcade:toggle", src="tag x"), w.calls, w.state), (False, [], "IDLE"))
check("disabled: a game refused", (w.do_action("game:snake", src="tag x"), w.calls), (False, []))
check("disabled: themes refused", (w.do_action("themes:on", src="tag x"), w.cfg["themes_enabled"]), (False, False))
check("disabled: the admin screen still opens", w.do_action("admin:toggle", src="tag x"), True)
w.state = "GAME"; w.games.name = kp.ADMIN; w.calls = []
w._admin_do("arcade:on")
check("disabled: the admin screen's ARCADE refused", w.calls, [])
check("disabled: the feature names", kp.disabled_features({"disabled_features": "Themes"}), {"themes"})
kp.CONFIG_PATH.write_text(json.dumps({"disabled_features": ["themes"], "themes_enabled": True, "themes_force": "kerst"}))
lc = kp.load_config()
check("disabled themes: forced off at load", (lc["themes_enabled"], lc["themes_force"]), (False, ""))

print("ALL OK" if not fails else f"{fails} FAILED"); sys.exit(1 if fails else 0)
