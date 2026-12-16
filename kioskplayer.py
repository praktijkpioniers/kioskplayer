#!/usr/bin/env python3
# museum_player.py — mpv renders everything (idle image + OSD + video), menu + color presets + sleep / blank modes
# Logs: /tmp/museum_player.log + /tmp/museum_mpv.log

from __future__ import annotations

import glob
import re
import json
import os
import queue
import random
import signal
import socket
import subprocess
import sys
import threading
import time
from dataclasses import dataclass
from pathlib import Path
from typing import Any, Optional

# ─────────────────────────────────────────────────────────────────────────────
# Hardware blank test knobs (CONFIGURABLE HERE, NOT IN MENU)
# ─────────────────────────────────────────────────────────────────────────────
#
# When blank_mode is XSET/VCGENCMD, you discovered mpv/OpenGL can wake DPMS.
# Choose one strategy for the test team (you):
#
#   "IGNORE"    : just issue dpms off/on; accept possible wake-ups
#   "KILL_MPV"  : quit mpv before DPMS off; restart mpv after DPMS on
#   "SIGSTOP"   : SIGSTOP mpv before DPMS off; SIGCONT after DPMS on (most deterministic)
#   "SOFT_IPC"  : try mpv IPC stop/pause/osd-off to reduce redraw before DPMS off
#   "SPAM_DPMS" : keep re-issuing dpms off periodically while in SLEEP
#
HARDWARE_SLEEP_STRATEGY = "SIGSTOP" #"SOFT_IPC" #"IGNORE" #"KILL_MPV" #"SPAM_DPMS" #"KILL_MPV" #"SIGSTOP"   # <- change me

# For SPAM_DPMS:
SPAM_DPMS_INTERVAL_S = 0.7            # seconds between "force off" commands
SPAM_DPMS_MAX_RUNTIME_S = 0.0         # 0.0 = run until wake, else stop after N seconds

#web control
CONTROL_UDP_HOST = "127.0.0.1"
CONTROL_UDP_PORT = 9999
CONTROL_MAGIC = b"CONFIG_CHANGED\n"


# ─────────────────────────────────────────────────────────────────────────────


import mlang
import roombus
import tagmqtt
import tagreader
from gamemode import ADMIN, GameMode
from themes import ENGINE_LUA, ThemeController, ThemeRoom

# GPIO optional (PC dev mode)
try:
    from gpiozero import Button as GpioButton, LED as GpioLED  # type: ignore
except Exception:
    GpioButton = None
    GpioLED = None


LOG_PATH = Path("/tmp/museum_player.log")
MPV_LOG_PATH = Path("/tmp/museum_mpv.log")

SKIP_LOG = False   # True: print only (no /tmp/museum_player.log)


def log(msg: str) -> None:
    print(msg, flush=True)
    if SKIP_LOG:
        return
    try:
        if LOG_PATH.exists() and LOG_PATH.stat().st_size > 5_000_000:      # /tmp: keep it small
            LOG_PATH.replace(LOG_PATH.with_suffix(".log.1"))
        LOG_PATH.parent.mkdir(parents=True, exist_ok=True)
        with LOG_PATH.open("a", encoding="utf-8") as f:
            f.write(f"{time.strftime('%F %T')} {msg}\n")
    except Exception:
        pass


CONFIG_PATH = Path("./config.json")
VERBOSE = False
SHOW_PASS_HINT = True


# Blank/sleep behaviour:
#   NONE     : do nothing (screen never blanked by us)
#   BLACK    : fake black (no wake delay)
#   XSET     : X11 DPMS off/on via xset (wake delay ~2s)
#   VCGENCMD : legacy display_power 0/1 (wake delay ~2s)
#   WAYLAND  : placeholder (not implemented yet; we fall back to BLACK)
DEFAULT_CONFIG: dict[str, Any] = {
    "video_dir": str(Path("~/Videos").expanduser().resolve()),
    "image_dir": "./images",

    "active_video": 0,
    "loop_mode": "OFF",  # OFF | SINGLE | ALL | RANDOM

    "button_pin": 17,
    "led_pin": None,
    "button_bounce_s": 0.05,
    "long_press_s": 1.0,

    "passkey": ".--..-",
    "passkey_timeout_s": 3.0,

    "menu_timeout_s": 60.0,

    # Screen timeout (menu-cyclable)
    "idle_timeout_s": 60.0,       # <- default 60 as requested
    "monitor_wake_s": 2.0,        # <- only for hardware blank modes

    # NEW: after going fake-black, transition into real powersave after N seconds (default 300 = 5min)
    "powersave_after_s": 300.0,

    # Unified blank mode (single source of truth)
    "blank_mode": "XSET",         # NONE | BLACK | XSET | VCGENCMD | WAYLAND

    # Fake-black options
    "sleep_black_image": "./images/black.png",

    "ui_title": "Waterlinie Museum",
    "ui_subtitle": "Druk op de start knop",
    "ui_loading": "Afspelen…",
    "ui_background_image": "./images/logo1.png",

    "mpv_ipc_path": "/tmp/museum_player_mpv.sock",
    "mpv_binary": "mpv",
    "mpv_hwdec": "no",
    "mpv_profile": "fast",             # mpv's scaling profile: "fast" keeps a Pi 4 at full frame rate ("" = mpv's default)

    "osd_idle_ms": 120000,
    "osd_menu_ms": 1500,
    "osd_pass_ms": 1500,

    "color_preset": "VIVID",  # NEUTRAL | VIVID | PUNCHY | CRAZY | CUSTOM
    "color_saturation": 1.35,
    "color_brightness": 0.00,
    "color_gamma": 1.00,
    "color_contrast": 1.00,

    "web_port": 8080,

    # Gallery mode switch
    "play_mode": "VIDEO",  # VIDEO | SLIDESHOW

    # NEW: expo/continuous mode (auto-start after idle timeout even if loop_mode is OFF)
    "expo_mode": False,

    # NEW: slideshow timing (seconds per image) when play_mode=SLIDESHOW
    "slideshow_interval_s": 10.0,

    # NEW: screensaver schedule gating (when idle blanking is allowed)
    # window may cross midnight (e.g., 17:00 -> 09:00)
    "screensaver_window_enable": True,
    "screensaver_start_hhmm": "17:00",
    "screensaver_end_hhmm": "09:00",

    # Subtitle control (2nd button)
    "subtitle_button_pin": 27,          # pick your GPIO
    "subtitle_button_bounce_s": 0.05,
    "subtitle_restart_window_s": 3.0,   # "reasonable time limit"
    "subtitle_lang_prefer": ["nl", "en", "de", "fr", "es"],

    # a language whose audio the video has (a tagged track, or a "<video>.<lang>.mp4/.m4a" file next
    # to it) plays in that language with its subtitles too (René 2026-12-02); False: without
    "subtitles_with_audio_lang": True,
    # the language a video starts in when nobody chose one (or the choice ran out): its audio track
    # in this language when it has one; the file in it when a video only comes as language files
    "default_lang": "nl",
    # a chosen language fades out when nobody touches a tag or the language button: for lang_full_s
    # the video plays in it (its audio, else its subtitles); after that a video starts in
    # default_lang with subtitles in the chosen language, until the choice is forgotten
    # (room_lang_remember_s, or subtitle_remember_s for a screen on its own). Only when a video
    # starts: what plays keeps playing as it is.
    "lang_full_s": 300.0,

    # RFID tag readers (USB, typing like a keyboard): any reader plugged in is found and taken
    # (see tagreader.py; the user needs the 'input' group). rfid_tags couples a tag to a language:
    # {"0004123456": "de", ...}; a scan chooses it like the language button (for the room too).
    # Tags seen and readers learned are kept in rfid_state_dir (the web page shows them).
    "rfid_enabled": True,
    "rfid_tags": {},
    # films with story variants (Dubaai: one passage differs for visitors from "buiten" or
    # "binnen" de linie; extra audio tracks marked "variant" in <name>.languages.json): which cut
    # to play; "" = the plain one. Later chosen per visitor, not here.
    "story_variant": "",
    # sound volume of the player, 0-100 (mpv's volume; the admin screen can change it)
    "volume": 100,
    # an ordinary keyboard as the two buttons (for testing without GPIO, e.g. a VM): key names
    # per button; "play" = the GREEN button on the left (button_pin), "subtitle" = the RED one on
    # the right (René 2026-12-14, seen on fons-xi-1; it was the other way round here). Read through
    # the tag reader's keyboard listener (needs rfid_enabled and the 'input' group); a tag reader's
    # own keys never count. {} = off.
    "keyboard_buttons": {"play": ["KEY_LEFT", "KEY_G"], "subtitle": ["KEY_RIGHT", "KEY_R"],
                         "both": ["KEY_DOWN", "KEY_B"]},     # both: the two at once (over remote desktop
                                                             # two held keys don't arrive together)
    # staff tags (their own batch, never museum wristbands): a scan does a config action instead of a
    # language, here on the screen without asking the registry: {"0004123456": "themes:toggle", ...}.
    # Actions (STAFF_TAGS.md): themes:on|off|toggle (seasonal theming; shared with the room like the
    # web page's theme settings); arcade:on|off|toggle (the arcade menu: left/right scroll,
    # both = start; "games" = arcade:toggle), game:<name> (that game at once); power:on|off|toggle (the
    # screen off and deaf to buttons and visitors' tags until switched on again, kept over a
    # restart). The registry may answer {"action": ...} for a staff tag too, but never power:
    # EM tags clone trivially. The same actions come in on the control port ("action <a>": the
    # web page's /api/action, later Home Assistant).
    "admin_tags": {},
    # a staff tag shown again counts again after this many seconds (short: readers differ). A reader
    # that re-sends a tag lying on it does so at a steady interval; the player learns that interval
    # per reader (from any tag, rfid_state_dir/reader_timing.json) and then ignores reads within
    # 1.5x of it, so a lying staff tag acts once. Set it higher for a reader known to repeat fast.
    "admin_debounce_s": 1.0,
    # the arcade (gamemode.py, games/*.lua): the games its menu lists, back to the player after
    # games_timeout_s without a press (or the menu's STOPPEN; both buttons held 3 s: a game -> the
    # menu -> the player); games_keys: which GPIO button is the game's LEFT and which its RIGHT.
    # A visitor's tag always ends the arcade.
    "games_dir": "./games",
    "games": ["retroscoop", "water", "schootsveld", "seinpost", "polderprix", "waaier", "flipper_kerst", "flipper_kerstdief", "flipper_winter", "flipper_verkeer", "breakout", "snake", "invasie", "chess"],
    "games_timeout_s": 90.0,
    # power:off by a staff tag (or the control port), kept here so a restart doesn't undo it
    "power_on": True,
    # what this screen must never do, whatever a staff tag, the registry, the admin screen, the
    # control port or the room says: "themes" (seasonal themes stay off), "arcade" (no arcade and
    # no game), "admin" (no admin screen). E.g. MP01 (WWI): ["themes", "arcade"]. [] = everything.
    "disabled_features": [],
    "games_keys": {"play": "LEFT", "subtitle": "RIGHT"},     # green (play) left, red right
    # USB/Bluetooth game controllers in the arcade (mpv --input-gamepad); the player itself ignores them
    "gamepad": True,
    # the museum's tag registry (track, see the langphone design): every tag is looked up first as
    # GET <url>/<10-digit tag> -> {"lang": .., "fallback": ..} or {"action": ..} (404 = unknown);
    # rfid_tags/admin_tags are used only for a 404 or when track can't be reached. "" = off.
    # The visitor paired the wristband at the language phone; fallback is played when this video
    # lacks lang.
    "tag_registry_url": "",
    # sent as "Authorization: Bearer <token>" (the registry is reached through track's public
    # tunnel, so reads need a key; it only reads). Lives in config.json, never in git.
    "tag_registry_token": "",
    "tag_registry_timeout_s": 2.0,
    # the museum's own broker first (René 2026-12-16: the .10 role hosts MQTT and the metadata;
    # tagmqtt.py): a pairing there wins, track is the fallback when the broker doesn't know the tag
    # or can't be reached. "" = off. Language only: staff actions never come from this broker.
    "tag_mqtt_host": "",
    "tag_mqtt_port": 1883,
    "tag_mqtt_timeout_s": 0.8,
    # what a tag does besides choosing its language:
    #   "switch"  keep playing, now in that language (idle: only choose it)
    #   "restart" start the video from the top in that language (idle: start it)
    #   "hybrid"  a new language: keep playing; the same language again: from the top (idle: start)
    #   "smart"   for a room where anyone may walk in (see _tag_action): a new language early or
    #             late in the video (rfid_smart_restart_s, or the first 10%): from the top; in the
    #             middle: keep playing for whoever watches, and the same language again: from the top;
    #             a language the video doesn't have: no restart; idle: start
    "rfid_mode": "switch",
    "rfid_smart_restart_s": 30.0,
    "rfid_state_dir": "~/.local/state/kioskplayer",

    "subtitle_remember_s": 120.0,  # remember selection for 2 minutes
    "subtitle_default_on": False,
    # nobody chose a language: these subtitles, the first one below, the second above it (mpv's
    # secondary subtitles); a video lacking one shows the other. [] = subtitle_default_on decides.
    "subtitle_default_langs": ["nl", "en"],
    # "room": a language chosen on one screen goes for every player in the room (needs "room"
    # enabled below) and lasts room_lang_remember_s; "screen": each screen on its own
    "subtitle_scope": "room",
    "room_lang_remember_s": 1200.0,

    # Seasonal themes (calendar in themes/events.json, artwork in themes/<theme>/)
    "themes_enabled": True,
    "themes_disabled_types": [],       # e.g. ["halloween"]: skip that one; a family ("sinterklaas") or one day ("sinterklaas-intocht")
    "themes_force": "",                # preview: theme or event ("sinterklaas-intocht") to show regardless of date
    "themes_level": "auto",            # "auto" = follow the calendar, or a fixed level 0..9 (9 = demo grid)
    "themes_max_level": 8,             # cap for "auto" (8 = full blown on the day itself)
    "themes_date_override": "",        # preview: pretend today is YYYY-MM-DD
    "themes_closed_days": ["mon"],     # closed: with the level on auto, the coming season in full (to try it out)
    "themes_text": False,              # characters may say shouts/jokes in speech balloons
    # "room": theme settings changed on one screen (webcontrol) go for every player in the room
    # (needs "room" enabled below); "screen": each screen on its own
    "themes_scope": "room",

    # TV overscan: fraction of the screen a TV hides at each side, 0.03 or [left, top, right, bottom];
    # theme animations and the watermark stay inside the rest
    "screen_overscan": 0,

    # TV-style watermark
    "watermark_enabled": True,
    "watermark_image": "themes/watermark/default.png",
    "watermark_position": "top-right",  # top-left | top-right | bottom-left | bottom-right
    "watermark_style": "white",         # white (TV-logo silhouette) | original (logo colours)
    "watermark_height": 0.08,           # fraction of screen height
    "watermark_opacity": 0.6,
    "watermark_margin": 0.025,

    # Room: players of one room share state (later: one language for the room, animations moving
    # from screen to screen). See roombus.py. transports: "udp-broadcast", {"udp-multicast": ip},
    # {"udp-peers": [host, ...]} (other subnets, tailnet); several at once is fine.
    # layout: node names (hostnames) left to right as a visitor sees the screens, for animations
    # moving from screen to screen (or a list of such rows, nothing crosses between rows; the
    # order is also the order in which screens start showing things); gap_px: the space between two screens, in pixels (at 1080p);
    # wrap: the screens go all round the room (the last one's right edge leads to the first one's left)
    "room": {"enabled": False, "group": "", "node": "", "port": 47800,
             "transports": ["udp-broadcast"], "key_file": "", "layout": [], "gap_px": 16, "wrap": False},
}



def disabled_features(cfg: dict[str, Any]) -> set[str]:
    """config disabled_features as a set of lowercase names (a lone string counts as one)."""
    v = cfg.get("disabled_features") or []
    return {str(x).strip().lower() for x in ([v] if isinstance(v, str) else v)}


def load_config() -> dict[str, Any]:
    merged = dict(DEFAULT_CONFIG)
    changed = False

    if CONFIG_PATH.exists():
        try:
            data = json.loads(CONFIG_PATH.read_text(encoding="utf-8"))
            if isinstance(data, dict):
                merged.update(data)
                for k in DEFAULT_CONFIG:
                    if k not in data:
                        changed = True
            else:
                changed = True
        except Exception as e:
            log(f"CONFIG parse failed: {e!r}")
            changed = True
    else:
        changed = True

    if "themes" in disabled_features(merged):
        merged["themes_enabled"], merged["themes_force"] = False, ""

    if changed:
        try:
            save_config(merged)
            log("CONFIG auto-filled missing keys")
        except Exception as e:
            log(f"CONFIG auto-save failed: {e!r}")

    return merged



# the theme settings a screen shares with the room (themes_scope "room")
THEMES_SHARED = ("themes_enabled", "themes_disabled_types", "themes_force", "themes_level",
                 "themes_max_level", "themes_date_override", "themes_text", "themes_closed_days")


def themes_settings(cfg: dict[str, Any]) -> dict[str, Any]:
    return {k: cfg.get(k, DEFAULT_CONFIG.get(k)) for k in THEMES_SHARED}


def save_config(cfg: dict[str, Any]) -> None:
    tmp = CONFIG_PATH.with_suffix(".tmp")
    tmp.write_text(json.dumps(cfg, indent=2, sort_keys=True), encoding="utf-8")
    tmp.replace(CONFIG_PATH)



class DisplayBlanker:
    """One place that knows how to blank/unblank for the chosen blank_mode."""

    def __init__(self, cfg: dict[str, Any]):
        self.cfg = cfg

    def blank_mode(self) -> str:
        return str(self.cfg.get("blank_mode", "BLACK")).upper()

    def hw_blank_off(self) -> None:
        mode = self.blank_mode()
        if mode == "XSET":
            self._run(["xset", "dpms", "force", "off"])
        elif mode == "VCGENCMD":
            self._run(["vcgencmd", "display_power", "0"])
        else:
            pass

    def hw_blank_on(self) -> None:
        mode = self.blank_mode()
        if mode == "XSET":
            self._run(["xset", "dpms", "force", "on"])
        elif mode == "VCGENCMD":
            self._run(["vcgencmd", "display_power", "1"])
        else:
            pass

    def is_hardware_mode(self) -> bool:
        return self.blank_mode() in ("XSET", "VCGENCMD")

    def _run(self, argv: list[str]) -> None:
        try:
            p = subprocess.run(argv, check=False, capture_output=True, text=True)
            log(f"blank cmd rc={p.returncode} argv={argv!r} out={p.stdout[-200:]!r} err={p.stderr[-200:]!r}")
        except Exception as e:
            log(f"blank cmd exception argv={argv!r} err={e!r}")


@dataclass
class BtnEvent:
    kind: str   # "down" | "up" | "config"
    t: float



class ButtonIO:
    """
    GPIO if available. Otherwise reads stdin:
      - press 's' + Enter for short, 'l' + Enter for long
    """

    def __init__(self, pin: int, led_pin: Optional[int], bounce_s: float, enable_stdin: bool = True):
        self.q: "queue.Queue[BtnEvent]" = queue.Queue()
        self.button = None
        self.led = None

        if GpioButton is not None:
            try:
                self.button = GpioButton(pin, pull_up=True, bounce_time=max(0.0, float(bounce_s)))
                self.button.when_pressed = self._on_down
                self.button.when_released = self._on_up
                log(f"GPIO enabled pin={pin} bounce={bounce_s}")
            except Exception as e:
                log(f"GPIO init failed: {e!r}")
                self.button = None

            if led_pin is not None and GpioLED is not None:
                try:
                    self.led = GpioLED(int(led_pin))
                except Exception:
                    self.led = None
        else:
            log("GPIO unavailable (gpiozero not installed)")

        if self.button is None and enable_stdin:
            thr = threading.Thread(target=self._stdin_loop, daemon=True)
            thr.start()
            log("stdin button emulation enabled (type 's' or 'l' + Enter)")

    def inject_config_changed(self) -> None:
        self.q.put(BtnEvent("config", time.time()))


    def _stdin_loop(self) -> None:
        while True:
            try:
                line = sys.stdin.readline()
                if not line:
                    time.sleep(0.1)
                    continue
                line = line.strip().lower()
                if line == "s":
                    t = time.time()
                    self.q.put(BtnEvent("down", t))
                    self.q.put(BtnEvent("up", t + 0.1))
                elif line == "l":
                    t = time.time()
                    self.q.put(BtnEvent("down", t))
                    self.q.put(BtnEvent("up", t + 2.0))
            except Exception:
                time.sleep(0.1)

    def _on_down(self) -> None:
        self.q.put(BtnEvent("down", time.time()))

    def _on_up(self) -> None:
        self.q.put(BtnEvent("up", time.time()))

    def led_set(self, on: bool) -> None:
        if self.led is None:
            return
        try:
            self.led.on() if on else self.led.off()
        except Exception:
            pass


class MpvIpc:
    def __init__(self, ipc_path: str):
        self.ipc_path = ipc_path
        self._sock: Optional[socket.socket] = None
        self._rbuf = b""
        self._next_id = 1
        self.events: "queue.Queue[dict[str, Any]]" = queue.Queue()
        self._reader_thr: Optional[threading.Thread] = None
        self._stop_reader = False
        self._replies: dict[int, dict[str, Any]] = {}
        self._reply_cv = threading.Condition()
        # The theme controller talks to mpv from its own thread; keep requests whole.
        self._send_lock = threading.Lock()


    def connect(self, timeout_s: float = 5.0) -> None:
        t0 = time.monotonic()
        while True:
            try:
                s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
                s.connect(self.ipc_path)
                self._sock = s
                log(f"IPC connected {self.ipc_path}")
                break
            except Exception:
                if time.monotonic() - t0 > timeout_s:
                    raise
                time.sleep(0.05)

        self._stop_reader = False
        self._reader_thr = threading.Thread(target=self._reader_loop, daemon=True)
        self._reader_thr.start()

    def close(self) -> None:
        self._stop_reader = True
        if self._sock:
            try:
                self._sock.close()
            except Exception:
                pass
        self._sock = None

    def get_property(self, name: str, timeout_s: float = 1.0) -> Any:
        rep = self.command_reply_wait("get_property", name, timeout_s=timeout_s)
        if rep.get("error") == "success":
            return rep.get("data")
        return None

    def command_reply_wait(self, *args: Any, timeout_s: float = 1.0) -> dict[str, Any]:
        if self._sock is None:
            raise RuntimeError("mpv IPC not connected")

        with self._send_lock:
            req_id = self._next_id
            self._next_id += 1
            req = {"command": list(args), "request_id": req_id}
            self._sock.sendall((json.dumps(req) + "\n").encode("utf-8"))

        deadline = time.monotonic() + max(0.05, float(timeout_s))
        with self._reply_cv:
            while True:
                if req_id in self._replies:
                    return self._replies.pop(req_id)
                now = time.monotonic()
                if now >= deadline:
                    return {"request_id": req_id, "error": "timeout"}
                self._reply_cv.wait(timeout=deadline - now)


    def _reader_loop(self) -> None:
        while not self._stop_reader and self._sock is not None:
            try:
                chunk = self._sock.recv(4096)
                if not chunk:
                    time.sleep(0.05)
                    continue
                self._rbuf += chunk
                while b"\n" in self._rbuf:
                    line, self._rbuf = self._rbuf.split(b"\n", 1)
                    line = line.strip()
                    if not line:
                        continue
                    try:
                        msg = json.loads(line.decode("utf-8", "replace"))
                        if not isinstance(msg, dict):
                            continue

                        # Event messages
                        if "event" in msg:
                            self.events.put(msg)
                            continue

                        # Reply messages
                        if "request_id" in msg:
                            rid = int(msg.get("request_id") or 0)
                            if rid:
                                with self._reply_cv:
                                    self._replies[rid] = msg
                                    self._reply_cv.notify_all()

                    except Exception:
                        pass
            except Exception:
                time.sleep(0.05)

    def command(self, *args: Any) -> None:
        self.command_reply(*args)

    def command_named(self, cmd: dict[str, Any]) -> None:
        """A command with named arguments ({"name": "loadfile", "url": ..., "options": ...}): the
        same on every mpv, where positional loadfile changed in 0.38 (an index before the options)."""
        if self._sock is None:
            raise RuntimeError("mpv IPC not connected")
        with self._send_lock:
            req_id = self._next_id
            self._next_id += 1
            self._sock.sendall((json.dumps({"command": cmd, "request_id": req_id}) + "\n").encode("utf-8"))

    def command_reply(self, *args: Any) -> dict[str, Any]:
        if self._sock is None:
            raise RuntimeError("mpv IPC not connected")
        with self._send_lock:
            req_id = self._next_id
            self._next_id += 1
            req = {"command": list(args), "request_id": req_id}
            data = (json.dumps(req) + "\n").encode("utf-8")
            self._sock.sendall(data)
        return {"request_id": req_id}

    def set_property(self, name: str, value: Any) -> None:
        self.command("set_property", name, value)

    def show_text(self, text: str, duration_ms: int = 2000) -> None:
        self.command("show-text", text, duration_ms)


class MpvRenderer:
    VIDEO_EXTS = (".mp4", ".mkv", ".avi", ".mov", ".webm")
    IMAGE_EXTS = (".png", ".jpg", ".jpeg", ".bmp", ".gif", ".webp")

    COLOR_PRESETS: dict[str, dict[str, float]] = {
        "NEUTRAL": {"saturation": 1.00, "brightness": 0.00, "contrast": 1.00, "gamma": 1.00},
        "VIVID": {"saturation": 1.35, "brightness": 0.00, "contrast": 1.05, "gamma": 1.00},
        "PUNCHY": {"saturation": 1.25, "brightness": 0.03, "contrast": 1.15, "gamma": 0.95},
        "CRAZY": {"saturation": 1.70, "brightness": 0.05, "contrast": 1.20, "gamma": 0.90},
        "BLACK&WHITE": {"saturation": 0.0, "brightness": -0.15, "contrast": 1.10, "gamma": 1.00},
        "B&W FLAT": {"saturation": 0.0, "brightness": 0.00, "contrast": 1.00, "gamma": 1.00},
        "B&W CINEMA": {"saturation": 0.0, "brightness": 0.02, "contrast": 1.12, "gamma": 0.95},
        "SEPIA": {"saturation": 0.35, "brightness": 0.05, "contrast": 1.05, "gamma": 0.90},
        "SEPIA SUBTLE": {"saturation": 0.50, "brightness": 0.03, "contrast": 1.03, "gamma": 0.95},
    }

    def __init__(self, cfg: dict[str, Any]):
        self.volume = max(0, min(100, int(cfg.get("volume", 100) or 0)))
        self.cfg = cfg
        self.ipc_path = str(cfg.get("mpv_ipc_path", "/tmp/museum_player_mpv.sock"))
        self.mpv_bin = str(cfg.get("mpv_binary", "mpv"))
        self.hwdec = str(cfg.get("mpv_hwdec", "no"))
        self.profile = str(cfg.get("mpv_profile", "fast") or "")
        self.gamepad = bool(cfg.get("gamepad", True)) and self._mpv_has_option("input-gamepad")

        self.proc: Optional[subprocess.Popen] = None
        self.ipc = MpvIpc(self.ipc_path)

        self._idle_path: Optional[Path] = None
        self._showing_idle: bool = False


    def _mpv_has_option(self, name: str) -> bool:
        """Does this mpv know --<name>? An mpv built without SDL2 (Ubuntu 26.04's 0.41) has no
        --input-gamepad, and an unknown option makes it refuse to start at all."""
        try:
            out = subprocess.run([self.mpv_bin, "--list-options"], capture_output=True, text=True, timeout=10).stdout
        except Exception as e:
            log(f"mpv --list-options failed: {e!r}")
            return False
        if f"--{name} " not in out and not out.rstrip().endswith(f"--{name}"):
            log(f"mpv has no --{name}: not used")
            return False
        return True
    def start(self) -> None:
        try:
            LOG_PATH.write_text("", encoding="utf-8")
        except Exception:
            pass
        try:
            MPV_LOG_PATH.write_text("", encoding="utf-8")
        except Exception:
            pass

        ipc_parent = Path(self.ipc_path).parent
        try:
            ipc_parent.mkdir(parents=True, exist_ok=True)
        except Exception as e:
            log(f"IPC parent mkdir failed {ipc_parent}: {e!r}")

        try:
            if os.path.exists(self.ipc_path):
                os.unlink(self.ipc_path)
        except Exception as e:
            log(f"IPC unlink failed: {e!r}")

        args = [
            self.mpv_bin,
            "--fs",
            "--no-border",
            "--no-terminal",
            "--force-window=yes",
            "--vo=gpu",
            "--gpu-api=opengl",
            f"--hwdec={self.hwdec}",
            *([f"--profile={self.profile}"] if self.profile else []),
            "--osd-align-x=center",
            "--osd-align-y=top",
            "--osd-level=1",
            "--osd-font-size=36",
            "--no-osc",
            #"--video-sync=display-vdrop",
            "--video-sync=audio",
            "--cursor-autohide=always",
            "--input-default-bindings=no",
            # game controllers (SDL: hot-plug, one standard layout for most pads); only the arcade's
            # games bind them, the player ignores them
            *(["--input-gamepad=yes"] if self.gamepad else []),
            "--input-vo-keyboard=no",
            f"--input-ipc-server={self.ipc_path}",
            "--idle=yes",
            "--image-display-duration=inf",
            "--loop-file=no",
            f"--volume={self.volume}",
            f"--log-file={str(MPV_LOG_PATH)}",
        ]
        if ENGINE_LUA.exists():
            args.append(f"--script={ENGINE_LUA}")

        log(f"Starting mpv: {' '.join(args)}")
        self.proc = subprocess.Popen(args, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)

        t0 = time.monotonic()     # monotonic: NTP may step the clock at boot (fons-viii 2026-12-16: +48 s = a dead screen)
        while not os.path.exists(self.ipc_path):
            if self.proc.poll() is not None:
                log("ERROR: mpv exited before creating IPC socket")
                raise RuntimeError("mpv exited early; see /tmp/museum_mpv.log")
            if time.monotonic() - t0 > 5.0:
                log("ERROR: IPC socket did not appear in time")
                raise RuntimeError("mpv IPC socket not created; check mpv_ipc_path and /tmp/museum_mpv.log")
            time.sleep(0.05)

        self.ipc.connect(timeout_s=5.0)
        self.ipc.command("enable_event", "end-file")
        self.ipc.command("enable_event", "file-loaded")
        self.ipc.set_property("osd-fractions", False)

        self.apply_color_from_cfg()

    def stop(self) -> None:
        try:
            self.ipc.command("quit")
        except Exception:
            pass
        self.ipc.close()
        if self.proc is not None:
            try:
                self.proc.terminate()
            except Exception:
                pass
            self.proc = None

    def freeze(self) -> None:
        # Hard stop: mpv cannot repaint, cannot wake DPMS.
        if self.proc is None:
            return
        try:
            os.kill(self.proc.pid, signal.SIGSTOP)
            log(f"mpv SIGSTOP pid={self.proc.pid}")
        except Exception as e:
            log(f"mpv SIGSTOP failed: {e!r}")

    def thaw(self) -> None:
        if self.proc is None:
            return
        try:
            os.kill(self.proc.pid, signal.SIGCONT)
            log(f"mpv SIGCONT pid={self.proc.pid}")
        except Exception as e:
            log(f"mpv SIGCONT failed: {e!r}")

    def ipc_soft_sleep(self) -> None:
        # Best-effort: reduce redraw sources before DPMS off.
        # (Not guaranteed — mpv may still present frames.)
        try:
            self.ipc.set_property("osd-level", 0)
        except Exception:
            pass
        try:
            self.ipc.set_property("pause", True)
        except Exception:
            pass
        try:
            self.ipc.command("stop")
        except Exception:
            pass

    def ipc_soft_wake(self) -> None:
        # Restore basic OSD; visuals will be reloaded by enter_idle() anyway.
        try:
            self.ipc.set_property("osd-level", 1)
        except Exception:
            pass
        try:
            self.ipc.set_property("pause", False)
        except Exception:
            pass

    def is_alive(self) -> bool:
        return self.proc is not None and (self.proc.poll() is None)

    def apply_color_from_cfg(self) -> None:
        preset = str(self.cfg.get("color_preset", "VIVID")).upper()
        sat = float(self.cfg.get("color_saturation", 1.35))
        bri = float(self.cfg.get("color_brightness", 0.0))
        con = float(self.cfg.get("color_contrast", 1.0))
        gam = float(self.cfg.get("color_gamma", 1.0))
        self.set_color(preset, sat, bri, con, gam)

    def set_color(self, preset: str, sat: float, bri: float, con: float, gam: float) -> None:
        preset = preset.upper()
        if preset != "CUSTOM" and preset in self.COLOR_PRESETS:
            p = self.COLOR_PRESETS[preset]
            sat = float(p["saturation"])
            bri = float(p["brightness"])
            con = float(p.get("contrast", 1.0))
            gam = float(p["gamma"])

        vf = f"eq=saturation={sat:.3f}:brightness={bri:.3f}:contrast={con:.3f}:gamma={gam:.3f}"
        log(f"apply vf: {vf} preset={preset}")
        try:
            self.ipc.set_property("vf", vf)
        except Exception as e:
            log(f"set_property vf failed: {e!r}")

    def force_black(self, on: bool) -> None:
        if on:
            try:
                self.ipc.set_property("vf", "eq=brightness=-1.000")
            except Exception as e:
                log(f"force_black ON failed: {e!r}")
        else:
            self.apply_color_from_cfg()

    def load_idle(self, img: Optional[Path], force: bool = False) -> None:
        if (not force) and self._showing_idle and (img == self._idle_path):
            return

        self._idle_path = img
        self._showing_idle = True
        try:
            self.ipc.show_text("", 1)
        except Exception:
            pass

        if img and img.exists():
            log(f"mpv idle loadfile {img}")
            self.ipc.command("loadfile", str(img), "replace")
            self.ipc.set_property("loop-file", "no")
        else:
            log("mpv idle stop (no background image)")
            self.ipc.command("stop")
            try:
                self.ipc.show_text("", 1)
            except Exception:
                pass

    def play_video(self, path: Path, loop_inf: bool, start_s: Optional[float] = None) -> None:
        self._showing_idle = False
        log(f"mpv loadfile {path} loop_inf={loop_inf}" + (f" start={start_s:.1f}" if start_s else ""))
        if start_s:                                   # (per file: the next one starts at 0 again)
            self.ipc.command_named({"name": "loadfile", "url": str(path), "flags": "replace",
                                    "options": f"start={start_s:.2f}"})
        else:
            self.ipc.command("loadfile", str(path), "replace")
        self.ipc.set_property("loop-file", "inf" if loop_inf else "no")

    def stop_video(self) -> None:
        log("mpv stop_video")
        self.ipc.command("stop")
        self.load_idle(self._idle_path, force=True)

    def osd(self, lines: list[str], duration_ms: int = 1000) -> None:
        txt = "\n".join(lines)
        log(f"osd {duration_ms}ms: {txt.replace(chr(10), ' | ')}")
        self.ipc.show_text(txt, duration_ms)


class App:
    LOOP_LABELS = ["OFF", "SINGLE", "ALL", "RANDOM"]
    BLANK_LABELS = ["NONE", "BLACK", "XSET", "VCGENCMD", "WAYLAND"]
    TIMEOUT_CHOICES = [5, 10, 30, 60, 90, 180, 300, 600]
    COLOR_LABELS = list(MpvRenderer.COLOR_PRESETS.keys()) + ["CUSTOM"]

    # NEW: menu-cyclable deep-powersave delay; 300s default is “5 min then powersave”
    POWERSAVE_CHOICES = [0, 300, 600, 1800]  # OFF, 5m, 10m, 30m

    # Subtitle sidecars we consider while scanning the video directory
    SUB_EXTS = (".srt", ".vtt", ".ass", ".ssa")

    def __init__(self, cfg: dict[str, Any]):
        self.cfg = cfg
        self.blanker = DisplayBlanker(cfg)

        self.video_dir = Path(str(cfg.get("video_dir", DEFAULT_CONFIG["video_dir"]))).expanduser().resolve()
        self.image_dir = Path(str(cfg.get("image_dir", DEFAULT_CONFIG["image_dir"]))).expanduser()

        self.long_press_s = float(cfg.get("long_press_s", 1.0))
        self.passkey = str(cfg.get("passkey", ".--..-"))
        self.passkey_timeout_s = float(cfg.get("passkey_timeout_s", 3.0))
        self.menu_timeout_s = float(cfg.get("menu_timeout_s", 60.0))

        self.idle_timeout_s = float(cfg.get("idle_timeout_s", 60.0))
        self.monitor_wake_s = float(cfg.get("monitor_wake_s", 2.0))

        # NEW
        self.powersave_after_s = float(cfg.get("powersave_after_s", 300.0))

        self.osd_idle_ms = int(cfg.get("osd_idle_ms", 120000))
        self.osd_menu_ms = int(cfg.get("osd_menu_ms", 1500))
        self.osd_pass_ms = int(cfg.get("osd_pass_ms", 1500))

        self.loop_mode = str(cfg.get("loop_mode", "OFF")).upper()
        if self.loop_mode not in self.LOOP_LABELS:
            self.loop_mode = "OFF"

        self.active_video = int(cfg.get("active_video", 0))

        self.blank_mode = str(cfg.get("blank_mode", "BLACK")).upper()
        if self.blank_mode not in self.BLANK_LABELS:
            self.blank_mode = "BLACK"
        self.sleep_black_image = Path(str(cfg.get("sleep_black_image", "./images/black.png"))).expanduser()

        self.color_preset = str(cfg.get("color_preset", "VIVID")).upper()
        if self.color_preset not in self.COLOR_LABELS:
            self.color_preset = "VIVID"
        self.color_saturation = float(cfg.get("color_saturation", 1.35))
        self.color_brightness = float(cfg.get("color_brightness", 0.0))
        self.color_gamma = float(cfg.get("color_gamma", 1.0))
        self.color_contrast = float(cfg.get("color_contrast", 1.0))

        self.io = ButtonIO(
            int(cfg.get("button_pin", 17)),
            cfg.get("led_pin"),
            bounce_s=float(cfg.get("button_bounce_s", 0.05)),
        )

        self.sub_io = ButtonIO(
            int(cfg.get("subtitle_button_pin", 27)),
            led_pin=None,
            bounce_s=float(cfg.get("subtitle_button_bounce_s", 0.05)),
            enable_stdin=False,
        )

        self.subtitle_restart_window_s = float(cfg.get("subtitle_restart_window_s", 3.0))
        self.subtitle_lang_prefer = [str(x).lower() for x in cfg.get("subtitle_lang_prefer", ["nl","en","de","fr","es"])]

        self._subtitle_changed_t: Optional[float] = None
        self.subtitles_with_audio_lang = bool(cfg.get("subtitles_with_audio_lang", True))
        self.default_lang = mlang.norm_lang(cfg.get("default_lang", "nl"))
        self.lang_full_s = float(cfg.get("lang_full_s", 300.0))
        self._restarted_t = 0.0
        self.lang_variants: dict[Path, dict[str, Path]] = {}   # video -> {lang: file}, see mlang

        self.subtitle_remember_s = float(cfg.get("subtitle_remember_s", 600.0))
        # the chosen language ("off" or a code) and when it was chosen (None = nobody chose)
        self._lang_choice: str = "off"
        self._subtitle_pref_set_t: Optional[float] = None

        self.subtitle_default_on = bool(cfg.get("subtitle_default_on", False))
        self.subtitle_scope = str(cfg.get("subtitle_scope", "room")).lower()
        self.room_lang_remember_s = float(cfg.get("room_lang_remember_s", 1200.0))
        self._room_q: "queue.Queue[tuple[str, Any, dict]]" = queue.Queue()

        self.rfid_tags = self._load_rfid_tags(cfg)
        self.admin_tags = self._load_admin_tags(cfg)
        self.rfid_state_dir = Path(str(cfg.get("rfid_state_dir") or DEFAULT_CONFIG["rfid_state_dir"])).expanduser()
        self._tag_q: "queue.Queue[tuple[str, dict]]" = queue.Queue()
        self._action_q: "queue.Queue[str]" = queue.Queue()      # "action <a>" on the control port
        self.power_on = bool(cfg.get("power_on", True))
        self.tag_readers: Optional[tagreader.TagReaders] = None
        if cfg.get("rfid_enabled", True):
            self._key_buttons = self._keyboard_buttons(cfg)
            self.tag_readers = tagreader.TagReaders(
                on_tag=lambda tag, info: self._tag_q.put((tag, info)), log=log,
                state_file=self.rfid_state_dir / "rfid_readers.json",
                on_key=self._on_button_key, button_keys=self._key_buttons).start()




        self.renderer = MpvRenderer(cfg)

        self.themes = ThemeController(
            send=lambda *a: self.renderer.ipc.command(*a),
            get_prop=lambda name: self.renderer.ipc.get_property(name),
            log=log,
        )
        self.themes.configure(cfg)
        self.games = GameMode(self.renderer.ipc, cfg, log=log, base=Path(__file__).resolve().parent)

        self.room_bus: Optional[roombus.Bus] = None
        self.room: Optional[roombus.SharedState] = None
        try:
            self.room_bus = roombus.bus_from_config(cfg.get("room") or {}, info={"host": socket.gethostname()})
            if self.room_bus:
                self.room = roombus.SharedState(self.room_bus, on_change=lambda k, v, e: self._room_q.put((k, v, e)))
                rc = cfg.get("room") or {}
                if rc.get("layout"):
                    self.themes.room = ThemeRoom(self.room_bus, rc["layout"], float(rc.get("gap_px", 16)),
                                                 send=lambda *a: self.renderer.ipc.command(*a), log=log,
                                                 wrap=bool(rc.get("wrap")))
        except Exception as e:
            log(f"room bus not started: {e}")

        self.state = "IDLE"  # SLEEP | IDLE | PASSKEY | MENU | PLAYING
        self.last_activity = time.time()
        self.idle_since = time.time()

        self.press_down_t: Optional[float] = None
        self._debounce_s = max(0.0, float(cfg.get("button_bounce_s", 0.05)))
        self._last_raw_event_t: float = 0.0
        self._logical_is_down: bool = False

        self.passkey_buf = ""
        self.passkey_last_input_t: Optional[float] = None
        self.passkey_started_t: Optional[float] = None

        self.menu_index = 0
        self.videos: list[Path] = []
        self.images: list[Path] = []

        # Track if we went into hardware blank (needs wake delay)
        self._slept_hardware_off: bool = False

        # NEW: in SLEEP we can do a “soft black phase” before real powersave
        self._sleep_soft_phase: bool = False
        self._sleep_soft_started_t: Optional[float] = None

        # Strategy bookkeeping
        self._mpv_frozen: bool = False
        self._mpv_killed: bool = False
        self._dpms_spam_stop = threading.Event()
        self._dpms_spam_thr: Optional[threading.Thread] = None


        # expo/continuous mode
        self.expo_mode = bool(cfg.get("expo_mode", False))

        # slideshow (fallback when no videos; or explicit enable)
        #self.slideshow_enable = bool(cfg.get("slideshow_enable", True)) #obsolete
        self.slideshow_interval_s = float(cfg.get("slideshow_interval_s", 10.0))
        self._slideshow_index = 0
        self._next_slide_t: Optional[float] = None

        # screensaver time window gating
        self.screensaver_window_enable = bool(cfg.get("screensaver_window_enable", True))
        self.screensaver_start_hhmm = str(cfg.get("screensaver_start_hhmm", "17:05"))
        self.screensaver_end_hhmm = str(cfg.get("screensaver_end_hhmm", "08:55"))

        #subtitles
        self._pending_preferred_lang: Optional[str] = None

        thr = threading.Thread(target=self._udp_control_loop, daemon=True)
        thr.start()

        log(f"App init done. HARDWARE_SLEEP_STRATEGY={HARDWARE_SLEEP_STRATEGY} powersave_after_s={self.powersave_after_s}")


    def _now(self) -> float:
        return time.time()

    def _primary_ip(self) -> str:
        try:
            s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
            s.connect(("8.8.8.8", 80))
            ip = s.getsockname()[0]
            s.close()
            return ip
        except Exception:
            return "127.0.0.1"

    def _hex_ip(self, ip: str) -> str:
        try:
            return "".join(f"{int(p):02x}" for p in ip.split("."))
        except Exception:
            return "00000000"

    #subtitle scanning
    def _scan_subtitle_files(self) -> list[Path]:
        try:
            if not self.video_dir.exists() or not self.video_dir.is_dir():
                return []
            return sorted(
                p for p in self.video_dir.iterdir()
                if p.is_file() and p.suffix.lower() in self.SUB_EXTS
            )
        except Exception as e:
            log(f"scan_subtitles error: {e!r}")
            return []

    def _extract_lang_from_sub_filename(self, p: Path) -> Optional[str]:
        """
        Accepts common patterns:
          - movie.en.srt  -> "en"
          - movie.pt-BR.vtt -> "pt-br"
          - whatever.nl.ass -> "nl"
        Strategy: take last token of stem after '.', validate.
        """
        try:
            stem = p.stem  # filename without extension, e.g. "movie.en"
            if "." not in stem:
                return None
            tok = stem.split(".")[-1].strip().lower()
            if not tok:
                return None

            # Normalize separators
            tok = tok.replace("_", "-")

            # Very small sanity checks (avoid grabbing "final", "subtitles", etc.)
            # Allow: "en", "nl", "de", "fr", "es", "pt-br", "zh-hans", "sr-latn" (up to 8+ parts but short tokens)
            parts = tok.split("-")
            if any((not part.isalnum()) for part in parts):
                return None

            # Typical: 2-3 letters for language, optionally region/script pieces
            # Require first part to look like a language code.
            first = parts[0]
            if not (2 <= len(first) <= 3) or not first.isalpha():
                return None

            # Limit total token length so we don’t accept random long junk.
            if len(tok) > 16:
                return None

            return tok
        except Exception:
            return None

    def _discover_subtitle_languages(self) -> list[str]:
        langs: set[str] = set()
        for p in self._scan_subtitle_files():
            lang = self._extract_lang_from_sub_filename(p)
            if lang:
                langs.add(lang)

        # Return stable order for “extras”
        return sorted(langs)

    def _merge_subtitle_preferences_startup(self) -> None:
        """
        Startup-only:
          - keep configured prefer order
          - append discovered languages not already present
          - keep everything lowercase
        """
        base = [str(x).lower() for x in (self.subtitle_lang_prefer or [])]
        base = [x.replace("_", "-") for x in base if x]

        discovered = sorted(set(self._discover_subtitle_languages())
                            | {lang for v in self.lang_variants.values() for lang in v})

        merged: list[str] = []
        seen: set[str] = set()

        for x in base:
            if x not in seen:
                merged.append(x)
                seen.add(x)

        for x in discovered:
            if x not in seen:
                merged.append(x)
                seen.add(x)

        # If nothing at all, keep a safe default
        if not merged:
            merged = ["nl", "en"]

        if merged != self.subtitle_lang_prefer:
            log(f"subtitle_lang_prefer startup merge: {self.subtitle_lang_prefer} -> {merged}")
        self.subtitle_lang_prefer = merged



    def _udp_control_loop(self) -> None:
        # Receives:
        #   "short\n"  -> inject short press
        #   "long\n"   -> inject long press
        #   "CONFIG_CHANGED\n" -> inject config event
        s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        s.bind((CONTROL_UDP_HOST, CONTROL_UDP_PORT))
        log(f"UDP control listening on {CONTROL_UDP_HOST}:{CONTROL_UDP_PORT}")
        while True:
            try:
                data, _addr = s.recvfrom(1024)
                if not data:
                    continue

                if data == CONTROL_MAGIC:
                    self.io.inject_config_changed()
                    continue

                msg = data.decode("utf-8", "replace").strip().lower()
                if msg.startswith("action "):    # a staff action (webcontrol /api/action, later HA)
                    self._action_q.put(msg[7:].strip())
                elif msg == "short":
                    t = time.time()
                    self.io.q.put(BtnEvent("down", t))
                    self.io.q.put(BtnEvent("up", t + 0.1))
                elif msg == "long":
                    t = time.time()
                    self.io.q.put(BtnEvent("down", t))
                    self.io.q.put(BtnEvent("up", t + 1.2))
                elif msg in ("sub", "subtitle"):
                    # emulate a full subtitle button press (down+up) using the *same* event kinds as GPIO
                    t = time.time()
                    self.sub_io.q.put(BtnEvent("down", t))
                    self.sub_io.q.put(BtnEvent("up", t + 0.1))

                elif msg in ("subdown", "subtitle_down"):
                    # optional: support explicit down (if you ever want it)
                    t = time.time()
                    self.sub_io.q.put(BtnEvent("down", t))

                elif msg in ("subup", "subtitle_up"):
                    # optional: support explicit up
                    t = time.time()
                    self.sub_io.q.put(BtnEvent("up", t))


            except Exception:
                time.sleep(0.1)

    def _apply_default_subtitle_mode(self) -> None:
        if self.subtitle_default_on:
            # pick first preferred language (whatever your existing code uses)
            self._pending_preferred_lang = self.subtitle_lang_prefer[0] if self.subtitle_lang_prefer else None
        else:
            # set to OFF state
            self._pending_preferred_lang = "off"



    def _idle_footer(self) -> str:
        ip = self._primary_ip()
        port = int(self.cfg.get("web_port", 0))
        host = socket.gethostname()
        return f"{self._hex_ip(ip)} {port:04x} {host}"

    def _parse_hhmm(self, s: str) -> int:
        # returns minutes since midnight; invalid -> 0
        try:
            parts = s.strip().split(":")
            hh = int(parts[0])
            mm = int(parts[1]) if len(parts) > 1 else 0
            hh = max(0, min(23, hh))
            mm = max(0, min(59, mm))
            return hh * 60 + mm
        except Exception:
            return 0

    def _screensaver_allowed_now(self) -> bool:
        if not self.screensaver_window_enable:
            return True

        start_m = self._parse_hhmm(self.screensaver_start_hhmm)
        end_m = self._parse_hhmm(self.screensaver_end_hhmm)

        lt = time.localtime()
        now_m = lt.tm_hour * 60 + lt.tm_min

        # window may cross midnight (e.g., 17:00 -> 09:00)
        if start_m <= end_m:
            return start_m <= now_m < end_m
        else:
            return (now_m >= start_m) or (now_m < end_m)

    def _is_slideshow_mode(self) -> bool:
        return str(self.cfg.get("play_mode", "VIDEO")).upper() == "SLIDESHOW"


    def _start_slideshow(self) -> None:
        # Uses self.images; falls back to idle if none
        if not self.images:
            self.enter_idle()
            return

        self._set_state("PLAYING")
        self._slideshow_index %= len(self.images)
        p = self.images[self._slideshow_index]
        self._slideshow_index = (self._slideshow_index + 1) % len(self.images)

        # display image as “video” in mpv
        try:
            self.renderer.ipc.show_text("", 1)
        except Exception:
            pass
        self.renderer.play_video(p, loop_inf=False)  # mpv can load images too
        self._next_slide_t = self._now() + max(0.5, float(self.slideshow_interval_s))

    def _cycle_preferred_language(self, t: float) -> str:
        # Cycle: OFF -> preferred languages -> OFF ...
        options = self._lang_options()
        # Initial state = OFF, so first press selects first language
        cur = self._lang_choice if self._subtitle_pref_set_t is not None else "off"
        keys = [mlang.lang_key(x) if x != "off" else "off" for x in options]
        ck = mlang.lang_key(cur) if cur != "off" else "off"
        i = keys.index(ck) if ck in keys else 0
        v = options[(i + 1) % len(options)]
        self._lang_choice = v
        self._subtitle_pref_set_t = t
        return "OFF" if v == "off" else v.upper()

    def _lang_options(self) -> list[str]:
        """What the language button cycles through: off, then the preferred and found languages."""
        return ["off"] + [str(x).lower() for x in self.subtitle_lang_prefer]

    def _offer_lang(self, lang: str) -> None:
        """A language this screen can show (found in a file or a track): add it to the button cycle."""
        lang = mlang.norm_lang(lang)
        if lang and not any(mlang.same_lang(lang, x) for x in self.subtitle_lang_prefer):
            self.subtitle_lang_prefer.append(lang)
            log(f"language {lang} found; offered now ({self.subtitle_lang_prefer})")

    def _choose_language(self, lang: str, src: str, at: Optional[float] = None, share: bool = True) -> None:
        """Choose the language (any code, or "off") from a button, a tag or the room, and apply it now."""
        lang = "off" if str(lang or "off").lower() == "off" else mlang.norm_lang(lang)
        if not lang:
            return
        self._lang_choice = lang
        self._subtitle_pref_set_t = time.time() if at is None else at
        log(f"LANG {lang} ({src})")
        if share and self._room_lang_shared():
            try:
                self.room.set("lang", lang, src=src)
            except Exception as e:
                log(f"ROOM lang not shared: {e}")
        try:
            self.renderer.ipc.show_text(f"Language: {mlang.label(lang)}", 1500)
        except Exception:
            pass
        if self.state == "PLAYING" and (not self._is_slideshow_mode()):
            if self._apply_preferred_subtitle_now():
                self._subtitle_changed_t = time.time()


    def _room_lang_shared(self) -> bool:
        return self.subtitle_scope == "room" and self.room is not None

    def _subtitle_remember_now(self) -> float:
        return self.room_lang_remember_s if self._room_lang_shared() else self.subtitle_remember_s

    def _themes_shared(self) -> bool:
        return str(self.cfg.get("themes_scope", "room")).lower() == "room" and self.room is not None

    def _handle_room_change(self, key: str, value: Any, e: dict) -> None:
        """A room state change (runs in the main loop). lang: another screen or a selector chose a
        language for the room; this screen follows it. themes: the theme settings changed on
        another screen; this one takes them over (and keeps them in its config.json)."""
        log(f"ROOM {key} = {value!r} (by {e.get('by') or e.get('n')}, {e.get('src', '?')})")
        if key == "themes":
            if not (self._themes_shared() and isinstance(value, dict)):
                return
            if self.room_bus and e.get("n") == self.room_bus.node:
                return                                   # our own change
            new = {k: value[k] for k in THEMES_SHARED if k in value}
            if self._feature_off("themes"):
                log("ROOM themes ignored: themes are disabled on this screen")
                return
            if all(self.cfg.get(k) == v for k, v in new.items()):
                return
            self.cfg.update(new)
            try:
                save_config(self.cfg)
            except Exception as ex:
                log(f"ROOM themes: config not saved: {ex!r}")
            self.themes.configure(self.cfg)
            log(f"ROOM themes: level {self.cfg.get('themes_level')} (max {self.cfg.get('themes_max_level')}) from {e.get('n')}")
            return
        if key != "lang" or not self._room_lang_shared() or not self.power_on:
            return
        if self.room_bus and e.get("n") == self.room_bus.node and not e.get("by"):
            return                                   # our own press, already applied
        age = time.time() - float(e.get("ts") or 0)
        if age > self.room_lang_remember_s:
            return                                   # an old choice (heard after a reboot)
        # any language is taken: a screen that doesn't have it keeps playing as it was (the video
        # itself may have it in a track we only see once it is loaded)
        self._choose_language(str(value or "off"), src=str(e.get("src") or "room"),
                              at=time.time() - max(0.0, age), share=False)

    @staticmethod
    def tag_key(tag: object) -> str:
        """Tags compare without case and leading zeros ('0004123456' = '4123456')."""
        return str(tag).strip().lower().lstrip("0") or "0"

    def _load_rfid_tags(self, cfg: dict[str, Any]) -> dict[str, str]:
        tags = cfg.get("rfid_tags") or {}
        return {self.tag_key(t): str(lang).lower() for t, lang in tags.items()} if isinstance(tags, dict) else {}

    def _load_admin_tags(self, cfg: dict[str, Any]) -> dict[str, str]:
        tags = cfg.get("admin_tags") or {}
        if not isinstance(tags, dict):
            return {}
        return {self.registry_id(t) or self.tag_key(t): str(a).strip().lower() for t, a in tags.items()}

    # staff actions, <area>:<verb>. One entry, do_action(), for a staff tag, the control port
    # (webcontrol's /api/action) and later Home Assistant; player_state.json says how things stand.
    ADMIN_AREAS = ("themes", "arcade", "power", "admin")
    ADMIN_VERBS = ("on", "off", "toggle")
    ADMIN_ALIASES = {"games": "arcade:toggle", "arcade": "arcade:toggle", "power": "power:toggle",
                     "themes": "themes:toggle", "admin": "admin:toggle",
                     "red": "button:red", "green": "button:green", "ok": "button:ok",
                     "button:enter": "button:ok", "button:confirm": "button:ok"}
    # a tag as a button, for players without buttons (René 2026-12-13): a press of the red, the
    # green or both (OK: a menu's choose), as if the button was pressed and let go
    BUTTON_VERBS = ("red", "green", "ok")

    @classmethod
    def admin_action(cls, action: object) -> str:
        """The action in its normal form ("Games" -> "arcade:toggle"), or "" if it isn't one."""
        a = str(action or "").strip().lower()
        a = cls.ADMIN_ALIASES.get(a, a)
        area, _, verb = a.partition(":")
        if ((area in cls.ADMIN_AREAS and verb in cls.ADMIN_VERBS) or (area == "button" and verb in cls.BUTTON_VERBS)
                or (area == "game" and re.fullmatch(r"[a-z0-9_]+", verb))):
            return a
        return ""

    def _admin_action(self, action: str, tag: str) -> None:
        """A staff tag: do its action here (and, for themes, in the room) and say so on the screen."""
        self.do_action(action, src=f"tag {tag}")

    def do_action(self, action: str, src: str = "") -> bool:
        """Do a staff action; False if it is unknown or can't be done now (the screen is off)."""
        a = self.admin_action(action)
        if not a:
            log(f"ADMIN {src}: unknown action {action!r}")
            return False
        area, _, verb = a.partition(":")
        if self._feature_off(area):
            log(f"ADMIN {src}: {a} refused, {self._feature_of(area)} is disabled on this screen")
            return False
        if area == "power":
            self._switch_power(verb, src)
        elif area == "themes":
            self._switch_themes(verb, src)
        elif not getattr(self, "power_on", True):
            log(f"ADMIN {src}: {a} ignored, the screen is off")
            return False
        elif area == "button":
            self._press_button(verb, src)
        elif area == "arcade":
            on = self.state != "GAME" if verb == "toggle" else verb == "on"
            log(f"ADMIN {src}: {a} -> arcade {'on' if on else 'off'}")
            if on and self.state != "GAME":
                self.enter_game(None)
            elif not on and self.state == "GAME":
                self.leave_game("play")
        elif area == "admin":
            here = self.state == "GAME" and self.games.name == ADMIN
            on = not here if verb == "toggle" else verb == "on"
            log(f"ADMIN {src}: {a} -> admin screen {'open' if on else 'closed'}")
            if on and not here:
                self._admin_pending = None
                self.enter_game(ADMIN, {"admin-host": socket.gethostname()})
            elif not on and here:
                self.leave_game()
        else:                                         # game:<name>: that game alone; its tag again: out
            if self.state == "GAME" and self.games.name == verb and self.games.solo:
                log(f"ADMIN {src}: {a} -> off")
                self.leave_game("play")
            else:
                log(f"ADMIN {src}: {a}")
                tag = src[4:] if src.startswith("tag ") else ""   # its own saved game (chess)
                key = (self.registry_id(tag) or self.tag_key(tag)) if tag else ""
                self.enter_game(verb, {"arcade-tag": key} if key else None, solo=True)
        self._publish_state()
        return True

    @staticmethod
    def _feature_of(area: str) -> str:
        return "arcade" if area == "game" else area

    def _feature_off(self, area: str) -> bool:
        """True if the config's disabled_features switches off the feature behind this action area."""
        return self._feature_of(area) in disabled_features(self.cfg)

    def _switch_themes(self, verb: str, src: str) -> None:
        on = (not bool(self.cfg.get("themes_enabled", True))) if verb == "toggle" else verb == "on"
        self.cfg["themes_enabled"] = on
        if not on:
            self.cfg["themes_force"] = ""                 # a forced preview would keep a theme on
        try:
            save_config(self.cfg)
        except Exception as ex:
            log(f"ADMIN config not saved: {ex!r}")
        self.themes.configure(self.cfg)
        log(f"ADMIN {src}: themes:{verb} -> seasonal theming {'on' if on else 'off'}")
        if self._themes_shared():
            try:
                self.room.set("themes", themes_settings(self.cfg), src="admin-tag")
            except Exception as ex:
                log(f"ROOM themes not shared: {ex!r}")
        if getattr(self, "power_on", True):
            try:
                self.renderer.ipc.show_text(f"Seizoensthema: {'aan' if on else 'uit'}", 2500)
            except Exception:
                pass

    def _switch_power(self, verb: str, src: str) -> None:
        """power:on|off|toggle. Off: no video, no arcade, the screen blanked (in hardware when
        blank_mode can), buttons and visitors' tags ignored; kept in config.json over a restart."""
        on = (not self.power_on) if verb == "toggle" else verb == "on"
        log(f"ADMIN {src}: power:{verb} -> screen {'on' if on else 'off'}"
            + ("" if on != self.power_on else " (already)"))
        changed = on != self.power_on
        self.power_on = on
        if self.cfg.get("power_on", True) != on:
            self.cfg["power_on"] = on
            try:
                save_config(self.cfg)
            except Exception as ex:
                log(f"ADMIN config not saved: {ex!r}")
        if not changed:
            return
        if on:
            if self.state == "SLEEP":
                self._wake_display()
            self.enter_idle()
            try:
                self.renderer.ipc.show_text("Scherm aan", 2000)
            except Exception:
                pass
        else:
            self._power_off()

    def _power_off(self) -> None:
        if self.state == "GAME":
            self.leave_game("none")
        if self.state == "PLAYING":
            try:
                self.renderer.stop_video()
            except Exception as ex:
                log(f"POWER video not stopped: {ex!r}")
        if self.state != "SLEEP":
            self._sleep_display()
        if self.blanker.is_hardware_mode():
            self._enter_hardware_powersave()              # off now, not after powersave_after_s
        elif not self._sleep_soft_phase:
            self._enter_soft_black()                      # blank_mode NONE: black at least

    # ── the admin screen (games/admin.lua): a staff tag in admin_tags opens it; any tag read then
    # is shown (its id, what this screen and the registry couple it to, when it was last seen) and
    # can be coupled here, in config.json: a language, a staff function, or nothing ──
    ADMIN_SCREEN_LANGS = ("nl", "en", "de", "fr")
    ADMIN_SCREEN_ACTIONS = (("themes:toggle", "Seizoensthema aan/uit"), ("arcade:toggle", "Arcade"),
                            ("power:toggle", "Scherm aan/uit"), ("admin:toggle", "Beheerscherm"),
                            ("button:red", "Knop rood"), ("button:green", "Knop groen"), ("button:ok", "Knop OK"))

    def _local_coupling(self, tag: str) -> tuple[str, str]:
        """(language, staff action) this screen's config.json gives the tag, either may be ""."""
        rid = self.registry_id(tag)
        lang = self.rfid_tags.get(self.tag_key(tag)) or (rid and self.rfid_tags.get(self.tag_key(rid))) or ""
        action = self.admin_tags.get(rid or self.tag_key(tag)) or ""
        return lang, action

    def _last_seen(self, tag: str) -> str:
        try:
            seen = json.loads((self.rfid_state_dir / "rfid_seen.json").read_text(encoding="utf-8"))
        except Exception:
            return ""
        for x in seen if isinstance(seen, list) else []:
            if isinstance(x, dict) and self.tag_key(x.get("tag", "")) == self.tag_key(tag):
                ts = float(x.get("ts") or 0)
                day = time.strftime("%d-%m", time.localtime(ts))
                when = "vandaag" if day == time.strftime("%d-%m") else day
                return f"{when} {time.strftime('%H:%M', time.localtime(ts))}" + (f" ({x['lang']})" if x.get("lang") else "")
        return ""

    def _admin_screen_tag(self, tag: str, info: dict, reg: Optional[dict]) -> None:
        """A tag read while the admin screen is open: show it (the registry's part comes later)."""
        self.games.last_press = time.time()               # a read counts as use (no time-out)
        cache = self.__dict__.setdefault("_admin_reg", {})
        key = self.registry_id(tag) or self.tag_key(tag)
        pend = getattr(self, "_admin_pending", None)
        ptag = pend[1].get("tag") if pend else None        # (a setting waiting, the volume: no tag)
        if ptag and (self.registry_id(ptag) or self.tag_key(ptag)) != key:
            self._admin_pending = None                     # another tag: the choice for the last one is off
            log("ADMIN-SCREEN another tag: the pending choice dropped")
        shown = self.__dict__.setdefault("_admin_shown", {})
        again = time.time() - shown.get(key, -1e9) < 30    # a tag lying on the reader re-fires every
        shown[key] = time.time()                           # ~3.5 s: no new note or "last seen"
        if not again:
            self._admin_seen_txt = getattr(self, "_admin_seen_txt", {})
            self._admin_seen_txt[key] = self._last_seen(tag)
            self._note_tag(tag, info, "beheerscherm")
        if reg is not None:
            cache[key] = (time.time(), reg)
        elif again:
            reg = cache.get(key, (0, {"status": "busy" if self._registry_on() else "off"}))[1]
        if reg is None:
            if self._registry_on() and self.registry_id(tag):
                threading.Thread(target=self._registry_lookup, args=(tag, info), daemon=True).start()
                reg = {"status": "busy"}
            else:
                reg = {"status": "off"}
        log(f"ADMIN-SCREEN tag {tag}: registry {reg}")
        self._send_admin_card(tag, reg)

    def _admin_card(self, tag: str, reg: dict, saved: str = "") -> dict:
        lang, action = self._local_coupling(tag)
        key = self.registry_id(tag) or self.tag_key(tag)
        langs: list[str] = []
        for l in list(self.ADMIN_SCREEN_LANGS) + [str(x) for x in getattr(self, "subtitle_lang_prefer", [])]:
            if l and l != "off" and not any(mlang.same_lang(l, x) for x in langs):
                langs.append(l)
        return {"tag": tag, "id": self.registry_id(tag) or tag, "lang": lang, "lang_label": mlang.label(lang) if lang else "",
                "action": action, "action_label": self._action_label(action),
                "registry": {k: reg.get(k, "") for k in ("status", "lang", "fallback", "action")},
                "seen": getattr(self, "_admin_seen_txt", {}).get(key, ""),
                "langs": [[l, mlang.label(l)] for l in langs],
                "actions": [list(a) for a in self.ADMIN_SCREEN_ACTIONS
                            if not self._feature_off(a[0].partition(":")[0])],
                "games": ([] if self._feature_off("arcade") else
                          [[f"game:{g['name']}", g["title"]] for g in self.games.catalog()]), "saved": saved}

    def _action_label(self, action: str) -> str:
        """A staff action in words: "Arcade", "Spel: SNAKE" ..."""
        area, _, verb = action.partition(":")
        if area == "game":
            return f"Spel: {self.games.title(verb)}"
        return dict(self.ADMIN_SCREEN_ACTIONS).get(action, action)

    def _send_admin_card(self, tag: str, reg: dict, saved: str = "", pending: str = "") -> None:
        try:
            card = dict(self._admin_card(tag, reg, saved), pending=pending)
            self.renderer.ipc.command("script-message", "admin-card", json.dumps(card))
        except Exception as ex:
            log(f"ADMIN-SCREEN card not sent: {ex!r}")

    # THE RULE of the admin screen: it may show and choose anything, but every change waits for a
    # staff tag of this player's own (its OK button). Each change goes _admin_set (pending) ->
    # _admin_approve (the tag) -> _admin_apply; a new kind of change (the video, subtitles ...)
    # gets a branch in _admin_describe and _admin_apply, never a path around them.
    ADMIN_PENDING_S = 60.0                              # a choice waits this long for approval

    def _admin_set(self, raw: object) -> None:
        """The admin screen chose a coupling: {"tag", "lang"} / {"tag", "action"} / {"tag", "clear":
        true} ("" or {"cancel": true}: drop it). Nothing is saved yet: a staff tag of this player's
        own has to be shown again (_admin_approve), so a screen left open only shows things."""
        if not (self.state == "GAME" and self.games.name == ADMIN):
            log("ADMIN-SCREEN set ignored: the admin screen is not open")
            return
        try:
            d = json.loads(str(raw))
        except ValueError:
            d = {}
        if isinstance(d, dict) and d.get("do"):          # themes / arcade / power: at once, as their tags
            self._admin_do(str(d["do"]))
            return
        if not isinstance(d, dict) or d.get("cancel") or not (d.get("tag") or d.get("setting")):
            self._admin_pending = None
            log("ADMIN-SCREEN choice dropped")
            self._send_admin_info()
            return
        what = self._admin_describe(d)
        if not what:
            log(f"ADMIN-SCREEN set refused: {d!r}")
            return
        self.games.last_press = time.time()
        self._admin_pending = (time.time(), d)
        if d.get("setting"):
            log(f"ADMIN-SCREEN {what} waits for a staff tag")
            self._send_admin_info(pending=what)
            return
        log(f"ADMIN-SCREEN tag {d['tag']}: {what} waits for a staff tag")
        reg = self.__dict__.get("_admin_reg", {}).get(self.registry_id(d["tag"]) or self.tag_key(d["tag"]))
        self._send_admin_card(str(d["tag"]), reg[1] if reg else {"status": "off"}, pending=what)

    def _admin_describe(self, d: dict) -> str:
        """What a choice does, in words ("" = not a valid choice)."""
        if d.get("setting") == "volume":
            v = d.get("value")
            return f"Volume {int(v)} %" if isinstance(v, (int, float)) and 0 <= v <= 100 else ""
        if d.get("setting") == "video":
            v = d.get("value")
            vids = getattr(self, "videos", []) or []
            return f"Video: {vids[int(v)].stem}" if isinstance(v, (int, float)) and 0 <= int(v) < len(vids) else ""
        if d.get("setting"):
            return ""
        if d.get("lang"):
            lang = mlang.norm_lang(str(d["lang"]))
            ok = lang and lang != "off" and re.fullmatch(r"[a-z]{2,3}(-[a-z0-9]{1,8})*", lang)
            return f"Taal: {mlang.label(lang)}" if ok else ""
        if d.get("action"):
            a = self.admin_action(d["action"])
            if a.startswith("game:") and a[5:] not in {g["name"] for g in self.games.catalog()}:
                return ""                               # (a tag of a game this player can't run)
            return f"Functie: {self._action_label(a)}" if a else ""
        return "Koppeling wissen" if d.get("clear") else ""

    def _admin_approve(self, by: str) -> bool:
        """A staff tag shown on the admin screen: save the pending choice (False: none pending)."""
        pend, self._admin_pending = getattr(self, "_admin_pending", None), None
        if not pend:
            return False
        if time.time() - pend[0] > self.ADMIN_PENDING_S:
            log(f"ADMIN-SCREEN choice too old, not saved (staff tag {by})")
            d = pend[1]
            if d.get("setting"):
                self._send_admin_info(saved="Te laat: niet opgeslagen")
                return True
            reg = self.__dict__.get("_admin_reg", {}).get(self.registry_id(d["tag"]) or self.tag_key(d["tag"]))
            self._send_admin_card(str(d["tag"]), reg[1] if reg else {"status": "off"}, saved="Te laat: niet opgeslagen")
            return True
        log(f"ADMIN-SCREEN approved by staff tag {by}")
        self._admin_apply(pend[1])
        return True

    def _admin_apply(self, d: dict) -> None:
        """Save a coupling in config.json. A language and a staff action exclude each other."""
        if d.get("setting"):
            return self._admin_apply_setting(d)
        tag = str(d.get("tag") or "").strip()
        self.games.last_press = time.time()
        rid, tk = self.registry_id(tag), self.tag_key(tag)
        same = lambda k: (rid and self.registry_id(k) == rid) or self.tag_key(k) == tk
        lang = mlang.norm_lang(str(d.get("lang") or "")) if d.get("lang") else ""
        action = self.admin_action(d.get("action")) if d.get("action") else ""
        if not self._admin_describe(d) or d.get("lang") and not lang or d.get("action") and not action:
            log(f"ADMIN-SCREEN set refused: {d!r}")
            return
        rt = {k: v for k, v in (self.cfg.get("rfid_tags") or {}).items() if not same(k)}
        at = {k: v for k, v in (self.cfg.get("admin_tags") or {}).items() if not same(k)}
        key = rid or tag
        if lang:
            rt[key] = lang
            saved = f"Taal: {mlang.label(lang)}"
        elif action:
            at[key] = action
            saved = f"Functie: {self._action_label(action)}"
        elif d.get("clear"):
            saved = "Koppeling gewist"
        else:
            log(f"ADMIN-SCREEN set: nothing to do in {d!r}")
            return
        self.cfg["rfid_tags"], self.cfg["admin_tags"] = rt, at
        try:
            save_config(self.cfg)
        except Exception as ex:
            log(f"ADMIN-SCREEN config not saved: {ex!r}")
            saved = "NIET opgeslagen (fout)"
        self.rfid_tags, self.admin_tags = self._load_rfid_tags(self.cfg), self._load_admin_tags(self.cfg)
        log(f"ADMIN-SCREEN tag {tag}: {saved}")
        cache = self.__dict__.get("_admin_reg", {}).get(rid or tk)
        self._send_admin_card(tag, cache[1] if cache else {"status": "off"}, saved)

    def _admin_apply_setting(self, d: dict) -> None:
        """An approved setting of the player itself: volume, or which video plays."""
        what = self._admin_describe(d)
        if d["setting"] == "volume":
            self.cfg["volume"] = int(d["value"])
            try:
                self.renderer.ipc.set_property("volume", int(d["value"]))
            except Exception:
                pass
        elif d["setting"] == "video":
            self.active_video = int(d["value"])
            self.cfg["active_video"] = self.active_video
        saved = what
        try:
            save_config(self.cfg)
        except Exception as ex:
            log(f"ADMIN-SCREEN config not saved: {ex!r}")
            saved = "NIET opgeslagen (fout)"
        log(f"ADMIN-SCREEN {saved}")
        self._send_admin_info(saved=saved)

    def _admin_do(self, action: str) -> None:
        """A function chosen in the admin screen's menu: done at once, as its staff tag would."""
        a = self.admin_action(action)
        if a not in ("themes:toggle", "arcade:on", "power:off"):
            log(f"ADMIN-SCREEN do refused: {action!r}")
            return
        if self._feature_off(a.partition(":")[0]):
            log(f"ADMIN-SCREEN {a} refused: disabled on this screen")
            return
        self._admin_pending = None
        if a == "arcade:on":                            # from here: the arcade menu replaces this screen
            log("ADMIN-SCREEN -> arcade")
            self.enter_game(None)
            self._publish_state()
            return
        self.do_action(a, src="admin screen")
        if self.state == "GAME" and self.games.name == ADMIN:
            self._send_admin_info()

    def _send_admin_info(self, pending: str = "", saved: str = "") -> None:
        """What the admin screen shows at the top: the video, the volume, themes, power."""
        if not (self.state == "GAME" and self.games.name == ADMIN):
            return
        vids = getattr(self, "videos", []) or []
        i = self.active_video % len(vids) if vids else 0
        info = {"video": vids[i].stem if vids else "", "video_i": i, "videos": [v.stem for v in vids],
                "volume": int(self.cfg.get("volume", 100) or 0),
                "themes": bool(self.cfg.get("themes_enabled", True)),
                "mode": str(self.cfg.get("play_mode", "VIDEO")), "pending": pending, "saved": saved}
        try:
            self.renderer.ipc.command("script-message", "admin-info", json.dumps(info))
        except Exception as ex:
            log(f"ADMIN-SCREEN info not sent: {ex!r}")

    def _publish_state(self) -> None:
        """How this screen stands, for the web page's /api/state (and so Home Assistant):
        rfid_state_dir/player_state.json."""
        try:
            st = {"power": "on" if getattr(self, "power_on", True) else "off",
                  "themes": "on" if self.cfg.get("themes_enabled", True) else "off",
                  "arcade": "on" if self.state == "GAME" else "off",
                  "game": (self.games.name or "") if self.state == "GAME" else "",
                  "state": self.state, "ts": round(time.time(), 1)}
            f = self.rfid_state_dir / "player_state.json"
            self.rfid_state_dir.mkdir(parents=True, exist_ok=True)
            tmp = f.with_suffix(".tmp")
            tmp.write_text(json.dumps(st), encoding="utf-8")
            tmp.replace(f)
        except Exception as e:
            log(f"STATE not published: {e!r}")

    @staticmethod
    def registry_id(tag: object) -> str:
        """What a reader typed, as the registry's id (the phone's: an EM4100 tag's lower 32 bits as 10
        decimal digits), or "" when it can't be one. Cheap wedge readers differ:
          "0008215582"                         10 digits: the id itself (shorter: zero-padded)
          "12523582", "125,23582", "125:23582"  Wiegand-26: facility (0..255) + card (0..65535) =
                                               the lower 24 bits (the top byte is 0 on our bands)
          "007D5C1E", "88007D5C1E"             hex (8 = 32 bits, 10 = the whole EM4100 id)"""
        t = str(tag).strip().lower()
        m = re.fullmatch(r"(\d{1,3})[,.:/ -](\d{1,5})", t) or re.fullmatch(r"(\d{3})(\d{5})", t)
        if m and int(m.group(1)) < 256 and int(m.group(2)) < 65536:
            return str(int(m.group(1)) << 16 | int(m.group(2))).zfill(10)
        if re.fullmatch(r"\d{1,10}", t) and int(t) < 1 << 32:
            return t.zfill(10)
        if re.fullmatch(r"[0-9a-f]{8}|[0-9a-f]{10}", t):
            return str(int(t[-8:], 16)).zfill(10)
        return ""

    def _registry_on(self) -> bool:
        return bool(self.cfg.get("tag_registry_url") or self.cfg.get("tag_mqtt_host"))

    def _registry_lookup(self, tag: str, info: dict) -> None:
        """Ask the broker, then track's registry (in a thread: the network may be slow) and queue
        the answer as a tag."""
        host = str(self.cfg.get("tag_mqtt_host") or "")
        if host:
            rec = tagmqtt.lookup(host, int(self.cfg.get("tag_mqtt_port", 1883)), self.registry_id(tag),
                                 float(self.cfg.get("tag_mqtt_timeout_s", 0.8)))
            if rec:
                log(f"TAG {self.registry_id(tag)}: broker {host}: {rec.get('lang')!r}")
                self._tag_q.put((tag, dict(info, _registry={
                    "lang": str(rec.get("lang") or "").lower(), "fallback": str(rec.get("fallback") or "").lower(),
                    "status": "ok", "source": "mqtt"})))
                return
        base = str(self.cfg.get("tag_registry_url") or "").rstrip("/")
        if not base:
            self._tag_q.put((tag, dict(info, _registry={"lang": "", "fallback": "", "status": "unknown"})))
            return
        url = f"{base}/{self.registry_id(tag)}"
        res: dict = {"lang": "", "fallback": ""}
        try:
            import urllib.request, urllib.error
            rq = urllib.request.Request(url, headers={"User-Agent": "kioskplayer"})
            tok = str(self.cfg.get("tag_registry_token") or "")
            if tok:
                rq.add_header("Authorization", f"Bearer {tok}")
            with urllib.request.urlopen(rq, timeout=float(self.cfg.get("tag_registry_timeout_s", 2.0))) as r:
                data = json.loads(r.read().decode("utf-8") or "{}")
            res = {"lang": str(data.get("lang") or "").lower(), "fallback": str(data.get("fallback") or "").lower(),
                   "status": "ok"}
            if data.get("action"):
                res["action"] = str(data["action"]).strip().lower()     # a staff tag made at the phone
        except urllib.error.HTTPError as e:
            res["status"] = "unknown" if e.code == 404 else "error"
            if e.code != 404:
                log(f"TAG registry {url}: HTTP {e.code}")
        except Exception as e:
            res["status"] = "error"
            log(f"TAG registry {url}: {e!r}")
        self._tag_q.put((tag, dict(info, _registry=res)))

    def _pick_lang(self, lang: str, fallback: str) -> str:
        """The registry's language, or its fallback when this screen's video lacks it and has that."""
        if not fallback or not lang:
            return lang or fallback
        try:
            if self.state == "PLAYING" and not self._is_slideshow_mode():
                ok = self._lang_available
            else:
                v = self._current_video_path()
                have: set = set()
                if v:
                    have = set(mlang.track_index(v)) | set((self.lang_variants or {}).get(v, {}))
                    for sub in v.parent.glob(glob.escape(v.stem) + ".*.srt"):     # subtitle files
                        base, l = mlang.lang_suffix(sub.stem)
                        if l and base == v.stem:
                            have.add(l)
                if not have:
                    return lang
                ok = lambda l: any(mlang.same_lang(h, l) for h in have)
            return lang if ok(lang) or not ok(fallback) else fallback
        except Exception:
            return lang

    def _reader_key(self, info: dict) -> str:
        return f"{info.get('id', '')} {info.get('name', '')}".strip()

    def _reader_periods(self) -> dict[str, float]:
        """Per reader: the interval at which it re-sends a tag lying on it (learned, kept on disk)."""
        if "_periods" not in self.__dict__:
            try:
                self._periods = {str(k): float(v) for k, v in json.loads(
                    (self.rfid_state_dir / "reader_timing.json").read_text()).items()}
            except Exception:
                self._periods = {}
        return self._periods

    def _tag_timing(self, tag: str, info: dict) -> Optional[float]:
        """Note a read (any tag) and return the gap since this tag's last read on this reader (None:
        first). Three equal gaps in a row (within 5 %, 0.3-5 s) are a reader re-sending a lying
        tag: that interval is learned for the reader."""
        hist = self.__dict__.setdefault("_tag_hist", {})
        key = (self.registry_id(tag) or self.tag_key(tag), self._reader_key(info))
        t = time.monotonic()
        last, gaps = hist.get(key, (None, []))
        gap = None if last is None else t - last
        gaps = (gaps + [gap])[-3:] if gap is not None and gap < 8.0 else []
        hist[key] = (t, gaps)
        # machine-regular (within 5 %: firmware timing, no hand is that steady) and short (0.3-5 s)
        if len(gaps) == 3 and 0.3 <= min(gaps) and max(gaps) <= 5.0 and max(gaps) - min(gaps) <= 0.05 * min(gaps):
            per, rk = sum(gaps) / 3, self._reader_key(info)
            old = self._reader_periods().get(rk)
            if old is None or abs(old - per) > 0.15 * per:
                self._periods[rk] = round(per, 2)
                log(f"TAG reader '{info.get('name')}' re-sends a lying tag every {per:.1f} s (learned)")
                try:
                    self.rfid_state_dir.mkdir(parents=True, exist_ok=True)
                    (self.rfid_state_dir / "reader_timing.json").write_text(json.dumps(self._periods, indent=1))
                except Exception as e:
                    log(f"TAG reader timing not saved: {e!r}")
        return gap

    def _admin_bounced(self, tag: str, info: dict) -> bool:
        """True if this read of a staff tag is not a new showing: within admin_debounce_s of its last
        read on this reader, or within 1.5x the reader's learned re-send interval (a tag lying on
        it). Every read restarts the wait, so a lying tag acts once and never flips back."""
        gap = self.__dict__.get("_last_gap")
        if gap is None:
            return False
        per = self._reader_periods().get(self._reader_key(info))
        window = max(float(self.cfg.get("admin_debounce_s", 1.0) or 0), 1.5 * per if per else 0.0)
        if gap < window:
            log(f"ADMIN {tag}: again within {gap:.1f} s on '{info.get('name')}', ignored")
            return True
        return False

    def _handle_tag(self, tag: str, info: dict) -> None:
        """A tag was read: choose its language, tell the room, and note it for the web page."""
        reg = info.pop("_registry", None)
        if reg is None:                                  # (a registry answer is the same read again)
            self._last_gap = self._tag_timing(tag, info)
        # track's registry first, this player's own admin_tags/rfid_tags only when the registry doesn't
        # know the tag or can't be reached (René 2026-12-13: staff tags are system-wide, any action)
        in_admin = self.state == "GAME" and self.games.name == ADMIN
        if reg is None and self._registry_on() and self.registry_id(tag):
            hit = self.__dict__.get("_admin_reg", {}).get(self.registry_id(tag))
            if in_admin and hit and time.time() - hit[0] < 30:
                reg = hit[1]                               # a tag lying on the reader: asked already
            else:
                threading.Thread(target=self._registry_lookup, args=(tag, info), daemon=True).start()
                return
        known = reg is not None and reg.get("status", "ok") == "ok" and bool(reg.get("action") or reg.get("lang"))
        if known:
            action = reg.get("action") or ""
        else:
            action = getattr(self, "admin_tags", {}).get(self.registry_id(tag) or self.tag_key(tag))
        if in_admin:
            area = self.admin_action(action).partition(":")[0]
            if area not in ("admin", "button"):
                self._admin_screen_tag(tag, info, reg)     # the screen's subject, not a command
                return
            if area == "button":                           # red / green / OK: the screen's buttons
                if not self._admin_bounced(tag, info):
                    self._note_tag(tag, info, f"admin {action}")
                    self._admin_action(action, tag)
                return
            # a staff tag of this player's own: approves what is pending, else closes the screen.
            # A fresh read only (not the same tag still lying on the reader)
            if self._admin_bounced(tag, info):
                return
            self._note_tag(tag, info, f"admin {action}")
            if not self._admin_approve(tag):
                self._admin_action(action, tag)
            return
        if action:
            if self._admin_bounced(tag, info):
                return
            self._note_tag(tag, info, f"admin {action}")
            self._admin_action(action, tag)
            return
        if not getattr(self, "power_on", True):
            log(f"TAG {tag}: the screen is off (staff), ignored")
            self._note_tag(tag, info, "screen off")
            return
        if self.state == "GAME":
            self.leave_game("none")           # a visitor's tag: the screen is theirs again
        if known:
            lang = self._pick_lang(reg["lang"], reg.get("fallback", "")) or None
        else:
            lang = self.rfid_tags.get(self.tag_key(tag))
        rid = self.registry_id(tag)
        log(f"TAG {tag} from '{info.get('name')}' -> {lang or 'not coupled'}"
            + (f" (registry {rid}: {reg})" if reg is not None else ""))
        self._note_tag(tag, info, lang)
        if self.room_bus:
            try:
                self.room_bus.publish("rfid/scan", {"tag": tag, "lang": lang or "",
                                                    "reader": info.get("name", ""), "id": info.get("id", "")})
            except Exception as e:
                log(f"ROOM rfid/scan not sent: {e!r}")
        if lang:
            self._tag_action(lang)

    RFID_MODES = ("switch", "restart", "hybrid", "smart")

    def _tag_action(self, lang: str) -> None:
        """Choose the tag's language, then, per rfid_mode, keep playing, restart or start the video."""
        mode = str(self.cfg.get("rfid_mode", "switch")).lower()
        if mode not in self.RFID_MODES:
            mode = "switch"
        cur = self._preferred_language_active(time.time())
        norm = lambda x: "off" if x == "off" else mlang.norm_lang(x)    # nl-be is not nl
        # the same language again counts only while it is fully on (in the subtitles-only stage
        # their tag brings the audio back: a new choice)
        again = (cur is not None and norm(cur) == norm(lang)
                 and self._lang_stage(time.time()) == "full")
        playing = self.state == "PLAYING" and not self._is_slideshow_mode()
        if not playing:
            self._choose_language(lang, src="rfid")
            if mode != "switch" and self.state in ("IDLE", "SLEEP"):
                log(f"TAG {mode}: start playing in {lang}")
                self.last_activity = self._now()
                if self.state == "SLEEP":
                    self._wake_display()
                self.enter_playing()
            return
        if mode == "smart":
            restart, why = self._smart_restart(lang, again)
        else:
            restart = mode == "restart" or (again and mode == "hybrid")
            why = mode
        if not again:
            self._choose_language(lang, src="rfid")
        else:
            self._subtitle_pref_set_t = time.time()      # shown again: the choice lasts longer
        log(f"TAG {mode}: {lang} {'from the top' if restart else 'keep playing'} ({why})")
        hint = ""
        if restart:
            self._restart_video()
        elif why == "not in this video":
            hint = f"{mlang.label(lang)}: not available for this video"
        elif mode in ("hybrid", "smart") and not again:
            hint = f"{mlang.label(lang)}   ·   tag again: from the start"
        if hint:
            try:
                self.renderer.ipc.show_text(hint, 3000)
            except Exception:
                pass

    def _smart_restart(self, lang: str, again: bool) -> tuple[bool, str]:
        """Smart mode, playing: from the top or not? Whoever shows a tag may be a group that just came
        in, or someone joining people already watching."""
        ipc = self.renderer.ipc
        if not self._lang_available(lang):
            return False, "not in this video"
        if again:
            if time.time() - self._restarted_t < 10.0:
                return False, "just restarted"
            return True, "shown again"
        try:
            pos = float(ipc.get_property("time-pos", timeout_s=0.5) or 0)
            dur = float(ipc.get_property("duration", timeout_s=0.5) or 0)
        except Exception:
            pos, dur = 0.0, 0.0
        edge = float(self.cfg.get("rfid_smart_restart_s", 30.0))
        if pos < max(edge, 0.10 * dur):
            return True, f"early ({pos:.0f}s)"
        if dur and dur - pos < edge:
            return True, f"near the end ({dur - pos:.0f}s left)"
        return False, f"in the middle ({pos:.0f}/{dur:.0f}s)"

    def _exact_tracks(self, pref: str, tl: list[dict]) -> tuple[Optional[int], Optional[int]]:
        """(audio id, subtitle id) for exactly this language from the playing file's languages.json,
        each only when mpv has that track; (None, None) when the file has no such list."""
        idx = mlang.track_index(self._current_video_path())
        a, s = idx.get(mlang.norm_lang(pref), (None, None))
        var = self._story_variant()
        if var and mlang.norm_lang(pref) + "-x-" + var in idx:   # this film's cut for that visitor
            a, s = idx[mlang.norm_lang(pref) + "-x-" + var]
        has = lambda ty, i: i is not None and any(t.get("type") == ty and t.get("id") == i
                                                  and not t.get("external") for t in tl)
        return (a if has("audio", a) else None), (s if has("sub", s) else None)

    def _keyboard_buttons(self, cfg: dict[str, Any]) -> dict[int, str]:
        """keyboard_buttons as {key code: "play" | "subtitle" | "both"}; unknown names are logged and skipped."""
        out: dict[int, str] = {}
        kb = cfg.get("keyboard_buttons", DEFAULT_CONFIG["keyboard_buttons"]) or {}
        if isinstance(kb, dict) and "both" not in kb:      # a config from before "both": add its keys
            kb = dict(kb, both=DEFAULT_CONFIG["keyboard_buttons"]["both"])
        for button, names in (kb.items() if isinstance(kb, dict) else []):
            if button not in ("play", "subtitle", "both"):
                log(f"keyboard_buttons: unknown button {button!r} (play, subtitle or both)")
                continue
            for name in ([names] if isinstance(names, str) else names or []):
                code = tagreader.KEY_CODES.get(str(name).upper())
                if code is None:
                    log(f"keyboard_buttons: unknown key {name!r}")
                elif button == "both" and code in out:       # (a key the config gives a button keeps it)
                    continue
                else:
                    out[code] = button
        return out

    def _press_button(self, verb: str, src: str = "") -> None:
        """A tag as a button: green = the play button, red = the subtitle one, ok = both together.
        Down now, up 0.12 s later from a timer: the main loop empties the red queue before the
        green one, so both ups queued at once would make OK a red press and then a green one."""
        ios = {"green": [self.io], "red": [self.sub_io], "ok": [self.io, self.sub_io]}.get(verb, [])
        log(f"ADMIN {src}: button {verb}")
        for io in ios:
            io.q.put(BtnEvent("down", time.time()))
        def up() -> None:
            for io in ios:
                io.q.put(BtnEvent("up", time.time()))
        threading.Timer(0.12, up).start()

    def _on_button_key(self, code: int, down: bool) -> None:
        """A keyboard key standing in for a button: the same events as the GPIO pin's. "both" =
        the two buttons pressed and let go together (a menu's choose, chess: held = options)."""
        b = self._key_buttons.get(code)
        ios = [self.io, self.sub_io] if b == "both" else [self.io if b == "play" else self.sub_io]
        for io in ios:
            (io._on_down if down else io._on_up)()

    def _story_variant(self) -> str:
        """Which cut of a film with story variants to play ("buiten", "binnen"; "" = the plain
        one). The selection hook: for now the config's story_variant; later the visitor's tag
        (postal code / the exhibit plan's lookup), decided elsewhere."""
        return str(self.cfg.get("story_variant") or "").strip().lower()

    def _variant_audio(self, lang: object, tl: list[dict]) -> Optional[int]:
        """The audio track of the story variant (story_variant) of this language, when the playing
        file has one and mpv has that track; else None."""
        var = self._story_variant()
        if not var or not lang:
            return None
        a = mlang.track_index(self._current_video_path()).get(f"{mlang.norm_lang(lang)}-x-{var}", (None,))[0]
        return a if a is not None and any(t.get("type") == "audio" and t.get("id") == a
                                          and not t.get("external") for t in tl) else None

    def _lang_available(self, lang: str) -> bool:
        """Does the playing video have this language: audio, subtitles or a language file?"""
        if lang == "off":
            return True
        tl = self.renderer.ipc.get_property("track-list", timeout_s=1.0)
        if isinstance(tl, list) and any(isinstance(t, dict) and t.get("type") in ("audio", "sub")
                                        and mlang.same_lang(t.get("lang"), lang) for t in tl):
            return True
        path = self._current_video_path()
        return any(mlang.same_lang(l, lang) for l in self.lang_variants.get(path, {})) if path else False

    def _restart_video(self) -> None:
        self._restarted_t = time.time()
        try:
            self.renderer.ipc.command("seek", 0, "absolute")
            self.renderer.ipc.show_text("Restart", 800)
        except Exception:
            path = self._current_video_path()            # fallback: reload file
            if path is not None:
                self.renderer.play_video(path, loop_inf=(self.loop_mode == "SINGLE"))

    def _note_tag(self, tag: str, info: dict, lang: Optional[str]) -> None:
        f = self.rfid_state_dir / "rfid_seen.json"
        try:
            seen = json.loads(f.read_text(encoding="utf-8")) if f.exists() else []
        except Exception:
            seen = []
        seen = [x for x in seen if isinstance(x, dict) and self.tag_key(x.get("tag", "")) != self.tag_key(tag)]
        seen.insert(0, {"tag": tag, "ts": time.time(), "reader": info.get("name", ""),
                        "id": info.get("id", ""), "lang": lang or ""})
        try:
            self.rfid_state_dir.mkdir(parents=True, exist_ok=True)
            tmp = f.with_suffix(".tmp")
            tmp.write_text(json.dumps(seen[:30], indent=1), encoding="utf-8")
            tmp.replace(f)
        except Exception as e:
            log(f"TAG not noted: {e!r}")

    def _handle_subtitle_press(self, t: float) -> None:
        if not self.power_on:
            return
        # Always cycle preferred language selection, even in IDLE.
        # In PLAYING (video), we also try to apply immediately.
        label = self._cycle_preferred_language(t)
        self._choose_language(label.lower(), src="button", at=t)


    def _select_next_subtitle_track(self) -> bool:
        # Uses mpv 'track-list' to find subtitle tracks and choose by language preference.
        tracks = self.renderer.ipc.get_property("track-list", timeout_s=1.0)
        if not isinstance(tracks, list):
            return False

        subs: list[dict[str, Any]] = []
        for tr in tracks:
            if isinstance(tr, dict) and tr.get("type") == "sub":
                subs.append(tr)

        if not subs:
            # No subtitles: show a tiny hint and do nothing
            try:
                self.renderer.ipc.show_text("No subtitles found", 1200)
            except Exception:
                pass
            return False

        cur_sid = self.renderer.ipc.get_property("sid", timeout_s=0.5)
        try:
            cur_sid_i = int(cur_sid)
        except Exception:
            cur_sid_i = -1

        # Build candidate list: preferred langs first, then others
        prefer = [x.lower() for x in self.subtitle_lang_prefer]
        preferred: list[int] = []
        other: list[int] = []

        def tr_lang(tr: dict[str, Any]) -> str:
            v = tr.get("lang")
            return str(v).lower() if v else ""

        for tr in subs:
            sid = tr.get("id")
            if not isinstance(sid, int):
                continue
            lang = tr_lang(tr)
            if lang in prefer:
                preferred.append(sid)
            else:
                other.append(sid)

        # Order preferred by prefer list; keep stable within lang
        def pref_key(sid: int) -> tuple[int, int]:
            lang = ""
            for tr in subs:
                if tr.get("id") == sid:
                    lang = tr_lang(tr)
                    break
            try:
                idx = prefer.index(lang)
            except ValueError:
                idx = 999
            return (idx, sid)

        preferred.sort(key=pref_key)
        other.sort()

        # Allow OFF as last option
        candidates = preferred + other + [0]

        # Pick next after current
        if cur_sid_i in candidates:
            i = candidates.index(cur_sid_i)
            nxt = candidates[(i + 1) % len(candidates)]
        else:
            nxt = candidates[0]

        # Apply
        if nxt == 0:
            self.renderer.ipc.set_property("sid", "no")
            msg = "Subtitles: OFF"
        else:
            self.renderer.ipc.set_property("sid", int(nxt))
            # Try to show language label
            lang = ""
            for tr in subs:
                if tr.get("id") == nxt:
                    lang = str(tr.get("lang") or "").upper()
                    break
            msg = f"Subtitles: {lang or 'ON'}"

        try:
            self.renderer.ipc.set_property("sub-visibility", True)
        except Exception:
            pass

        try:
            self.renderer.ipc.show_text(msg, 1200)
        except Exception:
            pass

        return True


    def _preferred_language_active(self, now: float) -> Optional[str]:
        if self._subtitle_pref_set_t is None:
            return None
        if (now - self._subtitle_pref_set_t) > self._subtitle_remember_now():
            return None

        return self._lang_choice  # "off" or lang code

    def _lang_stage(self, now: float) -> Optional[str]:
        """How much of the chosen language is left: "full" (audio and subtitles), "subs" (subtitles
        only, the audio back to default_lang), None (forgotten)."""
        if self._preferred_language_active(now) is None:
            return None
        return "full" if (now - self._subtitle_pref_set_t) <= self.lang_full_s else "subs"



    def _apply_preferred_subtitle_now(self) -> bool:
        """Show the chosen language on the playing video: its audio when the video has it (a tagged
        track in the file, or a language file next to it), else the original audio with subtitles
        in it. "off": original audio, no subtitles. Returns whether something was switched."""
        pref = self._preferred_language_active(time.time())
        ipc = self.renderer.ipc

        def tracks() -> list[dict]:
            tl = ipc.get_property("track-list", timeout_s=1.0)
            return [t for t in tl if isinstance(t, dict)] if isinstance(tl, list) else []

        tl = tracks()
        for tr in tl:                                    # languages in the file: offer them
            if tr.get("type") in ("audio", "sub") and tr.get("lang"):
                self._offer_lang(str(tr["lang"]))
        if not tl:
            return False
        stage = self._lang_stage(time.time())
        if pref is not None and pref != "off" and stage == "subs":
            # the chooser may have gone: default language audio, their subtitles stay a while
            sub = self._exact_tracks(pref, tl)[1]
            if sub is None:
                sub = next((t["id"] for t in tl if t.get("type") == "sub" and isinstance(t.get("id"), int)
                            and mlang.same_lang(t.get("lang"), pref)), None)
            if sub is not None:
                aud = self._variant_audio(self.default_lang, tl) or next(
                    (t["id"] for t in tl if t.get("type") == "audio" and not t.get("external")
                     and mlang.same_lang(t.get("lang"), self.default_lang)), None)
                if aud is None:
                    aud = next((t["id"] for t in tl if t.get("type") == "audio" and not t.get("external")), None)
                log(f"LANG {pref}: subtitles only now, audio {self.default_lang}")
                try:
                    if aud is not None:
                        ipc.set_property("aid", aud)
                    ipc.set_property("sid", sub)
                    ipc.set_property("secondary-sid", "no")
                    ipc.set_property("sub-visibility", True)
                except Exception:
                    pass
                return True
            pref = None                                  # no subtitles in it: plain default
        if pref is None:
            # nobody chose: the default language's audio (subtitles as mpv/the file has them)
            want = self._variant_audio(self.default_lang, tl) or next(
                (t["id"] for t in tl if t.get("type") == "audio" and not t.get("external")
                 and mlang.same_lang(t.get("lang"), self.default_lang)), None)
            cur = next((t["id"] for t in tl if t.get("type") == "audio" and t.get("selected")), None)
            if want is not None and want != cur:
                log(f"LANG default {self.default_lang}: audio track {want}")
                try:
                    ipc.set_property("aid", want)
                except Exception:
                    pass
            self._set_default_subs(tl)
            return False
        audio = [t for t in tl if t.get("type") == "audio" and isinstance(t.get("id"), int)]
        subs = [t for t in tl if t.get("type") == "sub" and isinstance(t.get("id"), int)]
        own = [t for t in audio if not t.get("external")]
        original = own[0]["id"] if own else (audio[0]["id"] if audio else None)
        if own:                                          # the original in this visitor's cut, if any
            original = self._variant_audio(own[0].get("lang"), tl) or original

        def set_sub(sid: Any) -> None:
            try:
                ipc.set_property("sid", sid)
                ipc.set_property("secondary-sid", "no")
                ipc.set_property("sub-visibility", sid != "no")
            except Exception:
                pass

        def set_audio(aid: Any) -> None:
            if aid is None:
                return
            try:
                ipc.set_property("aid", aid)
            except Exception as e:
                log(f"LANG aid {aid} failed: {e!r}")

        if pref == "off":
            set_audio(original)
            set_sub("no")
            return True

        # 0) the file's languages.json knows exactly (regions too: nl-be is "nld" in the file)
        exact_a, exact_s = self._exact_tracks(pref, tl)
        # 1) audio in the chosen language: a track of the file first, then a language file
        dub = exact_a if exact_a is not None else next(
            (t["id"] for t in own if mlang.same_lang(t.get("lang"), pref)), None)
        if dub is None:
            dub = next((t["id"] for t in audio if t.get("external") and mlang.same_lang(t.get("lang"), pref)), None)
        if dub is None:
            path = self._current_video_path()
            variants = self.lang_variants.get(path, {}) if path else {}
            f = next((f for lang, f in variants.items() if mlang.same_lang(lang, pref)), None)
            if f is not None and f == path:
                dub = original                           # the video is that language's own file
            elif f is not None:
                try:
                    r = ipc.command_reply_wait("audio-add", str(f), "select", mlang.label(pref), mlang.norm_lang(pref), timeout_s=3.0)
                    if r.get("error") not in (None, "success"):
                        raise RuntimeError(r.get("error"))
                    dub = next((t["id"] for t in tracks() if t.get("type") == "audio"
                                and t.get("external-filename") == str(f)), None)
                    log(f"LANG {pref}: audio from {f.name} (track {dub})")
                except Exception as e:
                    log(f"LANG {pref}: audio-add {f} failed: {e!r}")
        sub = exact_s if exact_s is not None else next(
            (t["id"] for t in subs if mlang.same_lang(t.get("lang"), pref)), None)
        if dub is not None:
            set_audio(dub)
            set_sub(sub if (sub is not None and self.subtitles_with_audio_lang) else "no")
            return True
        if sub is not None:
            set_audio(original)
            set_sub(sub)
            return True
        # not in this video at all: as if nobody chose (default audio and subtitles)
        log(f"LANG {pref}: not in this video; default audio and subtitles")
        set_audio(next((t["id"] for t in own if mlang.same_lang(t.get("lang"), self.default_lang)), original))
        self._set_default_subs(tl)
        return False

    def _set_default_subs(self, tl: list[dict]) -> None:
        """Nobody chose (or the choice isn't in this video): subtitle_default_langs, e.g. Dutch with
        English above it; without that list, subtitle_default_on decides (default language or none)."""
        langs = [str(x) for x in (self.cfg.get("subtitle_default_langs") or [])]
        if not langs and getattr(self, "subtitle_default_on", False):
            langs = [self.default_lang]
        ids: list[int] = []
        for lang in langs:
            # the file's own entry for exactly this language first (nl-be and nl are both "nld")
            i = self._exact_tracks(lang, tl)[1]
            if i is None:
                i = next((t["id"] for t in tl if t.get("type") == "sub" and isinstance(t.get("id"), int)
                          and mlang.same_lang(t.get("lang"), lang) and t["id"] not in ids), None)
            if i is not None and i not in ids:
                ids.append(i)
        ipc = self.renderer.ipc
        try:
            ipc.set_property("sid", ids[0] if ids else "no")
            ipc.set_property("secondary-sid", ids[1] if len(ids) > 1 else "no")
            ipc.set_property("sub-visibility", bool(ids))
            ipc.set_property("secondary-sub-visibility", len(ids) > 1)
        except Exception:
            pass


    THEME_MODE_FOR_STATE = {"IDLE": "idle", "PLAYING": "video"}  # others (SLEEP/MENU/PASSKEY): hidden

    def _set_state(self, st: str) -> None:
        log(f"STATE {self.state} -> {st}")
        self.state = st
        self.last_activity = self._now()
        if st in ("IDLE", "SLEEP"):
            self.idle_since = self._now()
        try:
            self.themes.set_mode(self.THEME_MODE_FOR_STATE.get(st, "hidden"))
        except Exception as e:
            log(f"themes set_mode failed: {e!r}")
        self._publish_state()

    def _event_ok(self, t: float, want_kind: str) -> bool:
        if (t - self._last_raw_event_t) < self._debounce_s:
            return False

        if want_kind == "down":
            if self._logical_is_down:
                return False
            self._logical_is_down = True
        else:
            if not self._logical_is_down:
                return False
            self._logical_is_down = False

        self._last_raw_event_t = t
        return True

    def _is_long(self, dur_s: float) -> bool:
        return dur_s >= self.long_press_s

    def _scan_videos(self) -> list[Path]:
        try:
            if not self.video_dir.exists() or not self.video_dir.is_dir():
                log(f"scan_videos: missing dir {self.video_dir}")
                return []
            files = [p for p in self.video_dir.iterdir() if p.is_file()]
            prefer = ([self.default_lang] if getattr(self, "default_lang", "") else []) + list(self.subtitle_lang_prefer)
            videos, self.lang_variants = mlang.group_videos(files, prefer)
            return videos
        except Exception as e:
            log(f"scan_videos error: {e!r}")
            return []

    def _scan_images(self) -> list[Path]:
        exts = MpvRenderer.IMAGE_EXTS
        try:
            if not self.image_dir.exists() or not self.image_dir.is_dir():
                log(f"scan_images: missing dir {self.image_dir}")
                return []
            return sorted(p for p in self.image_dir.iterdir() if p.is_file() and p.suffix.lower() in exts)
        except Exception as e:
            log(f"scan_images error: {e!r}")
            return []

    def _current_video_path(self) -> Optional[Path]:
        if not self.videos:
            return None
        self.active_video %= len(self.videos)
        return self.videos[self.active_video]

    def _bg_path(self) -> Optional[Path]:
        p = self.cfg.get("ui_background_image")
        if not p:
            return None
        return Path(str(p)).expanduser()

    def _render_idle(self) -> None:
        title = str(self.cfg.get("ui_title", ""))
        subtitle = str(self.cfg.get("ui_subtitle", ""))
        self.renderer.osd([title, "", subtitle], duration_ms=self.osd_idle_ms)

        # tiny footer, bottom-left
        footer = "{\\an1\\fs8}" + self._idle_footer()
        try:
            self.renderer.ipc.command("osd-overlay", 99, "ass-events", footer, self.osd_idle_ms)
        except Exception:
            pass


    def _render_passkey(self) -> None:
        title = str(self.cfg.get("ui_title", ""))
        loading = str(self.cfg.get("ui_loading", ""))
        hint = f"{self.passkey}{self.passkey_buf}" if SHOW_PASS_HINT else ""
        lines = [title, "", loading]
        if hint:
            lines += ["", hint]
        self.renderer.osd(lines, duration_ms=self.osd_pass_ms)

    def _menu_items(self) -> list[str]:
        loop_line = f"LOOP: {self.loop_mode}"

        if self.videos:
            p = self._current_video_path()
            name = p.name if p else "(?)"
            vid_line = f"VIDEO: {self.active_video+1}/{len(self.videos)}  {name}"
        else:
            vid_line = "VIDEO: (none)"

        bgp = self.cfg.get("ui_background_image")
        bg_line = f"BG: {Path(str(bgp)).name}" if bgp else "BG: (none)"

        color_line = f"COLOR: {self.color_preset}"
        if self.color_preset == "CUSTOM":
            sat_line = f"SAT: {self.color_saturation:.2f}"
            bri_line = f"BRI: {self.color_brightness:+.2f}"
            con_line = f"CON: {self.color_contrast:.2f}"
            gam_line = f"GAM: {self.color_gamma:.2f}"
        else:
            sat_line = "SAT: (preset)"
            bri_line = "BRI: (preset)"
            con_line = "CON: (preset)"
            gam_line = "GAM: (preset)"

        blank_line = f"BLANK: {self.blank_mode}"
        ps = int(round(float(self.powersave_after_s)))
        ps_line = f"POWERSAVE AFTER: {'OFF' if ps <= 0 else f'{ps}s'}"
        timeout_line = f"TIMEOUT: {int(self.idle_timeout_s)}s"
        blank_now = "BLANK NOW"

        return [
            loop_line,
            vid_line,
            bg_line,
            color_line,
            sat_line,
            bri_line,
            con_line,
            gam_line,
            blank_line,
            ps_line,         # NEW
            timeout_line,
            blank_now,
            "EXIT",
        ]

    def _render_menu(self) -> None:
        items = self._menu_items()
        shown: list[str] = ["MENU", ""]
        for i, s in enumerate(items):
            shown.append(("> " if i == self.menu_index else "  ") + s)
        shown += ["", "Short=next   Long=select"]
        self.renderer.osd(shown, duration_ms=self.osd_menu_ms)

    def enter_idle(self) -> None:
        self._set_state("IDLE")
        self.passkey_buf = ""
        self.passkey_last_input_t = None
        self.passkey_started_t = None
        self.renderer.apply_color_from_cfg()
        self.renderer.load_idle(self._bg_path(), force=True)
        self._render_idle()

    def enter_game(self, name: Optional[str], opts: Optional[dict] = None, solo: bool = False) -> None:
        """The screen as an arcade: the video stops, the game (None: the arcade menu) draws over a
        paused backdrop."""
        if self.state != "GAME":
            if self.state == "SLEEP":
                self._wake_display()
            self._game_resume = None
            if self.state == "PLAYING":       # where the film was: leaving the arcade goes on from there
                try:
                    self._game_resume = (self._current_video_path(),
                                         float(self.renderer.ipc.get_property("time-pos", timeout_s=0.5) or 0))
                except Exception:
                    self._game_resume = (self._current_video_path(), 0.0)
            self._set_state("GAME")           # (themes: hidden)
            self.games.begin()                # the arcade opens quiet
            try:
                self.renderer.ipc.command("osd-overlay", 99, "ass-events", "", 1)
                self.renderer.ipc.show_text("", 1)
            except Exception:
                pass
            self.renderer.load_idle(self._bg_path(), force=True)
        if not (self.games.start(name, opts, solo=solo) if name else self.games.open_menu()):
            self.leave_game()

    def leave_game(self, then: str = "back") -> None:
        """Out of the arcade. then: "play" = the film at once (the staff tag again, the menu's
        STOPPEN): on from where it was if one was playing, else from the start; "back" = what was
        there before (the film where it was, or the idle screen; nobody played for a while);
        "none" = nothing (the caller shows something itself: a visitor's tag, power off)."""
        self.games.stop()
        if self.state == "GAME":
            try:
                self.renderer.ipc.set_property("pause", False)
            except Exception:
                pass
            resume, self._game_resume = getattr(self, "_game_resume", None), None
            if then == "none":
                self.enter_idle()
            elif resume or then == "play":
                self.enter_playing(resume=resume)
            else:
                self.enter_idle()

    def enter_passkey(self) -> None:
        self._set_state("PASSKEY")
        self.passkey_buf = ""
        now = self._now()
        self.passkey_started_t = now
        self.passkey_last_input_t = now
        self._render_passkey()

    def enter_menu(self) -> None:
        self._set_state("MENU")
        self.menu_index = 0
        self.videos = self._scan_videos()
        self.images = self._scan_images()
        if self.videos:
            self.active_video %= len(self.videos)
        else:
            self.active_video = 0
        self._render_menu()

    def enter_playing(self, resume: Optional[tuple] = None) -> None:
        # Explicit play mode: VIDEO or SLIDESHOW.
        # No automatic fallback between them.

        # Clear idle footer overlay
        try:
            self.renderer.ipc.command("osd-overlay", 99, "ass-events", "", 1)
        except Exception:
            pass



        mode = str(self.cfg.get("play_mode", "VIDEO")).upper()

        # Refresh media lists once.
        self.videos = self._scan_videos()
        self.images = self._scan_images()

        if mode == "SLIDESHOW":
            self.videos = []
            self._start_slideshow()
            return


        # VIDEO mode
        if not self.videos:
            self.enter_idle()
            return

        self._set_state("PLAYING")

        # Keep using your existing current-video selection logic.
        path = self._current_video_path()
        if path is None:
            self.enter_idle()
            return

        self.renderer.ipc.show_text("", 1)
        loop_inf = (self.loop_mode == "SINGLE")

        # Apply remembered preferred language (if any) as soon as mpv loads tracks.
        # We do it after playback starts too, but setting intent here is useful.
        self._subtitle_changed_t = None

        #self._pending_preferred_lang = self._preferred_language_active(time.time())
        #keep undefined untill used
        # the language chosen (here, on another screen of the room, or with a tag) goes for this
        # video too, while it is remembered; "" = nothing chosen, still look at the file's languages
        self._pending_preferred_lang = self._preferred_language_active(time.time()) or ""



        start = None
        if resume and resume[0] == path and resume[1] > 2:
            start = resume[1]
        self.renderer.play_video(path, loop_inf=loop_inf, start_s=start)


    # ─────────────────────────────────────────────────────────────────────────
    # DPMS spammer
    # ─────────────────────────────────────────────────────────────────────────
    def _dpms_spam_loop(self) -> None:
        t0 = time.monotonic()
        log(f"DPMS spammer start interval={SPAM_DPMS_INTERVAL_S}s max_runtime={SPAM_DPMS_MAX_RUNTIME_S}")
        while not self._dpms_spam_stop.is_set():
            if SPAM_DPMS_MAX_RUNTIME_S > 0.0 and (time.monotonic() - t0) > SPAM_DPMS_MAX_RUNTIME_S:
                break
            try:
                self.blanker.hw_blank_off()
            except Exception:
                pass
            time.sleep(max(0.1, float(SPAM_DPMS_INTERVAL_S)))
        log("DPMS spammer stop")

    def _dpms_spam_start(self) -> None:
        if self._dpms_spam_thr and self._dpms_spam_thr.is_alive():
            return
        self._dpms_spam_stop.clear()
        self._dpms_spam_thr = threading.Thread(target=self._dpms_spam_loop, daemon=True)
        self._dpms_spam_thr.start()

    def _dpms_spam_stop_now(self) -> None:
        self._dpms_spam_stop.set()

    # ─────────────────────────────────────────────────────────────────────────
    # Sleep/wake helpers
    # ─────────────────────────────────────────────────────────────────────────
    def _enter_soft_black(self) -> None:
        # Soft blank: keep HDMI alive, instant wake, no monitor "disconnect" OSD.
        if self.sleep_black_image.exists():
            self.renderer.load_idle(self.sleep_black_image, force=True)
            try:
                self.renderer.ipc.show_text("", 1)
            except Exception:
                pass
        else:
            self.renderer.force_black(True)

        self._sleep_soft_phase = True
        self._sleep_soft_started_t = self._now()
        self._slept_hardware_off = False
        log("SLEEP: entered soft-black phase")

    def _enter_hardware_powersave(self) -> None:
        # Transition from soft-black into real hardware blank.
        if self._slept_hardware_off:
            return
        if not self.blanker.is_hardware_mode():
            return

        self._sleep_soft_phase = False
        self._sleep_soft_started_t = None

        strat = str(HARDWARE_SLEEP_STRATEGY).upper()

        # Apply strategy BEFORE blanking (so nothing wakes DPMS afterwards).
        if strat == "KILL_MPV":
            try:
                self.renderer.stop()
                self._mpv_killed = True
            except Exception as e:
                log(f"KILL_MPV stop failed: {e!r}")
                self._mpv_killed = False

        elif strat == "SIGSTOP":
            try:
                self.renderer.freeze()
                self._mpv_frozen = True
            except Exception as e:
                log(f"SIGSTOP freeze failed: {e!r}")
                self._mpv_frozen = False

        elif strat == "SOFT_IPC":
            try:
                self.renderer.ipc_soft_sleep()
            except Exception as e:
                log(f"SOFT_IPC failed: {e!r}")

        elif strat == "SPAM_DPMS":
            pass

        elif strat == "IGNORE":
            pass
        else:
            log(f"Unknown HARDWARE_SLEEP_STRATEGY={HARDWARE_SLEEP_STRATEGY!r} -> IGNORE")

        self._slept_hardware_off = True
        self.blanker.hw_blank_off()

        if strat == "SPAM_DPMS":
            self._dpms_spam_start()

        log("SLEEP: transitioned to hardware powersave")

    # ─────────────────────────────────────────────────────────────────────────
    # Sleep/wake
    # ─────────────────────────────────────────────────────────────────────────
    def _sleep_display(self) -> None:
        self._set_state("SLEEP")
        self._dpms_spam_stop_now()

        # reset phase flags on entry
        self._sleep_soft_phase = False
        self._sleep_soft_started_t = None
        self._slept_hardware_off = False

        mode = self.blank_mode

        if mode == "NONE":
            return

        if mode == "WAYLAND":
            # Placeholder (menu option exists; no real solution yet)
            self.renderer.osd(["BLANK: WAYLAND", "Not implemented yet → using BLACK"], duration_ms=1500)
            mode = "BLACK"

        # If we *can* do hardware powersave, do soft-black first (if enabled) then transition later.
        if mode in ("XSET", "VCGENCMD") and float(self.powersave_after_s) > 0:
            self._enter_soft_black()
            return

        # Otherwise: current behaviour
        if mode in ("XSET", "VCGENCMD"):
            self._enter_hardware_powersave()
            return

        # BLACK (pure fake)
        self._enter_soft_black()

    def _wake_display(self) -> None:
        log(f"wake_display blank={self.blank_mode} slept_hardware={self._slept_hardware_off}")

        # Stop spam first (so it doesn't immediately turn it off again)
        self._dpms_spam_stop_now()

        # Clear soft-phase bookkeeping
        self._sleep_soft_phase = False
        self._sleep_soft_started_t = None

        if self._slept_hardware_off:
            self.blanker.hw_blank_on()
            time.sleep(float(self.monitor_wake_s))

        # Undo strategies
        strat = str(HARDWARE_SLEEP_STRATEGY).upper()

        if strat == "SIGSTOP" and self._mpv_frozen:
            try:
                self.renderer.thaw()
            except Exception as e:
                log(f"SIGSTOP thaw failed: {e!r}")
            self._mpv_frozen = False

        if strat == "KILL_MPV" and self._mpv_killed:
            # restart mpv so the rest of the app can render again
            try:
                self.renderer.start()
                self.themes.reset()
                self.renderer.load_idle(self._bg_path(), force=True)
            except Exception as e:
                log(f"KILL_MPV restart failed: {e!r}")
            self._mpv_killed = False

        if strat == "SOFT_IPC":
            try:
                self.renderer.ipc_soft_wake()
            except Exception:
                pass

        # Restore cosmetics if we forced black
        self.renderer.force_black(False)
        self._slept_hardware_off = False
        self.enter_idle()

    def _passkey_feed(self, sym: str) -> None:
        want = self.passkey
        buf = self.passkey_buf + sym

        if want.startswith(buf):
            self.passkey_buf = buf
        else:
            self.passkey_buf = sym if want.startswith(sym) else ""

        if self.passkey_buf == want:
            self.enter_menu()

    def _persist_cfg(self) -> None:
        self.cfg["active_video"] = int(self.active_video)
        self.cfg["loop_mode"] = self.loop_mode

        self.cfg["blank_mode"] = self.blank_mode
        self.cfg["idle_timeout_s"] = float(self.idle_timeout_s)
        self.cfg["monitor_wake_s"] = float(self.monitor_wake_s)

        # NEW
        self.cfg["powersave_after_s"] = float(self.powersave_after_s)

        self.cfg["color_preset"] = self.color_preset
        self.cfg["color_saturation"] = float(self.color_saturation)
        self.cfg["color_brightness"] = float(self.color_brightness)
        self.cfg["color_gamma"] = float(self.color_gamma)
        self.cfg["color_contrast"] = float(self.color_contrast)

        save_config(self.cfg)

    def _apply_color(self) -> None:
        self.renderer.cfg = self.cfg
        self.renderer.set_color(
            self.color_preset,
            self.color_saturation,
            self.color_brightness,
            self.color_contrast,
            self.color_gamma,
        )

    def _cycle_background(self) -> None:
        self.images = self._scan_images()
        cur = self.cfg.get("ui_background_image")
        options: list[Optional[str]] = [None] + [str(p) for p in self.images]

        try:
            pos = options.index(cur)  # type: ignore[arg-type]
        except Exception:
            pos = 0

        nxt = options[(pos + 1) % len(options)]
        self.cfg["ui_background_image"] = nxt
        self._persist_cfg()
        self.renderer.load_idle(self._bg_path(), force=True)

    def _cycle_timeout(self) -> None:
        cur = int(round(float(self.idle_timeout_s)))
        nearest = min(self.TIMEOUT_CHOICES, key=lambda x: abs(x - cur))
        i = self.TIMEOUT_CHOICES.index(nearest)
        nxt = self.TIMEOUT_CHOICES[(i + 1) % len(self.TIMEOUT_CHOICES)]
        self.idle_timeout_s = float(nxt)
        self._persist_cfg()

    def _cycle_powersave_after(self) -> None:
        cur = int(round(float(self.powersave_after_s)))
        nearest = min(self.POWERSAVE_CHOICES, key=lambda x: abs(x - cur))
        i = self.POWERSAVE_CHOICES.index(nearest)
        nxt = self.POWERSAVE_CHOICES[(i + 1) % len(self.POWERSAVE_CHOICES)]
        self.powersave_after_s = float(nxt)
        self._persist_cfg()

    def _menu_select(self) -> None:
        idx = self.menu_index

        if idx == 0:  # LOOP
            i = self.LOOP_LABELS.index(self.loop_mode) if self.loop_mode in self.LOOP_LABELS else 0
            self.loop_mode = self.LOOP_LABELS[(i + 1) % len(self.LOOP_LABELS)]
            self._persist_cfg()
            self._render_menu()
            return

        if idx == 1:  # VIDEO
            if self.videos:
                self.active_video = (self.active_video + 1) % len(self.videos)
                self._persist_cfg()
            self._render_menu()
            return

        if idx == 2:  # BG
            self._cycle_background()
            self._render_menu()
            return

        if idx == 3:  # COLOR preset
            i = self.COLOR_LABELS.index(self.color_preset) if self.color_preset in self.COLOR_LABELS else 0
            self.color_preset = self.COLOR_LABELS[(i + 1) % len(self.COLOR_LABELS)]
            self._persist_cfg()
            self._apply_color()
            self._render_menu()
            return

        if idx == 4 and self.color_preset == "CUSTOM":  # SAT
            steps = [0.0, 0.35, 0.50, 0.75, 0.90, 1.00, 1.10, 1.25, 1.35, 1.50, 1.70]
            cur = min(steps, key=lambda x: abs(x - self.color_saturation))
            j = steps.index(cur)
            self.color_saturation = steps[(j + 1) % len(steps)]
            self._persist_cfg()
            self._apply_color()
            self._render_menu()
            return

        if idx == 5 and self.color_preset == "CUSTOM":  # BRI
            steps = [-0.25, -0.10, -0.05, 0.00, 0.03, 0.06, 0.10, 0.25]
            cur = min(steps, key=lambda x: abs(x - self.color_brightness))
            j = steps.index(cur)
            self.color_brightness = steps[(j + 1) % len(steps)]
            self._persist_cfg()
            self._apply_color()
            self._render_menu()
            return

        if idx == 6 and self.color_preset == "CUSTOM":  # CON
            steps = [0.85, 0.90, 0.95, 1.00, 1.05, 1.10, 1.15, 1.20, 1.30]
            cur = min(steps, key=lambda x: abs(x - self.color_contrast))
            j = steps.index(cur)
            self.color_contrast = steps[(j + 1) % len(steps)]
            self._persist_cfg()
            self._apply_color()
            self._render_menu()
            return

        if idx == 7 and self.color_preset == "CUSTOM":  # GAM
            steps = [0.85, 0.90, 0.95, 1.00, 1.05, 1.10, 1.20, 1.5]
            cur = min(steps, key=lambda x: abs(x - self.color_gamma))
            j = steps.index(cur)
            self.color_gamma = steps[(j + 1) % len(steps)]
            self._persist_cfg()
            self._apply_color()
            self._render_menu()
            return

        if idx == 8:  # BLANK mode
            i = self.BLANK_LABELS.index(self.blank_mode) if self.blank_mode in self.BLANK_LABELS else 0
            self.blank_mode = self.BLANK_LABELS[(i + 1) % len(self.BLANK_LABELS)]
            self.cfg["blank_mode"] = self.blank_mode
            self._persist_cfg()
            self._render_menu()
            return

        if idx == 9:  # POWERSAVE AFTER
            self._cycle_powersave_after()
            self._render_menu()
            return

        if idx == 10:  # TIMEOUT
            self._cycle_timeout()
            self._render_menu()
            return

        if idx == 11:  # BLANK NOW
            self._sleep_display()
            return

        # EXIT
        self.enter_idle()

    def _handle_button_down(self, t: float) -> None:
        if not self._event_ok(t, "down"):
            return
        self.press_down_t = t
        self.last_activity = t

    def _handle_button_up(self, t: float) -> None:
        if not self._event_ok(t, "up"):
            return
        if self.press_down_t is None:
            return

        dur = max(0.0, t - self.press_down_t)
        self.press_down_t = None
        self.last_activity = t

        is_long = self._is_long(dur)

        if not self.power_on:
            log("BUTTON: the screen is off (staff), ignored")
            return

        if self.state == "SLEEP":
            self._wake_display()
            if not is_long:
                self.enter_playing()
            else:
                self.enter_passkey()
            return

        if self.state == "PLAYING":
            if is_long:
                self.renderer.stop_video()
                self.enter_idle()
                return

            # short press: if subtitle was changed recently, restart from beginning
            if self._subtitle_changed_t is not None:
                if (t - self._subtitle_changed_t) <= float(self.subtitle_restart_window_s):
                    self._restart_video()
                    self._subtitle_changed_t = None
            return


        if self.state == "IDLE":
            if not is_long:
                self.enter_playing()
            else:
                self.enter_passkey()
            return

        if self.state == "PASSKEY":
            sym = "-" if is_long else "."
            self._passkey_feed(sym)
            self.passkey_last_input_t = t
            self._render_passkey()
            return

        if self.state == "MENU":
            if not is_long:
                self.menu_index = (self.menu_index + 1) % len(self._menu_items())
                self._render_menu()
            else:
                self._menu_select()
            return

    def _handle_mpv_events(self) -> None:
        while True:
            try:
                ev = self.renderer.ipc.events.get_nowait()
            except queue.Empty:
                break

            et = ev.get("event")

            if et == "client-message":            # script-message from the theme engine or a game
                args = ev.get("args") or []
                if args and args[0] == "admin-set":
                    self._admin_set(args[1] if len(args) > 1 else "")
                elif args and args[0] == "admin-hello":
                    self._send_admin_info()
                elif not self.games.message(args):
                    self.themes.message(args)
                continue

            # ─────────────────────────────────────────────────────────────
            # Apply preferred subtitle once mpv has loaded tracks for the file.
            # This MUST run on "file-loaded" (not "end-file").
            # ─────────────────────────────────────────────────────────────
            if et == "file-loaded":
                if (
                    self._pending_preferred_lang is not None
                    and self.state == "PLAYING"
                    and (not self._is_slideshow_mode())
                ):
                    try:
                        self._apply_preferred_subtitle_now()
                    finally:
                        # Clear regardless; if preferred lang isn't available, we don't keep retrying forever.
                        self._pending_preferred_lang = None
                continue

            # We only care about end-of-playback for looping/idle decisions.
            if et != "end-file":
                continue

            reason = ev.get("reason")
            if self.state != "PLAYING" or reason != "eof":
                continue

            # Slideshow: after each displayed image, keep going.
            if self._is_slideshow_mode():
                self._start_slideshow()
                continue

            # Expo mode: treat OFF like ALL (continuous)
            effective_loop = self.loop_mode
            if self.expo_mode and self.loop_mode == "OFF":
                effective_loop = "ALL"

            if effective_loop == "ALL":
                if self.videos:
                    self.active_video = (self.active_video + 1) % len(self.videos)
                    self._persist_cfg()
                self.enter_playing()

            elif effective_loop == "RANDOM":
                if self.videos:
                    if len(self.videos) == 1:
                        self.active_video = 0
                    else:
                        cur = self.active_video
                        nxt = cur
                        for _ in range(10):
                            nxt = random.randrange(0, len(self.videos))
                            if nxt != cur:
                                break
                        self.active_video = nxt
                    self._persist_cfg()
                self.enter_playing()

            else:
                self.enter_idle()





    def _cleanup_on_exit(self) -> None:
        # Ensure we never leave the system “stuck”.
        try:
            self._dpms_spam_stop_now()
        except Exception:
            pass
        try:
            if self._mpv_frozen:
                self.renderer.thaw()
                self._mpv_frozen = False
        except Exception:
            pass
        try:
            if self._slept_hardware_off:
                self.blanker.hw_blank_on()
                self._slept_hardware_off = False
        except Exception:
            pass
        try:
            if self._mpv_killed:
                self._mpv_killed = False
        except Exception:
            pass
        try:
            self.renderer.stop()
        except Exception:
            pass

    def _handle_config_changed(self) -> None:
        log("CONFIG_CHANGED received → reloading config")

        new_cfg = load_config()
        themes_before = themes_settings(self.cfg)
        self.cfg = new_cfg
        self.blanker.cfg = new_cfg
        self.renderer.cfg = new_cfg


        self.videos = self._scan_videos()
        self.images = self._scan_images()

        # Active video index from config (clamp)
        try:
            self.active_video = int(new_cfg.get("active_video", self.active_video))
        except Exception:
            pass
        if self.videos:
            self.active_video %= len(self.videos)
        else:
            self.active_video = 0

        # Subtitles: default mode may have changed
        self.subtitle_default_on = bool(new_cfg.get("subtitle_default_on", getattr(self, "subtitle_default_on", False)))
        self.subtitle_scope = str(new_cfg.get("subtitle_scope", self.subtitle_scope)).lower()
        self.room_lang_remember_s = float(new_cfg.get("room_lang_remember_s", self.room_lang_remember_s))
        self.subtitles_with_audio_lang = bool(new_cfg.get("subtitles_with_audio_lang", self.subtitles_with_audio_lang))
        self.default_lang = mlang.norm_lang(new_cfg.get("default_lang", self.default_lang))
        self.lang_full_s = float(new_cfg.get("lang_full_s", self.lang_full_s))
        self.rfid_tags = self._load_rfid_tags(new_cfg)
        self.admin_tags = self._load_admin_tags(new_cfg)


        # Paths (optional but usually desired)
        self.video_dir = Path(str(new_cfg.get("video_dir", DEFAULT_CONFIG["video_dir"]))).expanduser().resolve()
        self.image_dir = Path(str(new_cfg.get("image_dir", DEFAULT_CONFIG["image_dir"]))).expanduser()

        # reload simple runtime values
        self.loop_mode = str(new_cfg.get("loop_mode", self.loop_mode)).upper()
        self.idle_timeout_s = float(new_cfg.get("idle_timeout_s", self.idle_timeout_s))
        self.powersave_after_s = float(new_cfg.get("powersave_after_s", self.powersave_after_s))
        self.blank_mode = str(new_cfg.get("blank_mode", self.blank_mode)).upper()

        # feature flags
        self.expo_mode = bool(new_cfg.get("expo_mode", self.expo_mode))
        self.slideshow_interval_s = float(new_cfg.get("slideshow_interval_s", self.slideshow_interval_s))
        self.screensaver_window_enable = bool(new_cfg.get("screensaver_window_enable", self.screensaver_window_enable))
        self.screensaver_start_hhmm = str(new_cfg.get("screensaver_start_hhmm", self.screensaver_start_hhmm))
        self.screensaver_end_hhmm = str(new_cfg.get("screensaver_end_hhmm", self.screensaver_end_hhmm))

        # color + visuals are safe to reapply live
        self.color_preset = str(new_cfg.get("color_preset", self.color_preset)).upper()
        self.color_saturation = float(new_cfg.get("color_saturation", self.color_saturation))
        self.color_brightness = float(new_cfg.get("color_brightness", self.color_brightness))
        self.color_gamma = float(new_cfg.get("color_gamma", self.color_gamma))
        self.color_contrast = float(new_cfg.get("color_contrast", self.color_contrast))
        self._apply_color()

        # UI background may have changed
        self.renderer.load_idle(self._bg_path(), force=True)

        self.themes.configure(new_cfg)
        self.games.configure(new_cfg)
        # theme settings changed here (webcontrol): the whole room follows
        if self._themes_shared() and themes_settings(new_cfg) != themes_before:
            try:
                self.room.set("themes", themes_settings(new_cfg), src="web")
                log("ROOM themes: shared with the room")
            except Exception as ex:
                log(f"ROOM themes not shared: {ex!r}")

        # stay in current state; do not auto-play


    def run(self) -> None:
        log(f"run() video_dir={self.video_dir} image_dir={self.image_dir}")

        if not self.video_dir.exists():
            print(f"WARNING: video_dir does not exist: {self.video_dir}", file=sys.stderr)
        if not self.image_dir.exists():
            print(f"WARNING: image_dir does not exist: {self.image_dir}", file=sys.stderr)

        self.videos = self._scan_videos()
        self.images = self._scan_images()
        if self.videos:
            self.active_video %= len(self.videos)
        else:
            self.active_video = 0

        #scan once for subtitles
        self._merge_subtitle_preferences_startup()

        self.renderer.start()
        self.themes.reset()
        self.renderer.load_idle(self._bg_path(), force=True)
        self.enter_idle()
        if not self.power_on:
            log("POWER: the screen was switched off (staff), stays off")
            self._power_off()

        try:
            while True:
                if self.state != "SLEEP" and not self.renderer.is_alive():
                    log("ERROR: mpv process is not alive; exiting")
                    raise SystemExit(2)

                while True:
                    ev: Optional[BtnEvent] = None
                    try:
                        ev = self.io.q.get_nowait()
                    except queue.Empty:
                        pass

                    if ev is None:
                        try:
                            ev = self.sub_io.q.get_nowait()
                            ev.kind = "sub_" + ev.kind   # tag source
                        except queue.Empty:
                            break

                    if ev.kind == "config":
                        self._handle_config_changed()

                    elif self.state == "GAME":   # the buttons are the game's
                        side = "subtitle" if ev.kind.startswith("sub_") else "play"
                        self.games.button(side, ev.kind.endswith("down"), ev.t)

                    elif ev.kind == "down":
                        self._handle_button_down(ev.t)

                    elif ev.kind == "up":
                        self._handle_button_up(ev.t)

                    elif ev.kind == "sub_down":
                        # we only act on release; keep symmetry
                        pass

                    elif ev.kind == "sub_up":
                        self._handle_subtitle_press(ev.t)

                # one bad message, tag or action must not take the screen down (2026-12-14: a tag
                # on the admin screen ended the player, and nothing restarts it on a desktop box)
                for q, handle in ((self._room_q, lambda m: self._handle_room_change(*m)),
                                  (self._tag_q, lambda m: self._handle_tag(*m)),
                                  (self._action_q, lambda m: self.do_action(m, src="control"))):
                    while True:
                        try:
                            m = q.get_nowait()
                        except queue.Empty:
                            break
                        try:
                            handle(m)
                        except Exception:
                            import traceback
                            log(f"ERROR handling {m!r}, carrying on:\n{traceback.format_exc()}")


                # Only read mpv events when mpv is expected to be responsive
                if HARDWARE_SLEEP_STRATEGY.upper() != "SIGSTOP" or not self._mpv_frozen:
                    self._handle_mpv_events()

                now = self._now()

                if self.state == "IDLE" and (now - self.idle_since) >= float(self.idle_timeout_s):
                    if self.loop_mode != "OFF" or self.expo_mode:
                        log("IDLE timeout -> auto start playing (loop or expo)")
                        self.enter_playing()
                    else:
                        # NEW: only allow screensaver (sleep/blank) in configured time window
                        if self._screensaver_allowed_now():
                            self._sleep_display()
                        else:
                            # Stay idle; just reset the idle timer so we don't spin.
                            self.idle_since = now

                # slideshow tick (advance to next image after interval)
                if self.state == "PLAYING" and self._is_slideshow_mode():
                    if self._next_slide_t is not None and now >= self._next_slide_t:
                        self._start_slideshow()




                # NEW: if we are in SLEEP soft-black phase, transition into hardware powersave after N seconds
                if (
                    self.state == "SLEEP"
                    and self._sleep_soft_phase
                    and self.blanker.is_hardware_mode()
                    and float(self.powersave_after_s) > 0.0
                    and self._sleep_soft_started_t is not None
                    and (now - self._sleep_soft_started_t) >= float(self.powersave_after_s)
                ):
                    self._enter_hardware_powersave()

                if not self._mpv_frozen and not self._mpv_killed:
                    self.themes.tick(now)

                if self.state == "GAME" and not self.games.tick(time.time()):
                    self.leave_game("back" if self.games.timed_out else "play")

                if self.state == "PASSKEY":
                    t_last = self.passkey_last_input_t or self.passkey_started_t or now
                    if (now - t_last) >= self.passkey_timeout_s:
                        self.enter_playing()

                if self.state == "MENU" and (now - self.last_activity) >= self.menu_timeout_s:
                    self.enter_idle()

                # Avoid any OSD refresh while sleeping (keep it dark)
                if self.state == "MENU":
                    self._render_menu()
                elif self.state == "PASSKEY":
                    self._render_passkey()

                time.sleep(0.05)
        finally:
            self._cleanup_on_exit()


def main() -> None:
    cfg = load_config()
    app = App(cfg)
    app.run()


if __name__ == "__main__":
    main()
