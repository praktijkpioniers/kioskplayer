#!/usr/bin/env python3
"""Pinball tables as data: build, check and preview the layouts the Lua engine (games/pinball.lua) plays.

    python3 tools/pinball_layout.py build      write games/tables/<theme>.json for every table below
    python3 tools/pinball_layout.py check      geometry check of every table (exit 1 on errors)
    python3 tools/pinball_layout.py preview    games/tables/<theme>.png: the layout drawn, problems in red

The base table (outer walls, the arch, the shooter lane and its gate, the guides, the two main
flippers, optional outlanes) is fixed; everything else is an element a theme puts anywhere:

  wall      points [[x,y],...] (a polyline), e (bounce), thick
  post      x y r                         a small round rubber post
  bumper    x y r kick                    pop bumper: kicks the ball away
  sling     a [x,y] b [x,y]               the kicking face of a slingshot (its back: walls)
  drop      x1 y1 x2 y2 bank              drop target; a bank resets once all are down
  target    x1 y1 x2 y2 hits              standup target, may need several hits
  lane      x y group label               rollover sensor; a group all lit = event <group>_all
  saucer    x y hold eject [vx,vy]        a hole that holds the ball, then kicks it out
  teleport  x y to <id> eject [vx,vy]     a hole: the ball comes out at another element
  spinner   x y w                         the ball passing spins it (points per turn)
  ramp      entry [x1,y1,x2,y2] path [[x,y],...] min_v   a raised rail: fast enough in, it rides
                                          the path above the table and drops out at its end
  zone      rect [x,y,w,h] or x y r, effect drag|ice|magnet|wind|boost, strength, dir [dx,dy]
  mover     path [[x,y],...] speed r loop  a moving bumper (a car, the thief)
  turntable x y r omega                   a spinning disc that bends the ball's path
  flipper   x y len side rest up          an extra flipper on the left or right button
  kickback  x y v                         in an outlane: kicks the ball back up (when lit)
  gate      x1 y1 x2 y2                   one-way: solid only for a ball coming from the left of a->b

Every element has an "id"; a theme's Lua hooks use it (on[id] or on[type]). Art: "art" names a
sprite (games/art/<name>.png), drawn centred on the element.
Physics per table: slope (degrees, default 6.5), drag (rolling resistance), and the base options.
"""
import json
import math
import sys
from pathlib import Path

TW, TH, R = 640, 1080, 14
CX = 300                    # the playfield's middle below the arch (the shooter lane takes 580..620)
HERE = Path(__file__).resolve().parents[1]
OUT = HERE / "games/tables"
PASS = 2 * R + 8            # a gap the ball passes through
CLOSED = 2.0               # a gap this small is closed (the ball can't get in)


# ── geometry helpers ──
def relax(pts, step=8, width=7, every=4):
    """A freehand line made smooth: resampled every `step` px, averaged over `width` samples either
    side (the ends kept), then every `every`-th sample kept as control points for smooth()."""
    rs = [list(pts[0])]
    for a, b in zip(pts, pts[1:]):
        d = math.hypot(b[0] - a[0], b[1] - a[1])
        n = max(1, int(d / step))
        rs += [[a[0] + (b[0] - a[0]) * k / n, a[1] + (b[1] - a[1]) * k / n] for k in range(1, n + 1)]
    av = []
    for i in range(len(rs)):
        w = min(width, i, len(rs) - 1 - i)
        seg = rs[i - w:i + w + 1]
        av.append([sum(p[0] for p in seg) / len(seg), sum(p[1] for p in seg) / len(seg)])
    keep = av[::every]
    if keep[-1] != av[-1]:
        keep.append(av[-1])
    return [[round(x), round(y)] for x, y in keep]


def smooth(pts, n=6):
    """A Catmull-Rom curve through pts, n points per piece, rounded to whole pixels."""
    out = []
    p = [pts[0]] + pts + [pts[-1]]
    for i in range(1, len(p) - 2):
        p0, p1, p2, p3 = p[i - 1], p[i], p[i + 1], p[i + 2]
        for k in range(n):
            t = k / n
            out.append([round(0.5 * (2 * p1[j] + (-p0[j] + p2[j]) * t + (2 * p0[j] - 5 * p1[j] + 4 * p2[j] - p3[j]) * t * t
                                     + (-p0[j] + 3 * p1[j] - 3 * p2[j] + p3[j]) * t ** 3)) for j in (0, 1)])
    out.append(list(pts[-1]))
    return out


def mirror_x(x):
    return 2 * CX - x


def mirror(el):
    """the same element on the other side of the table"""
    m = json.loads(json.dumps(el))
    m["id"] = el["id"] + "_r" if not el["id"].endswith("_l") else el["id"][:-2] + "_r"
    for k in ("x", "x1", "x2"):
        if k in m:
            m[k] = mirror_x(m[k])
    for k in ("a", "b"):
        if k in m:
            m[k] = [mirror_x(m[k][0]), m[k][1]]
    for k in ("points", "path"):
        if k in m:
            m[k] = [[mirror_x(p[0]), p[1]] for p in m[k]]
    if "entry" in m:
        e = m["entry"]
        m["entry"] = [mirror_x(e[2]), e[3], mirror_x(e[0]), e[1]]
    if "eject" in m:
        m["eject"] = [-m["eject"][0], m["eject"][1]]
    if "side" in m:
        m["side"] = {"left": "right", "right": "left"}[m["side"]]
    if "rest" in m:
        m["rest"], m["up"] = math.pi - m["rest"], math.pi - m["up"]
    if "x1" in m:   # keep a -> b order meaningful for gates/targets
        m["x1"], m["y1"], m["x2"], m["y2"] = m["x2"], m["y2"], m["x1"], m["y1"]
    return m


def arc_points(cx, cy, r, a0, a1, n):
    return [[round(cx + r * math.cos(a0 + (a1 - a0) * i / (n - 1)), 1),
             round(cy + r * math.sin(a0 + (a1 - a0) * i / (n - 1)), 1)] for i in range(n)]


def spread(p0, p1, n):
    return [[p0[0] + (p1[0] - p0[0]) * i / (n - 1), p0[1] + (p1[1] - p0[1]) * i / (n - 1)] for i in range(n)]


def drop_bank(bid, p0, p1, n, gap=6):
    """n drop targets along p0 -> p1, each a segment, gap px between them"""
    L = math.dist(p0, p1)
    seg = (L - gap * (n - 1)) / n
    ux, uy = (p1[0] - p0[0]) / L, (p1[1] - p0[1]) / L
    out = []
    for i in range(n):
        s = i * (seg + gap)
        out.append({"id": f"{bid}{i + 1}", "type": "drop", "bank": bid,
                    "x1": round(p0[0] + ux * s, 1), "y1": round(p0[1] + uy * s, 1),
                    "x2": round(p0[0] + ux * (s + seg), 1), "y2": round(p0[1] + uy * (s + seg), 1)})
    return out


def lane_row(group, xs, y, labels, post_r=7):
    """rollover lanes with separator posts between and beside them"""
    out = [{"id": f"{group}{i + 1}", "type": "lane", "group": group, "x": x, "y": y, "label": labels[i]}
           for i, x in enumerate(xs)]
    gaps = [(xs[i] + xs[i + 1]) / 2 for i in range(len(xs) - 1)]
    edge = (xs[1] - xs[0]) / 2
    for i, x in enumerate([xs[0] - edge] + gaps + [xs[-1] + edge]):
        out.append({"id": f"{group}_post{i}", "type": "post", "x": x, "y": y - 8, "r": post_r})
    return out


def slings(top=740, bottom=840, x_in=92, kick_dx=62):
    """the standard pair above the flippers: a triangle each, the long face kicks"""
    left = [
        {"id": "sling_back_l", "type": "wall", "points": [[x_in, top], [x_in, bottom], [x_in + 60, bottom + 40]]},
        {"id": "sling_l", "type": "sling", "a": [x_in + 2, top - 2], "b": [x_in + kick_dx, bottom + 32]},
    ]
    return left + [mirror(e) for e in left]


# ── the base table ──
def base(outlanes=False):
    """walls as segments [x1,y1,x2,y2,e,kind]; flippers; the shooter lane"""
    w = []
    def seg(a, b, e=0.4, kind="wall"):
        w.append([round(a[0], 1), round(a[1], 1), round(b[0], 1), round(b[1], 1), e, kind])
    seg((20, 1100), (20, 320))
    pts = arc_points(320, 320, 300, math.pi, 2 * math.pi, 29)
    for a, b in zip(pts, pts[1:]):
        seg(a, b)
    seg((620, 320), (620, 1100))
    seg((580, 1100), (580, 370))
    seg((580, 370), (620, 330), 0.3, "gate")
    if outlanes:
        # outlane | inlane separator posts at x 70 / 530; guides start there
        seg((70, 880), (70, 900)); seg((530, 880), (530, 900))
        seg((70, 900), (178, 970)); seg((530, 900), (422, 970))
    else:
        seg((20, 860), (178, 970)); seg((580, 860), (422, 970))
    flippers = [
        {"id": "flip_l", "x": 186, "y": 982, "len": 92, "side": "left", "rest": 0.52, "up": -0.48},
        {"id": "flip_r", "x": 414, "y": 982, "len": 92, "side": "right", "rest": math.pi - 0.52, "up": math.pi + 0.48},
    ]
    return {"walls": w, "flippers": flippers, "lane_x": 600, "launch_y": 1040, "gate_y": 330, "outlanes": outlanes}


# ── distances ──
def d_pt_seg(px, py, ax, ay, bx, by):
    dx, dy = bx - ax, by - ay
    l2 = dx * dx + dy * dy
    t = 0 if l2 == 0 else max(0, min(1, ((px - ax) * dx + (py - ay) * dy) / l2))
    return math.hypot(px - (ax + t * dx), py - (ay + t * dy))


def d_seg_seg(a, b):
    def inter(p, q):
        def ccw(A, B, C): return (C[1] - A[1]) * (B[0] - A[0]) - (B[1] - A[1]) * (C[0] - A[0])
        A, B, C, D = (p[0], p[1]), (p[2], p[3]), (q[0], q[1]), (q[2], q[3])
        return (ccw(A, C, D) * ccw(B, C, D) < 0) and (ccw(A, B, C) * ccw(A, B, D) < 0)
    if inter(a, b):
        return 0.0
    return min(d_pt_seg(a[0], a[1], *b), d_pt_seg(a[2], a[3], *b), d_pt_seg(b[0], b[1], *a), d_pt_seg(b[2], b[3], *a))


def solids(table):
    """every solid thing as ('seg', x1,y1,x2,y2, half-thickness, id) or ('circ', x,y,r, id)"""
    out = []
    for i, w in enumerate(table["base"]["walls"]):
        if w[5] != "gate":
            out.append(("seg", w[0], w[1], w[2], w[3], 4, f"base{i}"))
    for el in table["elements"]:
        t = el["type"]
        if t == "wall":
            for a, b in zip(el["points"], el["points"][1:]):
                out.append(("seg", a[0], a[1], b[0], b[1], el.get("thick", 8) / 2, el["id"]))
        elif t in ("post", "bumper"):
            out.append(("circ", el["x"], el["y"], el["r"], el["id"]))
        elif t == "sling":
            out.append(("seg", *el["a"], *el["b"], 5, el["id"]))
        elif t == "flipper":
            out.append(("circ", el["x"], el["y"], 14, el["id"]))
        elif t in ("drop", "target", "gate"):
            out.append(("seg", el["x1"], el["y1"], el["x2"], el["y2"], 6 if t != "gate" else 3, el["id"]))
    return out


def gap(s1, s2):
    if s1[0] == "circ" and s2[0] == "circ":
        return math.dist(s1[1:3], s2[1:3]) - s1[3] - s2[3]
    if s1[0] == "seg" and s2[0] == "seg":
        return d_seg_seg(s1[1:5], s2[1:5]) - s1[5] - s2[5]
    c, s = (s1, s2) if s1[0] == "circ" else (s2, s1)
    return d_pt_seg(c[1], c[2], *s[1:5]) - c[3] - s[5]


def check(table):
    """problems: [(severity, text, (x, y))]"""
    probs = []
    S = solids(table)
    ids_of = {el["id"]: el for el in table["elements"]}
    ids = {}
    for el in table["elements"]:
        if el["id"] in ids:
            probs.append(("error", f"duplicate id {el['id']}", (el.get("x", 0), el.get("y", 0))))
        ids[el["id"]] = el
    # 1. gaps that wedge the ball: neither closed nor passable
    for i in range(len(S)):
        for j in range(i + 1, len(S)):
            a, b = S[i], S[j]
            if a[-1] == b[-1] or (a[-1].startswith("base") and b[-1].startswith("base")):
                continue
            if a[-1].split("_post")[0] == b[-1].split("_post")[0] and "_post" in a[-1] + b[-1]:
                continue
            ea, eb = ids_of.get(a[-1], {}), ids_of.get(b[-1], {})
            if ea.get("bank") and ea.get("bank") == eb.get("bank"):
                continue                                      # targets of one bank, side by side
            g = gap(a, b)
            if CLOSED < g < PASS:
                x, y = (a[1] + b[1]) / 2, (a[2] + b[2]) / 2
                probs.append(("error", f"gap {g:.0f} px between {a[-1]} and {b[-1]}: the ball wedges (needs <= {CLOSED:.0f} or >= {PASS})", (x, y)))
    # 2. inside the playfield
    for el in table["elements"]:
        if el["type"] == "ramp" and el.get("raised"):      # a raised ramp may cross the outline
            continue
        for (x, y) in points_of(el):
            if not inside(x, y):
                probs.append(("error", f"{el['id']} outside the playfield at ({x:.0f},{y:.0f})", (x, y)))
    # 3. the flippers' sweep must be clear
    for f in table["base"]["flippers"] + [e for e in table["elements"] if e["type"] == "flipper"]:
        for el in table["elements"]:
            if el["type"] in ("lane", "zone", "spinner", "ramp", "flipper") or el.get("id") == f.get("id"):
                continue
            for (x, y) in points_of(el):
                d = math.dist((x, y), (f["x"], f["y"]))
                if d < f["len"] + 2 * R:
                    a = math.atan2(y - f["y"], x - f["x"])
                    lo, hi = sorted((f["rest"], f["up"]))
                    a = a if lo <= a <= hi else a + 2 * math.pi if lo <= a + 2 * math.pi <= hi else a - 2 * math.pi
                    if lo - 0.15 <= a <= hi + 0.15:
                        probs.append(("error", f"{el['id']} in the sweep of flipper {f['id']}", (x, y)))
    # 3b. the drain between the resting flipper tips must let the ball through
    fl = table["base"]["flippers"]
    tips = [(f["x"] + f["len"] * math.cos(f["rest"]), f["y"] + f["len"] * math.sin(f["rest"])) for f in fl]
    g = math.dist(*tips) - 2 * 7
    if g < PASS:
        probs.append(("error", f"drain gap between the flipper tips {g:.0f} px < {PASS}", tips[0]))
    # 4. the launch path (lane top -> along the arch) must be clear
    for s in S:
        if s[-1].startswith("base"):
            continue
        pts = [(s[1], s[2])] + ([(s[3], s[4])] if s[0] == "seg" else [])
        for (x, y) in pts:
            if y < 330 and math.dist((x, y), (320, 320)) > 300 - PASS - (s[3] if s[0] == "circ" else s[5]):
                probs.append(("error", f"{s[-1]} blocks the launch path along the arch", (x, y)))
    # 5. references
    for el in table["elements"]:
        if el["type"] == "teleport" and el.get("to") not in ids:
            probs.append(("error", f"teleport {el['id']} goes to unknown {el.get('to')}", (el["x"], el["y"])))
        if el["type"] == "ramp" and len(el["path"]) < 2:
            probs.append(("error", f"ramp {el['id']} needs a path", tuple(el["entry"][:2])))
    return probs


def points_of(el):
    t = el["type"]
    if "x" in el and "y" in el:
        return [(el["x"], el["y"])]
    if t in ("drop", "target", "gate"):
        return [(el["x1"], el["y1"]), (el["x2"], el["y2"])]
    if t == "sling":
        return [tuple(el["a"]), tuple(el["b"])]
    if t == "wall":
        return [tuple(p) for p in el["points"]]
    if t in ("ramp", "mover"):
        return [tuple(p) for p in el["path"]]
    if t == "zone" and "rect" in el:
        x, y, w, h = el["rect"]
        return [(x, y), (x + w, y + h)]
    return []


def inside(x, y):
    if y < 320:
        return math.dist((x, y), (320, 320)) <= 300
    return 20 <= x <= 580 and y <= TH


# ── the tables ──
def common(outlanes=False, lanes=("A", "B", "C"), lane_group="top"):
    els = []
    els += lane_row(lane_group, [240, 320, 400], 175, list(lanes))
    els += slings()
    return els


def table_verkeer():
    """SPITSUUR: the table is a motorway. 5.5 lanes: two coming down on the left, three going up on the
    right (we drive on the right), a half-width hard shoulder with roadworks. The traffic itself (and
    the red car that ignores every rule) lives in the theme; the road's geometry is here."""
    # four road-name lanes a little higher up (the theme writes a road's name into them: A12, N234, A4)
    els = lane_row("top", [200, 280, 360, 440], 150, ["A", "1", "2", ""]) + slings()
    els += [{"id": "flitspaal", "type": "zone", "rect": [24, 330, 70, 160], "effect": "sensor", "art": "verkeer_speedcam"}]
    # roadworks on the hard shoulder: a drop bank of cones
    els += drop_bank("cone", [570, 470], [570, 650], 3)
    # the bus lane: a ramp from the left up over the top, out on the right
    # the bus lane, traced from the owner's sketch (2026-12-12): the mouth on the right (open
    # downwards, for a shot up the right side from the left flipper), up the right, over the top -
    # a little outside the outline on purpose, it's a raised road - down the left and out into the
    # left inlane, onto the left flipper
    # From the top on it may leave the board (owner, 2026-12-12): along the top, a full bend at the
    # top-left corner outside the outline, down outside the left edge, and a swoop back into the
    # inlane at the end with an anticurve, so it comes off fast and straight down the inlane.
    sketch = [[551, 395], [553, 320], [550, 279], [538, 241], [525, 201], [512, 159], [487, 121], [454, 88],
              [417, 53], [372, 24], [320, 16], [250, 13], [190, 15], [130, 22], [78, 38], [34, 64], [2, 102],
              [-16, 150], [-24, 210], [-26, 290], [-24, 400], [-20, 500], [-8, 570], [12, 620], [34, 656],
              [46, 684], [48, 712], [48, 736]]
    els += [{"id": "busbaan", "type": "ramp", "entry": [518, 395, 580, 395], "min_v": 700, "raised": True,
             "path": smooth(relax(sketch), 2),
             "exit_v": [0, 600]}]
    # y0..y1: the stretch of road you see, between the sign gantry and the viaduct
    road = {"x0": 20, "x1": 580, "y0": 196, "y1": 728, "dirs": [1, 1, -1, -1, -1], "shoulder": 0.5}
    return {"name": "flipper_verkeer", "slope": 6.5, "drag": 0.06, "base": base(), "elements": els, "road": road,
            "art": {"playfield": "verkeer_road", "panel": "verkeer_panel"}}


def table_winter():
    els = common(lanes=("I", "J", "S"))
    els += [{"id": f"sneeuwbal{i + 1}", "type": "bumper", "x": x, "y": y, "r": 32, "kick": 440, "art": "winter_snowball"}
            for i, (x, y) in enumerate([(240, 400), (400, 400), (320, 490)])]
    # the snowman: a standup target that takes three hits (it loses its hat, its head...)
    els += [{"id": "sneeuwpop", "type": "target", "x1": 470, "y1": 620, "x2": 530, "y2": 600, "hits": 3, "art": "winter_snowman"}]
    # icicles: a drop bank on the left wall
    els += drop_bank("ijs", [30, 520], [30, 700], 4)
    # ice on the lower middle (no rolling resistance, a slide), a snow drift top right (slow)
    els += [{"id": "ijsvlakte", "type": "zone", "rect": [180, 600, 280, 110], "effect": "ice"},
            {"id": "sneeuwduin", "type": "zone", "x": 470, "y": 300, "r": 60, "effect": "drag", "strength": 2.5}]
    els += [{"id": "strooiwagen", "type": "saucer", "x": 110, "y": 450, "hold": 1.4, "eject": [520, -260]}]
    # an upper flipper on the right wall (the right button), aiming at the snowman
    els += [{"id": "flip_ur", "type": "flipper", "x": 563, "y": 500, "len": 70, "side": "right",
             "rest": math.pi - 0.2, "up": math.pi + 0.6}]
    return {"name": "flipper_winter", "slope": 6.0, "drag": 0.05, "base": base(), "elements": els,
            "art": {"playfield": "winter_playfield", "panel": "winter_panel"}}


def table_kerst():
    els = common(lanes=("HO", "HO", "HO"))
    els += [{"id": f"bal{i + 1}", "type": "bumper", "x": x, "y": y, "r": 32, "kick": 480, "art": "kerst_bauble"}
            for i, (x, y) in enumerate([(220, 390), (420, 390), (320, 470)])]
    els += drop_bank("cadeau", [180, 640], [460, 640], 4)
    # the chimney (saucer) and a teleport: down the chimney, out at the tree
    els += [{"id": "schoorsteen", "type": "teleport", "x": 520, "y": 520, "to": "boom", "eject": [-120, 400], "art": "kerst_chimney"},
            {"id": "boom", "type": "saucer", "x": 110, "y": 560, "hold": 1.0, "eject": [420, -380], "art": "kerst_tree"}]
    # the sleigh ride: a ramp from the right inlane over the top to the left
    els += [{"id": "slee", "type": "ramp", "entry": [512, 700, 578, 700], "min_v": 700,
             "path": [[545, 690], [560, 420], [470, 200], [320, 140], [170, 200], [90, 400], [100, 560]],
             "exit_v": [150, 350], "art": "kerst_sleigh"}]
    els[-1]["path"][-1] = [96, 440]                           # out above the tree, not into it
    els += [{"id": "spinner", "type": "spinner", "x": 320, "y": 290, "w": 70}]
    return {"name": "flipper_kerst", "slope": 6.5, "drag": 0.06, "base": base(), "elements": els,
            "art": {"playfield": "kerst_playfield", "panel": "kerst_panel"}}


def table_kerstdief():
    els = common(lanes=("★", "★", "★"))
    els += [{"id": f"huis{i + 1}", "type": "bumper", "x": x, "y": y, "r": 30, "kick": 450, "art": "kerstdief_house"}
            for i, (x, y) in enumerate([(200, 470), (440, 470)])]
    # the thief walks the rooftops (a mover along a zigzag), the lantern is a magnet
    els += [{"id": "dief", "type": "mover", "path": [[110, 300], [250, 260], [390, 300], [530, 260]], "speed": 90,
             "r": 26, "loop": False, "art": "kerstdief_thief"}]
    els += [{"id": "lantaarn", "type": "zone", "x": 320, "y": 600, "r": 70, "effect": "magnet", "strength": 900,
             "art": "kerstdief_lantern"}]
    els += drop_bank("buit", [30, 560], [30, 720], 4)
    els += [{"id": "zak", "type": "saucer", "x": 520, "y": 640, "hold": 1.5, "eject": [-560, -300], "art": "kerstdief_sack"}]
    return {"name": "flipper_kerstdief", "slope": 6.5, "drag": 0.06, "base": base(outlanes=True), "elements": els
            + [{"id": "kickback", "type": "kickback", "x": 45, "y": 990, "v": 1500}],
            "art": {"playfield": "kerstdief_playfield", "panel": "kerstdief_panel"}}


TABLES = {"verkeer": table_verkeer, "winter": table_winter, "kerst": table_kerst, "kerstdief": table_kerstdief}


def preview(theme, table, probs):
    from PIL import Image, ImageDraw
    s = 1.0
    im = Image.new("RGB", (TW, TH), (40, 44, 52))
    d = ImageDraw.Draw(im)
    for w in table["base"]["walls"]:
        d.line(w[:4], fill=(200, 200, 200) if w[5] != "gate" else (120, 120, 200), width=8)
    for f in table["base"]["flippers"] + [e for e in table["elements"] if e["type"] == "flipper"]:
        for a, col in ((f["rest"], (240, 200, 60)), (f["up"], (120, 100, 40))):
            d.line([f["x"], f["y"], f["x"] + f["len"] * math.cos(a), f["y"] + f["len"] * math.sin(a)], fill=col, width=18)
    for el in table["elements"]:
        t = el["type"]
        if t == "wall":
            d.line([tuple(p) for p in el["points"]], fill=(200, 200, 200), width=el.get("thick", 8))
        elif t in ("post", "bumper"):
            d.ellipse([el["x"] - el["r"], el["y"] - el["r"], el["x"] + el["r"], el["y"] + el["r"]],
                      fill=(200, 80, 80) if t == "bumper" else (200, 200, 200))
        elif t == "sling":
            d.line([*el["a"], *el["b"]], fill=(240, 200, 60), width=10)
        elif t in ("drop", "target"):
            d.line([el["x1"], el["y1"], el["x2"], el["y2"]], fill=(255, 140, 40), width=12)
        elif t == "gate":
            d.line([el["x1"], el["y1"], el["x2"], el["y2"]], fill=(120, 120, 255), width=6)
        elif t in ("lane", "saucer", "teleport", "kickback"):
            r = 16 if t == "lane" else 22
            d.ellipse([el["x"] - r, el["y"] - r, el["x"] + r, el["y"] + r], outline=(240, 220, 80), width=3)
        elif t == "spinner":
            d.line([el["x"] - el["w"] / 2, el["y"], el["x"] + el["w"] / 2, el["y"]], fill=(180, 220, 255), width=6)
        elif t == "turntable":
            d.ellipse([el["x"] - el["r"], el["y"] - el["r"], el["x"] + el["r"], el["y"] + el["r"]], outline=(120, 200, 255), width=4)
        elif t == "zone":
            if "rect" in el:
                x, y, w, h = el["rect"]; d.rectangle([x, y, x + w, y + h], outline=(120, 255, 200), width=2)
            else:
                d.ellipse([el["x"] - el["r"], el["y"] - el["r"], el["x"] + el["r"], el["y"] + el["r"]], outline=(120, 255, 200), width=2)
        elif t == "ramp":
            d.line([tuple(p) for p in el["path"]], fill=(160, 120, 255), width=26)
            d.line(el["entry"], fill=(255, 255, 255), width=4)
        elif t == "mover":
            d.line([tuple(p) for p in el["path"]], fill=(255, 120, 200), width=2)
            p = el["path"][0]
            d.ellipse([p[0] - el["r"], p[1] - el["r"], p[0] + el["r"], p[1] + el["r"]], outline=(255, 120, 200), width=3)
        if "x" in el and "y" in el:
            d.text((el["x"] + 4, el["y"] + 4), el["id"], fill=(255, 255, 255))
    for sev, text, (x, y) in probs:
        d.ellipse([x - 18, y - 18, x + 18, y + 18], outline=(255, 40, 40), width=4)
    path = OUT / f"{theme}.png"
    im.save(path)
    return path


def main():
    cmd = sys.argv[1] if len(sys.argv) > 1 else "build"
    OUT.mkdir(parents=True, exist_ok=True)
    bad = 0
    for theme, fn in TABLES.items():
        t = fn()
        if cmd in ("build", "preview"):
            (OUT / f"{theme}.json").write_text(json.dumps(t, indent=1, ensure_ascii=False))
        probs = check(t)
        bad += sum(1 for p in probs if p[0] == "error")
        print(f"{theme}: {len(t['elements'])} elements, {len(probs)} problems")
        for sev, text, _ in probs:
            print(f"   {sev}: {text}")
        if cmd == "preview":
            print("   ->", preview(theme, t, probs))
    sys.exit(1 if bad and cmd == "check" else 0)


if __name__ == "__main__":
    main()
