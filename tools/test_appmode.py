#!/usr/bin/env python3
"""Other apps on the screen (appmode.py through gamemode.py), against tools/fakeapp.py misbehaving
in every way it can. No mpv: its commands are recorded. Real processes, real time (~30 s).
    python3 tools/test_appmode.py"""
import json
import os
import signal
import subprocess
import sys
import tempfile
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
import appmode
import gamemode

gamemode.controllers = lambda text=None: []
work = Path(tempfile.mkdtemp(prefix="test-appmode-"))
appmode.PIDFILE = work / "app.pid"                  # never the real player's
FAKE = str(ROOT / "tools" / "fakeapp.py")


def app(mode, **kw):
    return {"name": mode, "title": mode.upper(), "kind": "app",
            "app": dict({"cmd": [sys.executable, FAKE, mode], "needs": sys.executable}, **kw)}


games = work / "games"
games.mkdir()
(games / "catalog.json").write_text(json.dumps({"games": [
    app("good"), app("exit"), app("silent", hello_s=1.0), app("hang", heartbeat_s=1.0),
    app("stubborn"), app("family"), app("badtoken", hello_s=1.0), app("beat", max_s=1.5),
    {"name": "dumb", "kind": "app", "app": {"cmd": ["sleep", "60"], "protocol": "none", "max_s": 1.5}},
    {"name": "missing", "kind": "app", "app": {"cmd": ["/nonexistent/kiosk-app"]}},
]}))


class Ipc:
    def __init__(self): self.cmds = []
    def command(self, *a): self.cmds.append(a)


fails = 0
def check(what, got, want):
    global fails
    ok = got == want; fails += not ok
    print(("ok  " if ok else "FAIL"), what, "" if ok else f"got {got!r} want {want!r}")


def gone(pgid, within=6.0):
    """The whole process group has gone (the stop runs in the background)."""
    end = time.time() + within
    while time.time() < end:
        try:
            os.killpg(pgid, 0)
        except ProcessLookupError:
            return True
        time.sleep(0.1)
    return False


def run_until_leave(g, limit=8.0):
    end = time.time() + limit
    while time.time() < end:
        if not g.tick():
            return round(time.time() - t0, 1)
        time.sleep(0.1)
    return None


logs = []
g = gamemode.GameMode(Ipc(), {"games_dir": str(games), "games_timeout_s": 90}, log=logs.append)

names = [c["name"] for c in g.catalog()]
check("an app whose program is missing is not offered", "missing" in names, False)
check("the installed ones are", "good" in names and "beat" in names, True)
check("starting a missing one fails cleanly", (g.start("missing"), g.active), (False, False))

# a good app: hello, buttons over the socket, its result, done
t0 = time.time()
check("good starts", g.start("good"), True)
check("the film is paused first", g.ipc.cmds[0], ("set_property", "pause", True))
pgid = g.app.proc.pid
end = time.time() + 5
while g.app.hello_t is None and time.time() < end:
    g.tick(); time.sleep(0.05)
check("good says hello", g.app.hello_t is not None, True)
g.button("subtitle", True); g.button("subtitle", False)   # the right one (red)
left = run_until_leave(g)
check("good: done after the right button", (left is not None, g.app_reason), (True, "done"))
check("good: its results arrived", [(r["side"], r["down"]) for r in g.app.results], [("right", True), ("right", False)])
g.stop()
check("good: gone after the stop", gone(pgid), True)
check("good: always solo (out = the film)", g.active, False)

for mode, why, limit in (("exit", "exit", 4), ("silent", "no-hello", 4), ("badtoken", "no-hello", 4),
                         ("hang", "no-heartbeat", 6), ("beat", "max-time", 5)):
    t0 = time.time()
    g.start(mode)
    pgid = g.app.proc.pid
    took = run_until_leave(g, limit)
    check(f"{mode}: leaves with {why}", g.app_reason, why)
    check(f"{mode}: within its limit", took is not None and took <= limit, True)
    g.stop()
    check(f"{mode}: the process group is gone", gone(pgid), True)
check("max-time counts as a time-out (back to where it was)", g.timed_out, True)

# ignores stop and SIGTERM: SIGKILL gets it
g.start("stubborn")
pgid = g.app.proc.pid
time.sleep(1.0); g.tick()
t = time.time(); g.stop()
check("stop() returns at once (the film doesn't wait)", time.time() - t < 0.2, True)
check("stubborn: killed anyway", gone(pgid, 8), True)

# a child of the app dies with it
g.start("family")
pgid = g.app.proc.pid
time.sleep(1.0); g.tick()
kids = subprocess.run(["pgrep", "-g", str(pgid)], capture_output=True, text=True).stdout.split()
check("family: it has a grandchild", len(kids) >= 2, True)
g.stop()
check("family: the whole group is gone", gone(pgid), True)

# a tag / both buttons / the player leaving: the same stop path, mid-game
g.start("beat")
pgid = g.app.proc.pid
time.sleep(0.5); g.tick()
g.stop()
check("left mid-game: gone", gone(pgid), True)

# a program that can't speak the protocol: only watched, and its maximum time
t0 = time.time()
g.start("dumb")
pgid = g.app.proc.pid
g.button("play", True); g.button("play", False)          # (nowhere to go: no error)
check("dumb: runs without a hello", (time.sleep(1.0), g.tick())[1], True)
run_until_leave(g, 4)
check("dumb: ends at its maximum time", g.app_reason, "max-time")
g.stop()
check("dumb: gone", gone(pgid), True)

# a tag for another game while an app runs: the app goes, the game loads
g.start("beat")
pgid = g.app.proc.pid
time.sleep(0.3)
(games / "snake.lua").write_text("-- test")
check("a game over a running app", (g.start("snake"), g.name, g.app), (True, "snake", None))
check("the app it replaced is gone", gone(pgid), True)
g.stop()

# the player itself dies: the app goes too (parent-death signal)
child = subprocess.Popen([sys.executable, "-c", f"""
import sys, time; sys.path.insert(0, {str(ROOT)!r}); import appmode, gamemode
appmode.PIDFILE = __import__('pathlib').Path({str(work / 'child.pid')!r})
gamemode.controllers = lambda text=None: []
class I:
    def command(self, *a): pass
g = gamemode.GameMode(I(), {{"games_dir": {str(games)!r}}}, log=lambda s: None)
g.start("beat"); print(g.app.proc.pid, flush=True)
while True: g.tick(); time.sleep(0.1)
"""], stdout=subprocess.PIPE, text=True)
pgid = int(child.stdout.readline())
os.kill(child.pid, signal.SIGKILL); child.wait()
check("the player killed -9: its app dies with it", gone(pgid), True)

# a leftover named in the pidfile is killed when a player starts
left_over = subprocess.Popen(["sleep", "60"], start_new_session=True)
appmode.PIDFILE.write_text(str(left_over.pid))
gamemode.GameMode(Ipc(), {"games_dir": str(games)}, log=logs.append)
check("a leftover app is killed at startup", left_over.wait(timeout=3), -signal.SIGKILL)
check("and the pidfile cleared", appmode.PIDFILE.exists(), False)

print("FAILED" if fails else "all ok", f"({fails} failures)")
sys.exit(1 if fails else 0)
