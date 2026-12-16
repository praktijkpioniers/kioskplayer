"""A visitor's language from the museum's MQTT broker (the .10 role, 10.0.0.10:1883).

Our phones keep each wristband's pairing as a retained message on wlm/tags/<10-digit id>, JSON
{lang, region?, cc, node, src, ts, at, fixed?}; an empty message = no pairing. This asks for that
one topic and takes the retained message: connect, subscribe, read, disconnect, all within the
timeout. No library, no lasting connection (a player reads a handful of tags an hour).

    lookup("10.0.0.10", 1883, "0007489091", 0.8) -> {"lang": "de", ...} or None
None = not paired, or the broker can't be reached; the caller falls back (track, then local).

Try it:  python3 tagmqtt.py 10.0.0.10 0007489091
"""

from __future__ import annotations

import json
import os
import socket
import struct
import time
from typing import Optional

TOPIC = "wlm/tags/"


def _len(n: int) -> bytes:
    out = bytearray()
    while True:
        b, n = n % 128, n // 128
        out.append(b | (128 if n else 0))
        if not n:
            return bytes(out)


def _str(s: str) -> bytes:
    b = s.encode("utf-8")
    return struct.pack("!H", len(b)) + b


def _packet(sock: socket.socket, deadline: float) -> Optional[tuple[int, bytes]]:
    def read(n: int) -> Optional[bytes]:
        buf = b""
        while len(buf) < n:
            left = deadline - time.monotonic()
            if left <= 0:
                return None
            sock.settimeout(left)
            try:
                chunk = sock.recv(n - len(buf))
            except socket.timeout:
                return None
            if not chunk:
                return None
            buf += chunk
        return buf
    h = read(1)
    if h is None:
        return None
    n, mul = 0, 1
    for _ in range(4):
        b = read(1)
        if b is None:
            return None
        n += (b[0] & 127) * mul
        mul *= 128
        if not b[0] & 128:
            break
    body = read(n) if n else b""
    return None if body is None else (h[0], body)


def lookup(host: str, port: int, tag_id: str, timeout_s: float = 0.8) -> Optional[dict]:
    """The retained record for this tag (a dict with a non-empty "lang"), or None."""
    deadline = time.monotonic() + float(timeout_s)
    topic = TOPIC + tag_id
    try:
        sock = socket.create_connection((host, int(port)), timeout=timeout_s)
    except OSError:
        return None
    try:
        cid = f"kioskplayer-{socket.gethostname()[:20]}-{os.getpid()}-{int(time.time() * 1000) % 100000}"
        var = _str("MQTT") + bytes([4, 2]) + struct.pack("!H", 10) + _str(cid)   # 3.1.1, clean session
        sock.sendall(bytes([0x10]) + _len(len(var)) + var)
        p = _packet(sock, deadline)
        if not p or p[0] >> 4 != 2 or len(p[1]) < 2 or p[1][1] != 0:
            return None
        sub = struct.pack("!H", 1) + _str(topic) + bytes([0])
        sock.sendall(bytes([0x82]) + _len(len(sub)) + sub)
        while True:
            p = _packet(sock, deadline)
            if p is None:
                return None
            kind = p[0] >> 4
            if kind == 9:                                    # SUBACK: the retained message is right behind it
                deadline = min(deadline, time.monotonic() + 0.15)
            elif kind == 3:                                  # PUBLISH
                tl = struct.unpack("!H", p[1][:2])[0]
                qos = (p[0] >> 1) & 3
                if p[1][2:2 + tl].decode("utf-8", "replace") != topic:
                    continue
                payload = p[1][2 + tl + (2 if qos else 0):]
                if not payload:
                    return None
                try:
                    d = json.loads(payload.decode("utf-8"))
                except ValueError:
                    return None
                return d if isinstance(d, dict) and isinstance(d.get("lang"), str) and d["lang"] else None
    except OSError:
        return None
    finally:
        try:
            sock.sendall(bytes([0xE0, 0]))
        except OSError:
            pass
        sock.close()


if __name__ == "__main__":
    import sys
    t = time.monotonic()
    r = lookup(sys.argv[1], int(sys.argv[3]) if len(sys.argv) > 3 else 1883, sys.argv[2])
    print(json.dumps(r), f"{time.monotonic() - t:.3f}s")
