#!/usr/bin/env python3
# The telescope day (sinterklaas-telescope): what the spyglass sees - a round view of the sea with the
# steamboat small on the horizon, sailing across, smoke from its funnel - and the spyglass itself.
#
#   python3 tools/bake/spyglass.py themes/sinterklaas
#
# Writes anim/lens (clips "look": the boat crossing, once; "sea": the empty sea, a loop) and
# spyglass.png (a brass spyglass seen from the side, pointing right, its eyepiece at the left).
import json
import math
import sys
from pathlib import Path

from PIL import Image, ImageDraw, ImageFilter

REPO = Path(__file__).resolve().parents[2]
FPS = 12
D = 420                     # lens diameter, px
SS = 2                      # supersampling


def trim(im):
    return im.crop(im.getchannel("A").point(lambda v: 255 if v > 8 else 0).getbbox())


def lens_frame(boat, p, t):
    """p: where the boat is (0..1 across, None: no boat), t: seconds (waves, smoke)"""
    S = D * SS
    im = Image.new("RGBA", (S, S))
    d = ImageDraw.Draw(im)
    hz = int(S * 0.56)
    for y in range(hz):                                   # sky: pale near the horizon
        q = y / hz
        d.line([(0, y), (S, y)], fill=(int(120 + 110 * q), int(170 + 70 * q), int(225 + 20 * q), 255))
    for y in range(hz, S):                                # sea: darker towards us
        q = (y - hz) / (S - hz)
        d.line([(0, y), (S, y)], fill=(int(70 - 40 * q), int(130 - 50 * q), int(170 - 40 * q), 255))
    for k in range(14):                                   # glints on the waves
        y = hz + (k + 1) ** 1.5 * S * 0.012
        if y >= S:
            break
        w = S * (0.02 + 0.01 * k)
        for j in range(5):
            x = ((j * 0.23 + k * 0.137 + t * 0.02 * (1 + k * 0.1)) % 1.1 - 0.05) * S
            d.line([(x, y), (x + w, y)], fill=(210, 230, 245, 140), width=max(1, SS * (1 + k // 5)))
    d.line([(0, hz), (S, hz)], fill=(60, 110, 150, 255), width=SS)
    if p is not None:
        bw = int(S * 0.22)
        b = boat.resize((bw, int(boat.height * bw / boat.width)), Image.LANCZOS)
        bx = int(-bw + p * (S + bw))
        by = int(hz - b.height * 0.82 + math.sin(t * 3) * SS * 2)
        fx, fy = bx + bw * 0.40, by + b.height * 0.04
        for k in range(6):                                # smoke trailing behind it
            age = ((t * 0.7 + k / 6) % 1)
            r = S * (0.012 + 0.03 * age)
            x, y = fx - age * S * 0.12, fy - age * S * 0.10
            a = int(220 * (1 - age))
            d.ellipse((x - r, y - r, x + r, y + r), fill=(215, 210, 205, a))
        im.alpha_composite(b, (bx, by))
    # the round view: a dark vignette, cut to a circle, a brass rim
    vig = Image.new("L", (S, S), 0)
    ImageDraw.Draw(vig).ellipse((S * 0.08, S * 0.08, S * 0.92, S * 0.92), fill=255)
    vig = vig.filter(ImageFilter.GaussianBlur(S * 0.06))
    dark = Image.new("RGBA", (S, S), (10, 15, 25, 255))
    im = Image.composite(im, dark, vig)
    mask = Image.new("L", (S, S), 0)
    ImageDraw.Draw(mask).ellipse((0, 0, S - 1, S - 1), fill=255)
    out = Image.new("RGBA", (S, S))
    out.paste(im, (0, 0), mask)
    d = ImageDraw.Draw(out)
    rim = int(S * 0.035)
    d.ellipse((0, 0, S - 1, S - 1), outline=(60, 40, 15, 255), width=rim + 2 * SS)
    d.ellipse((SS, SS, S - 1 - SS, S - 1 - SS), outline=(196, 152, 62, 255), width=rim)
    d.arc((rim * 0.4, rim * 0.4, S - rim * 0.4, S - rim * 0.4), 200, 260, fill=(250, 225, 150, 255), width=max(SS, rim // 3))
    return out.resize((D, D), Image.LANCZOS)


def spyglass():
    L, H0 = 220 * SS, 44 * SS                             # length, the wide end's height
    im = Image.new("RGBA", (L + 8 * SS, H0 + 8 * SS))
    d = ImageDraw.Draw(im)
    cy = im.height / 2
    segs = [(0, 0.30, 0.42), (0.28, 0.58, 0.62), (0.55, 1.0, 0.86)]   # (from, to, height as part of H0)
    for a, b, h in segs:
        x0, x1, hh = 4 * SS + a * L, 4 * SS + b * L, H0 * h / 2
        d.rounded_rectangle((x0, cy - hh, x1, cy + hh), radius=hh * 0.3, fill=(196, 150, 60), outline=(60, 40, 15), width=3 * SS)
        d.line([(x0 + 6 * SS, cy - hh * 0.5), (x1 - 6 * SS, cy - hh * 0.5)], fill=(248, 222, 150), width=3 * SS)
        d.rectangle((x1 - 8 * SS, cy - hh, x1, cy + hh), fill=(150, 108, 40), outline=(60, 40, 15), width=2 * SS)
    x = 4 * SS + L                                        # the glass at the wide end
    d.ellipse((x - 7 * SS, cy - H0 * 0.43, x + 3 * SS, cy + H0 * 0.43), fill=(140, 200, 235), outline=(60, 40, 15), width=2 * SS)
    return im.resize((im.width // SS, im.height // SS), Image.LANCZOS)


def main():
    tdir = Path(sys.argv[1]) if len(sys.argv) > 1 else REPO / "themes/sinterklaas"
    boat = trim(Image.open(tdir / "art/steamboat.png").convert("RGBA"))
    out = tdir / "anim/lens"
    out.mkdir(parents=True, exist_ok=True)
    for f in out.glob("*.png"):
        f.unlink()
    n_look, n_sea = 96, 24                                # 8 s across; a 2 s loop of sea
    for i in range(n_look):
        p = 0.12 + 0.62 * i / (n_look - 1)                # in from the left, stops a bit past the middle
        lens_frame(boat, p, i / FPS).save(out / f"look_{i:04d}.png", optimize=True)
    for i in range(n_sea):
        lens_frame(boat, None, i / FPS * (2 * math.pi / 3 / 2)).save(out / f"sea_{i:04d}.png", optimize=True)
    clips = {"look": {"files": "look_*.png", "count": n_look, "fps": FPS, "loop": False, "stride": 0.0},
             "sea": {"files": "sea_*.png", "count": n_sea, "fps": FPS, "loop": True, "stride": 0.0}}
    json.dump({"view": "front", "model": "spyglass.py", "clips": clips, "unit_px": D, "origin_px": [D / 2, D]},
              open(out / "clips.json", "w"), indent=1)
    spyglass().save(tdir / "spyglass.png", optimize=True)
    print("LENS", out, n_look, n_sea, "spyglass.png")


if __name__ == "__main__":
    main()
