#!/usr/bin/env python3
# The subtitle rule (René 2026-12-02): nobody chose -> Dutch + English subtitles; a chosen language ->
# its audio and its subtitles. On a real Dubaai export, mpv needed:
#     python3 tools/e2e_subs.py <repo dir> <media dir>
import sys, time, subprocess, os
from pathlib import Path
repo, S = Path(sys.argv[1]), Path(sys.argv[2])
sys.path.insert(0, str(repo))
import kioskplayer as kp, mlang
name = next(S.glob("*.mkv")).name
sock = str(S / "sock")
mpv = subprocess.Popen(["mpv", "--no-config", "--vo=null", "--ao=null", "--idle=yes", f"--input-ipc-server={sock}"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
while not os.path.exists(sock): time.sleep(0.05)
ipc = kp.MpvIpc(sock); ipc.connect(); kp.log = lambda m: None
class R: pass
app = object.__new__(kp.App); app.renderer = R(); app.renderer.ipc = ipc
app.state = "PLAYING"; app.cfg = {"play_mode": "VIDEO", "rfid_mode": "switch", "subtitle_default_langs": ["nl", "en"]}; app.room = None; app.room_bus = None
app.subtitle_scope = "screen"; app.subtitle_remember_s = 1200; app.room_lang_remember_s = 1200
app.subtitle_lang_prefer = ["nl", "en"]; app.subtitles_with_audio_lang = True; app.subtitle_default_on = False
app.default_lang = "nl"; app.lang_full_s = 300; app._restarted_t = 0.0
app._lang_choice = "off"; app._subtitle_pref_set_t = None; app._subtitle_changed_t = None
app.video_dir = S; app.videos = app._scan_videos(); app.active_video = 0
print("videos:", [p.name for p in app.videos]); print("index:", sorted(mlang.track_index(app.videos[0]).items())[:4], "...")
ipc.command("loadfile", str(S / name)); time.sleep(1.5); app._apply_preferred_subtitle_now()
def sel():
    time.sleep(0.4); tl = ipc.get_property("track-list")
    title = lambda i: next((t.get("title") for t in tl if t["type"] == "sub" and t["id"] == i), None)
    a = next(t for t in tl if t["type"] == "audio" and t.get("selected"))
    sid, sec = ipc.get_property("sid"), ipc.get_property("secondary-sid")
    return (a.get("title"), title(sid) if isinstance(sid, int) else None, title(sec) if isinstance(sec, int) else None)
fails = 0
def expect(what, got, want):
    global fails
    ok = got == want; fails += not ok
    print(("ok  " if ok else "FAIL"), what, got, "" if ok else f"want {want}")
expect("nobody chose: Dutch audio, Dutch + English subtitles", sel(), ("Dutch (original)", "Dutch", "English"))
for lang, want in [("de", ("German", "German", None)), ("nl-x-clear", ("Dutch (re-voiced)", "Dutch", None)),
                   ("nl-be", ("Vlaams", "Vlaams", None)), ("ja", ("Japanese", "Japanese", None)),
                   ("is", ("Dutch (original)", "Dutch", "English")), ("off", ("Dutch (original)", None, None))]:
    app._tag_action(lang); expect(f"tag {lang}", sel(), want)
ipc.command("quit"); mpv.wait(5)
print("ALL OK" if not fails else f"{fails} FAILED"); sys.exit(1 if fails else 0)
