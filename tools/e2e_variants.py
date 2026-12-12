#!/usr/bin/env python3
# Story variants (Dubaai: "buiten"/"binnen" de linie cuts as the last audio tracks) against a real mpv:
#     python3 tools/e2e_variants.py <repo dir> <media dir with a .mkv + .languages.json carrying "variant" entries>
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
app.state = "PLAYING"; app.cfg = {"play_mode": "VIDEO", "rfid_mode": "switch"}; app.room = None; app.room_bus = None
app.subtitle_scope = "screen"; app.subtitle_remember_s = 1200; app.room_lang_remember_s = 1200
app.subtitle_lang_prefer = ["nl", "en"]; app.subtitles_with_audio_lang = False; app.subtitle_default_on = False
app.default_lang = "nl"; app.lang_full_s = 300; app._restarted_t = 0.0
app._lang_choice = "off"; app._subtitle_pref_set_t = None; app._subtitle_changed_t = None
app.video_dir = S; app.videos = app._scan_videos(); app.active_video = 0
print("videos:", [p.name for p in app.videos]); print("index:", sorted(mlang.track_index(app.videos[0]).items())[:4], "...")
ipc.command("loadfile", str(S / name)); time.sleep(1.5); app._apply_preferred_subtitle_now()
# what is selected, by language and cut (titles differ per file: "Nederlands" in the synthetic test,
# "Dutch (original)" in Dubaai's): audio "nl", "nl buiten", "nl binnen", "en"; subtitles "nl" or None
def cut(t):
    title = (t.get("title") or "").lower()
    v = next((w for w in ("buiten", "binnen") if w in title), None)
    return mlang.lang_key(t.get("lang")) + (" " + v if v else "")
def sel():
    time.sleep(0.3); tl = ipc.get_property("track-list")
    a = next(t for t in tl if t["type"] == "audio" and t.get("selected"))
    s = next((t for t in tl if t["type"] == "sub" and t.get("selected")), None)
    return (cut(a), mlang.lang_key(s.get("lang")) if s else None)
fails = 0
def expect(what, got, want):
    global fails
    ok = got == want; fails += not ok
    print(("ok  " if ok else "FAIL"), what, got, "" if ok else f"want {want}")
for var, lang, want in [("", "nl", "nl"), ("", "en", "en"), ("buiten", "nl", "nl buiten"), ("binnen", "nl", "nl binnen"),
                        ("buiten", "en", "en"), ("elders", "nl", "nl")]:
    app.cfg["story_variant"] = var; app._lang_choice = "off"; app._tag_action(lang); expect(f"variant {var or '-'} tag {lang}", sel()[0], want)
app.cfg["story_variant"] = "buiten"; app._lang_choice = "nl"; app._subtitle_pref_set_t = time.time() - 420
ipc.command("loadfile", str(S / name)); time.sleep(1.5); app._apply_preferred_subtitle_now()
expect("buiten after 7 min: buiten audio, NL subs", sel(), ("nl buiten", "nl"))
app.cfg["story_variant"] = "binnen"; app._lang_choice = "off"; app._subtitle_pref_set_t = None
ipc.command("loadfile", str(S / name)); time.sleep(1.5); app._apply_preferred_subtitle_now()
expect("nobody chose, binnen player", sel()[0], "nl binnen")
ipc.command("quit"); mpv.wait(5)
print("ALL OK" if not fails else f"{fails} FAILED"); sys.exit(1 if fails else 0)
