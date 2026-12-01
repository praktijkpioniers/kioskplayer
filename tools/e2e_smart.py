#!/usr/bin/env python3
# Language/RFID test against a real mpv (no display needed; needs mpv + ffmpeg, e.g. on borg):
#     python3 tools/e2e_smart.py <repo dir> <empty temp dir>
import sys, time, subprocess, os
from pathlib import Path
repo, S = Path(sys.argv[1]), Path(sys.argv[2])
sys.path.insert(0, str(repo))
import kioskplayer as kp
F = ["ffmpeg", "-loglevel", "error", "-y"]
(S / "de.srt").write_text("1\n00:00:00,000 --> 00:59:00,000\nhallo\n")
def mk(name, d):
    subprocess.run(F + ["-f", "lavfi", "-i", f"testsrc=d={d}:s=160x120:r=5"] +
                   sum([["-f", "lavfi", "-i", f"sine=f={f}:d={d}"] for f in (330, 440, 660)], []) + ["-i", "de.srt"] +
                   ["-map", "0:v", "-map", "1:a", "-map", "2:a", "-map", "3:a", "-map", "4", "-c:s", "srt", "-metadata:s:s:0", "language=deu", "-disposition:s:0", "0", "-c:v", "libx264", "-preset", "ultrafast", "-g", "5", "-c:a", "aac",
                    "-metadata:s:a:0", "language=eng", "-metadata:s:a:1", "language=nld", "-metadata:s:a:2", "language=deu",
                    "-shortest", name], check=True, cwd=S)
mk("short.mkv", 120); mk("long.mkv", 400)
sock = str(S / "sock")
mpv = subprocess.Popen(["mpv", "--no-config", "--vo=null", "--ao=null", "--idle=yes", f"--input-ipc-server={sock}"],
                       stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
while not os.path.exists(sock): time.sleep(0.05)
ipc = kp.MpvIpc(sock); ipc.connect()
logs = []; kp.log = logs.append
osd = []; real_show = ipc.show_text; ipc.show_text = lambda t, ms=2000: (osd.append(t), real_show(t, ms))
class R: pass
app = object.__new__(kp.App)
app.renderer = R(); app.renderer.ipc = ipc
app.room = None; app.room_bus = None; app.subtitle_scope = "screen"
app.subtitle_remember_s = 600; app.room_lang_remember_s = 600; app.subtitle_lang_prefer = ["nl", "en", "de"]
app.subtitles_with_audio_lang = False; app._subtitle_changed_t = None; app.video_dir = S
app.default_lang = "nl"; app.lang_full_s = 300; app._restarted_t = 0.0; app.loop_mode = "OFF"
app.videos = app._scan_videos(); app._now = time.time
app.cfg = {"play_mode": "VIDEO", "rfid_mode": "smart", "rfid_smart_restart_s": 30}
fails = 0
def expect(what, got, want):
    global fails
    ok = got == want; fails += not ok
    print(("ok  " if ok else "FAIL"), what, got, "" if ok else f"want {want}")
def load(name, at, choice=None):
    app.state = "PLAYING"; app.active_video = [p.name for p in app.videos].index(name)
    app._lang_choice = choice or "off"; app._subtitle_pref_set_t = time.time() if choice else None; app._restarted_t = 0.0
    ipc.command("loadfile", str(S / name)); time.sleep(0.8)
    app._apply_preferred_subtitle_now()            # file-loaded
    ipc.command("seek", at, "absolute+exact"); time.sleep(0.4); osd.clear(); print("      loaded", name, "pos", ipc.get_property("time-pos"), "dur", ipc.get_property("duration"))
def now():
    time.sleep(0.4)
    a = next(t.get("lang") for t in ipc.get_property("track-list") if t["type"] == "audio" and t.get("selected"))
    return (round(ipc.get_property("time-pos")) < 5, a)
def subnow():
    return next((t.get("lang") for t in ipc.get_property("track-list") if t["type"] == "sub" and t.get("selected")), None)

load("short.mkv", 0); expect("nothing chosen: Dutch audio (not the first track)", now()[1], "nld")
load("short.mkv", 5); app._tag_action("de"); expect("new lang at 5s: from the top, German", now(), (True, "deu"))
load("short.mkv", 60); app._tag_action("de"); expect("new lang at 60s: keep playing, German", now(), (False, "deu"))
expect("   hint shown", osd[-1], "Deutsch   ·   tag again: from the start")
app._tag_action("de"); expect("again: from the top", now(), (True, "deu"))
ipc.command("seek", 50, "absolute"); time.sleep(0.3)
app._tag_action("de"); expect("again within 10 s: no second restart", now()[0], False)
load("short.mkv", 100); app._tag_action("en"); expect("new lang 20 s before the end: from the top", now(), (True, "eng"))
load("short.mkv", 60, choice="nl"); app._tag_action("fr"); expect("fr not in video: no restart, audio kept", now(), (False, "nld"))
expect("   says not available", osd[-1], "Français: not available for this video")
load("long.mkv", 35); app._tag_action("de"); expect("400 s video at 35 s (<10%): from the top", now()[0], True)
load("long.mkv", 50); app._tag_action("de"); expect("400 s video at 50 s: keep playing", now()[0], False)
# choice ran out: next video in Dutch again
app._subtitle_pref_set_t = time.time() - 9999
ipc.command("loadfile", str(S / "short.mkv")); time.sleep(0.8); app._apply_preferred_subtitle_now()
expect("choice expired: next video Dutch", now()[1], "nld")
# the fade: full for 300 s, then default audio with their subtitles, then forgotten (600 s here)
def start_with_choice(age):
    app._lang_choice = "de"; app._subtitle_pref_set_t = time.time() - age
    ipc.command("loadfile", str(S / "short.mkv")); time.sleep(0.8); app._apply_preferred_subtitle_now(); time.sleep(0.3)
    return (now()[1], subnow())
expect("chosen 1 min ago: German audio, no subs", start_with_choice(60), ("deu", None))
expect("chosen 7 min ago: Dutch audio, German subs", start_with_choice(420), ("nld", "deu"))
expect("chosen 11 min ago: plain Dutch", start_with_choice(660), ("nld", None))
app._subtitle_pref_set_t = time.time() - 420; ipc.command("seek", 60, "absolute+exact"); time.sleep(0.4)
app._tag_action("de"); expect("German tag in the subs stage: German audio back, keeps playing", now(), (False, "deu"))
ipc.command("quit"); mpv.wait(5)
print("\n".join(l for l in logs if l.startswith("TAG")))
print("ALL OK" if not fails else f"{fails} FAILED")
sys.exit(1 if fails else 0)
