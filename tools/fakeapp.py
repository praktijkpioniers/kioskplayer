#!/usr/bin/env python3
"""A misbehaving app for tools/test_appmode.py: speaks appmode.py's protocol, or deliberately doesn't.
    fakeapp.py <mode>
modes: good (hello, alive, echoes buttons as results, done after a "right" press), exit (dies at
once), silent (never says hello), hang (hello, then SIGSTOPs itself), stubborn (ignores stop and
SIGTERM), family (starts a grandchild and keeps beating), badtoken (a wrong hello), beat (hello and
heartbeats until stopped, obeys stop)."""
import json
import os
import signal
import socket
import subprocess
import sys
import time

mode = sys.argv[1]
if mode == "exit":
    sys.exit(3)
port, token = int(os.environ.get("KIOSK_APP_PORT", "0")), os.environ.get("KIOSK_APP_TOKEN", "")
if mode == "silent":
    time.sleep(60)
    sys.exit(0)
s = socket.create_connection(("127.0.0.1", port))
s.settimeout(0.2)


def send(o):
    s.sendall((json.dumps(o) + "\n").encode())


send({"type": "hello", "token": "wrong" if mode == "badtoken" else token})
if mode == "hang":
    send({"type": "alive"})
    os.kill(os.getpid(), signal.SIGSTOP)
if mode == "stubborn":
    signal.signal(signal.SIGTERM, signal.SIG_IGN)
if mode == "family":
    subprocess.Popen([sys.executable, "-c", "import time; time.sleep(120)"])
buf = b""
while True:
    send({"type": "alive"})
    try:
        chunk = s.recv(4096)
        if not chunk:
            sys.exit(0)                              # the player's gone: quit (the contract)
        buf += chunk
    except socket.timeout:
        pass
    while b"\n" in buf:
        line, buf = buf.split(b"\n", 1)
        m = json.loads(line)
        if m["type"] == "stop" and mode != "stubborn":
            sys.exit(0)
        if m["type"] == "button" and mode == "good":
            send({"type": "active"})
            send({"type": "result", "side": m["side"], "down": m["down"]})
            if m["side"] == "right" and not m["down"]:
                send({"type": "done"})
    time.sleep(0.1)
