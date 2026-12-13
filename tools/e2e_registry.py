#!/usr/bin/env python3
# Tags paired at the language phone, looked up in the tag registry (track; here the phone project's
# fake_track.py, the executable spec of the contract). Needs mpv and a Dubaai kiosk export:
#     python3 tools/e2e_registry.py <repo dir> <media dir with one .mkv + .languages.json> <fake_track.py>
import hashlib, hmac, json, os, queue, subprocess, sys, tempfile, time, urllib.request
from pathlib import Path
repo, S, fake = Path(sys.argv[1]), Path(sys.argv[2]), sys.argv[3]
sys.path.insert(0, str(repo))
import kioskplayer as kp

# the registry, with two visitors' pairings sent the way the phone sends them (signed)
keyf = Path(tempfile.mkdtemp()) / "phone-1.key"; keyf.write_bytes(b"test-key")
port = 18791
track = subprocess.Popen([sys.executable, fake, "--listen", f"127.0.0.1:{port}", "--key", f"phone-1={keyf}"],
                         stderr=subprocess.DEVNULL)
time.sleep(0.8)
seq = [0]
def pair(tag, lang, fallback=None):
    seq[0] += 1
    m = {"v": 1, "node": "phone-1", "seq": seq[0], "ts": int(time.time()), "at": int(time.time()),
         "tag": tag, "lang": lang, "cc": "", "src": "phone"}
    if fallback:
        m["fallback"] = fallback
    raw = json.dumps(m).encode()
    rq = urllib.request.Request(f"http://127.0.0.1:{port}/api/tags/pair", data=raw, headers={
        "Content-Type": "application/json", "X-Key-Id": "phone-1",
        "X-Sig": hmac.new(b"test-key", raw, hashlib.sha256).hexdigest()})
    return urllib.request.urlopen(rq, timeout=3).status
pair("0007489091", "de")                 # German
pair("0008215582", "is", "da")           # Icelandic: no exhibit has it, second language Danish

name = next(S.glob("*.mkv")).name
sock = str(S / "sock")
mpv = subprocess.Popen(["mpv", "--no-config", "--vo=null", "--ao=null", "--idle=yes", f"--input-ipc-server={sock}"],
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
while not os.path.exists(sock): time.sleep(0.05)
ipc = kp.MpvIpc(sock); ipc.connect()
logs = []; kp.log = logs.append
class R: pass
app = object.__new__(kp.App); app.renderer = R(); app.renderer.ipc = ipc
app.state = "PLAYING"; app.room = None; app.room_bus = None
app.cfg = {"play_mode": "VIDEO", "rfid_mode": "switch", "tag_registry_url": f"http://127.0.0.1:{port}/api/tags"}
app.subtitle_scope = "screen"; app.subtitle_remember_s = 1200; app.room_lang_remember_s = 1200
app.subtitle_lang_prefer = ["nl", "en"]; app.subtitles_with_audio_lang = False; app.subtitle_default_on = False
app.default_lang = "nl"; app.lang_full_s = 300; app._restarted_t = 0.0
app._lang_choice = "off"; app._subtitle_pref_set_t = None; app._subtitle_changed_t = None
app.rfid_tags = app._load_rfid_tags({"rfid_tags": {"0001112223": "ru"}})
app.rfid_state_dir = Path(tempfile.mkdtemp()); app._tag_q = queue.Queue()
app.video_dir = S; app.videos = app._scan_videos(); app.active_video = 0
ipc.command("loadfile", str(S / name)); time.sleep(1.5); app._apply_preferred_subtitle_now()

def scan(tag):
    """A wedge reader typed tag: the main loop's path (queue -> _handle_tag, maybe twice via the registry)."""
    app._tag_q.put((tag, {"name": "test reader", "id": "ffff:0035"}))
    end = time.time() + 3
    while time.time() < end:
        try:
            item = app._tag_q.get(timeout=0.1)
        except queue.Empty:
            continue
        t0 = time.time(); app._handle_tag(*item); slow.append(time.time() - t0)
    time.sleep(0.4)
slow = []
def audio():
    tl = ipc.get_property("track-list")
    a = next(t for t in tl if t["type"] == "audio" and t.get("selected"))
    return kp.mlang.norm_lang(a.get("lang")), a["id"]
fails = 0
def expect(what, got, want):
    global fails
    ok = got == want; fails += not ok
    print(("ok  " if ok else "FAIL"), what, got, "" if ok else f"want {want}")

idx = kp.mlang.track_index(S / name)
scan("0007489091"); expect("phone-paired tag -> German", (app._lang_choice, audio()[1]), ("de", idx["de"][0]))
scan("0008215582"); expect("Icelandic, video lacks it -> second language Danish", (app._lang_choice, audio()[1]), ("da", idx["da"][0]))
scan("0001112223"); expect("track doesn't know it (404): local rfid_tags", (app._lang_choice, audio()[1]), ("ru", idx["ru"][0]))
scan("0000000999"); expect("unknown tag: nothing changes", app._lang_choice, "ru")
expect("unknown tag logged", any("0000000999" in l and "not coupled" in l for l in logs), True)
app.cfg["tag_registry_url"] = "http://127.0.0.1:1/api/tags"      # registry down
scan("0007489091")
expect("registry down: no change", app._lang_choice, "ru")
expect("main loop never waits on the registry", max(slow) < 1.0, True)
ipc.command("quit"); mpv.wait(5); track.terminate()
print("ALL OK" if not fails else f"{fails} FAILED"); sys.exit(1 if fails else 0)
