"""Other apps on the kiosk screen, supervised so the screen always works.

An app is a catalogue entry (games/catalog.json) with an "app" block:

    {"name": "lovetest", "title": "LOVE TEST", "kind": "app",
     "app": {"cmd": ["love", "{dir}/apps/lovetest"], "protocol": "kiosk", "max_s": 1800}}

It is optional, like the chess engine: an app is only offered when its program (cmd[0], or "needs")
is installed. A player without it behaves exactly as before.

The handover rules (games/README.md "Apps"):
- mpv never leaves: it stays full-screen underneath (paused, the idle backdrop), so the moment the
  app's window is gone there is a working screen.
- The player keeps everything it owns (tag readers, buttons, schedules, the admin tag); the app
  gets its input over a local socket, and only that.
- The player supervises: the app runs in its own process group; it is stopped (stop message,
  SIGTERM to the group, SIGKILL) when it exits, fails to say hello in time, misses its heartbeat,
  runs past max_s, or the player leaves the app (a tag, both buttons held, nobody playing).
- If the player itself dies, the app dies with it (parent-death signal, and the app quits when its
  socket closes), and a restarted player kills whatever its pidfile names first.

The protocol ("kiosk"): the player listens on 127.0.0.1, port and token in the environment
(KIOSK_APP_PORT, KIOSK_APP_TOKEN). JSON, one object a line.
    app -> player:  {"type": "hello", "token": "..."}   first, within hello_s
                    {"type": "alive"}                    at least every heartbeat_s (1 s is good)
                    {"type": "active"}                   someone is using it (resets the idle timeout)
                    {"type": "result", ...}              anything worth logging (a score, a step)
                    {"type": "done"}                     finished: back to the film
    player -> app:  {"type": "button", "side": "left"|"right", "down": true|false}
                    {"type": "stop"}                     quit now (you get a moment, then a SIGTERM)
Protocol "none": an app that can't speak it (a third-party program). Only the process is watched,
with max_s; buttons don't reach it; the admin tag / both buttons held / the idle timeout end it.
"""
from __future__ import annotations

import ctypes
import json
import os
import secrets
import shutil
import signal
import socket
import subprocess
import tempfile
import threading
import time
from pathlib import Path
from typing import Any, Callable, Optional

PIDFILE = Path(tempfile.gettempdir()) / "kioskplayer-app.pid"
HELLO_S = 10.0          # from start to its hello (a Pi 4 starting LÖVE: ~1-2 s)
HEARTBEAT_S = 3.0       # the longest silence allowed after the hello
MAX_S = 1800.0          # no app stays longer than this, whatever it says
STOP_GRACE_S = 0.8      # after the stop message, before SIGTERM
TERM_GRACE_S = 1.5      # after SIGTERM, before SIGKILL

_PR_SET_PDEATHSIG = 1


def _die_with_parent() -> None:
    """In the child, before exec: the kernel sends it SIGKILL when the player dies."""
    try:
        ctypes.CDLL("libc.so.6", use_errno=True).prctl(_PR_SET_PDEATHSIG, signal.SIGKILL)
    except Exception:
        pass


def program(spec: dict[str, Any]) -> Optional[str]:
    """The app's program, if installed (needs, else cmd[0])."""
    cmd = spec.get("cmd") or []
    name = str(spec.get("needs") or (cmd[0] if cmd else ""))
    if not name:
        return None
    return name if os.path.isabs(name) and os.access(name, os.X_OK) else shutil.which(name)


def kill_leftover(log: Callable[[str], None] = print) -> None:
    """A player starting up: an app left from a player that died is killed (its process group)."""
    try:
        pgid = int(PIDFILE.read_text().strip())
    except (OSError, ValueError):
        return
    try:
        os.killpg(pgid, signal.SIGKILL)
        log(f"APP killed a leftover app (process group {pgid})")
    except ProcessLookupError:
        pass
    except OSError as ex:
        log(f"APP leftover {pgid} not killed: {ex!r}")
    try:
        PIDFILE.unlink()
    except OSError:
        pass


class AppRunner:
    def __init__(self, name: str, spec: dict[str, Any], base: Path, log: Callable[[str], None] = print):
        self.name, self.spec, self.base, self.log = name, spec, base, log
        self.protocol = str(spec.get("protocol") or "kiosk")
        self.hello_s = float(spec.get("hello_s", HELLO_S))
        self.heartbeat_s = float(spec.get("heartbeat_s", HEARTBEAT_S))
        self.max_s = min(float(spec.get("max_s", MAX_S)), MAX_S)
        self.proc: Optional[subprocess.Popen] = None
        self.srv: Optional[socket.socket] = None
        self.conn: Optional[socket.socket] = None
        self.buf = b""
        self.token = secrets.token_hex(16)
        self.started = 0.0
        self.hello_t: Optional[float] = None
        self.alive_t = 0.0
        self.active_t = 0.0                     # its last "active" (the caller reads it)
        self.done = False
        self.results: list[dict[str, Any]] = []

    # ── starting ──
    def start(self) -> bool:
        cmd = [str(c).replace("{dir}", str(self.base)) for c in (self.spec.get("cmd") or [])]
        if not cmd or not program(self.spec):
            self.log(f"APP {self.name}: not installed ({cmd[:1]})")
            return False
        env = dict(os.environ)
        if self.protocol == "kiosk":
            self.srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
            self.srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
            self.srv.bind(("127.0.0.1", 0))
            self.srv.listen(1)
            self.srv.setblocking(False)
            env["KIOSK_APP_PORT"] = str(self.srv.getsockname()[1])
            env["KIOSK_APP_TOKEN"] = self.token
        # the kernel's parent-death signal follows the THREAD that starts the app: from a short-lived
        # thread the app would be killed at once. The player starts games on its main loop.
        main = threading.current_thread() is threading.main_thread()
        if not main:
            self.log(f"APP {self.name}: started off the main thread, no parent-death signal")
        logf = open(Path(tempfile.gettempdir()) / f"kioskplayer-app-{self.name}.log", "ab")
        try:
            self.proc = subprocess.Popen(cmd, cwd=str(self.base), env=env, stdin=subprocess.DEVNULL,
                                         stdout=logf, stderr=subprocess.STDOUT, start_new_session=True,
                                         preexec_fn=_die_with_parent if main else None)
        except OSError as ex:
            self.log(f"APP {self.name} not started: {ex!r}")
            self._close()
            return False
        finally:
            logf.close()
        try:
            PIDFILE.write_text(str(self.proc.pid))           # its own session: pgid = pid
        except OSError:
            pass
        self.started = self.alive_t = self.active_t = time.time()
        self.log(f"APP {self.name} started (pid {self.proc.pid}, protocol {self.protocol})")
        return True

    # ── talking ──
    def send(self, obj: dict[str, Any]) -> None:
        if not self.conn:
            return
        try:
            self.conn.sendall((json.dumps(obj) + "\n").encode())
        except OSError:
            self.conn = None                    # poll() notices the app is gone or deaf

    def button(self, side: str, down: bool) -> None:
        self.send({"type": "button", "side": side, "down": bool(down)})

    def _read(self, now: float) -> None:
        if self.srv and not self.conn:
            try:
                c, _ = self.srv.accept()
                c.setblocking(False)
                self.conn = c
            except BlockingIOError:
                return
            except OSError:
                return
        if not self.conn:
            return
        while True:
            try:
                chunk = self.conn.recv(4096)
            except BlockingIOError:
                break
            except OSError:
                chunk = b""
            if not chunk:                        # closed by the app
                self.conn = None
                break
            self.buf += chunk
            if len(self.buf) > 65536:            # a runaway app: stop listening to it
                self.buf = b""
        while b"\n" in self.buf:
            line, self.buf = self.buf.split(b"\n", 1)
            try:
                m = json.loads(line.decode("utf-8", "replace"))
            except ValueError:
                continue
            if not isinstance(m, dict):
                continue
            kind = m.get("type")
            if self.hello_t is None:
                if kind == "hello" and m.get("token") == self.token:
                    self.hello_t = self.alive_t = now
                    self.log(f"APP {self.name}: hello after {now - self.started:.1f} s")
                continue                        # nothing counts before a good hello
            self.alive_t = now
            if kind == "active":
                self.active_t = now
            elif kind == "result":
                self.results.append(m)
                self.log(f"APP {self.name}: result {json.dumps(m)[:200]}")
            elif kind == "done":
                self.done = True

    # ── watching ──
    def poll(self, now: Optional[float] = None) -> Optional[str]:
        """None while all is well; else why the app has to go: "done", "exit", "no-hello",
        "no-heartbeat", "max-time"."""
        now = time.time() if now is None else now
        if not self.proc:
            return "exit"
        if self.protocol == "kiosk":
            self._read(now)
        if self.done:
            return "done"
        if self.proc.poll() is not None:
            return "exit"
        if now - self.started > self.max_s:
            return "max-time"
        if self.protocol == "kiosk":
            if self.hello_t is None:
                if now - self.started > self.hello_s:
                    return "no-hello"
            elif now - self.alive_t > self.heartbeat_s:
                return "no-heartbeat"
        return None

    # ── stopping ──
    def stop(self, reason: str = "") -> None:
        """Ask it to stop, then make sure: SIGTERM to its process group, then SIGKILL. In the
        background, so the player goes on at once (the film is already underneath)."""
        proc = self.proc
        if not proc:
            self._close()
            return
        self.send({"type": "stop"})
        self.log(f"APP {self.name} stopping ({reason or 'asked'})")
        name, log = self.name, self.log

        def finish() -> None:
            pgid = proc.pid
            for sig, wait in ((None, STOP_GRACE_S), (signal.SIGTERM, TERM_GRACE_S), (signal.SIGKILL, 2.0)):
                if sig is not None:
                    try:
                        os.killpg(pgid, sig)
                    except ProcessLookupError:
                        pass
                    except OSError as ex:
                        log(f"APP {name}: {sig.name} failed: {ex!r}")
                try:
                    proc.wait(timeout=wait)
                    if sig is None:
                        break                  # it went by itself
                except subprocess.TimeoutExpired:
                    continue
            try:                               # and whatever it started in its group
                os.killpg(pgid, signal.SIGKILL)
            except (ProcessLookupError, OSError):
                pass
            log(f"APP {name} gone (exit {proc.returncode})")
            try:
                if PIDFILE.read_text().strip() == str(pgid):
                    PIDFILE.unlink()
            except OSError:
                pass

        threading.Thread(target=finish, name=f"app-stop-{name}", daemon=True).start()
        self.proc = None
        self._close()

    def _close(self) -> None:
        for s in (self.conn, self.srv):
            if s:
                try:
                    s.close()
                except OSError:
                    pass
        self.conn = self.srv = None
