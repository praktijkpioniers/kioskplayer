#!/usr/bin/env python3
"""The SPITSUUR playfield: a Dutch motorway from above, drawn to the exact lanes the traffic drives
(games/tables/verkeer.json "road"), so it can't be painted by homeAI.

    python3 tools/pinball_road.py      -> games/art/verkeer_road.png (640 x 1080)
    then: python3 tools/pinball_art.py build verkeer

Dark porous asphalt (ZOAB) with grain, worn tyre tracks per lane, dashed lane lines, a double line
between the two directions, a solid line before the hard shoulder, hectometre posts, and grass
outside the road.
"""
import json
from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

HERE = Path(__file__).resolve().parents[1]
TW, TH = 640, 1080


def main():
    road = json.loads((HERE / "games/tables/verkeer.json").read_text())["road"]
    x0, x1, dirs, sh = road["x0"], road["x1"], road["dirs"], road.get("shoulder", 0)
    lw = (x1 - x0) / (len(dirs) + sh)
    rng = np.random.default_rng(3)

    # grass, then the asphalt with grain
    grass = rng.normal(0, 10, (TH, TW, 1)) + np.array([70, 112, 58])
    asphalt = rng.normal(0, 7, (TH, TW, 1)) + np.array([58, 60, 64])
    asphalt += rng.normal(0, 3, (TH, TW, 3))
    img = grass.copy()
    img[:, x0:x1] = asphalt[:, x0:x1]
    # the hard shoulder a shade lighter (older asphalt)
    xs = int(x0 + lw * len(dirs))
    img[:, xs:x1] += 9
    # worn tyre tracks: two darker bands per lane, soft
    tracks = np.zeros((TH, TW))
    for i in range(len(dirs)):
        cx = x0 + lw * (i + 0.5)
        for off in (-17, 17):
            xx = np.arange(TW)
            tracks += np.exp(-((xx - (cx + off)) / 7.0) ** 2)[None, :] * np.ones((TH, 1))
    img -= tracks[..., None] * 8
    # a few repaired patches
    for _ in range(5):
        px, py = rng.uniform(x0 + 10, xs - 60), rng.uniform(80, TH - 120)
        w, h = rng.uniform(30, 70), rng.uniform(40, 110)
        img[int(py):int(py + h), int(px):int(px + w)] += rng.choice([-6, 5])
    im = Image.fromarray(np.clip(img, 0, 255).astype(np.uint8))
    im = im.filter(ImageFilter.GaussianBlur(0.6))
    d = ImageDraw.Draw(im)

    white = (232, 232, 226)
    # edge lines
    d.rectangle([x0 + 3, 0, x0 + 8, TH], fill=white)
    d.rectangle([xs - 3, 0, xs + 3, TH], fill=white)          # before the hard shoulder: solid
    d.rectangle([x1 - 8, 0, x1 - 4, TH], fill=white)
    for i in range(1, len(dirs)):
        x = round(x0 + lw * i)
        if dirs[i] != dirs[i - 1]:
            # between the directions: a double solid line
            d.rectangle([x - 7, 0, x - 3, TH], fill=white)
            d.rectangle([x + 3, 0, x + 7, TH], fill=white)
        else:
            for y in range(-20, TH, 90):                     # dashes 3 m, gaps 9 m (scaled)
                d.rectangle([x - 2, y, x + 2, y + 30], fill=white)
    # hectometre posts in the grass beside the shoulder (they don't fit in the table, so on the left)
    for y in range(140, TH, 260):
        d.rectangle([x0 - 14, y, x0 - 6, y + 22], fill=(40, 120, 70))
        d.rectangle([x0 - 14, y + 4, x0 - 6, y + 9], fill=(240, 240, 240))
    # lane arrows at the bottom of each lane, the way it drives
    for i, dr in enumerate(dirs):
        cx = x0 + lw * (i + 0.5)
        y = 640 if dr < 0 else 280
        if dr < 0:
            d.polygon([(cx, y - 40), (cx - 13, y - 18), (cx - 4, y - 18), (cx - 4, y + 22), (cx + 4, y + 22),
                       (cx + 4, y - 18), (cx + 13, y - 18)], fill=(205, 205, 200))
        else:
            d.polygon([(cx, y + 40), (cx - 13, y + 18), (cx - 4, y + 18), (cx - 4, y - 22), (cx + 4, y - 22),
                       (cx + 4, y + 18), (cx + 13, y + 18)], fill=(205, 205, 200))
    out = HERE / "games/art/verkeer_road.png"
    im.save(out)
    print(out, im.size)


if __name__ == "__main__":
    main()
