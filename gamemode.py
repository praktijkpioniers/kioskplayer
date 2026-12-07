"""Game mode: the screen as a small arcade (games/*.lua, drawn by mpv), switched on by a staff tag.

The player stays in charge; a game only draws and reads the two buttons:
  start(name)   load games/<name>.lua into the running mpv (load-script) and pause the backdrop
  button(side, down)  the GPIO buttons as keydown / keyup LEFT / RIGHT
  stop()        script-message game-stop: the game removes its drawing and ends itself
  message(args) what a game sends (script-message game-...): results are logged (later: a server)
  tick(now)     False when nobody has pressed a button for timeout_s (back to the player's loop)

Config: games_dir ("./games"), games (the order an admin "games" tag cycles through),
games_timeout_s (120), games_keys ({"subtitle": "LEFT", "play": "RIGHT"}: which button is which).
"""
from __future__ import annotations

import json
import time
from pathlib import Path
from typing import Any, Callable, Optional

DEFAULT_GAMES = ["retroscoop", "water", "schootsveld", "seinpost", "flipper_kerst", "flipper_kerstdief", "flipper_winter", "flipper_verkeer", "breakout", "snake", "invasie"]


class GameMode:
    def __init__(self, ipc: Any, cfg: dict[str, Any], log: Callable[[str], None] = print,
                 base: Optional[Path] = None):
        self.ipc = ipc
        self.log = log
        self.base = base or Path(__file__).resolve().parent
        self.name: Optional[str] = None
        self.last_press = 0.0
        self.down: dict[str, bool] = {}
        self.both_since: Optional[float] = None
        self.configure(cfg)

    def configure(self, cfg: dict[str, Any]) -> None:
        d = Path(str(cfg.get("games_dir") or "games")).expanduser()
        self.dir = d if d.is_absolute() else self.base / d
        self.games = [str(g) for g in (cfg.get("games") or DEFAULT_GAMES)]
        self.timeout_s = float(cfg.get("games_timeout_s", 120.0))
        keys = cfg.get("games_keys") or {}
        self.keys = {"subtitle": str(keys.get("subtitle", "LEFT")), "play": str(keys.get("play", "RIGHT"))}

    @property
    def active(self) -> bool:
        return self.name is not None

    def available(self) -> list[str]:
        return [g for g in self.games if (self.dir / f"{g}.lua").is_file()]

    def next_name(self) -> Optional[str]:
        """The game after the one running (None after the last: games off)."""
        games = self.available()
        if not games:
            return None
        if self.name not in games:
            return games[0]
        i = games.index(self.name) + 1
        return games[i] if i < len(games) else None

    def start(self, name: str) -> bool:
        path = self.dir / f"{name}.lua"
        if not path.is_file():
            self.log(f"GAME {name}: no {path}")
            return False
        if self.active:
            self.stop()
        try:
            self.ipc.command("set_property", "pause", True)
            self.ipc.command("load-script", str(path))
        except Exception as ex:
            self.log(f"GAME {name} not started: {ex!r}")
            return False
        self.name = name
        self.last_press = time.time()
        self.down = {}
        self.both_since = None
        self.log(f"GAME {name} started")
        return True

    def stop(self) -> None:
        if not self.active:
            return
        for side, is_down in self.down.items():           # no key left hanging
            if is_down:
                self._key("keyup", side)
        self.down = {}
        try:
            self.ipc.command("script-message", "game-stop")
        except Exception as ex:
            self.log(f"GAME stop not sent: {ex!r}")
        self.log(f"GAME {self.name} stopped")
        self.name = None

    def _key(self, cmd: str, side: str) -> None:
        try:
            self.ipc.command(cmd, self.keys.get(side, "RIGHT"))
        except Exception as ex:
            self.log(f"GAME {cmd} not sent: {ex!r}")

    def button(self, side: str, down: bool, t: Optional[float] = None) -> None:
        """side: "play" | "subtitle" (the GPIO buttons)."""
        t = time.time() if t is None else t
        if self.down.get(side) == down:
            return
        self.down[side] = down
        self.last_press = t
        self._key("keydown" if down else "keyup", side)
        both = self.down.get("play") and self.down.get("subtitle")
        self.both_since = (self.both_since or t) if both else None

    def message(self, args: list[Any]) -> bool:
        """A client-message from mpv; True if it was a game's."""
        if not args or not str(args[0]).startswith("game-") or args[0] == "game-stop":
            return bool(args) and args[0] == "game-stop"
        kind = str(args[0])
        data: Any = None
        if len(args) > 1:
            try:
                data = json.loads(str(args[1]))
            except ValueError:
                data = args[1]
        self.log(f"GAME {self.name}: {kind} {data}")
        return True

    def tick(self, now: Optional[float] = None) -> bool:
        """False: time to leave game mode (nobody played for timeout_s, or both buttons held 3 s)."""
        if not self.active:
            return False
        now = time.time() if now is None else now
        if self.both_since is not None and now - self.both_since >= 3.0:
            self.log("GAME both buttons held: leaving")
            return False
        if now - self.last_press >= self.timeout_s:
            self.log(f"GAME {self.name}: nobody played for {self.timeout_s:.0f} s, leaving")
            return False
        return True
