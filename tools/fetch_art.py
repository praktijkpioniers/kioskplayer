#!/usr/bin/env python3
"""
Pull curated artwork from the homeai image service (plexus) into a theme folder.

    python3 tools/fetch_art.py kiosk-halloween themes/halloween [--state picked] [--dry-run]

Every image the user marked "picked" on the curation page is saved as <name>.png
(<name>_2.png, ... when several of one name are picked), trimmed to its alpha bounding box.
--holes NAME,... also clears enclosed white background (between spokes, inside a frame)
that the service's matting leaves, using the raw render.
The API key is read from ~/.config/homeai/key (never commit it).
"""
import argparse
import io
import json
import os
import urllib.request
from collections import deque
from pathlib import Path

import numpy as np
from PIL import Image

BASE = os.environ.get("HOMEAI_URL", "http://100.92.233.10:8095")
KEY = Path(os.environ.get("HOMEAI_KEY_FILE", "~/.config/homeai/key")).expanduser()


def get(path: str) -> bytes:
    req = urllib.request.Request(BASE + path, headers={"Authorization": "Bearer " + KEY.read_text().strip()})
    with urllib.request.urlopen(req, timeout=60) as r:
        return r.read()


def clear_holes(rgba, raw, min_area=30, tol=28, floor=232):
    """Make enclosed background-white areas (between spokes, inside frames) transparent too."""
    a = np.asarray(rgba).copy()
    r = np.asarray(raw.convert("RGB")).astype(np.int16)
    lo, hi = r.min(2), r.max(2)
    bgish = (lo >= floor) & (hi - lo <= tol) & (a[..., 3] > 0)
    h, w = bgish.shape
    seen = np.zeros_like(bgish)
    kill = np.zeros_like(bgish)
    ys, xs = np.nonzero(bgish)
    for y0, x0 in zip(ys.tolist(), xs.tolist()):
        if seen[y0, x0]:
            continue
        comp = [(y0, x0)]; seen[y0, x0] = True; q = deque(comp)
        while q:
            y, x = q.popleft()
            for yy, xx in ((y-1, x), (y+1, x), (y, x-1), (y, x+1)):
                if 0 <= yy < h and 0 <= xx < w and bgish[yy, xx] and not seen[yy, xx]:
                    seen[yy, xx] = True; q.append((yy, xx)); comp.append((yy, xx))
        if len(comp) >= min_area:
            cy, cx = zip(*comp); kill[cy, cx] = True
    # soft fringe: pixels within 2 px of a hole lose alpha by how white they are
    near = kill.copy()
    for _ in range(2):
        n = near.copy()
        n[1:] |= near[:-1]; n[:-1] |= near[1:]; n[:, 1:] |= near[:, :-1]; n[:, :-1] |= near[:, 1:]
        near = n
    band = near & ~kill
    k = np.clip((255 - lo) / (255 - 120), 0, 1)          # 1 = dark line, 0 = white
    alpha = a[..., 3].astype(np.float32) / 255
    na = np.where(band, np.minimum(alpha, k), alpha)
    na[kill] = 0
    rgb = r.astype(np.float32)
    m = band & (na > 0.02)
    rgb[m] = np.clip((rgb[m] - (1 - na[m, None]) * 255) / na[m, None], 0, 255)   # unmix the white
    out = np.dstack([np.where(m[..., None], rgb, a[..., :3]), na * 255]).astype(np.uint8)
    return Image.fromarray(out, "RGBA")


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("project")
    ap.add_argument("theme_dir", type=Path)
    ap.add_argument("--state", default="picked")
    ap.add_argument("--dry-run", action="store_true")
    ap.add_argument("--holes", default="", help="comma list of names whose enclosed white areas become transparent")
    a = ap.parse_args()

    data = json.loads(get(f"/images?project={a.project}&state={a.state}"))
    images = data.get("images", data) if isinstance(data, dict) else data
    count: dict[str, int] = {}
    images = [i for i in images if i.get("gen_state", "done") == "done"]
    for im in sorted(images, key=lambda i: (i.get("name", ""), str(i.get("id")))):
        name = im.get("name") or im["id"]
        count[name] = count.get(name, 0) + 1
        out = a.theme_dir / (f"{name}.png" if count[name] == 1 else f"{name}_{count[name]}.png")
        print(f"{im['id']}  {name:16s} -> {out}" + (f"   note: {im['note']}" if im.get("note") else ""))
        if a.dry_run:
            continue
        pic = Image.open(io.BytesIO(get(f"/images/{im['id']}.png"))).convert("RGBA")
        if name in a.holes.split(","):
            pic = clear_holes(pic, Image.open(io.BytesIO(get(f"/images/{im['id']}.raw.png"))))
        box = pic.getchannel("A").point(lambda v: 255 if v > 8 else 0).getbbox()
        if box:
            pic = pic.crop(box)
        pic.save(out, optimize=True)


if __name__ == "__main__":
    main()
