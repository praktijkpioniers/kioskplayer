#!/usr/bin/env python3
# Language/RFID test against a real mpv (no display needed; needs mpv + ffmpeg, e.g. on borg):
#     python3 tools/e2e_lang.py <repo dir> <empty temp dir>
"""Drive App language switching against a real mpv (no display): python3 lang_e2e.py <repo> <tmpdir>"""
import sys, time, subprocess, os
from pathlib import Path
repo, S = Path(sys.argv[1]), Path(sys.argv[2])
sys.path.insert(0, str(repo))
import kioskplayer as kp, mlang
def sh(*a): subprocess.run(a, check=True, cwd=S)
F = ["ffmpeg", "-loglevel", "error", "-y"]
src = ["-f", "lavfi", "-i", "testsrc=d=30:s=320x240:r=25"]
for f, l in ((440, "nl"), (550, "en"), (660, "de"), (880, "fr")):
    sh(*F, "-f", "lavfi", "-i", f"sine=f={f}:d=30", "-c:a", "aac", f"a_{l}.m4a")
for l, txt in (("nl", "hallo"), ("en", "hello"), ("de", "hallo de"), ("ko", "annyeong")):
    (S / f"s_{l}.srt").write_text(f"1\n00:00:00,000 --> 00:00:29,000\n{txt}\n")
# A) one MKV: original nld + eng + deu audio, embedded nl/en/de/ko subs (the preferred format)
sh(*F, *src, "-i", "a_nl.m4a", "-i", "a_en.m4a", "-i", "a_de.m4a", "-i", "s_nl.srt", "-i", "s_en.srt", "-i", "s_de.srt", "-i", "s_ko.srt",
   "-map", "0:v", "-map", "1:a", "-map", "2:a", "-map", "3:a", "-map", "4", "-map", "5", "-map", "6", "-map", "7",
   "-c:v", "libx264", "-c:a", "copy", "-c:s", "srt",
   "-metadata:s:a:0", "language=nld", "-metadata:s:a:1", "language=eng", "-metadata:s:a:2", "language=deu",
   "-metadata:s:s:0", "language=nld", "-metadata:s:s:1", "language=eng", "-metadata:s:s:2", "language=deu", "-metadata:s:s:3", "language=kor",
   "-shortest", "multi.mkv")
# B) dubaai style: Waaier.mp4 (nld) + Waaier.de.mp4 (deu, one track) + Waaier.fr.m4a + Waaier.en.srt
sh(*F, *src, "-i", "a_nl.m4a", "-map", "0:v", "-map", "1:a", "-c:v", "libx264", "-c:a", "copy", "-metadata:s:a:0", "language=nld", "-shortest", "Waaier.mp4")
sh(*F, "-i", "Waaier.mp4", "-i", "a_de.m4a", "-map", "0:v", "-map", "1:a", "-c", "copy", "-metadata:s:a:0", "language=deu", "-shortest", "Waaier.de.mp4")
os.rename(S / "a_fr.m4a", S / "Waaier.fr.m4a"); os.rename(S / "s_en.srt", S / "Waaier.en.srt")
# C) no original: Fort.nl.mp4 + Fort.en.mp4
sh(*F, "-i", "Waaier.mp4", "-c", "copy", "Fort.nl.mp4")
sh(*F, "-i", "Waaier.mp4", "-i", "a_en.m4a", "-map", "0:v", "-map", "1:a", "-c", "copy", "-metadata:s:a:0", "language=eng", "-shortest", "Fort.en.mp4")
for f in S.glob("a_*.m4a"): f.unlink()
for f in S.glob("s_*.srt"): f.unlink()

sock = str(S / "sock")
mpv = subprocess.Popen(["mpv", "--no-config", "--vo=null", "--ao=null", "--idle=yes", f"--input-ipc-server={sock}",
                        "--input-default-bindings=no"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
while not os.path.exists(sock): time.sleep(0.05)
ipc = kp.MpvIpc(sock); ipc.connect()
ipc.command("enable_event", "file-loaded")
logs = []; kp.log = logs.append

class R: pass
app = object.__new__(kp.App)
app.renderer = R(); app.renderer.ipc = ipc
app.state = "PLAYING"; app.cfg = {"play_mode": "VIDEO"}; app.room = None; app.room_bus = None
app.subtitle_scope = "screen"; app.subtitle_remember_s = 600; app.room_lang_remember_s = 600
app.subtitle_lang_prefer = ["nl", "en"]; app.subtitles_with_audio_lang = False
app.default_lang = "nl"; app.lang_full_s = 300; app._restarted_t = 0.0; app.subtitle_default_on = False
app._lang_choice = "off"; app._subtitle_pref_set_t = None; app._subtitle_changed_t = None
app.video_dir = S; app.active_video = 0
app.videos = app._scan_videos()
print("videos:", [p.name for p in app.videos])

def load(name):
    app.active_video = [p.name for p in app.videos].index(name)
    ipc.command("loadfile", str(S / name)); time.sleep(1.0)
    app._apply_preferred_subtitle_now()   # what file-loaded does (also offers the file's languages)
def state():
    tl = ipc.get_property("track-list")
    a = next((t for t in tl if t["type"] == "audio" and t.get("selected")), None)
    s = next((t for t in tl if t["type"] == "sub" and t.get("selected")), None)
    return (mlang.lang_key(a.get("lang")) if a else None, mlang.lang_key(s.get("lang")) if s else None)
fails = 0
def expect(what, want):
    global fails
    time.sleep(0.3); got = state(); ok = got == want; fails += not ok
    print(("ok  " if ok else "FAIL"), what, "audio/sub =", got, "" if ok else f"want {want}")

load("multi.mkv")
print("offered after load:", app.subtitle_lang_prefer)
app._choose_language("en", "rfid"); expect("A en: English audio, no subs", ("en", None))
t0 = ipc.get_property("time-pos")
app._choose_language("de", "rfid"); expect("A de: German audio", ("de", None))
print("     still playing on:", round(t0, 1), "->", round(ipc.get_property("time-pos"), 1))
app._choose_language("ko", "rfid"); expect("A ko: original audio + Korean subs", ("nl", "ko"))
app._choose_language("fr", "rfid"); expect("A fr: not there, the default (nl audio, no default subtitles set here)", ("nl", None))
app._choose_language("off", "button"); expect("A off: original, no subs", ("nl", None))
app.subtitles_with_audio_lang = True
app._choose_language("en", "rfid"); expect("A en + subtitles_with_audio_lang", ("en", "en"))
app.subtitles_with_audio_lang = False
load("Waaier.mp4"); expect("B new video keeps the choice (en: srt, no dub)", ("nl", "en"))
app._choose_language("de", "rfid"); expect("B de: audio from Waaier.de.mp4", ("de", None))
app._choose_language("fr", "rfid"); expect("B fr: audio from Waaier.fr.m4a", ("fr", None))
app._choose_language("nl", "rfid"); expect("B nl: the original", ("nl", None))
load("Fort.nl.mp4"); app._choose_language("en", "rfid"); expect("C en: from Fort.en.mp4", ("en", None))
app._choose_language("nl", "rfid"); expect("C nl: the video's own audio", ("nl", None))
ipc.command("quit"); mpv.wait(5)
print("\n".join(l for l in logs if "LANG" in l and "failed" in l))
print("ALL OK" if not fails else f"{fails} FAILED")
sys.exit(1 if fails else 0)
