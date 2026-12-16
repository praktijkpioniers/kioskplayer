#!/usr/bin/env python3
"""tagmqtt.lookup against a fake broker, and kioskplayer's order: broker first, then track.

    python3 tools/test_tagmqtt.py
"""
import http.server
import json
import queue
import socket
import struct
import sys
import tempfile
import threading
import time
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import tagmqtt  # noqa: E402

fails = 0


def check(what, got, want):
    global fails
    ok = got == want
    fails += not ok
    print(("ok   " if ok else "FAIL ") + what + ("" if ok else f"  got {got!r} want {want!r}"))


RETAINED = {}          # topic -> payload bytes (as the broker holds them)
SEEN = []              # client ids that connected


def _read(c, n):
    b = b""
    while len(b) < n:
        x = c.recv(n - len(b))
        if not x:
            raise OSError("closed")
        b += x
    return b


def _packet(c):
    h = _read(c, 1)[0]
    n, mul = 0, 1
    while True:
        b = _read(c, 1)[0]
        n += (b & 127) * mul
        mul *= 128
        if not b & 128:
            break
    return h, _read(c, n) if n else b""


def client(c):
    try:
        h, body = _packet(c)
        assert h >> 4 == 1 and body[2:6] == b"MQTT"
        SEEN.append(body)
        c.sendall(bytes([0x20, 2, 0, 0]))
        h, body = _packet(c)
        assert h == 0x82
        pid = body[:2]
        tl = struct.unpack("!H", body[2:4])[0]
        topic = body[4:4 + tl]
        c.sendall(bytes([0x90, 3]) + pid + bytes([0]))
        p = RETAINED.get(topic.decode())
        if p:
            v = struct.pack("!H", len(topic)) + topic + p
            c.sendall(bytes([0x31]) + tagmqtt._len(len(v)) + v)
        _packet(c)                                  # DISCONNECT
    except (OSError, AssertionError):
        pass
    finally:
        c.close()


srv = socket.socket()
srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
srv.bind(("127.0.0.1", 0))
srv.listen(8)
PORT = srv.getsockname()[1]
threading.Thread(target=lambda: [threading.Thread(target=client, args=(srv.accept()[0],), daemon=True).start()
                                 for _ in iter(int, 1)], daemon=True).start()

RETAINED["wlm/tags/0007489091"] = json.dumps({"lang": "de", "cc": "49", "node": "phone-23"}).encode()
RETAINED["wlm/tags/0000000002"] = b"not json"
RETAINED["wlm/tags/0000000003"] = json.dumps({"cc": "31"}).encode()
check("a retained pairing", (tagmqtt.lookup("127.0.0.1", PORT, "0007489091") or {}).get("lang"), "de")
t = time.monotonic()
check("not paired: None", tagmqtt.lookup("127.0.0.1", PORT, "0000000001"), None)
check("  and quick (no full timeout)", time.monotonic() - t < 0.5, True)
check("a broken message: None", tagmqtt.lookup("127.0.0.1", PORT, "0000000002"), None)
check("no lang: None", tagmqtt.lookup("127.0.0.1", PORT, "0000000003"), None)
dead = socket.socket(); dead.bind(("127.0.0.1", 0)); dport = dead.getsockname()[1]; dead.close()
t = time.monotonic()
check("no broker: None", tagmqtt.lookup("127.0.0.1", dport, "0007489091", 0.5), None)
check("  within the timeout", time.monotonic() - t < 0.7, True)

# kioskplayer: broker first, then track; staff actions never from the broker
import kioskplayer as kp  # noqa: E402
kp.CONFIG_PATH = Path(tempfile.mkdtemp()) / "config.json"


class Track(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        tag = self.path.rsplit("/", 1)[-1]
        if tag == "0000000077":
            body = json.dumps({"lang": "fr", "action": ""}).encode()
            self.send_response(200); self.end_headers(); self.wfile.write(body)
        else:
            self.send_response(404); self.end_headers()

    def log_message(self, *a):
        pass


hs = http.server.HTTPServer(("127.0.0.1", 0), Track)
threading.Thread(target=hs.serve_forever, daemon=True).start()


def app(cfg):
    a = object.__new__(kp.App)
    a.cfg = dict(kp.DEFAULT_CONFIG, **cfg)
    a._tag_q = queue.Queue()
    return a


def ask(a, tag):
    a._registry_lookup(tag, {"reader": "x"})
    return a._tag_q.get_nowait()[1]["_registry"]


both = {"tag_mqtt_host": "127.0.0.1", "tag_mqtt_port": PORT,
        "tag_registry_url": f"http://127.0.0.1:{hs.server_address[1]}/api/tags"}
RETAINED["wlm/tags/0000000077"] = json.dumps({"lang": "nl", "action": "admin:toggle"}).encode()
r = ask(app(both), "0000000077")
check("the broker wins over track", (r["lang"], r["status"], r.get("source")), ("nl", "ok", "mqtt"))
check("no staff action from the broker", "action" in r, False)
del RETAINED["wlm/tags/0000000077"]
r = ask(app(both), "0000000077")
check("the broker doesn't know it: track", (r["lang"], r["status"], r.get("source")), ("fr", "ok", None))
r = ask(app(dict(both, tag_mqtt_port=dport)), "0000000077")
check("the broker is down: track", (r["lang"], r["status"]), ("fr", "ok"))
r = ask(app({"tag_mqtt_host": "127.0.0.1", "tag_mqtt_port": PORT}), "0000000099")
check("broker only, unknown tag", (r["lang"], r["status"]), ("", "unknown"))
check("registry on with only a broker", app({"tag_mqtt_host": "x"})._registry_on(), True)
check("registry off with neither", app({})._registry_on(), False)

print("ALL OK" if not fails else f"{fails} FAILED"); sys.exit(1 if fails else 0)
