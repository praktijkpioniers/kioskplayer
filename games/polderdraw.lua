-- polderdraw: what the pseudo-3D polder games share (POLDERPRIX, WAAIER): the scenery sprites,
-- colour-bucketed sprite drawing, and the far horizon.
local A = require "arcade"
local W = A.W
local fmt, cos, sin, pi = string.format, math.cos, math.sin, math.pi
local D = {}

-- ── sprites: polygons in units of the sprite's width (x -0.5..0.5, y up from the ground) ──
function D.circle(cx, cy, r, n)
    local p = {}
    for k = 0, (n or 10) - 1 do local a = k * 2 * pi / (n or 10); p[#p + 1] = { cx + r * cos(a), cy + r * sin(a) } end
    return p
end
function D.rect(x, y, w, h) return { { x, y }, { x + w, y }, { x + w, y + h }, { x, y + h } } end
local circle, rect = D.circle, D.rect
D.SPR = {
    populier = { w = 700, parts = { { "5A4632", { rect(-0.06, 0, 0.12, 0.6) } },
                                    { "2F6B2A", { { { -0.28, 0.4 }, { 0, 3.2 }, { 0.28, 0.4 }, { 0, 0.25 } } } } } },
    wilg = { w = 900, parts = { { "6B5A3E", { rect(-0.08, 0, 0.16, 0.55) } },
                                { "7FA05A", { circle(0, 0.85, 0.42, 12), circle(-0.25, 0.7, 0.25, 8), circle(0.25, 0.7, 0.25, 8) } } } },
    huis = { w = 1500, parts = { { "A0442E", { rect(-0.5, 0, 1, 0.55) } },
                                 { "3A3A44", { { { -0.56, 0.55 }, { 0.56, 0.55 }, { 0, 1.05 } } } },
                                 { "F2E6B0", { rect(-0.35, 0.15, 0.18, 0.2), rect(0.17, 0.15, 0.18, 0.2) } },
                                 { "5A3A20", { rect(-0.07, 0, 0.14, 0.32) } } } },
    schaap = { w = 300, parts = { { "F2F0E8", { circle(0, 0.35, 0.32, 10), circle(-0.22, 0.4, 0.2, 8), circle(0.22, 0.4, 0.2, 8) } },
                                  { "2A2A2A", { circle(0.42, 0.45, 0.14, 8), rect(-0.2, 0, 0.07, 0.18), rect(0.15, 0, 0.07, 0.18) } } } },
    koe = { w = 500, parts = { { "F4F4F0", { rect(-0.45, 0.25, 0.85, 0.4) } },
                               { "202020", { rect(-0.3, 0.3, 0.22, 0.3), rect(0.1, 0.4, 0.18, 0.22), rect(0.38, 0.45, 0.2, 0.22),
                                             rect(-0.42, 0, 0.08, 0.27), rect(0.3, 0, 0.08, 0.27) } } } },
    hm = { w = 120, parts = { { "F4F4F4", { rect(-0.5, 0, 1, 3.2) } }, { "C83C32", { rect(-0.5, 2.6, 1, 0.5) } } } },
    riet = { w = 600, parts = { { "8C8A4A", { { { -0.5, 0 }, { -0.35, 0.7 }, { -0.25, 0 }, { -0.1, 0.9 }, { 0, 0 }, { 0.12, 0.75 },
                                               { 0.22, 0 }, { 0.35, 0.85 }, { 0.5, 0 } } } } } },
    fort = { w = 5000, parts = { { "5E8C3A", { { { -0.5, 0 }, { -0.3, 0.32 }, { 0.3, 0.32 }, { 0.5, 0 } } } },
                                 { "8A4B36", { rect(-0.16, 0, 0.32, 0.22) } },
                                 { "3A2A22", { rect(-0.06, 0, 0.12, 0.14) } } } },
}
-- a windmill: its sails turn (built each frame)
D.MOLEN_W = 1400
function D.molen_parts(t)
    local sails = {}
    local hx, hy = 0, 1.45
    for k = 0, 3 do
        local a = t * 1.2 + k * pi / 2
        local ca, sa = cos(a), sin(a)
        local function p(u, v) return { hx + u * ca - v * sa, hy + u * sa + v * ca } end
        sails[#sails + 1] = { p(0.05, -0.04), p(0.95, -0.04), p(0.95, 0.14), p(0.05, 0.14) }
    end
    return { { "4A4038", { { { -0.32, 0 }, { -0.18, 1.45 }, { 0.18, 1.45 }, { 0.32, 0 } } } },
             { "2E2A26", { { { -0.22, 1.4 }, { 0, 1.7 }, { 0.22, 1.4 } } } },
             { "D8D0C0", sails } }
end

-- one sprite: parts drawn at screen (sx, sy), width px, cut off below clip_y (the hill in front;
-- points clamped, near enough for these shapes). Parts go into colour buckets `bk` (one ASS
-- event per colour: libass redraws every event each frame, ~0.5 ms each on borg's display)
function D.new_buckets() return { order = {}, map = {} } end
function D.sprite(bk, parts, sx, sy, px, clip_y)
    -- too small, behind the hill, off the screen, or so close it would be thousands of pixels big
    if px < 2 or px > W or sy - px * 4 > clip_y or sx + px < 0 or sx - px > W then return end
    for _, part in ipairs(parts) do
        local col = part[1]
        local p = bk.map[col]
        if not p then p = {}; bk.map[col] = p; bk.order[#bk.order + 1] = col end
        for _, poly in ipairs(part[2]) do
            local y = sy - poly[1][2] * px
            p[#p + 1] = fmt("m %d %d", sx + poly[1][1] * px, y < clip_y and y or clip_y)
            for k = 2, #poly do
                y = sy - poly[k][2] * px
                p[#p + 1] = fmt(" l %d %d", sx + poly[k][1] * px, y < clip_y and y or clip_y)
            end
            p[#p + 1] = " "
        end
        A.objects = A.objects + 1
    end
end
function D.flush(out, bk)
    for _, col in ipairs(bk.order) do out[#out + 1] = A.shape(col, table.concat(bk.map[col])) end
end

function D.horizon_path()
    -- far away: a line of trees, a church, windmills (repeats every 1920 px)
    local p = { "m 0 40 " }
    for x = 0, 1920, 60 do p[#p + 1] = fmt("l %d %d l %d %d ", x + 20, 40 - 14 - (x * 7 % 13), x + 60, 40) end
    p[#p + 1] = "l 1920 60 l 0 60 "
    p[#p + 1] = "m 600 40 l 600 -30 l 610 -60 l 620 -30 l 620 40 "                -- a church tower
    for _, x in ipairs({ 250, 1300, 1650 }) do
        p[#p + 1] = fmt("m %d 40 l %d 5 l %d 5 l %d 40 ", x - 10, x - 5, x + 5, x + 10)
        p[#p + 1] = fmt("m %d 0 l %d -28 l %d -26 l %d 2 ", x - 2, x - 22, x - 18, x + 2)
        p[#p + 1] = fmt("m %d 0 l %d 26 l %d 28 l %d 2 ", x + 2, x + 22, x + 18, x - 2)
    end
    return table.concat(p)
end


-- a polygon cut to the screen's sides (x within -CUT..W+CUT; Sutherland-Hodgman on two vertical
-- lines): exact on screen. Near the camera the dike's slopes and the water reach thousands of px
-- sideways, and libass pays for every px of a shape, on screen or not.
local CUT = 40
local function clipx(pts, side)
    local out, n = {}, #pts
    local bound = side > 0 and W + CUT or -CUT
    local function inside(p) return side > 0 and p[1] <= bound or side < 0 and p[1] >= bound end
    for k = 1, n do
        local a, b = pts[k], pts[k % n + 1]
        local ia, ib = inside(a), inside(b)
        if ia then out[#out + 1] = a end
        if ia ~= ib then
            local f = (bound - a[1]) / (b[1] - a[1])
            out[#out + 1] = { bound, a[2] + (b[2] - a[2]) * f }
        end
    end
    return out
end
function D.poly(b, pts)
    pts = clipx(clipx(pts, 1), -1)
    if #pts < 3 then return end
    local q = { fmt("m %d %d", pts[1][1], pts[1][2]) }
    for k = 2, #pts do q[#q + 1] = fmt(" l %d %d", pts[k][1], pts[k][2]) end
    q[#q + 1] = " "
    b[#b + 1] = table.concat(q)
end
local LO, HI = -CUT, W + CUT
function D.quad4(b, x1, y1, x2, y2, x3, y3, x4, y4)       -- the common case needs no tables
    if x1 >= LO and x1 <= HI and x2 >= LO and x2 <= HI and x3 >= LO and x3 <= HI and x4 >= LO and x4 <= HI then
        b[#b + 1] = fmt("m %d %d l %d %d %d %d %d %d ", x1, y1, x2, y2, x3, y3, x4, y4)
    elseif not ((x1 < LO and x2 < LO and x3 < LO and x4 < LO) or (x1 > HI and x2 > HI and x3 > HI and x4 > HI)) then
        D.poly(b, { { x1, y1 }, { x2, y2 }, { x3, y3 }, { x4, y4 } })
    end
end
return D
