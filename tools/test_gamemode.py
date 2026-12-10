#!/usr/bin/env python3
"""The arcade (gamemode.py): the menu, picking a game, the ways back. No mpv: commands are recorded.
    python3 tools/test_gamemode.py"""
import sys
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import gamemode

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
       ("change-list", "script-opts", "append", "arcade-pick=")])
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
print("ALL OK" if not fails else f"{fails} FAILED"); sys.exit(1 if fails else 0)
