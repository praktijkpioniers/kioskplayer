#!/usr/bin/env python3
"""Staff (admin) tags: a scan does a config action instead of choosing a language.
    python3 tools/test_admin_tags.py      (no mpv, no network)"""
import json, queue, sys, tempfile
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

a._handle_tag("0000000101", dict(reader))
check("toggle: off", a.cfg["themes_enabled"], False)
check("saved in config.json", json.loads(kp.CONFIG_PATH.read_text())["themes_enabled"], False)
check("engine reconfigured", configured[-1], False)
check("shared with the room", shared[-1], ("themes", False, "admin-tag"))
check("said on screen", shown[-1], "Seizoensthema: uit")
check("an admin tag wins over a language", a.chosen, [])
a._handle_tag("101", dict(reader))                  # leading zeros don't matter
check("toggle again: on", (a.cfg["themes_enabled"], shown[-1]), (True, "Seizoensthema: aan"))
a._handle_tag("0000000102", dict(reader))           # config key without zeros
check("off tag", a.cfg["themes_enabled"], False)
a._handle_tag("0000000102", dict(reader))
check("off tag twice: stays off", a.cfg["themes_enabled"], False)
a._handle_tag("0000000103", dict(reader))
check("on tag (case-insensitive action)", a.cfg["themes_enabled"], True)
a.cfg["themes_force"] = "sinterklaas"
a._handle_tag("0000000102", dict(reader))
check("off clears a forced preview", (a.cfg["themes_enabled"], a.cfg["themes_force"]), (False, ""))
n = len(shown)
a._handle_tag("0000000104", dict(reader))
check("unknown action: nothing changes", (a.cfg["themes_enabled"], len(shown)), (False, n))
check("unknown action logged", any("unknown action" in l for l in logs), True)
a._handle_tag("12523582", dict(reader))             # Wiegand-26 typing of 0008215582: not an admin tag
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
print("ALL OK" if not fails else f"{fails} FAILED"); sys.exit(1 if fails else 0)
