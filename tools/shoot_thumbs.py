#!/usr/bin/env python3
"""Miniatures of the games for the arcade menu: games/thumbs/<game>.jpg (640x360).

Runs each game in a real mpv window (attract mode: the robot plays when nobody does), takes a
screenshot a few seconds in, and scales it down. Needs mpv, a display and PIL; run it on a
desktop box (borg), not on a player:

    python3 tools/shoot_thumbs.py [--wait 8] [--display :0] [game ...]

Without games: every games/<name>.lua the menu lists (menu.lua's ORDER). Redo a game's miniature
after changing how it looks.
"""
from __future__ import annotations

import argparse
import json
import os
import re
import socket
import subprocess
import tempfile
import time
from pathlib import Path

from PIL import Image

REPO = Path(__file__).resolve().parent.parent
GAMES = REPO / "games"


def menu_order() -> list[str]:
    src = (GAMES / "menu.lua").read_text(encoding="utf-8")
    m = re.search(r"local ORDER = \{(.*?)\}", src, re.S)
    return re.findall(r'"([a-z_0-9]+)"', m.group(1)) if m else []


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("games", nargs="*")
    ap.add_argument("--wait", type=float, default=8.0, help="seconds into the game")
    ap.add_argument("--display", default=os.environ.get("DISPLAY", ":0"))
    a = ap.parse_args()
    games = a.games or menu_order()
    work = Path(tempfile.mkdtemp(prefix="kp-thumbs-"))
    sock = str(work / "sock")
    mpv = subprocess.Popen(
        ["mpv", "--no-config", "--idle=yes", "--force-window=yes", "--geometry=1920x1080+0+0", "--no-border",
         "--keep-open=yes", "--vo=gpu", "--hwdec=no", "--ao=null", "--osd-level=0",
         f"--input-ipc-server={sock}", f"--log-file={work / 'mpv.log'}"],
        env=dict(os.environ, DISPLAY=a.display), stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
    while not os.path.exists(sock):
        time.sleep(0.1)

    def cmd(*c: object) -> None:
        s = socket.socket(socket.AF_UNIX)
        s.connect(sock)
        s.sendall((json.dumps({"command": list(c)}) + "\n").encode())
        time.sleep(0.2)
        s.close()

    time.sleep(1.0)
    # a screenshot of the window needs something playing: a black picture as the backdrop
    cmd("loadfile", "av://lavfi:color=c=black:s=1920x1080:d=36000")
    time.sleep(1.5)
    (GAMES / "thumbs").mkdir(exist_ok=True)
    for g in games:
        shot = work / f"{g}.png"
        cmd("load-script", str(GAMES / f"{g}.lua"))
        time.sleep(a.wait)
        cmd("screenshot-to-file", str(shot), "window")
        time.sleep(1.0)
        cmd("script-message", "game-stop")
        time.sleep(1.5)
        if shot.exists():
            Image.open(shot).convert("RGB").resize((640, 360), Image.LANCZOS).save(
                GAMES / "thumbs" / f"{g}.jpg", quality=85, optimize=True)
            print(f"{g}: games/thumbs/{g}.jpg")
        else:
            print(f"{g}: no screenshot (see {work / 'mpv.log'})")
    cmd("quit")
    mpv.wait(10)


if __name__ == "__main__":
    main()
