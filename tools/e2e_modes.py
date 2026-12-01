#!/usr/bin/env python3
# Language/RFID test against a real mpv (no display needed; needs mpv + ffmpeg, e.g. on borg):
#     python3 tools/e2e_modes.py <repo dir> <empty temp dir>
import sys, time, subprocess, os
from pathlib import Path
repo, S = Path(sys.argv[1]), Path(sys.argv[2])
sys.path.insert(0, str(repo))
import kioskplayer as kp
F = ["ffmpeg", "-loglevel", "error", "-y"]
subprocess.run(F + ["-f", "lavfi", "-i", "testsrc=d=120:s=160x120:r=10", "-f", "lavfi", "-i", "sine=f=440:d=120",
                "-f", "lavfi", "-i", "sine=f=660:d=120", "-map", "0:v", "-map", "1:a", "-map", "2:a",
                "-c:v", "libx264", "-preset", "ultrafast", "-c:a", "aac",
                "-metadata:s:a:0", "language=nld", "-metadata:s:a:1", "language=deu", "-shortest", "v.mkv"], check=True, cwd=S)
sock = str(S / "sock")
mpv = subprocess.Popen(["mpv", "--no-config", "--vo=null", "--ao=null", "--idle=yes", f"--input-ipc-server={sock}"],
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
while not os.path.exists(sock): time.sleep(0.05)
ipc = kp.MpvIpc(sock); ipc.connect()
kp.log = lambda m: None
class R: pass
app = object.__new__(kp.App)
app.renderer = R(); app.renderer.ipc = ipc
app.room = None; app.room_bus = None; app.subtitle_scope = "screen"
app.subtitle_remember_s = 600; app.room_lang_remember_s = 600; app.subtitle_lang_prefer = ["nl", "de"]
app.default_lang = "nl"; app.lang_full_s = 300; app._restarted_t = 0.0; app.subtitle_default_on = False
app.subtitles_with_audio_lang = False; app._subtitle_changed_t = None; app.video_dir = S; app.active_video = 0
app.loop_mode = "OFF"; app.videos = app._scan_videos()
calls = []
app.enter_playing = lambda: calls.append("play")
app._wake_display = lambda: calls.append("wake")
app._now = time.time
fails = 0
def expect(what, got, want):
    global fails
    ok = got == want; fails += not ok
    print(("ok  " if ok else "FAIL"), what, got, "" if ok else f"want {want}")
def setup(mode, at, state="PLAYING"):
    app.cfg = {"play_mode": "VIDEO", "rfid_mode": mode, "rfid_smart_restart_s": 30}
    app.state = state; app._lang_choice = "off"; app._subtitle_pref_set_t = None; calls.clear(); app._restarted_t = 0.0
    ipc.command("loadfile", str(S / "v.mkv")); time.sleep(0.8)
    ipc.command("seek", at, "absolute"); time.sleep(0.4)
def pos(): time.sleep(0.4); return round(ipc.get_property("time-pos"))
def aid(): return next(t.get("lang") for t in ipc.get_property("track-list") if t["type"] == "audio" and t.get("selected"))
def restarted(): return pos() < 5

setup("switch", 60); app._tag_action("de"); expect("switch new lang: keeps place", (restarted(), aid()), (False, "deu"))
app._tag_action("de"); expect("switch same again: nothing", restarted(), False)
setup("restart", 60); app._tag_action("de"); expect("restart: from the top", (restarted(), aid()), (True, "deu"))
setup("hybrid", 60); app._tag_action("de"); expect("hybrid first: keeps place", (restarted(), aid()), (False, "deu"))
app._tag_action("de"); expect("hybrid again: from the top", (restarted(), aid()), (True, "deu"))
setup("smart", 10); app._tag_action("de"); expect("smart at 10s: from the top", (restarted(), aid()), (True, "deu"))
setup("smart", 60); app._tag_action("de"); expect("smart at 60s: keeps place", (restarted(), aid()), (False, "deu"))
app._tag_action("de"); expect("smart again: from the top", restarted(), True)
setup("switch", 0, "IDLE"); app._tag_action("de"); expect("switch idle: only choose", (calls, app._lang_choice), ([], "de"))
setup("hybrid", 0, "IDLE"); app._tag_action("de"); expect("hybrid idle: start", calls, ["play"])
setup("smart", 0, "SLEEP"); app._tag_action("de"); expect("smart asleep: wake + start", calls, ["wake", "play"])
setup("restart", 0, "MENU"); app._tag_action("de"); expect("menu open: no start", calls, [])
ipc.command("quit"); mpv.wait(5)
print("ALL OK" if not fails else f"{fails} FAILED")
sys.exit(1 if fails else 0)
