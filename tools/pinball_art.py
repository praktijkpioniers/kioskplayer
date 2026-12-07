#!/usr/bin/env python3
"""Pinball artwork from the homeai image service.

    python3 tools/pinball_art.py request [names...]     submit games/art/pinball_art.json (or some of it)
    python3 tools/pinball_art.py fetch                  picked images -> games/art/<name>.png
                                                        (via tools/fetch_art.py: trimmed, alpha)
    python3 tools/pinball_art.py peek                   the newest render of each name, unpicked,
                                                        -> games/art/<name>.png (a first look)
    python3 tools/pinball_art.py build [theme...]       compose games/art/build/<theme>.png + .json

build: one 1920x1080 still per theme, shown paused under the game (free: no per-frame cost):
the panel art darkened behind the text left and right, the playfield cut to the table's shape,
and the art of every static element baked in at its place from games/tables/<theme>.json
(bumpers, holes, zones, turntables, targets). Moving things (movers) get a BGRA sprite for
overlay-add instead. Missing art is skipped: the engine draws those itself.
The key is read from ~/.config/homeai/key (never commit it). Pick on the homeai page.
"""
import json
import subprocess
import sys
import urllib.request
from pathlib import Path

HERE = Path(__file__).resolve().parents[1]
import os
SPEC = HERE / os.environ.get("ART_SPEC", "games/art/pinball_art.json")       # ART_SPEC=games/art/retroscoop_art.json
BASE = "http://100.92.233.10:8095"
KEY = Path("~/.config/homeai/key").expanduser()


def request(names):
    spec = json.loads(SPEC.read_text())
    groups = {}
    for it in spec["items"]:
        if names and it["name"] not in names:
            continue
        groups.setdefault((tuple(it["size"]), it["alpha"]), []).append(
            {"name": it["name"], "prompt": it["prompt"], "seeds": it["seeds"]})
    for (size, alpha), items in groups.items():
        body = {"project": spec["project"], "model": spec["model"], "alpha": alpha, "size": list(size),
                "priority": "normal", "items": items}
        req = urllib.request.Request(BASE + "/jobs", data=json.dumps(body).encode(),
                                     headers={"Authorization": "Bearer " + KEY.read_text().strip(),
                                              "Content-Type": "application/json"})
        r = json.loads(urllib.request.urlopen(req, timeout=60).read())
        print(f"job {r['job_id']}: {r['total']} images {list(size)} alpha={alpha}, eta {r.get('eta_seconds')} s")


TW, TH = 640, 1080
TX = (1920 - TW) // 2
ART = HERE / "games/art"
BUILD = ART / "build"
TABLES = HERE / "games/tables"


def peek():
    req = urllib.request.Request(BASE + "/images?project=" + json.loads(SPEC.read_text())["project"],
                                 headers={"Authorization": "Bearer " + KEY.read_text().strip()})
    imgs = json.loads(urllib.request.urlopen(req, timeout=60).read())["images"]
    seen = set()
    for im in imgs:
        if im["gen_state"] != "done" or im["state"] == "trashed" or im["name"] in seen:
            continue
        seen.add(im["name"])
        r = urllib.request.Request(im["url"], headers={"Authorization": "Bearer " + KEY.read_text().strip()})
        (ART / (im["name"] + ".png")).write_bytes(urllib.request.urlopen(r, timeout=60).read())
        print("peek", im["name"])


def cover(im, w, h):
    """scale to cover w x h, centre-crop"""
    from PIL import Image
    s = max(w / im.width, h / im.height)
    im = im.resize((max(w, round(im.width * s)), max(h, round(im.height * s))), Image.LANCZOS)
    x, y = (im.width - w) // 2, (im.height - h) // 2
    return im.crop((x, y, x + w, y + h))


def fit(im, size):
    """scale so the longest side is size"""
    from PIL import Image
    s = size / max(im.width, im.height)
    return im.resize((max(1, round(im.width * s)), max(1, round(im.height * s))), Image.LANCZOS)


def table_mask():
    from PIL import Image, ImageDraw
    m = Image.new("L", (TW, TH), 0)
    d = ImageDraw.Draw(m)
    d.ellipse([20, 20, 620, 620], fill=255)
    d.rectangle([20, 320, 620, TH], fill=255)
    return m


def art_size(el):
    t = el["type"]
    if t == "bumper":
        return round(el["r"] * 2.5)
    if t in ("saucer", "teleport"):
        return 96
    if t == "turntable":
        return round(el["r"] * 2.1)
    if t == "zone":
        return round(el["r"] * 2) if "r" in el else round(max(el["rect"][2], el["rect"][3]))
    if t == "mover":
        return round(el["r"] * 2.8)
    if t in ("target", "drop"):
        return 110
    return 90


def art_pos(el):
    t = el["type"]
    if "x" in el and "y" in el:
        return el["x"], el["y"]
    if "rect" in el:
        x, y, w, h = el["rect"]
        return x + w / 2, y + h / 2
    if t in ("target", "drop"):          # beside the target, on the side the ball comes from (up)
        return (el["x1"] + el["x2"]) / 2, (el["y1"] + el["y2"]) / 2 - 60
    if t == "ramp":
        return tuple(el["path"][len(el["path"]) // 2])
    return None


def build(themes):
    from PIL import Image, ImageEnhance
    BUILD.mkdir(parents=True, exist_ok=True)
    for theme in themes or [p.stem for p in sorted(TABLES.glob("*.json"))]:
        tbl = json.loads((TABLES / f"{theme}.json").read_text())
        names = tbl.get("art", {})
        out = Image.new("RGB", (1920, 1080), (16, 16, 24))
        panel = ART / f"{names.get('panel', '')}.png"
        if panel.is_file():
            im = Image.open(panel).convert("RGB")
            left = ImageEnhance.Brightness(cover(im, TX, 1080)).enhance(0.42)
            right = ImageEnhance.Brightness(cover(im.transpose(Image.FLIP_LEFT_RIGHT), TX, 1080)).enhance(0.30)
            out.paste(left, (0, 0)); out.paste(right, (TX + TW, 0))
        field = ART / f"{names.get('playfield', '')}.png"
        if field.is_file():
            im = ImageEnhance.Brightness(cover(Image.open(field).convert("RGB"), TW, TH)).enhance(0.8)
            out.paste(im, (TX, 0), table_mask())
        meta = {"backdrop": f"{theme}.png", "sprites": {}, "baked": {}}
        for el in tbl["elements"]:
            name = el.get("art")
            if not name or not (ART / f"{name}.png").is_file():
                continue
            sprite = fit(Image.open(ART / f"{name}.png").convert("RGBA"), art_size(el))
            if el["type"] == "mover":                 # a moving thing: a BGRA sprite for overlay-add
                b, g, r, a = sprite.split()[2], sprite.split()[1], sprite.split()[0], sprite.split()[3]
                # overlay-add wants premultiplied alpha
                import numpy as np
                px = np.asarray(sprite).astype(np.float32)
                px[..., :3] *= px[..., 3:4] / 255
                bgra = px[..., [2, 1, 0, 3]].astype(np.uint8)
                (BUILD / f"{name}.bgra").write_bytes(bgra.tobytes())
                meta["sprites"][name] = {"file": f"{name}.bgra", "w": sprite.width, "h": sprite.height}
                continue
            pos = art_pos(el)
            if pos is None:
                continue
            x, y = pos
            out.paste(sprite, (round(TX + x - sprite.width / 2), round(y - sprite.height / 2)), sprite)
            meta["baked"][el["id"]] = True
        out.save(BUILD / f"{theme}.png")
        (BUILD / f"{theme}.json").write_text(json.dumps(meta, indent=1))
        print(f"{theme}: backdrop {'panel ' if panel.is_file() else ''}{'playfield ' if field.is_file() else ''}"
              f"+ {len(meta['baked'])} baked, {len(meta['sprites'])} sprites")


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else ""
    if cmd == "request":
        request(set(sys.argv[2:]))
    elif cmd == "fetch":
        spec = json.loads(SPEC.read_text())
        sys.exit(subprocess.call([sys.executable, str(HERE / "tools/fetch_art.py"), spec["project"], str(HERE / "games/art")]))
    elif cmd == "peek":
        peek()
    elif cmd == "build":
        build(sys.argv[2:])
    else:
        print(__doc__)
