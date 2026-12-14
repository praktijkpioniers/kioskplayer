#!/usr/bin/env python3
# Game mode against a real mpv (no display needed; needs mpv, e.g. on borg):
#     python3 tools/e2e_games.py <repo dir> <empty temp dir>
# An admin arcade tag opens the arcade menu (games/menu.lua in the running mpv): right = next,
# left = start; the tag again, STOPPEN, a visitor's tag, the time-out and both buttons held 3 s
# (a game: to the menu; the menu: out) end it; buttons become arcade-button messages; game messages reach
# the player.
import os, queue, subprocess, sys, time
from pathlib import Path
repo, S = Path(sys.argv[1]).resolve(), Path(sys.argv[2])
sys.path.insert(0, str(repo))
import kioskplayer as kp
import gamemode

sock = str(S / "sock")
mpv = subprocess.Popen(["mpv", "--no-config", "--vo=null", "--ao=null", "--idle=yes", f"--input-ipc-server={sock}",
                        f"--log-file={S / 'mpv.log'}"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
while not os.path.exists(sock): time.sleep(0.05)
ipc = kp.MpvIpc(sock); ipc.connect()
logs = []
kp.log = logs.append

class Renderer:
    def __init__(self): self.ipc = ipc
    def load_idle(self, img, force=False): ipc.command("stop")
class Themes:
    mode = None
    def set_mode(self, m): Themes.mode = m
    def message(self, args): pass

cfg = dict(kp.DEFAULT_CONFIG, admin_tags={"0000000201": "games", "0000000202": "game:invasie"},
           rfid_tags={"0000000301": "de"}, games_timeout_s=3.0, games=["breakout", "snake", "invasie"])
app = object.__new__(kp.App)
app.cfg = cfg
app.renderer, app.themes = Renderer(), Themes()
app.room = None; app.room_bus = None
app.rfid_tags = app._load_rfid_tags(cfg); app.admin_tags = app._load_admin_tags(cfg)
app.rfid_state_dir = S; app._tag_q = queue.Queue()
app.games = gamemode.GameMode(ipc, cfg, log=kp.log, base=repo)
app.state = "IDLE"; app.last_activity = app.idle_since = 0.0
chosen = []
app._tag_action = chosen.append
app._bg_path = lambda: None
app.enter_idle = lambda: app._set_state("IDLE")
reader = {"name": "test reader", "id": "1a86:dd01"}

fails = 0
def expect(what, got, want):
    global fails
    ok = got == want; fails += not ok
    print(("ok  " if ok else "FAIL"), what, got, "" if ok else f"want {want}")

def pump(s=0.6):
    """the main loop's part: mpv events (game messages) and the game-mode tick"""
    end = time.time() + s
    while time.time() < end:
        app._handle_mpv_events()
        if app.state == "GAME" and not app.games.tick(time.time()):
            app.leave_game("back" if app.games.timed_out else "play")
        time.sleep(0.05)

def started():
    return [l.split("game-started ")[1] for l in logs if "game-started" in l]

def press(side, wait=0.6):
    app.games.button(side, True); time.sleep(0.1); app.games.button(side, False); pump(wait)
RIGHT, LEFT = "subtitle", "play"                  # games_keys: play (green) is LEFT, subtitle (red) RIGHT

def both(wait=0.6):
    """the two buttons together (menus: choose), let go one after the other"""
    app.games.button(RIGHT, True); time.sleep(0.1); app.games.button(LEFT, True); time.sleep(0.15)
    app.games.button(RIGHT, False); time.sleep(0.05); app.games.button(LEFT, False); pump(wait)

app._handle_tag("0000000201", dict(reader))
pump(1.0)
expect("admin arcade tag: the menu", (app.state, app.games.name), ("GAME", "menu"))
expect("themes hidden", Themes.mode, "hidden")
expect("backdrop paused", ipc.get_property("pause"), True)
expect("the menu runs (it said so)", started(), ["{'game': 'menu'}"])
press(RIGHT, 0.2); press(RIGHT, 0.2); press(LEFT, 0.2); both(1.2)
expect("right, right, left = the second game; both = start it", app.games.name, "snake")
expect("the menu ended itself", "[menu] menu stopped" in (S / "mpv.log").read_text(), True)
expect("a button press counts as play (no time-out)", app.games.tick(time.time()), True)
expect("the arcade opened quiet (arcade-sound=off)", ipc.get_property("options/script-opts").get("arcade-sound"), "off")

# the end of a played game: the end screen, green (left) = again, red (right) = the menu
def mpvlog(): return (S / "mpv.log").read_text()
app.games.timeout_s = 60.0                       # (3 s: snake needs a few to run into the wall)
press(RIGHT, 0.3)                                 # a person plays (the robot stops); snake runs into a wall
for _ in range(100):
    if "end screen" in mpvlog(): break
    pump(0.2)
expect("snake over: the end screen", "[snake] end screen" in mpvlog(), True)
press(LEFT, 0.5)                                  # too soon (the last press in the game mustn't choose)
expect("a button at once on the end screen: nothing yet", "end screen: again" in mpvlog(), False)
pump(1.0); press(LEFT, 0.5)
expect("green: again", ("end screen: again" in mpvlog(), app.games.name), (True, "snake"))
for _ in range(100):
    if sum(l.rstrip().endswith("[snake] end screen") for l in mpvlog().splitlines()) >= 2: break
    pump(0.2)
pump(1.4); press(RIGHT, 1.2)
expect("red: back to the menu", ("end screen: to the menu" in mpvlog(), app.games.name), (True, "menu"))
for _ in range(2): press(RIGHT, 0.2)              # menu on snake (played last): 2 down = GELUID
both(0.6)
expect("the menu's GELUID line: sound on", ipc.get_property("options/script-opts").get("arcade-sound"), "on")
both(0.6)
expect("again: off", ipc.get_property("options/script-opts").get("arcade-sound"), "off")
for _ in range(2): press(LEFT, 0.2)               # back up to snake
both(1.2)
expect("and a game again", app.games.name, "snake")
app.games.timeout_s = 3.0

app.games.button("play", True); app.games.button("subtitle", True); pump(3.3)
app.games.button("play", False); app.games.button("subtitle", False); pump(1.0)
expect("both buttons held 3 s in a game: back to the menu", app.games.name, "menu")
both(1.2)
expect("the menu opened on the game played last", app.games.name, "snake")

app._handle_tag("0000000201", dict(reader, id="r2")); pump(0.5)
expect("the tag again: back to normal", (app.state, app.games.name), ("IDLE", None))
expect("backdrop no longer paused", ipc.get_property("pause"), False)

app._handle_tag("0000000201", dict(reader, id="r3")); pump(1.0)
for _ in range(3): press(RIGHT, 0.2)            # it opens on snake (played last): invasie, GELUID, STOPPEN
both(1.0)
expect("STOPPEN (the last line): back to normal", app.state, "IDLE")

app._handle_tag("0000000202", dict(reader)); pump(1.0)
expect("game:invasie tag", (app.state, app.games.name), ("GAME", "invasie"))
ipc.command("script-message", "game-result", '{"game":"invasie","score":120}'); pump(0.5)
expect("a game's result reaches the player", any("game-result {'game': 'invasie', 'score': 120}" in l for l in logs), True)
app._handle_tag("0000000301", dict(reader)); pump(0.5)
expect("a visitor's tag ends the game, then picks its language", (app.state, chosen), ("IDLE", ["de"]))

app._handle_tag("0000000201", dict(reader, id="r4")); pump(1.0)
app.games.button("play", True); app.games.button("subtitle", True)
pump(3.3)
expect("both buttons held 3 s in the menu: back to normal", app.state, "IDLE")
ups = [l for l in (S / "mpv.log").read_text().splitlines() if "arcade-button" in l and '"up"' in l]
expect("held buttons released in the game (arcade-button left/right up)",
       sorted(("left" if '"left"' in l else "right") for l in ups[-2:]), ["left", "right"])

app._handle_tag("0000000201", dict(reader, id="r5")); pump(1.0)
expect("started again", app.state, "GAME")
pump(3.2)
expect("nobody plays for games_timeout_s: back to normal", app.state, "IDLE")
err = [l for l in (S / "mpv.log").read_text().splitlines() if "Lua error" in l or "[e][" in l and "ipc" not in l]
expect("no Lua errors", err, [])

# the admin screen (games/admin.lua): a tag's card in, the buttons, a choice out; saved only
# when a staff tag is shown again
kp.CONFIG_PATH = S / "config.json"
app.games.timeout_s = 30.0                       # (3 s above; the approval below waits 5 s)
app.cfg["admin_tags"] = dict(app.cfg["admin_tags"], **{"0000000209": "admin:toggle"})
app.admin_tags = app._load_admin_tags(app.cfg)
app._handle_tag("0000000209", dict(reader, id="a1")); pump(1.0)
expect("admin tag: the admin screen", (app.state, app.games.name), ("GAME", "admin"))
app._handle_tag("0000000301", dict(reader, id="a2")); pump(0.6)
expect("a visitor's tag there: shown, not chosen", (app.state, chosen), ("GAME", ["de"]))
both(0.3); press(RIGHT, 0.3); both(0.6)          # Taal kiezen, the 2nd language, choose
expect("the choice waits", (app._admin_pending or (0, None))[1], {"tag": "0000000301", "lang": "en"})
expect("not saved yet", app.rfid_tags.get("301"), "de")
pump(5.2)
app._handle_tag("0000000209", dict(reader, id="a1")); pump(0.6)
expect("the staff tag again: saved, the screen stays", (app.rfid_tags.get("301"), app.state), ("en", "GAME"))
for _ in range(3): press(RIGHT, 0.2)            # the tag's lines: Taal, Functie, wissen, Klaar
both(0.3)                                        # Klaar: back to the menu (on Volume)
press(LEFT, 0.2); both(0.8)                      # left wraps to Sluiten; both = close
expect("Klaar, then Sluiten: closed", app.state, "IDLE")
err = [l for l in (S / "mpv.log").read_text().splitlines() if "Lua error" in l or "[e][" in l and "ipc" not in l]
expect("no Lua errors (admin)", err, [])

ipc.command("quit"); mpv.wait(5)
print("FAILED", fails) if fails else print("all ok")
sys.exit(1 if fails else 0)
