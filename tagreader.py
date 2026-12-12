"""USB RFID / barcode tag readers that act as a keyboard ("HID keyboard wedge").

Such a reader types the tag number and Enter. We read it straight from the kernel
(/dev/input/event*), take the device away from the desktop (EVIOCGRAB: the digits don't land in
some window), and hand on the tag. Standard library only (no python-evdev).

Which keyboard is a reader? Any reader should work, without knowing its make:
- a name that says so ("RFID", "Reader", "125kHz", "Mifare", "NFC", "ID&IC") or a USB id from
  KNOWN_IDS: taken (grabbed) as soon as it shows up;
- any other keyboard is listened to without taking it. When it types like a machine (at least
  `min_len` characters and Enter, each key within `max_gap_s` of the previous: no person types
  that fast), that input was a tag: it is used, and the device is a reader from then on (grabbed,
  and remembered in `state_file` by USB id + name, also after a restart).

Needs read access to /dev/input/event*: the player's user in the `input` group (a new login
session, e.g. a reboot, before it counts). Without access it says so once in the log and keeps
trying (a device plugged in later, a permission fixed later).
"""
from __future__ import annotations

import errno
import fcntl
import json
import os
import re
import select
import struct
import threading
import time
from pathlib import Path
from typing import Callable, Iterable, Optional

EV_KEY = 0x01
EVIOCGRAB = 0x40044590                     # _IOW('E', 0x90, int)
_EVENT = struct.Struct("llHHi")           # struct input_event: timeval, type, code, value
_LONG_BITS = 8 * struct.calcsize("l")

# Some USB ids of readers that call themselves "Keyboard" (vendor:product, lowercase hex).
KNOWN_IDS = {
    "ffff:0035",   # Sycreader "SYC ID&IC USB Reader" (the common 125 kHz EM4100 desk reader)
    "08ff:0009",   # AuthenTec / "IC Reader"
    "0c27:3bfa",   # RFIDeas pcProx
    "34d3:0001",   # "USB RMD 6300" (125 kHz, a keyboard + a second HID interface)
}
NAME_RE = re.compile(r"rfid|reader|125\s*khz|13\.56\s*mhz|mifare|\bnfc\b|id\s*&\s*ic|em4100|\bproxim", re.I)

KEY_ENTER, KEY_KPENTER, KEY_LEFTSHIFT, KEY_RIGHTSHIFT = 28, 96, 42, 54
_CHARS = {2: "1", 3: "2", 4: "3", 5: "4", 6: "5", 7: "6", 8: "7", 9: "8", 10: "9", 11: "0",
          71: "7", 72: "8", 73: "9", 75: "4", 76: "5", 77: "6", 79: "1", 80: "2", 81: "3", 82: "0",
          12: "-", 74: "-", 52: ".", 83: ".", 51: ","}
# keys an ordinary keyboard may use as the player's buttons (keyboard_buttons in config.json)
KEY_CODES = {"KEY_LEFT": 105, "KEY_RIGHT": 106, "KEY_UP": 103, "KEY_DOWN": 108, "KEY_SPACE": 57,
             **{f"KEY_F{i}": 58 + i for i in range(1, 11)}, "KEY_F11": 87, "KEY_F12": 88}
for _code, _ch in zip([16, 17, 18, 19, 20, 21, 22, 23, 24, 25, 30, 31, 32, 33, 34, 35, 36, 37, 38,
                       44, 45, 46, 47, 48, 49, 50], "qwertyuiopasdfghjklzxcvbnm"):
    _CHARS[_code] = _ch
    KEY_CODES[f"KEY_{_ch.upper()}"] = _code


def _bits(text: str) -> int:
    """A sysfs capability bitmap ('120013 fffffefffff' : words of a long, highest first) as one int."""
    val = 0
    for w in text.split():
        val = (val << _LONG_BITS) | int(w, 16)
    return val


def _has(bits: int, code: int) -> bool:
    return bool(bits >> code & 1)


class Device:
    def __init__(self, path: str, info: dict):
        self.path = path
        self.info = info
        self.fd: Optional[int] = None
        self.grabbed = False
        self.buf = ""
        self.last_t = 0.0
        self.max_gap = 0.0
        self.shift = False

    @property
    def ident(self) -> str:
        return f"{self.info['id']} {self.info['name']}"


class TagReaders:
    def __init__(self, on_tag: Callable[[str, dict], None], log: Callable[[str], None] = print,
                 state_file: Optional[Path] = None, min_len: int = 4, max_len: int = 40,
                 max_gap_s: float = 0.035, repeat_s: float = 1.5, input_dir: str = "/dev/input",
                 sys_dir: str = "/sys/class/input",
                 on_key: Optional[Callable[[int, bool], None]] = None, button_keys: Iterable[int] = ()):
        self.on_tag = on_tag
        # an ordinary keyboard's button keys (never a reader's): on_key(code, down)
        self.on_key, self.button_keys = on_key, set(button_keys)
        self.log = log
        self.state_file = state_file
        self.min_len, self.max_len = min_len, max_len
        self.max_gap_s, self.repeat_s = max_gap_s, repeat_s
        self.input_dir, self.sys_dir = input_dir, sys_dir
        self.devs: dict[str, Device] = {}
        self.learned: set[str] = self._load_learned()
        self._denied: set[str] = set()
        self._last: tuple[str, float] = ("", 0.0)
        self._stop = threading.Event()

    # ── devices ──────────────────────────────────────────────────────────────
    def _load_learned(self) -> set[str]:
        try:
            return set(json.loads(self.state_file.read_text())["readers"]) if self.state_file else set()
        except Exception:
            return set()

    def _save_learned(self) -> None:
        if not self.state_file:
            return
        try:
            self.state_file.parent.mkdir(parents=True, exist_ok=True)
            tmp = self.state_file.with_suffix(".tmp")
            tmp.write_text(json.dumps({"readers": sorted(self.learned)}, indent=1))
            tmp.replace(self.state_file)
        except Exception as e:
            self.log(f"TAG reader list not saved: {e!r}")

    def _info(self, ev: str) -> Optional[dict]:
        """Name, USB id and keys of /dev/input/<ev>, from sysfs; None when it is no keyboard."""
        d = Path(self.sys_dir) / ev / "device"
        try:
            keys = _bits((d / "capabilities" / "key").read_text())
            name = (d / "name").read_text().strip()
            vid = (d / "id" / "vendor").read_text().strip().lower()
            pid = (d / "id" / "product").read_text().strip().lower()
            phys = (d / "phys").read_text().strip() if (d / "phys").exists() else ""
        except OSError:
            return None
        digits = all(_has(keys, c) for c in range(2, 12)) or all(_has(keys, c) for c in (79, 80, 81, 82))
        if not (digits and (_has(keys, KEY_ENTER) or _has(keys, KEY_KPENTER))):
            return None
        return {"name": name, "id": f"{vid}:{pid}", "phys": phys, "event": ev}

    def is_reader(self, info: dict) -> bool:
        return (info["id"] in KNOWN_IDS or bool(NAME_RE.search(info["name"]))
                or f"{info['id']} {info['name']}" in self.learned)

    def rescan(self) -> None:
        try:
            names = sorted(n for n in os.listdir(self.input_dir) if n.startswith("event"))
        except OSError:
            names = []
        for gone in set(self.devs) - {os.path.join(self.input_dir, n) for n in names}:
            self._close(self.devs.pop(gone))
        for n in names:
            path = os.path.join(self.input_dir, n)
            if path in self.devs:
                continue
            info = self._info(n)
            if info is None:
                continue
            try:
                fd = os.open(path, os.O_RDONLY | os.O_NONBLOCK)
            except OSError as e:
                if path not in self._denied:
                    self._denied.add(path)
                    hint = " (add the user to the 'input' group, then log in again)" if e.errno == errno.EACCES else ""
                    self.log(f"TAG cannot read {path} '{info['name']}': {e.strerror}{hint}")
                continue
            self._denied.discard(path)
            dev = Device(path, info)
            dev.fd = fd
            self.devs[path] = dev
            if self.is_reader(info):
                self._grab(dev)
            self.log(f"TAG {'reader' if dev.grabbed else 'keyboard (listening)'}: {path} '{info['name']}' "
                     f"{info['id']} {info['phys']}")

    def _grab(self, dev: Device) -> None:
        try:
            fcntl.ioctl(dev.fd, EVIOCGRAB, 1)
            dev.grabbed = True
        except OSError as e:
            self.log(f"TAG could not take {dev.path} from the desktop: {e!r}")

    def _close(self, dev: Device) -> None:
        if dev.fd is not None:
            try:
                os.close(dev.fd)
            except OSError:
                pass
            dev.fd = None
        self.log(f"TAG gone: {dev.path} '{dev.info['name']}'")

    def readers(self) -> list[dict]:
        """The devices now open, for a status page."""
        return [dict(d.info, reader=d.grabbed or self.is_reader(d.info)) for d in self.devs.values()]

    # ── keys ─────────────────────────────────────────────────────────────────
    def feed(self, dev: Device, t: float, code: int, value: int) -> None:
        """One key event (value 1 down, 0 up, 2 repeat) of a device."""
        if code in self.button_keys and not dev.grabbed and self.on_key is not None:
            if value in (0, 1):                         # a button key: down/up (holds count)
                try:
                    self.on_key(code, value == 1)
                except Exception as e:
                    self.log(f"TAG key handler failed: {e!r}")
            dev.buf = ""
            return
        if code in (KEY_LEFTSHIFT, KEY_RIGHTSHIFT):
            dev.shift = value != 0
            return
        if value != 1:                                  # only presses; repeats are a held key
            return
        if dev.buf and t - dev.last_t > 0.5:            # a pause: what came before was no tag
            dev.buf = ""
        if code in (KEY_ENTER, KEY_KPENTER):
            tag, gap = dev.buf, dev.max_gap
            dev.buf, dev.max_gap = "", 0.0
            if self.min_len <= len(tag) <= self.max_len and (dev.grabbed or gap <= self.max_gap_s):
                if not dev.grabbed:
                    self.log(f"TAG {dev.path} '{dev.info['name']}' typed a tag: it is a reader from now on")
                    self.learned.add(dev.ident)
                    self._save_learned()
                    self._grab(dev)
                self._emit(tag, dev)
            return
        ch = _CHARS.get(code)
        if ch is None:
            dev.buf = ""                                # another key: no tag
            return
        if dev.buf:
            dev.max_gap = max(dev.max_gap, t - dev.last_t)
        dev.last_t = t
        dev.buf = (dev.buf + (ch.upper() if dev.shift else ch))[-self.max_len - 1:]

    def _emit(self, tag: str, dev: Device) -> None:
        now = time.monotonic()
        if tag == self._last[0] and now - self._last[1] < self.repeat_s:
            self._last = (tag, now)                     # the same card still on the reader: it
            return                                      # counts again only once it was taken away
        self._last = (tag, now)
        try:
            self.on_tag(tag, dict(dev.info))
        except Exception as e:
            self.log(f"TAG handler failed: {e!r}")

    # ── loop ─────────────────────────────────────────────────────────────────
    def run(self, rescan_s: float = 2.0) -> None:
        next_scan = 0.0
        while not self._stop.is_set():
            if time.monotonic() >= next_scan:
                self.rescan()
                next_scan = time.monotonic() + rescan_s
            fds = {d.fd: d for d in self.devs.values() if d.fd is not None}
            if not fds:
                self._stop.wait(rescan_s)
                continue
            try:
                ready, _, _ = select.select(list(fds), [], [], 0.5)
            except (OSError, ValueError):
                ready = []
            for fd in ready:
                dev = fds[fd]
                try:
                    data = os.read(fd, _EVENT.size * 64)
                except BlockingIOError:
                    continue
                except OSError:                         # unplugged
                    self.devs.pop(dev.path, None)
                    self._close(dev)
                    continue
                for off in range(0, len(data) - _EVENT.size + 1, _EVENT.size):
                    sec, usec, typ, code, value = _EVENT.unpack_from(data, off)
                    if typ == EV_KEY:
                        self.feed(dev, sec + usec / 1e6, code, value)

    def start(self) -> "TagReaders":
        threading.Thread(target=self.run, name="tagreaders", daemon=True).start()
        return self

    def stop(self) -> None:
        self._stop.set()
