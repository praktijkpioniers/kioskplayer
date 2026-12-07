#!/usr/bin/env python3
"""Map data for games/retroscoop.lua, from Natural Earth (public domain, naturalearthdata.com).

    python3 tools/retroscoop_world.py <ne_110m_land.geojson> <ne_50m_land.geojson>
        -> games/retroscoop_world.lua

WORLD   the 1:110m land, simplified: the spinning globe (orthographic, drawn every frame)
EUROPE  the 1:50m land around the Netherlands, simplified: the zoom from the globe to Holland
LAND_1672   the islands of the Zuiderzee then: Urk, Schokland, Marken.
WATER_1672  water that is land now: the Zuiderzee (Flevoland, the Noordoostpolder and the
        Wieringermeer were drained in the 20th century) and the Haarlemmermeer (a lake until 1852).
        Drawn over the modern land, so the zoom shows the coast of 1672. Hand-drawn, approximate.
DOTS    a land mask, 1 row per 4 degrees of latitude, 1 char per 4 degrees of longitude: the
        dot-matrix wall map at JSX
CITIES  big cities (lon, lat, size): the lights on the night side - in 2026. In 1672 there are none.
Coordinates are stored as integers: degrees x 100.
"""
import json
import math
import sys
from pathlib import Path

OUT = Path(__file__).resolve().parents[1] / "games/retroscoop_world.lua"


def polys(path):
    d = json.loads(Path(path).read_text())
    for ft in d["features"]:
        g = ft["geometry"]
        for p in ([g["coordinates"]] if g["type"] == "Polygon" else g["coordinates"]):
            yield [tuple(pt) for pt in p[0]]          # outer ring only (no lakes)


def area(ring):
    return abs(sum(a[0] * b[1] - b[0] * a[1] for a, b in zip(ring, ring[1:] + ring[:1]))) / 2


def simplify(ring, eps):
    """Douglas-Peucker"""
    if len(ring) < 4:
        return ring
    def rec(pts):
        a, b = pts[0], pts[-1]
        dx, dy = b[0] - a[0], b[1] - a[1]
        l = math.hypot(dx, dy) or 1e-12
        best, bi = -1, 0
        for i in range(1, len(pts) - 1):
            p = pts[i]
            d = abs(dy * p[0] - dx * p[1] + b[0] * a[1] - b[1] * a[0]) / l
            if d > best:
                best, bi = d, i
        if best > eps:
            return rec(pts[:bi + 1])[:-1] + rec(pts[bi:])
        return [a, b]
    # a closed ring (first == last) has no line to measure from: split it at the point farthest
    # from the start and simplify both halves
    far = max(range(len(ring)), key=lambda i: math.dist(ring[0], ring[i]))
    return rec(ring[:far + 1])[:-1] + rec(ring[far:])


def clip(ring, x0, y0, x1, y1):
    """Sutherland-Hodgman against a lon/lat box"""
    def edge(pts, inside, cut):
        out = []
        for i, cur in enumerate(pts):
            prev = pts[i - 1]
            if inside(cur):
                if not inside(prev):
                    out.append(cut(prev, cur))
                out.append(cur)
            elif inside(prev):
                out.append(cut(prev, cur))
        return out
    def at_x(x):
        return lambda p, q: (x, p[1] + (q[1] - p[1]) * (x - p[0]) / (q[0] - p[0]))
    def at_y(y):
        return lambda p, q: (p[0] + (q[0] - p[0]) * (y - p[1]) / (q[1] - p[1]), y)
    pts = ring
    for inside, cut in ((lambda p: p[0] >= x0, at_x(x0)), (lambda p: p[0] <= x1, at_x(x1)),
                        (lambda p: p[1] >= y0, at_y(y0)), (lambda p: p[1] <= y1, at_y(y1))):
        if not pts:
            break
        pts = edge(pts, inside, cut)
    return pts


def lua_rings(rings):
    out = []
    for r in rings:
        out.append("{" + ",".join(f"{round(x * 100)},{round(y * 100)}" for x, y in r) + "}")
    return "{\n" + ",\n".join(out) + "\n}"


def inside(pt, ring):
    x, y = pt
    c = False
    for (ax, ay), (bx, by) in zip(ring, ring[1:] + ring[:1]):
        if (ay > y) != (by > y) and x < ax + (bx - ax) * (y - ay) / (by - ay):
            c = not c
    return c


# water of 1672 (lon, lat), approximate: the Zuiderzee from the Marsdiep to Amsterdam, Harderwijk,
# Kampen, Lemmer and Stavoren (over today's IJsselmeer, Flevoland, Noordoostpolder, Wieringermeer)
ZUIDERZEE = [  # Den Oever -> the Wieringermeer (sea then) -> Medemblik, Enkhuizen, Hoorn, Edam, Monnickendam,
              # the IJ at Amsterdam, Muiden, Huizen, Harderwijk, Elburg, Kampen, Vollenhove, Blokzijl, Kuinre,
              # Lemmer, Stavoren, Hindeloopen, Makkum, and back along today's Afsluitdijk
    (5.03, 52.93), (4.95, 52.88), (4.94, 52.82), (4.99, 52.78), (5.10, 52.77), (5.20, 52.73), (5.29, 52.70),
    (5.27, 52.66), (5.13, 52.63), (5.06, 52.63), (5.07, 52.56), (5.06, 52.51), (5.04, 52.45), (4.99, 52.40),
    (4.93, 52.385), (5.00, 52.37), (5.07, 52.34), (5.17, 52.33), (5.24, 52.30), (5.40, 52.27), (5.55, 52.32),
    (5.62, 52.35), (5.72, 52.40), (5.83, 52.45), (5.86, 52.53), (5.85, 52.60), (5.89, 52.66), (5.95, 52.68),
    (5.96, 52.73), (5.84, 52.79), (5.71, 52.84), (5.55, 52.86), (5.36, 52.88), (5.40, 52.94), (5.40, 53.05),
    (5.33, 53.08), (5.17, 53.00)]
HAARLEMMERMEER = [(4.55, 52.33), (4.62, 52.37), (4.70, 52.36), (4.78, 52.32), (4.75, 52.26),
                  (4.66, 52.23), (4.58, 52.25)]

ISLANDS_1672 = [  # islands in the Zuiderzee then: Urk, Schokland, Marken (drawn over the water)
    [(5.585, 52.655), (5.605, 52.672), (5.625, 52.665), (5.615, 52.648), (5.595, 52.645)],
    [(5.755, 52.610), (5.765, 52.640), (5.778, 52.660), (5.786, 52.655), (5.775, 52.625), (5.762, 52.605)],
    [(5.06, 52.455), (5.10, 52.468), (5.15, 52.462), (5.13, 52.447), (5.08, 52.445)],
]

CITIES = [  # lon, lat, size 1..3: the lights of 2026
    (4.90, 52.37, 3), (4.48, 51.92, 2), (4.30, 52.08, 2), (5.12, 52.09, 2), (5.48, 51.44, 1), (6.57, 53.22, 1),
    (4.35, 50.85, 2), (4.40, 51.22, 2), (2.35, 48.86, 3), (-0.13, 51.51, 3), (-2.24, 53.48, 2), (-1.90, 52.48, 2),
    (-3.19, 55.95, 1), (-6.26, 53.35, 2), (13.40, 52.52, 3), (10.00, 53.55, 2), (11.58, 48.14, 2), (6.96, 50.94, 2),
    (8.68, 50.11, 2), (7.47, 51.51, 3), (9.18, 48.78, 1), (12.57, 55.68, 2), (18.07, 59.33, 2), (10.75, 59.91, 1),
    (24.94, 60.17, 1), (21.01, 52.23, 2), (14.42, 50.09, 2), (16.37, 48.21, 2), (19.04, 47.50, 2), (26.10, 44.43, 2),
    (23.32, 42.70, 1), (23.73, 37.98, 2), (28.98, 41.01, 3), (12.50, 41.90, 2), (9.19, 45.46, 3), (14.27, 40.85, 2),
    (-3.70, 40.42, 3), (2.17, 41.39, 2), (-9.14, 38.72, 2), (5.37, 43.30, 1), (4.84, 45.76, 1), (37.62, 55.76, 3),
    (30.32, 59.94, 2), (30.52, 50.45, 2), (-74.0, 40.71, 3), (-87.63, 41.88, 3), (-118.24, 34.05, 3), (-122.42, 37.77, 2),
    (-77.04, 38.90, 2), (-71.06, 42.36, 2), (-95.37, 29.76, 2), (-80.19, 25.76, 2), (-79.38, 43.65, 2), (-73.57, 45.50, 2),
    (-99.13, 19.43, 3), (-46.63, -23.55, 3), (-43.17, -22.91, 3), (-58.38, -34.60, 3), (-70.65, -33.45, 2), (-77.04, -12.05, 2),
    (-74.07, 4.71, 2), (31.24, 30.04, 3), (3.38, 6.52, 3), (28.05, -26.20, 2), (36.82, -1.29, 1), (55.27, 25.20, 2),
    (51.39, 35.69, 2), (72.88, 19.08, 3), (77.21, 28.61, 3), (88.36, 22.57, 3), (80.27, 13.08, 2), (90.41, 23.81, 3),
    (100.50, 13.76, 3), (106.85, -6.21, 3), (103.82, 1.35, 2), (121.47, 31.23, 3), (116.41, 39.90, 3), (114.17, 22.32, 3),
    (113.26, 23.13, 3), (104.07, 30.57, 2), (126.98, 37.57, 3), (139.69, 35.69, 3), (135.50, 34.69, 2), (121.57, 25.03, 2),
    (151.21, -33.87, 2), (144.96, -37.81, 2), (174.76, -36.85, 1), (67.01, 24.86, 3), (74.36, 31.55, 2), (44.37, 33.31, 2),
]


def main():
    world = []
    for r in polys(sys.argv[1]):
        if area(r) < 1.5:                               # small islands: invisible on the globe
            continue
        s = simplify(r, 0.45)
        if len(s) >= 4:
            world.append(s)
    europe = []
    for r in polys(sys.argv[2]):
        c = clip(r, -12, 35, 32, 64)
        if len(c) < 3 or area(c) < 0.004:
            continue
        s = simplify(c, 0.012)
        if len(s) >= 4:
            europe.append(s)
    # the dot map: 4 x 4 degree cells, land if the centre is on land
    land = list(polys(sys.argv[1]))
    rows = []
    for lat in range(78, -58, -4):
        row = ""
        for lon in range(-178, 180, 4):
            row += "X" if any(inside((lon, lat), r) for r in land) else "."
        rows.append(row)
    n_w, n_e = sum(len(r) for r in world), sum(len(r) for r in europe)
    lua = ["-- generated by tools/retroscoop_world.py from Natural Earth (public domain) - do not edit",
           f"-- WORLD {len(world)} rings / {n_w} points, EUROPE {len(europe)} rings / {n_e} points; degrees x 100",
           "local M = {}",
           "M.WORLD = " + lua_rings(world),
           "M.EUROPE = " + lua_rings(europe),
           "M.WATER_1672 = " + lua_rings([ZUIDERZEE, HAARLEMMERMEER]),
           "M.LAND_1672 = " + lua_rings(ISLANDS_1672),
           "M.DOTS = {\n" + ",\n".join(f'"{r}"' for r in rows) + "\n}",
           "M.DOTS_LAT0, M.DOTS_LON0, M.DOTS_STEP = 78, -178, 4",
           "M.CITIES = {" + ",".join(f"{{{round(x * 100)},{round(y * 100)},{s}}}" for x, y, s in CITIES) + "}",
           "return M", ""]
    OUT.write_text("\n".join(lua))
    print(f"{OUT}: world {len(world)} rings {n_w} pts, europe {len(europe)} rings {n_e} pts, "
          f"{OUT.stat().st_size // 1024} kB")
    for r in rows:
        print("   ", r)


if __name__ == "__main__":
    main()
