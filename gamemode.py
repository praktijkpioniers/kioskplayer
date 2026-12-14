"""Game mode: the screen as a small arcade (games/*.lua, drawn by mpv), switched on by a staff tag.

The player stays in charge; a game only draws and reads the two buttons:
  open_menu()   the arcade menu (games/menu.lua): left/right scroll, both = start
  start(name)   load games/<name>.lua into the running mpv (load-script) and pause the backdrop
  button(side, down)  the GPIO buttons as keydown / keyup LEFT / RIGHT
  stop()        script-message game-stop: the game removes its drawing and ends itself
  message(args) what a script sends (script-message game-...): game-pick <name> from the menu
                starts that game ("" = leave the arcade); results are logged (later: a server)
  tick(now)     False = leave the arcade: nobody pressed a button for timeout_s, the menu's
                STOPPEN, or both buttons held 3 s in the menu (in a game: back to the menu; 6 s in a
                game that brakes with both, HOLD_BACK_S)

Config: games_dir ("./games"), games (the menu's games, in order), games_timeout_s (90),
games_keys ({"play": "LEFT", "subtitle": "RIGHT"}: which button is which; play = the green one).
"""
from __future__ import annotations

import json
import tempfile
import struct
import time
from pathlib import Path
from typing import Any, Callable, Optional

from appmode import AppRunner, kill_leftover, program as app_program

MENU = "menu"                     # games/menu.lua: the arcade's own menu, not a game in the list
# games that use both buttons together (polderprix: brake) need them held longer to go back
HOLD_BACK_S = {"polderprix": 6.0, "chess": 8.0}   # chess: both held ~1 s = its own options
# games where people sit and think: longer without a press before the screen goes back
TIMEOUT_S = {"chess": 300.0}
# programs a game needs (catalog "needs"): where to look; the game gets need-<name>=<path>
NEEDS = {"stockfish": ["stockfish", "/usr/games/stockfish"]}


def find_need(name: str) -> Optional[str]:
    import shutil
    for c in NEEDS.get(name, [name]):
        p = shutil.which(c)
        if p:
            return p
    return None
ADMIN = "admin"                   # games/admin.lua: the staff's admin screen (kioskplayer feeds it)
# games whose interface really needs a game controller (the design rule, games/README.md): left
# out of the menu on a player without one. The rest work on the two buttons, a controller enriches.
NEEDS_CONTROLLER: set[str] = set()
BTN_JOYSTICK, BTN_GAMEPAD = 0x120, 0x130   # linux/input-event-codes.h: BTN_TRIGGER, BTN_SOUTH


def controllers(text: Optional[str] = None) -> list[str]:
    """The game controllers attached now, USB or Bluetooth (their names), from
    /proc/bus/input/devices: a device with gamepad buttons (BTN_SOUTH..) or joystick buttons
    (BTN_TRIGGER.., cheap generic pads) that is not a mouse. Not the js handler: joydev gives one
    to things like VirtualBox's mouse integration too. No mpv, no udev, no by-id links (Bluetooth
    devices have none)."""
    if text is None:
        try:
            text = Path("/proc/bus/input/devices").read_text(errors="replace")
        except OSError:
            return []
    word = struct.calcsize("P") * 8          # the KEY bitmap's words are the kernel's longs
    found = []
    for block in text.split("\n\n"):
        name, handlers, keys = "", "", ""
        for line in block.splitlines():
            if line.startswith("N: Name="):
                name = line[8:].strip().strip('"')
            elif line.startswith("H: Handlers="):
                handlers = line[12:]
            elif line.startswith("B: KEY="):
                keys = line[7:].strip()
        words = keys.split()

        def bit(n: int) -> bool:
            i = len(words) - 1 - n // word      # words are printed highest first
            return 0 <= i < len(words) and bool(int(words[i], 16) >> (n % word) & 1)

        mouse = any(h.startswith("mouse") for h in handlers.split())
        if name and words and not mouse and (bit(BTN_GAMEPAD) or bit(BTN_JOYSTICK)):
            found.append(name)
    return found


DEFAULT_GAMES = ["retroscoop", "water", "schootsveld", "seinpost", "polderprix", "waaier", "flipper_kerst", "flipper_kerstdief", "flipper_winter", "flipper_verkeer", "breakout", "snake", "invasie", "chess"]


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
        self.last_game: Optional[str] = None     # the menu opens on the game played last
        self.leave = False                       # the menu's STOPPEN: tick() says leave
        self.timed_out = False                   # tick() said leave because nobody played
        self.solo = False                        # started by a game's own tag: no menu, out = out
        self.app: Optional[AppRunner] = None     # another program on the screen (appmode.py)
        self.app_reason = ""                     # why it went (tick() said leave)
        kill_leftover(log)                       # one left by a player that died
        self.configure(cfg)

    def configure(self, cfg: dict[str, Any]) -> None:
        d = Path(str(cfg.get("games_dir") or "games")).expanduser()
        self.dir = d if d.is_absolute() else self.base / d
        self.games = [str(g) for g in (cfg.get("games") or DEFAULT_GAMES)]
        self.timeout_s = float(cfg.get("games_timeout_s", 90.0))
        keys = cfg.get("games_keys") or {}
        self.keys = {"subtitle": str(keys.get("subtitle", "RIGHT")), "play": str(keys.get("play", "LEFT"))}

    @property
    def active(self) -> bool:
        return self.name is not None

    def catalog(self) -> list[dict[str, str]]:
        """Every game this player can run, for a tag of its own (game:<name>): games/catalog.json
        (name, title, line, color, kind: "arcade" = in the arcade menu too, anything else, e.g. a
        puzzle, only by its tag), those with a file; the controller rule as in the menu."""
        try:
            cat = json.loads((self.dir / "catalog.json").read_text(encoding="utf-8")).get("games") or []
        except (OSError, ValueError, AttributeError) as ex:
            self.log(f"GAME no catalogue: {ex!r}")
            cat = []
        pad = bool(controllers()) if NEEDS_CONTROLLER else True
        out = []
        for g in cat:
            name = str(g.get("name") or "") if isinstance(g, dict) else ""
            if not name:
                continue
            if isinstance(g.get("app"), dict):           # another program: only when installed
                if app_program(g["app"]):
                    out.append({"name": name, "title": str(g.get("title") or name.upper()), "kind": "app"})
                continue
            if ((self.dir / f"{name}.lua").is_file() and (pad or name not in NEEDS_CONTROLLER)
                    and (not g.get("needs") or find_need(str(g["needs"])))):
                out.append({"name": name, "title": str(g.get("title") or name.upper()),
                            "kind": str(g.get("kind") or "arcade")})
        return out

    def _app_spec(self, name: str) -> Optional[dict[str, Any]]:
        try:
            cat = json.loads((self.dir / "catalog.json").read_text(encoding="utf-8")).get("games") or []
        except (OSError, ValueError, AttributeError):
            return None
        return next((g["app"] for g in cat if isinstance(g, dict) and g.get("name") == name
                     and isinstance(g.get("app"), dict)), None)

    def title(self, name: str) -> str:
        return next((g["title"] for g in self.catalog() if g["name"] == name), name.upper())

    def _needs(self) -> dict[str, str]:
        """game -> the program it needs (catalog "needs")."""
        try:
            cat = json.loads((self.dir / "catalog.json").read_text(encoding="utf-8")).get("games") or []
            return {str(g["name"]): str(g["needs"]) for g in cat if isinstance(g, dict) and g.get("needs")}
        except (OSError, ValueError, AttributeError, KeyError):
            return {}

    def available(self) -> list[str]:
        pad = bool(controllers()) if any(g in NEEDS_CONTROLLER for g in self.games) else True
        needs = self._needs()
        return [g for g in self.games if (self.dir / f"{g}.lua").is_file() and (pad or g not in NEEDS_CONTROLLER)
                and (g not in needs or find_need(needs[g]))]

    def next_name(self) -> Optional[str]:
        """The game after the one running (None after the last: games off)."""
        games = self.available()
        if not games:
            return None
        if self.name not in games:
            return games[0]
        i = games.index(self.name) + 1
        return games[i] if i < len(games) else None

    @property
    def in_menu(self) -> bool:
        return self.name == MENU

    def begin(self) -> None:
        """The arcade opens (from the film or the idle screen): sound off; the menu's GELUID line
        switches it (script-opt arcade-sound, which every game script reads; arcade.lua A.sound)."""
        self.timed_out = False
        try:
            self.ipc.command("change-list", "script-opts", "append", "arcade-sound=off")
        except Exception as ex:
            self.log(f"GAME sound not set off: {ex!r}")

    def open_menu(self) -> bool:
        """The arcade menu. It gets its games as script-opts (set before the script loads, so it
        can't miss them; "+": mpv splits script-opts on commas): arcade-games=a+b+c and arcade-pick=<the game to highlight first>."""
        games = self.available()
        try:
            self.ipc.command("change-list", "script-opts", "append", "arcade-games=" + "+".join(games))
            self.ipc.command("change-list", "script-opts", "append", "arcade-pick=" + (self.last_game or ""))
            self.ipc.command("change-list", "script-opts", "append", "arcade-thumbs=" + self._thumbs())
        except Exception as ex:
            self.log(f"GAME menu options not set: {ex!r}")
        return self.start(MENU)

    # where menu.lua shows a game's miniature, in its 1920x1080 coordinates
    THUMB_RECT = (1200, 220, 640, 360)

    def _thumbs(self) -> str:
        """The games' miniatures (games/thumbs/<game>.jpg) for the menu, as raw BGRA at this
        screen's own pixel size: overlay-add can't scale, and the 1920x1080 overlay is stretched to
        the screen. Cached in /tmp per size. Returns "dir:x:y:w:h" for menu.lua, "" without them
        (no PIL, no thumbs, no answer from mpv: the menu then draws a plain panel)."""
        src = self.dir / "thumbs"
        try:
            from PIL import Image  # type: ignore
            d = self.ipc.get_property("osd-dimensions", timeout_s=1.0)
            w, h = int(d["w"]), int(d["h"])
            if not src.is_dir() or w <= 0 or h <= 0:
                return ""
            sx, sy = w / 1920, h / 1080
            x, y, tw, th = (round(self.THUMB_RECT[0] * sx), round(self.THUMB_RECT[1] * sy),
                            round(self.THUMB_RECT[2] * sx), round(self.THUMB_RECT[3] * sy))
            out = Path(tempfile.gettempdir()) / f"kioskplayer-thumbs-{tw}x{th}"
            out.mkdir(exist_ok=True)
            for f in src.glob("*.jpg"):
                b = out / (f.stem + ".bgra")
                if b.exists() and b.stat().st_mtime >= f.stat().st_mtime:
                    continue
                r, g, bl, a = Image.open(f).convert("RGBA").resize((tw, th), Image.LANCZOS).split()
                tmp = b.with_suffix(".tmp")
                tmp.write_bytes(Image.merge("RGBA", (bl, g, r, a)).tobytes())
                tmp.replace(b)
            return f"{out}:{x}:{y}:{tw}:{th}"
        except Exception as ex:
            self.log(f"GAME menu: no miniatures ({ex!r})")
            return ""

    def start(self, name: str, opts: Optional[dict[str, str]] = None, solo: bool = False) -> bool:
        """Load games/<name>.lua; opts become script-opts (key=value; no commas in a value).
        solo: a game's own tag (game:<name>): no arcade menu around it, so its end screen's red
        button, Back and both buttons held stop it (and the film comes back) instead."""
        spec = self._app_spec(name)
        if spec is not None:
            return self._start_app(name, spec)
        path = self.dir / f"{name}.lua"
        if not path.is_file():
            self.log(f"GAME {name}: no {path}")
            return False
        if self.active:
            self.stop()
        opts = dict(opts or {})
        opts.setdefault("arcade-pad", str(len(controllers())))      # arcade.lua: A.has_pad()
        opts.setdefault("arcade-solo", "1" if solo and name not in (MENU, ADMIN) else "0")
        opts.setdefault("arcade-tag", "")                # (a game's own tag: its saved game, chess)
        need = self._needs().get(name)
        if need:
            opts[f"need-{need}"] = find_need(need) or ""
        for k, v in opts.items():
            try:
                self.ipc.command("change-list", "script-opts", "append", f"{k}={str(v).replace(',', ' ')}")
            except Exception as ex:
                self.log(f"GAME {name}: option {k} not set: {ex!r}")
        try:
            self.ipc.command("set_property", "pause", True)
            self.ipc.command("load-script", str(path))
        except Exception as ex:
            self.log(f"GAME {name} not started: {ex!r}")
            return False
        self.name = name
        self.solo = solo and name not in (MENU, ADMIN)
        if name not in (MENU, ADMIN):
            self.last_game = name
        self.leave = False
        self.last_press = time.time()
        self.down = {}
        self.both_since = None
        self.log(f"GAME {name} started")
        return True

    def _start_app(self, name: str, spec: dict[str, Any]) -> bool:
        """Another program over the paused screen (appmode.py). Always solo: out = back to the film."""
        if self.active:
            self.stop()
        try:
            self.ipc.command("set_property", "pause", True)
        except Exception as ex:
            self.log(f"GAME pause before {name} failed: {ex!r}")
        runner = AppRunner(name, spec, self.dir, self.log)
        if not runner.start():
            return False
        self.app, self.app_reason = runner, ""
        self.name, self.solo, self.leave = name, True, False
        self.last_press = time.time()
        self.down, self.both_since = {}, None
        self.log(f"GAME {name} started (app)")
        return True

    def stop(self) -> None:
        if self.app:
            self.app.stop(self.app_reason or "left")
            self.app = None
            self.log(f"GAME {self.name} stopped")
            self.name, self.leave, self.down = None, False, {}
            return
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
        self.leave = False

    def _key(self, cmd: str, side: str) -> None:
        """A button down/up to the game: as a script-message (arcade.lua), since mpv's emulated keys
        allow one key down at a time and both buttons together would never arrive. An app gets it
        over its socket."""
        if self.app:
            self.app.button(self.keys.get(side, "RIGHT").lower(), cmd == "keydown")
            return
        try:
            self.ipc.command("script-message", "arcade-button", self.keys.get(side, "RIGHT").lower(),
                             "down" if cmd == "keydown" else "up")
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
        if kind == "game-active":                # a controller in use: someone is playing (no log line)
            self.last_press = time.time()
            return True
        if kind == "game-back":                  # the controller's Back/Start: a game -> the menu -> out
            self.last_press = time.time()
            if self.in_menu or self.name == ADMIN or self.solo:
                self.log(f"GAME {self.name}: back, leaving")
                self.leave = True
            else:
                self.log(f"GAME {self.name}: controller back, to the menu")
                self.open_menu()
            return True
        if kind == "game-pick":                  # the menu: a game, or "" = leave the arcade
            pick = str(data or "").strip()
            if pick and pick in self.available():
                self.start(pick)
            else:
                self.log(f"GAME menu: {'leave' if not pick else 'no game ' + repr(pick)}")
                self.leave = True
            return True
        self.log(f"GAME {self.name}: {kind} {data}")
        return True

    def tick(self, now: Optional[float] = None) -> bool:
        """False: time to leave game mode (nobody played for timeout_s, the menu's STOPPEN, or both
        buttons held 3 s in the menu; held 3 s in a game goes back to the menu)."""
        if not self.active or self.leave:
            return False
        now = time.time() if now is None else now
        if self.app:
            why = self.app.poll(now)
            self.last_press = max(self.last_press, self.app.active_t)
            if why:
                self.log(f"GAME {self.name}: app {why}, leaving")
                self.app_reason = why
                self.timed_out = why == "max-time"
                return False
        if self.both_since is not None and now - self.both_since >= HOLD_BACK_S.get(self.name or "", 3.0):
            if self.in_menu or self.name == ADMIN or self.solo:
                self.log(f"GAME both buttons held in the {self.name}: leaving")
                return False
            self.log(f"GAME {self.name}: both buttons held, back to the menu")
            return self.open_menu()
        timeout = max(self.timeout_s, TIMEOUT_S.get(self.name or "", 0.0))
        if now - self.last_press >= timeout:
            self.log(f"GAME {self.name}: nobody played for {timeout:.0f} s, leaving")
            self.timed_out = True
            return False
        return True
