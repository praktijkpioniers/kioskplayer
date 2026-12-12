#!/usr/bin/env python3
"""The arcade (gamemode.py): the menu, picking a game, the ways back. No mpv: commands are recorded.
    python3 tools/test_gamemode.py"""
import sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import gamemode

real_controllers = gamemode.controllers
PADS = []                                    # the controllers "attached" (the machine's own don't count)
gamemode.controllers = lambda text=None: list(PADS)

class Ipc:
    def __init__(self): self.cmds = []
    def command(self, *a): self.cmds.append(a)

fails = 0
def check(what, got, want):
    global fails
    ok = got == want; fails += not ok
    print(("ok  " if ok else "FAIL"), what, "" if ok else f"got {got!r} want {want!r}")

ipc, logs = Ipc(), []
g = gamemode.GameMode(ipc, {"games": ["snake", "flipper_verkeer", "nosuchgame"], "games_timeout_s": 90}, log=logs.append)
loaded = lambda: [c[1].rsplit("/", 1)[-1] for c in ipc.cmds if c[0] == "load-script"]

check("only games with a file", g.available(), ["snake", "flipper_verkeer"])
check("menu opens", (g.open_menu(), g.name, g.in_menu), (True, "menu", True))
check("menu gets its games before it loads", [c for c in ipc.cmds if c[0] == "change-list"],
      [("change-list", "script-opts", "append", "arcade-games=snake+flipper_verkeer"),
       ("change-list", "script-opts", "append", "arcade-pick="),
       ("change-list", "script-opts", "append", "arcade-thumbs="),   # (no mpv here: no miniatures)
       ("change-list", "script-opts", "append", "arcade-pad=0"),
       ("change-list", "script-opts", "append", "arcade-solo=0"),
       ("change-list", "script-opts", "append", "arcade-tag=")])
check("menu.lua loaded", loaded(), ["menu.lua"])

g.message(["game-pick", '"flipper_verkeer"'])
check("a pick: the menu stopped, the game loaded", (g.name, loaded()[-1], ("script-message", "game-stop") in ipc.cmds),
      ("flipper_verkeer", "flipper_verkeer.lua", True))
check("still on", g.tick(g.last_press + 10), True)

t = g.last_press
g.button("play", True, t + 1); g.button("subtitle", True, t + 1.5)
check("both held 3 s in a game: back to the menu", (g.tick(t + 4.6), g.name), (True, "menu"))
check("the menu opens on the game played last", ("change-list", "script-opts", "append", "arcade-pick=flipper_verkeer") in ipc.cmds, True)

t = g.last_press
g.button("play", True, t + 1); g.button("subtitle", True, t + 1)
check("both held 3 s in the menu: leave", g.tick(t + 4.1), False)

g.open_menu()
g.message(["game-pick", ""])
check("STOPPEN: leave", g.tick(), False)
g.open_menu()
g.message(["game-pick", "rm -rf"])
check("a name not in the list: leave, nothing loaded", (g.tick(), loaded()[-1]), (False, "menu.lua"))

g.open_menu()
check("nobody pressed for 90 s: leave", (g.tick(g.last_press + 89), g.tick(g.last_press + 90.5)), (True, False))
g.stop()
check("stopped", (g.active, g.tick()), (False, False))

# ── game controllers ──
SAMPLE = """I: Bus=0005 Vendor=045e Product=02e0
N: Name="Xbox Wireless Controller"
H: Handlers=event21 js0
B: KEY=7fff000000000000 0 100040000000 0 0

I: Bus=0003 Vendor=34d3 Product=0001
N: Name="RFID reader"
H: Handlers=sysrq kbd event5
B: KEY=1000000000007 ff800000000007ff febeffdff3cfffff fffffffffffffffe

I: Bus=0001 Vendor=80ee Product=cafe
N: Name="VirtualBox mouse integration"
H: Handlers=mouse1 event5 js0
B: KEY=1f0000 0 0 0 0

I: Bus=0003 Vendor=0079 Product=0006
N: Name="DragonRise Generic USB Joystick"
H: Handlers=event9 js1
B: KEY=fff00000000 0 0 0 0

I: Bus=0005 Vendor=2dc8 Product=6101
N: Name="8BitDo Pro 2"
H: Handlers=event22
B: KEY=7fff000000000000 0 0 0 0
"""
if gamemode.struct.calcsize("P") == 8:
    check("controllers: gamepad or joystick buttons; a tag reader or a mouse with a js handler is not one",
          real_controllers(SAMPLE), ["Xbox Wireless Controller", "DragonRise Generic USB Joystick", "8BitDo Pro 2"])
check("controllers: nothing attached", real_controllers(""), [])
ipc, logs = Ipc(), []
g = gamemode.GameMode(ipc, {"games": ["snake", "flipper_verkeer"]}, log=logs.append)
gamemode.NEEDS_CONTROLLER.add("flipper_verkeer")
check("a controller game is left out without a controller", g.available(), ["snake"])
PADS.append("8BitDo Pro 2")
check("... and listed with one", g.available(), ["snake", "flipper_verkeer"])
g.start("snake")
check("a game hears a controller is there", ("change-list", "script-opts", "append", "arcade-pad=1") in ipc.cmds, True)
g.last_press = 0
g.message(["game-active", "{}"])
check("controller play keeps the arcade on", (g.last_press > 0, g.tick(g.last_press + 60)), (True, True))
g.message(["game-back"])
check("controller Back in a game: the menu", g.name, "menu")
g.message(["game-back"])
check("controller Back in the menu: leave", g.tick(), False)
gamemode.NEEDS_CONTROLLER.clear()

# a game by its own tag (solo): no menu around it
ipc, logs = Ipc(), []
g = gamemode.GameMode(ipc, {"games": ["snake"]}, log=logs.append)
g.start("snake", solo=True)
check("solo: the game knows (its end screen says STOPPEN)", ("change-list", "script-opts", "append", "arcade-solo=1") in ipc.cmds, True)
g.message(["game-back"])
check("solo: red on the end screen / Back = out, not the menu", (g.tick(), g.timed_out, g.name), (False, False, "snake"))
g.start("snake", solo=True)
g.button("play", True, t=100.0); g.button("subtitle", True, t=100.0); g.last_press = 100.0
check("solo: both held 3 s = out", g.tick(103.5), False)
g.open_menu()
check("the arcade menu is never solo", g.solo, False)
cat = gamemode.GameMode(Ipc(), {}, log=logs.append).catalog()
check("the catalogue: every game with a file, titled", [(c["name"], c["title"]) for c in cat][:2] + [len(cat)],
      [("retroscoop", "RETROSCOOP"), ("water", "ONDER WATER"), 13])
# a game that needs a program (chess: stockfish) is only there when the program is
real_find = gamemode.find_need
gamemode.find_need = lambda n: None
g = gamemode.GameMode(Ipc(), {"games": ["snake", "chess"]}, log=logs.append)
check("no stockfish: no chess", ("chess" in g.available(), "chess" in [c["name"] for c in g.catalog()]), (False, False))
gamemode.find_need = lambda n: "/usr/games/stockfish"
ipc = Ipc(); g = gamemode.GameMode(ipc, {"games": ["snake", "chess"]}, log=logs.append)
check("stockfish: chess", ("chess" in g.available(), "chess" in [c["name"] for c in g.catalog()]), (True, True))
g.start("chess", {"arcade-tag": "0008215590"}, solo=True)
check("the game gets the program and its tag", [c[3] for c in ipc.cmds if len(c) > 3 and str(c[3]).startswith(("need-", "arcade-tag"))],
      ["arcade-tag=0008215590", "need-stockfish=/usr/games/stockfish"])
g.last_press = 1000.0
check("chess: people think, 5 min before the screen goes back", (g.tick(1000.0 + 200), g.tick(1000.0 + 301)), (True, False))
gamemode.find_need = real_find
print("ALL OK" if not fails else f"{fails} FAILED"); sys.exit(1 if fails else 0)
