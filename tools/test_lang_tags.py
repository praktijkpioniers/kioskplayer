#!/usr/bin/env python3
"""Self-test for mlang.py (language files of a video) and tagreader.py (keyboard-wedge RFID readers).

    python3 tools/test_lang_tags.py
"""
from __future__ import annotations

import sys
import tempfile
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import mlang        # noqa: E402
import tagreader    # noqa: E402

fails = 0


def check(what: str, got, want) -> None:
    global fails
    ok = got == want
    fails += not ok
    print(f"{'ok  ' if ok else 'FAIL'} {what}" + ("" if ok else f": got {got!r}, want {want!r}"))


# ── language codes ────────────────────────────────────────────────────────────
check("nld -> nl", mlang.norm_lang("nld"), "nl")
check("ger -> de", mlang.norm_lang("ger"), "de")
check("pt_BR", mlang.norm_lang("pt_BR"), "pt-br")
check("und = none", mlang.norm_lang("und"), "")
check("nl-BE same as nld", mlang.same_lang("nl-BE", "nld"), True)
check("en not de", mlang.same_lang("en", "de"), False)
check("und never matches", mlang.same_lang("und", "und"), False)
check("suffix", mlang.lang_suffix("Waaier.en"), ("Waaier", "en"))
check("suffix isv_cyrl", mlang.lang_suffix("Anne_en_Frits_Breukelen _1080p.isv_cyrl"),
      ("Anne_en_Frits_Breukelen _1080p", "isv-cyrl"))
check("no suffix in 'v2'", mlang.lang_suffix("film.v2"), ("film.v2", None))
check("no suffix in 'final'", mlang.lang_suffix("film.final"), ("film.final", None))

# ── grouping ──────────────────────────────────────────────────────────────────
d = Path("/v")
files = [d / n for n in ["Waaier.mp4", "Waaier.en.mp4", "Waaier.de.m4a", "Waaier.en.srt",
                         "Fort.nl.mp4", "Fort.en.mp4", "Solo.mp4", "Solo.fr.srt", "Music.m4a",
                         "Anne_en_Frits_Breukelen _1080p.mp4", "Anne_en_Frits_Breukelen _1080p.ko.srt"]]
videos, variants = mlang.group_videos(files, ["nl", "en"])
check("videos", [p.name for p in videos],
      ["Anne_en_Frits_Breukelen _1080p.mp4", "Fort.nl.mp4", "Solo.mp4", "Waaier.mp4"])
check("Waaier variants", {k: v.name for k, v in variants[d / "Waaier.mp4"].items()},
      {"en": "Waaier.en.mp4", "de": "Waaier.de.m4a"})
check("Fort: nl stands in", {k: v.name for k, v in variants[d / "Fort.nl.mp4"].items()},
      {"nl": "Fort.nl.mp4", "en": "Fort.en.mp4"})
check("Solo none", variants[d / "Solo.mp4"], {})
_, v2 = mlang.group_videos(files, ["en"])
check("prefer en: Fort.en stands in", d / "Fort.en.mp4" in v2, True)

# the same video as .mp4 and as a multilingual .mkv (+ .languages.json): the .mkv plays
td = Path(tempfile.mkdtemp())
for n in ["Waaier.mp4", "Waaier.mkv", "Waaier.languages.json", "Solo.mp4", "Solo.webm"]:
    (td / n).write_text("{}")
for order in (sorted, lambda x: sorted(x, reverse=True)):
    vids, _ = mlang.group_videos(order(td.iterdir()))
    check("mkv with languages.json wins over mp4", [p.name for p in vids], ["Solo.mp4", "Waaier.mkv"])
check("index read", mlang.track_index(td / "Waaier.mkv"), {})
td3 = Path(tempfile.mkdtemp())
for n in ["V.mp4", "V.dub1.mkv", "V.dub1.languages.json", "V.dub20.mkv", "V.dub20.languages.json", "V.dub7.mkv"]:
    (td3 / n).write_text("{}")
check("dub20 beats dub1 and dub7", [p.name for p in mlang.group_videos(list(td3.iterdir()))[0]], ["V.dub20.mkv"])
# Dubaai's marked export "<name>.dub20.mkv" (+ "<name>.dub20.languages.json") replaces "<name>.mp4"
# in the same list position: the players choose their video by position (active_video)
td2 = Path(tempfile.mkdtemp())
for n in ["Anne.mp4", "Ok45 V18 Waterlinie.mp4", "Ok45 V18 Waterlinie.dub20.mkv",
          "Ok45 V18 Waterlinie.dub20.languages.json", "Uitleggers.mp4"]:
    (td2 / n).write_text("{}")
vids, _ = mlang.group_videos(list(td2.iterdir()))
check("dub20 takes the original's place", [p.name for p in vids],
      ["Anne.mp4", "Ok45 V18 Waterlinie.dub20.mkv", "Uitleggers.mp4"])
check("dub20 index file found", (td2 / "Ok45 V18 Waterlinie.dub20.languages.json").exists()
      and mlang._slot_rank(td2 / "Ok45 V18 Waterlinie.dub20.mkv")[1] == 0, True)

# Dubaai's re-voiced original as the last audio track: "nl-x-clear"; nothing else shifts
td5 = Path(tempfile.mkdtemp()); (td5 / "W.dub20.mkv").write_text("x")
import json as _json
(td5 / "W.dub20.languages.json").write_text(_json.dumps({"languages": [
    {"lang": "nl", "track": "audio", "original": True, "subtitles": True},
    {"lang": "en", "track": "audio", "subtitles": True},
    {"lang": "nl-BE", "track": "audio", "subtitles": True},
    {"lang": "nl", "track": "audio", "subtitles": False, "revoiced": True}]}))
check("revoiced track", mlang.track_index(td5 / "W.dub20.mkv"),
      {"nl": (1, 1), "en": (2, 2), "nl-be": (3, 3), "nl-x-clear": (4, None)})
check("clear label", mlang.label("nl-x-clear"), "Nederlands (extra duidelijk)")
check("clear is Dutch", mlang.same_lang("nl-x-clear", "nl"), True)

# Dubaai's story variants: the very last audio tracks, nothing else shifts; no subtitles of their own
td6 = Path(tempfile.mkdtemp()); (td6 / "Pop.dub20.mkv").write_text("x")
(td6 / "Pop.dub20.languages.json").write_text(_json.dumps({"languages": [
    {"lang": "nl", "track": "audio", "original": True, "subtitles": True},
    {"lang": "en", "track": "audio", "original": True, "subtitles": True},
    {"lang": "nl", "track": "audio", "subtitles": False, "revoiced": True},
    {"lang": "nl", "track": "audio", "original": True, "variant": "buiten", "title": "Nederlands (buiten de linie)", "subtitles": False},
    {"lang": "nl", "track": "audio", "original": True, "variant": "binnen", "title": "Nederlands (binnen de linie)", "subtitles": False}]}))
check("story variants", mlang.track_index(td6 / "Pop.dub20.mkv"),
      {"nl": (1, 1), "en": (2, 2), "nl-x-clear": (3, None), "nl-x-buiten": (4, 1), "nl-x-binnen": (5, 1)})
check("variant is Dutch", mlang.same_lang("nl-x-buiten", "nl"), True)

# ── tag readers: typing speed ─────────────────────────────────────────────────
got: list[str] = []
tr = tagreader.TagReaders(on_tag=lambda t, i: got.append(t), log=lambda m: None,
                          state_file=Path(tempfile.mkdtemp()) / "readers.json")
KEY = {c: k for k, c in tagreader._CHARS.items() if k < 60}   # main row digits/letters


def typed(dev, text: str, gap: float, t0: float = 100.0, enter: bool = True) -> None:
    t = t0
    for ch in text:
        tr.feed(dev, t, KEY[ch], 1)
        tr.feed(dev, t + 0.002, KEY[ch], 0)
        t += gap
    if enter:
        tr.feed(dev, t, tagreader.KEY_ENTER, 1)
        tr.feed(dev, t + 0.002, tagreader.KEY_ENTER, 0)


tr._grab = lambda dev: setattr(dev, "grabbed", True)          # no real device here
kb = tagreader.Device("/dev/input/event9", {"name": "Dell USB Keyboard", "id": "413c:2113", "phys": "", "event": "event9"})
typed(kb, "0004123456", 0.12)
check("a person typing: no tag", (got, kb.grabbed), ([], False))
typed(kb, "0004123456", 0.012, t0=200.0)
check("machine speed: tag + learned", (got, kb.grabbed), (["0004123456"], True))
check("remembered", tr._load_learned(), {"413c:2113 Dell USB Keyboard"})
typed(kb, "0004123456", 0.012, t0=200.5)
check("same card again at once: once", got, ["0004123456"])
typed(kb, "0004123456", 0.012, t0=210.0)
tr._last = ("", 0.0)
typed(kb, "0004999999", 0.08, t0=220.0)      # grabbed reader: speed no longer matters
check("grabbed reader reads slow too", got[-1], "0004999999")
typed(kb, "12", 0.01, t0=230.0)
check("too short: no tag", got[-1], "0004999999")

# a card left on a reader that repeats it every second: one read, until it is taken away
import time as _time
held: list[str] = []
tr3 = tagreader.TagReaders(on_tag=lambda t, i: held.append(t), log=lambda m: None)
clock = [1000.0]
_real_mono = _time.monotonic
tagreader.time.monotonic = lambda: clock[0]
for i in range(6):
    tr3._emit("0004123456", kb); clock[0] += 1.0
clock[0] += 3.0
tr3._emit("0004123456", kb)
tagreader.time.monotonic = _real_mono
check("held card: once, again after taken away", held, ["0004123456", "0004123456"])

named = tagreader.Device("/dev/input/event3", {"name": "Sycreader RFID Technology Co., Ltd SYC ID&IC USB Reader",
                                                "id": "ffff:0035", "phys": "", "event": "event3"})
check("named reader known", tr.is_reader(named.info), True)
for kbname in ["Darfon HP 125 Wired Keyboard", "HP 125 Keyboard", "Logitech K120", "Dell KB216 Wired Keyboard"]:
    check(f"keyboard '{kbname}' is no reader", tr.is_reader({"name": kbname, "id": "03f0:0000"}), False)
for rdname in ["125KHz RFID Reader", "IC Reader", "NFC Reader", "USB 125 kHz EM4100"]:
    check(f"'{rdname}' is a reader", tr.is_reader({"name": rdname, "id": "0000:0000"}), True)
check("plain keyboard not known", tr.is_reader({"name": "Logitech K120", "id": "046d:c31c"}), False)

# ── sysfs capability bitmap ───────────────────────────────────────────────────
sysd = Path(tempfile.mkdtemp())
for ev, name, keys in [("event0", "Fake Keyboard", "120013 7fffffffffff fffffffffffffffe"),
                       ("event1", "Logitech USB Optical Mouse", "1f0000 0 0 0 0")]:
    dd = sysd / ev / "device"
    (dd / "capabilities").mkdir(parents=True)
    (dd / "id").mkdir()
    (dd / "capabilities" / "key").write_text(keys + "\n")
    (dd / "name").write_text(name + "\n")
    (dd / "id" / "vendor").write_text("1234\n")
    (dd / "id" / "product").write_text("ABCD\n")
tr2 = tagreader.TagReaders(on_tag=lambda t, i: None, log=lambda m: None, sys_dir=str(sysd))
check("keyboard caps", (tr2._info("event0") or {}).get("id"), "1234:abcd")
check("mouse is no keyboard", tr2._info("event1"), None)

# ── registry language vs its fallback, idle screen: subtitle files count ─────
import kioskplayer as kp   # noqa: E402
td4 = Path(tempfile.mkdtemp())
for n in ["Anne.mp4", "Anne.en.srt", "Anne.de.srt", "Anne_orig.mp4"]:
    (td4 / n).write_text("x")
app = object.__new__(kp.App); app.state = "IDLE"; app.cfg = {"play_mode": "VIDEO"}
app.videos = [td4 / "Anne.mp4"]; app.active_video = 0; app.lang_variants = {}
for (lang, fb), want in [(("pt", "en"), "en"), (("de", "en"), "de"), (("is", "da"), "is"), (("pt", ""), "pt")]:
    check(f"registry {lang}/{fb or '-'} on a subtitles-only video", app._pick_lang(lang, fb), want)


# ── an ordinary keyboard as the buttons (keyboard_buttons) ───────────────────
keys: list = []
trk = tagreader.TagReaders(on_tag=lambda t, i: keys.append(("tag", t)), log=lambda m: None,
                           on_key=lambda c, d: keys.append((c, d)), button_keys={105, 106, 19, 34})
kbd = tagreader.Device("/dev/input/event0", {"name": "AT Translated Set 2 keyboard", "id": "0001:0001", "phys": "", "event": "event0"})
for code, val in [(106, 1), (106, 2), (106, 0), (34, 1), (34, 0)]:
    trk.feed(kbd, _time.time(), code, val)
check("keyboard buttons: down/up, repeats ignored", keys, [(106, True), (106, False), (34, True), (34, False)])
rdr = tagreader.Device("/dev/input/event5", {"name": "USB RMD 6300", "id": "34d3:0001", "phys": "", "event": "event5"})
rdr.grabbed = True; keys.clear()
trk.feed(rdr, _time.time(), 106, 1)
check("a reader's keys are never buttons", keys, [])
check("key names", (tagreader.KEY_CODES["KEY_R"], tagreader.KEY_CODES["KEY_G"], tagreader.KEY_CODES["KEY_LEFT"]), (19, 34, 105))
# the "both" key: the two buttons pressed and let go together
class FakeIo:
    def __init__(self, n): self.n = n
    def _on_down(self): presses.append((self.n, "down"))
    def _on_up(self): presses.append((self.n, "up"))
presses: list = []
ab = object.__new__(kp.App)
ab.io, ab.sub_io = FakeIo("play"), FakeIo("subtitle")
ab._key_buttons = ab._keyboard_buttons(dict(kp.DEFAULT_CONFIG))
ab._on_button_key(tagreader.KEY_CODES["KEY_DOWN"], True); ab._on_button_key(tagreader.KEY_CODES["KEY_DOWN"], False)
check("both key: the two buttons down, then both up", presses,
      [("play", "down"), ("subtitle", "down"), ("play", "up"), ("subtitle", "up")])
check("both key on B too", ab._key_buttons.get(tagreader.KEY_CODES["KEY_B"]), "both")
old = ab._keyboard_buttons({"keyboard_buttons": {"play": ["KEY_RIGHT", "KEY_DOWN"], "subtitle": ["KEY_LEFT"]}})
check("a config from before 'both': the both keys added, its own keys kept",
      (old.get(tagreader.KEY_CODES["KEY_B"]), old.get(tagreader.KEY_CODES["KEY_DOWN"])), ("both", "play"))
print("ALL OK" if not fails else f"{fails} FAILED")
sys.exit(1 if fails else 0)
