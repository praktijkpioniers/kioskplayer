-- RETROSCOOP: hack the museum screen, reach a secret satellite, find an alien probe behind the
-- Moon, take its quantum line to planet Ooglo 354 light years away, and look through their giant
-- telescope back at the Earth: because light needs 354 years to get there, they see us as we
-- were 354 years ago - today minus 354 years. In 2026 that is 1672: the Rampjaar, the Hollandse
-- Waterlinie under water.
--
-- Two modes. Nobody playing: an animated trailer, over and over (attract). A press: the story,
-- interactive. Choices are two buttons; there are no wrong answers that stop you - a poor choice
-- gets a remark, then the story works around it and goes on. A press also speeds the text up.
-- Teaches: light speed (looking = looking back in time), what entanglement can and cannot do
-- (the one made-up step is said to be made up), primes as a sign of intelligence, the Wow!
-- signal, Dwingeloo, the coast of 1672 (no Flevoland), the Waterlinie, and what really
-- happened on the date shown (an almanac per month, below).
--
-- Art: vector scenes drawn every frame (globe from Natural Earth: retroscoop_world.lua), and
-- homeAI paintings (games/art/<name>.png; tools/pinball_art.py with ART_SPEC=games/art/
-- retroscoop_art.json) loaded as the paused mpv file and slowly zoomed by mpv itself (free).
-- Without the paintings, vector stand-ins are drawn.
--
--   mpv --force-window=yes --no-osc --script=games/retroscoop.lua \
--       "av://lavfi:color=c=0x101018:s=1920x1080:r=5" --pause
local mp = require "mp"
local msg = require "mp.msg"
package.path = (debug.getinfo(1, "S").source:match("^@(.*/)") or "./") .. "?.lua;" .. package.path
local A = require "arcade"
local WD = require "retroscoop_world"

local W, H = A.W, A.H
local fmt = string.format
local sin, cos, pi, sqrt, floor, abs, max, min = math.sin, math.cos, math.pi, math.sqrt, math.floor, math.abs, math.max, math.min
local atan2 = math.atan2 or function(y, x) return math.atan(y, x) end
local DIR = (debug.getinfo(1, "S").source:match("^@(.*/)") or "./")
local MONO, SANS = "DejaVu Sans Mono", "DejaVu Sans"
local LY = 354                                   -- Ooglo's distance in light years
local D2R = pi / 180
local now = A.now
local NO = {}

-- ════════════════════════ dates, the sun, the almanac ════════════════════════
local MONTHS = { "januari", "februari", "maart", "april", "mei", "juni", "juli", "augustus", "september",
                 "oktober", "november", "december" }
local DAYS = { "zondag", "maandag", "dinsdag", "woensdag", "donderdag", "vrijdag", "zaterdag" }
local function weekday(y, m, d)              -- 0 = Sunday, Gregorian (Holland used it since 1583)
    local t = { 0, 3, 2, 5, 0, 3, 5, 1, 4, 6, 2, 4 }
    if m < 3 then y = y - 1 end
    return (y + floor(y / 4) - floor(y / 100) + floor(y / 400) + t[m] + d) % 7
end
local function leap(y) return (y % 4 == 0 and y % 100 ~= 0) or y % 400 == 0 end
local function seen()                        -- the date and time the light now arriving at Ooglo left
    local t = os.date("*t")
    local y, d = t.year - LY, t.day
    if t.month == 2 and d == 29 and not leap(y) then d = 28 end
    return { year = y, month = t.month, day = d, hour = t.hour, min = t.min, now = t.year }
end
local function seen_text(s) return fmt("%s %d %s %d", DAYS[weekday(s.year, s.month, s.day) + 1], s.day, MONTHS[s.month], s.year) end

-- the sun right now: the point on the Earth where it stands overhead (equation of time ignored)
local function subsolar()
    local u = os.date("!*t")
    local hours = u.hour + u.min / 60 + u.sec / 3600
    return -15 * (hours - 12), -23.44 * cos(2 * pi / 365 * (u.yday + 10))
end
local function sun_altitude(lon, lat)
    local slon, slat = subsolar()
    local c = sin(lat * D2R) * sin(slat * D2R) + cos(lat * D2R) * cos(slat * D2R) * cos((lon - slon) * D2R)
    return math.asin(max(-1, min(1, c))) / D2R
end
local function holland_night() return sun_altitude(5.2, 52.2) < -6 end

-- ALMANAC: what the Retroscoop shows on the date seen. Facts kept general on purpose; please
-- check with the museum before the line about a month is relied on. Lines: { text, text }.
local function almanac(s)
    local y, m, d = s.year, s.month, s.day
    if y < 1672 or (y == 1672 and m < 6) then
        return { "De Republiek houdt haar adem in: oorlog dreigt", "met Frankrijk, Engeland, Münster en Keulen." }
    elseif y == 1672 and m == 6 then
        return { "Het Franse leger trekt het land in. Holland zet", "het land onder water: de Hollandse Waterlinie." }
    elseif y == 1672 and m < 12 then
        return { "Het water staat. Het Franse leger zit in Utrecht,", "maar komt niet door de Waterlinie." }
    elseif y == 1672 and d < 20 then
        return { "Het wordt koud. Als het water bevriest, kan de", "vijand eroverheen lopen. Iedereen kijkt naar het ijs." }
    elseif y == 1672 then
        return { "De Fransen proberen over het ijs Holland in te komen.", "Dan gaat het dooien: ze moeten terug." }
    elseif y == 1673 and m <= 8 then
        return { "Het water houdt de Fransen nog altijd tegen.", "Holland blijft vrij." }
    elseif y == 1673 then
        return { "Prins Willem III gaat in de aanval. Eind 1673", "trekken de Fransen zich terug." }
    else
        return { "De Fransen zijn weg. Het Rampjaar is voorbij:", "de Waterlinie heeft Holland gered." }
    end
end
local function winter_view(s) return s.month == 12 or s.month <= 2 end

-- ════════════════════════ drawing helpers ════════════════════════
local function al(a) return max(0, min(255, floor(a))) end
local function bgr(c) return c:sub(5, 6) .. c:sub(3, 4) .. c:sub(1, 2) end
-- a filled shape; o: x, y, alpha, blur, bord, bcol, balpha
local function sh(col, path, o)
    if not path or path == "" then return nil end
    o = o or NO
    return fmt("{\\an7\\pos(%d,%d)\\bord%s\\shad0\\blur%s\\1c&H%s&\\1a&H%02X&\\3c&H%s&\\3a&H%02X&\\p1}%s{\\p0}",
        o.x or 0, o.y or 0, o.bord or 0, o.blur or 0, bgr(col), al(o.alpha or 0), bgr(o.bcol or col),
        al(o.balpha or o.alpha or 0), path)
end
-- only the outline of a path, w px wide
local function ln(col, path, w, o)
    if not path or path == "" then return nil end
    o = o or NO
    return fmt("{\\an7\\pos(%d,%d)\\bord%s\\shad0\\blur%s\\1a&HFF&\\3c&H%s&\\3a&H%02X&\\p1}%s{\\p0}",
        o.x or 0, o.y or 0, w, o.blur or 0, bgr(col), al(o.alpha or 0), path)
end
-- text; o: font, alpha, bord, bcol, balpha, blur, sp (letter spacing), bold, italic, rot
local function tx(x, y, an, size, col, s, o)
    o = o or NO
    return fmt("{\\an%d\\pos(%d,%d)\\fn%s\\fs%d\\bord%s\\shad0\\b%d\\i%d\\fsp%s\\blur%s\\frz%s\\1c&H%s&\\1a&H%02X&\\3c&H%s&\\3a&H%02X&}%s",
        an, x, y, o.font or SANS, size, o.bord or 0, o.bold and 1 or 0, o.italic and 1 or 0, o.sp or 0, o.blur or 0,
        o.rot or 0, bgr(col), al(o.alpha or 0), bgr(o.bcol or "000000"), al(o.balpha or 0), s)
end
-- glowing text: a soft halo, then the letters
local function glow(out, x, y, an, size, col, s, o)
    o = o or NO
    out[#out + 1] = tx(x, y, an, size, col, s, { font = o.font, sp = o.sp, bold = o.bold, bord = size * 0.12,
        bcol = col, blur = size * 0.25, alpha = 255, balpha = al(150 + (o.alpha or 0) * 0.4) })
    out[#out + 1] = tx(x, y, an, size, o.core or col, s, { font = o.font, sp = o.sp, bold = o.bold, alpha = o.alpha })
end
local rect, circle = A.rect, A.circle
local function ellipse(x, y, rx, ry)
    local k, l = rx * 0.5523, ry * 0.5523
    return fmt("m %d %d b %d %d %d %d %d %d b %d %d %d %d %d %d b %d %d %d %d %d %d b %d %d %d %d %d %d ",
        x + rx, y, x + rx, y + l, x + k, y + ry, x, y + ry, x - k, y + ry, x - rx, y + l, x - rx, y,
        x - rx, y - l, x - k, y - ry, x, y - ry, x + k, y - ry, x + rx, y - l, x + rx, y)
end
local function poly(pts)                          -- {x1, y1, x2, y2, ...}
    local o = {}
    for i = 1, #pts, 2 do o[#o + 1] = fmt("%d %d", pts[i], pts[i + 1]) end
    return "m " .. o[1] .. " l " .. table.concat(o, " ", 2) .. " "
end
-- points in local coordinates, scaled by s, turned by a, moved to x, y
local function tpoly(pts, x, y, s, a)
    local c, sn = cos(a or 0), sin(a or 0)
    local o = {}
    for i = 1, #pts, 2 do
        local px, py = pts[i] * s, pts[i + 1] * s
        o[#o + 1] = fmt("%d %d", x + px * c - py * sn, y + px * sn + py * c)
    end
    return "m " .. o[1] .. " l " .. table.concat(o, " ", 2) .. " "
end
local function seg(x1, y1, x2, y2, w)
    local dx, dy = x2 - x1, y2 - y1
    local l = sqrt(dx * dx + dy * dy)
    if l < 1e-6 then return "" end
    local nx, ny = -dy / l * w / 2, dx / l * w / 2
    return fmt("m %d %d l %d %d %d %d %d %d ", x1 + nx, y1 + ny, x2 + nx, y2 + ny, x2 - nx, y2 - ny, x1 - nx, y1 - ny)
end
local function polyline(pts, w)
    local o = {}
    for i = 1, #pts - 3, 2 do o[#o + 1] = seg(pts[i], pts[i + 1], pts[i + 2], pts[i + 3], w) end
    return table.concat(o)
end
local function hexp(x, y, r, rot)
    local p = {}
    for i = 0, 5 do
        local a = (rot or 0) + i * pi / 3
        p[#p + 1] = x + r * cos(a); p[#p + 1] = y + r * sin(a)
    end
    return poly(p)
end
local function rot_ellipse(x, y, rx, ry, a, n)
    local p = {}
    local c, s = cos(a), sin(a)
    for i = 0, (n or 32) - 1 do
        local t = 2 * pi * i / (n or 32)
        local ex, ey = rx * cos(t), ry * sin(t)
        p[#p + 1] = x + ex * c - ey * s; p[#p + 1] = y + ex * s + ey * c
    end
    return poly(p)
end
local function ease(f) f = max(0, min(1, f)) return f * f * (3 - 2 * f) end
local function lerp(a, b, f) return a + (b - a) * f end
local function rnd(seed)                          -- a small deterministic random
    local s = seed
    return function() s = (s * 1103515245 + 12345) % 2147483648; return s / 2147483648 end
end
-- UTF-8 characters of a string (for typing text out letter by letter)
local function chars(s)
    local c = {}
    for ch in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do c[#c + 1] = ch end
    return c
end

-- ════════════════════════ sky ════════════════════════
local STARS = {}
do
    local r = rnd(1672)
    for i = 1, 320 do STARS[i] = { r() * W, r() * H, (r() < 0.08) and 3 or ((r() < 0.35) and 2 or 1) } end
end
local MILKY = {}
do
    local r = rnd(354)
    for i = 1, 26 do
        local f = i / 26
        MILKY[i] = { lerp(-100, W + 100, f) + (r() - 0.5) * 120, lerp(H * 0.85, H * 0.05, f) + (r() - 0.5) * 140, 90 + r() * 160 }
    end
end
local star_paths = {}
local function stars(out, ox, oy, dim)
    if not star_paths[1] then
        local p = { {}, {}, {} }
        for _, s in ipairs(STARS) do
            local t = s[3]
            p[t][#p[t] + 1] = t == 3 and circle(s[1], s[2], 2.6) or rect(s[1], s[2], t, t)
        end
        for t = 1, 3 do star_paths[t] = table.concat(p[t]) end
        local m = {}
        for _, b in ipairs(MILKY) do m[#m + 1] = ellipse(b[1], b[2], b[3], b[3] * 0.55) end
        star_paths.milky = table.concat(m)
    end
    local t = now()
    out[#out + 1] = sh("8C7CC8", star_paths.milky, { x = ox, y = oy, alpha = 236 + (dim or 0) * 0.07, blur = 40 })
    for k = 1, 3 do
        local tw = 40 + 40 * sin(t * (0.7 + k * 0.9) + k)
        out[#out + 1] = sh(k == 3 and "FFF4DC" or "DCE6FF", star_paths[k], { x = ox, y = oy, alpha = (k == 1 and 90 or 30) + tw * 0.5 + (dim or 0) })
    end
    out[#out + 1] = sh("FFFFFF", star_paths[3], { x = ox, y = oy, alpha = 170 + 60 * sin(t * 2.3), blur = 6, bord = 3 })
end

local function glitch(out, amount, seed)       -- torn slices, RGB split, black bands
    local r = rnd(seed or floor(now() * 24))
    local cy, mg, bk = {}, {}, {}
    local n = floor(amount * 26)
    for _ = 1, n do
        local y, h = r() * H, 4 + r() * 46 * amount
        local x = (r() - 0.5) * 300 * amount
        local w = W * (0.2 + r() * 0.8)
        local k = r()
        if k < 0.35 then cy[#cy + 1] = rect(x + r() * W * 0.5, y, w, h)
        elseif k < 0.7 then mg[#mg + 1] = rect(x + r() * W * 0.5, y, w, h)
        else bk[#bk + 1] = rect(0, y, W, h * 0.7) end
    end
    out[#out + 1] = sh("00FFF0", table.concat(cy), { alpha = 150 })
    out[#out + 1] = sh("FF2BD6", table.concat(mg), { alpha = 150 })
    out[#out + 1] = sh("000000", table.concat(bk), { alpha = 40 })
end

local scan_path
local function scanlines(out, alpha)
    if not scan_path then
        local p = {}
        for y = 0, H, 4 do p[#p + 1] = rect(0, y, W, 1) end
        scan_path = table.concat(p)
    end
    out[#out + 1] = sh("000000", scan_path, { alpha = alpha or 200 })
end
local function vignette(out, strength)
    out[#out + 1] = ln("000000", ellipse(W / 2, H / 2, W * 0.62, H * 0.66), 260, { blur = 120, alpha = 255 - (strength or 160) })
end
local function grain(out, amount)
    local r = rnd(floor(now() * 60) * 7 + 1)
    local wp, bp = {}, {}
    for _ = 1, floor(260 * amount) do
        local x, y, s = r() * W, r() * H, 1 + r() * 3
        if r() < 0.5 then wp[#wp + 1] = rect(x, y, s, s) else bp[#bp + 1] = rect(x, y, s, s) end
    end
    out[#out + 1] = sh("FFFFFF", table.concat(wp), { alpha = 170 })
    out[#out + 1] = sh("000000", table.concat(bp), { alpha = 150 })
end

-- ════════════════════════ the globe ════════════════════════
local PR = { l0 = 0, s0 = 0, c0 = 1 }
local function proj_setup(lon0, lat0) PR.l0, PR.s0, PR.c0 = lon0 * D2R, sin(lat0 * D2R), cos(lat0 * D2R) end
local function proj(lon, lat)                    -- orthographic: x right, y up, z towards us
    local la, dl = lat * D2R, lon * D2R - PR.l0
    local cl = cos(la)
    return cl * sin(dl), PR.c0 * sin(la) - PR.s0 * cl * cos(dl), PR.s0 * sin(la) + PR.c0 * cl * cos(dl)
end
-- clip a polygon (flat x, y list) to the screen (+ margin): libass makes a bitmap as big as the
-- whole outline, so a coast 10000 px wide costs ~50 ms a frame unless it is cut to what is seen
local CM = 24
local function clip_screen(p)
    local function pass(src, inside, cut)
        local out = {}
        local n = #src
        if n < 6 then return out end
        local px, py = src[n - 1], src[n]
        local pin = inside(px, py)
        for i = 1, n, 2 do
            local x, y = src[i], src[i + 1]
            local xin = inside(x, y)
            if xin ~= pin then
                local ix, iy = cut(px, py, x, y)
                out[#out + 1] = ix; out[#out + 1] = iy
            end
            if xin then out[#out + 1] = x; out[#out + 1] = y end
            px, py, pin = x, y, xin
        end
        return out
    end
    local x0, y0, x1, y1 = -CM, -CM, W + CM, H + CM
    p = pass(p, function(x) return x >= x0 end, function(ax, ay, bx, by) return x0, ay + (by - ay) * (x0 - ax) / (bx - ax) end)
    p = pass(p, function(x) return x <= x1 end, function(ax, ay, bx, by) return x1, ay + (by - ay) * (x1 - ax) / (bx - ax) end)
    p = pass(p, function(_, y) return y >= y0 end, function(ax, ay, bx, by) return ax + (bx - ax) * (y0 - ay) / (by - ay), y0 end)
    p = pass(p, function(_, y) return y <= y1 end, function(ax, ay, bx, by) return ax + (bx - ax) * (y1 - ay) / (by - ay), y1 end)
    return p
end
local function path_of(p, clip)
    if clip then p = clip_screen(p) end
    if #p < 6 then return nil end
    return poly(p)
end
local function ring_path(r, cx, cy, R)
    local p, any = {}, false
    local x0, x1, y0, y1 = 1e9, -1e9, 1e9, -1e9
    for i = 1, #r, 2 do
        local x, y, z = proj(r[i] / 100, r[i + 1] / 100)
        if z >= 0 then any = true
        else
            local l = sqrt(x * x + y * y)                 -- behind: onto the edge of the disc
            if l > 0 then x, y = x / l, y / l end
        end
        local X, Y = cx + R * x, cy - R * y
        if X < x0 then x0 = X end
        if X > x1 then x1 = X end
        if Y < y0 then y0 = Y end
        if Y > y1 then y1 = Y end
        p[#p + 1] = X; p[#p + 1] = Y
    end
    if not any or x1 < -50 or x0 > W + 50 or y1 < -50 or y0 > H + 50 then return nil end
    return path_of(p, x0 < -CM or y0 < -CM or x1 > W + CM or y1 > H + CM)
end
-- the night half of the disc: the visible half of the terminator, closed along the edge
local function night_path(cx, cy, R, sx, sy, sz)
    local lxy = sqrt(sx * sx + sy * sy)
    if lxy < 1e-3 then return sz < 0 and disc_path(cx, cy, R) or nil end
    local ax, ay, az = 0, 0, 1
    if abs(sz) > 0.9 then ax, ay, az = 1, 0, 0 end
    local ux, uy, uz = ay * sz - az * sy, az * sx - ax * sz, ax * sy - ay * sx
    local ul = sqrt(ux * ux + uy * uy + uz * uz)
    ux, uy, uz = ux / ul, uy / ul, uz / ul
    local vx, vy, vz = sy * uz - sz * uy, sz * ux - sx * uz, sx * uy - sy * ux
    local ta = atan2(-uz, vz)
    if uz * cos(ta + pi / 2) + vz * sin(ta + pi / 2) < 0 then ta = ta + pi end
    local N = 40
    local p = {}
    for i = 0, N do
        local th = ta + pi * i / N
        p[#p + 1] = { ux * cos(th) + vx * sin(th), uy * cos(th) + vy * sin(th) }
    end
    local function norm(a) a = a % (2 * pi) if a < 0 then a = a + 2 * pi end return a end
    local a_end, a_start = atan2(p[#p][2], p[#p][1]), atan2(p[1][2], p[1][1])
    local ccw = norm(a_start - a_end)
    local span = (norm(atan2(-sy, -sx) - a_end) < ccw) and ccw or -(2 * pi - ccw)
    for i = 1, N do
        local a = a_end + span * i / N
        p[#p + 1] = { cos(a), sin(a) }
    end
    local o = {}
    for _, q in ipairs(p) do o[#o + 1] = cx + R * q[1]; o[#o + 1] = cy - R * q[2] end
    return path_of(o, true)
end
-- a disc, cut to the screen (a full-screen rectangle once it covers everything)
local function disc_path(cx, cy, R)
    if R < 400 then return circle(cx, cy, R) end
    local far = 0
    for _, c in ipairs({ { 0, 0 }, { W, 0 }, { 0, H }, { W, H } }) do far = max(far, sqrt((c[1] - cx) ^ 2 + (c[2] - cy) ^ 2)) end
    if far < R then return rect(-CM, -CM, W + 2 * CM, H + 2 * CM) end
    local p = {}
    for i = 0, 95 do local a = 2 * pi * i / 96; p[#p + 1] = cx + R * cos(a); p[#p + 1] = cy + R * sin(a) end
    return path_of(p, true)
end
local CLOUDS = {}
do
    local r = rnd(42)
    for i = 1, 34 do CLOUDS[i] = { r() * 360 - 180, (r() - 0.5) * 140, 3 + r() * 7 } end
end
-- o: lights (2026 city lights), y1672 (the coast of 1672), sun (true: the real sun now),
-- night_alpha, clouds, land/ocean colours
local function globe(out, cx, cy, R, lon0, lat0, o)
    o = o or NO
    proj_setup(lon0, lat0)
    local small = R < 1500                          -- beyond that: the detailed Europe
    if R < 6 then
        out[#out + 1] = sh("CFE6FF", circle(cx, cy, max(2, R)), { blur = 2 })
        return
    end
    if small then out[#out + 1] = sh("5AA8FF", circle(cx, cy, R * 1.035), { alpha = 120, blur = min(30, max(4, R * 0.05)) }) end
    out[#out + 1] = sh(o.ocean or "0D3766", disc_path(cx, cy, R))
    local data = small and WD.WORLD or WD.EUROPE
    local lp = {}
    for _, r in ipairs(data) do
        local p = ring_path(r, cx, cy, R)
        if p then lp[#lp + 1] = p end
    end
    out[#out + 1] = sh(o.land or "4F7B3E", table.concat(lp), { bord = small and 1 or 2, bcol = o.coast or "9DB98A", balpha = 90 })
    if o.y1672 and not small then
        local wp, ip = {}, {}
        for _, r in ipairs(WD.WATER_1672) do wp[#wp + 1] = ring_path(r, cx, cy, R) end
        for _, r in ipairs(WD.LAND_1672) do ip[#ip + 1] = ring_path(r, cx, cy, R) end
        out[#out + 1] = sh(o.ocean or "0D3766", table.concat(wp), { bord = 2, bcol = o.coast or "9DB98A", balpha = 90 })
        out[#out + 1] = sh(o.land or "4F7B3E", table.concat(ip), { bord = 2, bcol = o.coast or "9DB98A", balpha = 90 })
    end
    if o.clouds ~= false and R < 700 or (o.clouds and small) then
        local cp = {}
        local drift = now() * 1.2
        for _, c in ipairs(CLOUDS) do
            local x, y, z = proj(c[1] + drift, c[2])
            if z > 0.05 then
                local rr = R * c[3] * D2R
                -- foreshortened: squeezed along the radius (towards the edge), full width along it
                cp[#cp + 1] = rot_ellipse(cx + R * x, cy - R * y, rr * (0.12 + 0.88 * z), rr * 1.3, atan2(-y, x), 14)
            end
        end
        out[#out + 1] = sh("FFFFFF", table.concat(cp), { alpha = 165, blur = min(4, max(2, R * 0.006)) })
    end
    local sx, sy, sz
    if o.sun ~= false then
        local slon, slat = subsolar()
        sx, sy, sz = proj(slon, slat)
        out[#out + 1] = sh("020814", night_path(cx, cy, R, sx, sy, sz), { alpha = o.night_alpha or 75, blur = min(6, max(2, R * 0.02)) })
        if o.lights then
            local lp2, gp = {}, {}
            for _, c in ipairs(WD.CITIES) do
                local x, y, z = proj(c[1] / 100, c[2] / 100)
                if z > 0.05 and x * sx + y * sy + z * sz < -0.04 then
                    local X, Y = cx + R * x, cy - R * y
                    local rr = max(1.2, R / 380 * (1 + c[3] * 0.8))
                    lp2[#lp2 + 1] = circle(X, Y, rr)
                    gp[#gp + 1] = circle(X, Y, rr * 3)
                end
            end
            out[#out + 1] = sh("FFB840", table.concat(gp), { alpha = 190, blur = 4 })
            out[#out + 1] = sh("FFE6A0", table.concat(lp2), { blur = 1 })
        end
    end
    if small then
        if sz and sz > -0.2 then
            out[#out + 1] = sh("FFFFFF", circle(cx + R * sx * 0.55, cy - R * sy * 0.55, R * 0.28), { alpha = 222, blur = min(40, R * 0.14) })
        end
        out[#out + 1] = ln("000814", circle(cx, cy, R * 0.985), min(30, R * 0.05), { alpha = 110, blur = min(30, R * 0.05) })
        out[#out + 1] = ln("8CC8FF", circle(cx, cy, R), 2, { alpha = 90, blur = 2 })
    end
end

-- ════════════════════════ things ════════════════════════
local function satellite(out, x, y, s, a, dish, t, locked)
    local struts, panels, grid, body, foil, dark = {}, {}, {}, {}, {}, {}
    for side = -1, 1, 2 do
        struts[#struts + 1] = tpoly({ side * 44, -4, side * 84, -4, side * 84, 4, side * 44, 4 }, x, y, s, a)
        panels[#panels + 1] = tpoly({ side * 84, -46, side * 264, -46, side * 264, 46, side * 84, 46 }, x, y, s, a)
        for k = 1, 5 do
            local gx = side * (84 + k * 30)
            grid[#grid + 1] = tpoly({ gx - 1.5, -46, gx + 1.5, -46, gx + 1.5, 46, gx - 1.5, 46 }, x, y, s, a)
        end
        grid[#grid + 1] = tpoly({ side * 84, -1.5, side * 264, -1.5, side * 264, 1.5, side * 84, 1.5 }, x, y, s, a)
    end
    body[#body + 1] = tpoly({ -44, -38, 44, -38, 50, -26, 50, 40, -50, 40, -50, -26 }, x, y, s, a)
    foil[#foil + 1] = tpoly({ -40, -30, -6, -34, 2, 6, -30, 18 }, x, y, s, a)
    foil[#foil + 1] = tpoly({ 8, -30, 42, -24, 40, 30, 12, 20 }, x, y, s, a)
    dark[#dark + 1] = tpoly({ -30, 18, 2, 6, 12, 20, 40, 30, -46, 36 }, x, y, s, a)
    out[#out + 1] = sh("8C949E", table.concat(struts))
    out[#out + 1] = sh("142C6E", table.concat(panels), { bord = 2 * s, bcol = "6F86B8" })
    out[#out + 1] = sh("3B62C9", table.concat(grid), { alpha = 60 })
    out[#out + 1] = sh("C28F1E", table.concat(body))
    out[#out + 1] = sh("F2CC5C", table.concat(foil), { alpha = 40 })
    out[#out + 1] = sh("8A6210", table.concat(dark), { alpha = 50 })
    -- the dish on a mast on top of the body; it turns on its own (dish = the absolute angle it faces)
    local mx, my = x + 38 * s * sin(a), y - 38 * s * cos(a)
    local dp = {}                                   -- a parabolic bowl, opening along +x
    for i = 0, 16 do local u = -1 + i / 8; dp[#dp + 1] = 34 * u * u - 22; dp[#dp + 1] = 44 * u end
    for i = 16, 0, -1 do local u = -1 + i / 8; dp[#dp + 1] = 34 * u * u - 14; dp[#dp + 1] = 40 * u end
    local c, sn = cos(dish), sin(dish)
    local ox, oy = mx + c * 34 * s, my + sn * 34 * s
    local function tr(px, py) return ox + (px * c - py * sn) * s, oy + (px * sn + py * c) * s end
    local q = {}
    for i = 1, #dp, 2 do local X, Y = tr(dp[i], dp[i + 1]); q[#q + 1] = X; q[#q + 1] = Y end
    local fx, fy = tr(22, 0)
    local bx, by = tr(-22, 0)
    out[#out + 1] = sh("8C949E", seg(mx, my, bx, by, 6 * s))
    out[#out + 1] = sh("E6EAF0", poly(q), { bord = 1.5 * s, bcol = "9AA4B0" })
    out[#out + 1] = sh("B8C0CA", seg(bx, by, fx, fy, 3 * s) .. circle(fx, fy, 5 * s))
    if locked then out[#out + 1] = sh("7CFFB8", circle(fx, fy, 9 * s), { alpha = 100, blur = 6 }) end
    -- a blinking light
    if floor(t * 1.3) % 2 == 0 then
        local lx, ly = x + 46 * s * cos(a) - 34 * s * sin(a), y + 46 * s * sin(a) + 34 * s * cos(a)
        out[#out + 1] = sh("FF3B3B", circle(lx, ly, 4 * s), { blur = 2 })
        out[#out + 1] = sh("FF3B3B", circle(lx, ly, 12 * s), { alpha = 170, blur = 8 })
    end
end

local CRATERS = { { -0.32, -0.18, 0.16 }, { 0.28, 0.12, 0.11 }, { 0.05, 0.42, 0.09 }, { -0.12, 0.2, 0.07 },
                  { 0.42, -0.36, 0.08 }, { -0.5, 0.35, 0.06 }, { 0.15, -0.5, 0.06 }, { 0.6, 0.25, 0.05 } }
local MARIA = { { -0.2, -0.25, 0.33, 0.24 }, { 0.22, -0.05, 0.22, 0.28 }, { -0.35, 0.3, 0.2, 0.15 } }
local function moon(out, x, y, r, shade)
    out[#out + 1] = sh("FFFFFF", circle(x, y, r * 1.06), { alpha = 215, blur = r * 0.08 })
    out[#out + 1] = sh("C6C7CB", circle(x, y, r))
    local m = {}
    for _, q in ipairs(MARIA) do m[#m + 1] = ellipse(x + q[1] * r, y + q[2] * r, q[3] * r, q[4] * r) end
    out[#out + 1] = sh("8E9198", table.concat(m), { alpha = 70, blur = r * 0.04 })
    local cd, cl = {}, {}
    for _, c in ipairs(CRATERS) do
        cd[#cd + 1] = circle(x + c[1] * r, y + c[2] * r, c[3] * r)
        cl[#cl + 1] = circle(x + c[1] * r + c[3] * r * 0.25, y + c[2] * r + c[3] * r * 0.25, c[3] * r * 0.8)
    end
    out[#out + 1] = sh("9A9CA2", table.concat(cd))
    out[#out + 1] = sh("D4D5D9", table.concat(cl), { alpha = 60 })
    if shade then out[#out + 1] = sh("05070C", circle(x - r * 0.62, y - r * 0.1, r * 1.02), { alpha = 40, blur = r * 0.06 }) end
end

-- the Ooglo probe: an eye (they love looking), three rings turning round it
local function probe(out, x, y, s, t, flash)
    local rings = {}
    for i = 1, 3 do
        local ph = t * (0.5 + 0.22 * i) + i * 2.1
        local rx = s * (78 + i * 16)
        rings[#rings + 1] = rot_ellipse(x, y, rx, max(3, abs(cos(ph)) * rx * 0.42), 0.35 * i - 0.5, 40)
    end
    out[#out + 1] = ln("E8C25A", table.concat(rings), 2.2 * s, { alpha = 60 })
    out[#out + 1] = ln("FFE7A0", table.concat(rings), 6 * s, { alpha = 210, blur = 6 })
    local lens = {}
    for i = 0, 20 do local a = pi * i / 20; lens[#lens + 1] = x + cos(a) * 62 * s; lens[#lens + 1] = y + sin(a) * 26 * s end
    for i = 0, 20 do local a = pi + pi * i / 20; lens[#lens + 1] = x + cos(a) * 62 * s; lens[#lens + 1] = y + sin(a) * 26 * s end
    out[#out + 1] = sh("6FE3D6", poly(lens), { alpha = 160, blur = 10 * s, bord = 8 * s, balpha = 180 })
    out[#out + 1] = sh("24123F", poly(lens), { bord = 2.5 * s, bcol = "8FF0E4", balpha = 40 })
    local pulse = 0.5 + 0.5 * sin(t * 2.2)
    out[#out + 1] = sh("7A4CFF", circle(x, y, 19 * s))
    out[#out + 1] = sh("B9A0FF", circle(x, y, 11 * s))
    out[#out + 1] = sh("FFFFFF", circle(x, y, (5 + 2 * pulse) * s))
    out[#out + 1] = sh("FFFFFF", circle(x - 5 * s, y - 6 * s, 3 * s), { alpha = 60 })
    local lights = {}
    for i = 0, 6 do
        local a = pi * (i + 0.5) / 7
        if floor(t * 4) % 7 == i then lights[#lights + 1] = circle(x + cos(a) * 50 * s, y + sin(a) * 14 * s + 6 * s, 4 * s) end
    end
    out[#out + 1] = sh("9FFFE8", table.concat(lights), { blur = 3 })
    if flash and flash > 0 then
        out[#out + 1] = sh("FFFFFF", circle(x, y, 70 * s * flash + 20 * s), { alpha = 255 - 200 * flash, blur = 30 * s })
        out[#out + 1] = sh("FFFFFF", circle(x, y, 22 * s), { alpha = 255 - 255 * flash, blur = 4 })
    end
end

-- Ooglo itself: a violet world with a ring - the back half of the ring behind it, the front before
local function ring_half(x, y, rx, ry, a, front)
    local p = {}
    local c, s = cos(a), sin(a)
    for i = 0, 24 do
        local t = (front and 0 or pi) + pi * i / 24
        local ex, ey = rx * cos(t), ry * sin(t)
        p[#p + 1] = x + ex * c - ey * s; p[#p + 1] = y + ex * s + ey * c
    end
    return polyline(p, 5)
end
local function ringed_planet(out, x, y, r, s)
    out[#out + 1] = sh("C9A86A", ring_half(x, y, r * 1.75, r * 0.3, -0.25, false), { alpha = 90 })
    out[#out + 1] = sh("7A3FC4", circle(x, y, r))
    out[#out + 1] = sh("9A5FE0", ellipse(x - r * 0.1, y - r * 0.35, r * 0.85, r * 0.18), { alpha = 120, blur = 4 })
    out[#out + 1] = sh("C090FF", ellipse(x - r * 0.25, y - r * 0.3, r * 0.55, r * 0.35), { alpha = 170, blur = r * 0.25 })
    out[#out + 1] = sh("10061E", circle(x + r * 0.35, y + r * 0.2, r * 0.95), { alpha = 140, blur = r * 0.2 })
    out[#out + 1] = sh("E8C890", ring_half(x, y, r * 1.75, r * 0.3, -0.25, true), { alpha = 40 })
end

-- Ziezo, astronomer of Ooglo: three eyes that blink one after the other, waves now and then
local function alien(out, x, y, s, t, wave)
    local bob = sin(t * 1.4) * 4 * s
    y = y + bob
    out[#out + 1] = sh("1E2A57", tpoly({ -80, 120, 80, 120, 120, 330, -120, 330 }, x, y, s, 0))
    out[#out + 1] = sh("2E3F7A", tpoly({ -16, 120, 16, 120, 34, 330, -34, 330 }, x, y, s, 0), { alpha = 60 })
    local st = {}
    for i = 0, 3 do
        local sy = y + (150 + i * 42) * s
        local p = {}
        for k = 0, 9 do
            local rr = (k % 2 == 0) and 9 or 4
            local a = pi * k / 5 - pi / 2
            p[#p + 1] = x + rr * s * cos(a); p[#p + 1] = sy + rr * s * sin(a)
        end
        st[#st + 1] = poly(p)
    end
    out[#out + 1] = sh("E8C25A", table.concat(st))
    -- arm (waving)
    local wa = wave and (-1.1 + 0.45 * sin(t * 7)) or 0.5
    local ax, ay = x + 70 * s, y + 140 * s
    out[#out + 1] = sh("1E2A57", tpoly({ 0, -12, 110, -10, 110, 10, 0, 12 }, ax, ay, s, wa))
    local hx, hy = ax + 110 * s * cos(wa), ay + 110 * s * sin(wa)
    out[#out + 1] = sh("B9A4E6", circle(hx, hy, 15 * s) .. tpoly({ 0, -4, 26, -8, 26, 0 }, hx, hy, s, wa - 0.6)
        .. tpoly({ 0, -2, 28, 2, 26, 8 }, hx, hy, s, wa - 0.2) .. tpoly({ 0, 2, 22, 12, 18, 16 }, hx, hy, s, wa + 0.3))
    -- neck, head
    out[#out + 1] = sh("A993DB", tpoly({ -18, 0, 18, 0, 22, 130, -22, 130 }, x, y, s, 0))
    out[#out + 1] = sh("C7B3F0", ellipse(x, y - 40 * s, 92 * s, 104 * s))
    out[#out + 1] = sh("E9B8E6", ellipse(x - 52 * s, y + 8 * s, 18 * s, 10 * s) .. ellipse(x + 52 * s, y + 8 * s, 18 * s, 10 * s), { alpha = 120 })
    out[#out + 1] = sh("FFFFFF", ellipse(x - 34 * s, y - 92 * s, 30 * s, 22 * s), { alpha = 200, blur = 14 * s })
    -- eyes: blink in turn
    local eyes = { { -36, -30, 27 }, { 36, -30, 27 }, { 0, -86, 21 } }
    local whites, iris, pupil, hi = {}, {}, {}, {}
    local look = sin(t * 0.6) * 5 * s
    for i, e in ipairs(eyes) do
        local ph = (t * 0.9 + i * 0.13) % 4.2
        local open = ph < 0.18 and abs(ph - 0.09) / 0.09 or 1
        local ex, ey, er = x + e[1] * s, y + e[2] * s, e[3] * s
        local ry = max(1.5, er * open)
        whites[#whites + 1] = ellipse(ex, ey, er, ry)
        if open > 0.3 then
            iris[#iris + 1] = ellipse(ex + look, ey + 2 * s, er * 0.62, min(ry, er * 0.62))
            pupil[#pupil + 1] = ellipse(ex + look, ey + 2 * s, er * 0.3, min(ry, er * 0.3))
            hi[#hi + 1] = circle(ex + look - er * 0.25, ey - er * 0.25, er * 0.16)
        end
    end
    out[#out + 1] = sh("FFFFFF", table.concat(whites), { bord = 2 * s, bcol = "5B4A8F" })
    out[#out + 1] = sh("3FA7A0", table.concat(iris))
    out[#out + 1] = sh("140C2A", table.concat(pupil))
    out[#out + 1] = sh("FFFFFF", table.concat(hi))
    -- smile
    local sm = {}
    for i = 0, 10 do local a = pi * (0.15 + 0.7 * i / 10); sm[#sm + 1] = x + cos(a) * 26 * s; sm[#sm + 1] = y + 12 * s + sin(a) * 14 * s end
    out[#out + 1] = sh("5B3A7A", polyline(sm, 4 * s))
end

-- ════════════════════════ images (homeAI paintings as the paused mpv file) ════════════════════════
local IMG = { cur = nil, loaded = false }
local function img_path(name) return DIR .. "art/" .. name .. ".png" end
local have_cache = {}
local function have_img(name)
    if have_cache[name] == nil then
        local f = io.open(img_path(name))
        have_cache[name] = f ~= nil
        if f then f:close() end
    end
    return have_cache[name]
end
-- kb: Ken Burns: zoom (mpv video-zoom, log2) and pan from -> to over dur seconds
local function show_img(name, kb)
    if not have_img(name) then IMG.kb = nil return false end
    if IMG.cur ~= name then
        IMG.cur, IMG.loaded = name, false
        mp.commandv("loadfile", img_path(name), "replace")
    end
    IMG.kb, IMG.kt = kb, now()
    return true
end
local function img_ready(name) return IMG.cur == name and IMG.loaded end
mp.register_event("file-loaded", function()
    mp.set_property_bool("pause", true)
    mp.set_property("start", "none")                -- reload_orig() set it for one file only
    IMG.loaded = true
    IMG.kt = now()
end)
local function img_update()
    local kb = IMG.kb
    if not kb or not IMG.loaded then return end
    local f = ease((now() - IMG.kt) / (kb.dur or 20))
    mp.set_property_number("video-zoom", lerp(kb.z0 or 0.05, kb.z1 or 0.3, f))
    mp.set_property_number("video-pan-x", lerp(kb.x0 or 0, kb.x1 or 0, f))
    mp.set_property_number("video-pan-y", lerp(kb.y0 or 0, kb.y1 or 0, f))
end
local ORIG = {}
local function restore_view()
    mp.set_property_number("video-zoom", 0)
    mp.set_property_number("video-pan-x", 0)
    mp.set_property_number("video-pan-y", 0)
end
local function reload_orig()
    restore_view()
    IMG.kb = nil
    if ORIG.path and IMG.cur then
        IMG.cur, IMG.loaded = nil, false
        if ORIG.pos then mp.set_property("start", tostring(ORIG.pos)) end
        mp.commandv("loadfile", ORIG.path, "replace")
    end
end

-- ════════════════════════ the terminal and the choices ════════════════════════
local TERM = { lines = {} }
local CPS = 44
local function term_add(who, text)
    local l = { who = who, text = text, c = chars(text), t0 = now() }
    TERM.lines[#TERM.lines + 1] = l
    if #TERM.lines > 30 then table.remove(TERM.lines, 1) end
    return l
end
local function shown(l) return min(#l.c, floor((now() - l.t0) * CPS)) end
local function draw_term(out, full)
    local x, y, w, h, fs, n
    if full then x, y, w, h, fs, n = 150, 120, 1620, 700, 40, 12
    else x, y, w, h, fs, n = 40, 600, 1200, 262, 31, 6 end
    if not full then
        out[#out + 1] = sh("020A07", rect(x, y, w, h), { alpha = 70, bord = 2, bcol = "3DFF9A", balpha = 150 })
        out[#out + 1] = tx(x + 18, y + 8, 7, 20, "3DFF9A", "NUL://kanaal-7  ·  versleuteld", { font = MONO, alpha = 120 })
    end
    local first = max(1, #TERM.lines - n + 1)
    local lh = fs * 1.32
    local y0 = y + (full and 20 or 40)
    local t = now()
    local cx, cyy = x + 20, y0
    for i = first, #TERM.lines do
        local l = TERM.lines[i]
        local k = shown(l)
        local txt = table.concat(l.c, "", 1, k)
        local yy = y0 + (i - first) * lh
        local pre, pcol, col = "NUL> ", "FFB340", "7CFFAE"
        if l.who == "sys" then pre, pcol, col = "  $ ", "3D9F6A", "B8FFD6" end
        if l.who == "warn" then pre, pcol, col = " !! ", "FF5050", "FF8080" end
        out[#out + 1] = tx(x + 20, yy, 7, fs, pcol, pre, { font = MONO })
        local px = x + 20 + fs * 0.602 * 5
        out[#out + 1] = tx(px, yy, 7, fs, col, txt, { font = MONO, bord = fs * 0.14, bcol = col, balpha = 225, blur = fs * 0.2 })
        cx, cyy = px + fs * 0.602 * #chars(txt), yy
    end
    if floor(t * 2.4) % 2 == 0 then out[#out + 1] = sh("7CFFAE", rect(cx + 2, cyy + 4, fs * 0.55, fs * 1.05), { alpha = 30 }) end
end

local function draw_choice(out, c)
    local t = now()
    local q = c.q or ""
    glow(out, W / 2, 890, 5, 40, "FFE08A", q, { bold = true })
    for i, side in ipairs({ "left", "right" }) do
        local x = side == "left" and 40 or 980
        local chosen = c.chosen == side
        local other = c.chosen and not chosen
        local pulse = c.chosen and 0 or (0.5 + 0.5 * sin(t * 4 + i))
        local bc = chosen and "FFFFFF" or (side == "left" and "54C7FF" or "FF9E3D")
        out[#out + 1] = sh("070B14", rect(x, 925, 900, 125), { alpha = other and 170 or 40, bord = 3 + pulse * 2, bcol = bc, balpha = other and 200 or 40 })
        if chosen then out[#out + 1] = sh(bc, rect(x, 925, 900, 125), { alpha = 200 + 50 * sin(t * 18) }) end
        out[#out + 1] = tx(x + 22, 937, 7, 24, bc, side == "left" and "◀ LINKS" or "RECHTS ▶", { font = MONO, bold = true, alpha = other and 170 or 0 })
        out[#out + 1] = tx(x + 450, 1000, 5, 44, "FFFFFF", side == "left" and c.left or c.right, { bold = true, alpha = other and 170 or 0 })
    end
end

local function draw_card(out, c)
    local t = now() - c.started
    local a = ease(t / 0.4)
    out[#out + 1] = sh("000000", rect(0, 0, W, H), { alpha = 255 - 150 * a })
    local x, y, w = 330, 170, 1260
    local hgt = 150 + #c.lines * 64
    out[#out + 1] = sh("0B1226", rect(x, y, w, hgt), { alpha = 255 - 235 * a, bord = 3, bcol = "FFC94A", balpha = 255 - 200 * a })
    glow(out, W / 2, y + 62, 5, 58, "FFC94A", c.title or "ECHT WAAR?", { bold = true, sp = 6, alpha = 255 - 255 * a })
    for i, l in ipairs(c.lines) do
        out[#out + 1] = tx(x + 60, y + 110 + (i - 1) * 64, 7, 38, i == #c.lines and (c.last_col or "9FE8FF") or "FFFFFF", l, { alpha = 255 - 255 * ease((t - 0.3 - i * 0.25) / 0.5) })
    end
    if t > 2 and floor(now() * 1.5) % 2 == 0 then
        out[#out + 1] = tx(W / 2, y + hgt + 40, 5, 30, "FFC94A", "druk op een knop", { alpha = 60 })
    end
end

-- ════════════════════════ scenes ════════════════════════
-- each: enter(S), update(S, dt), draw(out, S, t); S = per-scene state, S.auto in the trailer
local SC = {}
local G = { mode = "auto", beats = {}, bi = 1, choices = {} }

-- the kiosk being taken over: the paused museum picture stays visible under the tears
SC.kiosk = {
    draw = function(out, S, t)
        local g = min(1, t / 3)
        glitch(out, 0.15 + g * 0.85, floor(now() * 20))
        if t > 1.2 then
            local k = ease((t - 1.2) / 1.6)
            out[#out + 1] = sh("000000", rect(0, 0, W, H), { alpha = 255 - 255 * k * (0.75 + 0.25 * sin(now() * 30)) })
        end
        if t > 0.6 then
            local jit = (floor(now() * 15) % 3 - 1) * 6
            out[#out + 1] = tx(W / 2 + jit, H / 2, 5, 72, "00FFF0", "VERBINDING OVERGENOMEN", { font = MONO, bold = true, alpha = 90 })
            out[#out + 1] = tx(W / 2 - jit, H / 2 + 3, 5, 72, "FF2BD6", "VERBINDING OVERGENOMEN", { font = MONO, bold = true, alpha = 90 })
            out[#out + 1] = tx(W / 2, H / 2, 5, 72, "FFFFFF", "VERBINDING OVERGENOMEN", { font = MONO, bold = true })
        end
        scanlines(out, 215)
    end,
}

-- the hacker's terminal: green phosphor, boot lines, the keyboard and its secret
local BOOT = { "KIOSK-OS 4.2  (museumversie)", "geheugen ............ 2048 MB ok", "knoppen ............. 2 ok",
               "rfid ................ wacht", "netwerk ............. ok", "beheerder ........... ? ? ?" }
SC.terminal = {
    draw = function(out, S, t)
        out[#out + 1] = sh("010703", rect(0, 0, W, H))
        out[#out + 1] = sh("0E3A20", ellipse(W / 2, H / 2, W * 0.55, H * 0.6), { alpha = 120, blur = 160 })
        local bl = {}
        for i, b in ipairs(BOOT) do if t > i * 0.15 then bl[#bl + 1] = b end end
        out[#out + 1] = tx(1770, 60, 9, 22, "2E7A4A", table.concat(bl, "\\N"), { font = MONO })
        if G.mode ~= "auto" then draw_term(out, true) end
        -- the keyboard (and under it, maybe, the note)
        local kb_y = 880
        local lift = S.postit and ease((now() - S.postit) / 0.8) or 0
        local keys = {}
        for r = 0, 3 do
            for k = 0, 13 - r do keys[#keys + 1] = rect(560 + r * 22 + k * 60, kb_y + 6 + r * 44 - lift * 40, 52, 38) end
        end
        out[#out + 1] = sh("0C1610", tpoly({ -440, -20, 440, -20, 470, 170, -470, 170 }, 960, kb_y - lift * 40, 1, -lift * 0.04),
            { bord = 2, bcol = "2E7A4A", balpha = 120 })
        out[#out + 1] = sh("16281C", table.concat(keys), { bord = 1, bcol = "3DFF9A", balpha = 200 })
        if lift > 0 then
            out[#out + 1] = sh("F7E463", tpoly({ -150, -70, 150, -70, 150, 70, -150, 70 }, 1590, kb_y + 40 - 60 * lift, 1, -0.06), { bord = 0 })
            out[#out + 1] = sh("D9C640", tpoly({ 110, 70, 150, 70, 150, 30 }, 1590, kb_y + 40 - 60 * lift, 1, -0.06))
            out[#out + 1] = tx(1590, kb_y + 30 - 60 * lift, 5, 40, "2A2AA8", "ww: Fort1672!", { italic = true, rot = 3.4 })
        end
        scanlines(out, 190)
        vignette(out, 200)
        out[#out + 1] = sh("000000", rect(0, 0, W, H), { alpha = 238 + 17 * sin(now() * 55) })
    end,
}

-- JSX mission control: a dot-matrix world, ground tracks, stations
local function map_xy(lon, lat) return 160 + (lon + 180) / 360 * 1600, 160 + (78 - lat) / 136 * 605 end
local DOTMAP
SC.jsx = {
    draw = function(out, S, t)
        out[#out + 1] = sh("050B16", rect(0, 0, W, H))
        if not DOTMAP then
            local p = {}
            for r, row in ipairs(WD.DOTS) do
                for c = 1, #row do
                    if row:sub(c, c) == "X" then
                        local x, y = map_xy(WD.DOTS_LON0 + (c - 1) * WD.DOTS_STEP, WD.DOTS_LAT0 - (r - 1) * WD.DOTS_STEP)
                        p[#p + 1] = rect(x - 5, y - 5, 10, 10)
                    end
                end
            end
            DOTMAP = table.concat(p)
        end
        local g = {}
        for lon = -180, 180, 30 do local x = map_xy(lon, 0); g[#g + 1] = rect(x, 160, 1, 605) end
        for lat = -60, 75, 30 do local _, y = map_xy(0, lat); g[#g + 1] = rect(160, y, 1600, 1) end
        out[#out + 1] = sh("1C3B5E", table.concat(g), { alpha = 60 })
        out[#out + 1] = sh("2D7FB8", DOTMAP, { alpha = 20 })
        out[#out + 1] = sh("5FC8FF", DOTMAP, { alpha = 200, blur = 6 })
        -- three satellites in low orbit, each with a track
        for k = 1, 3 do
            local inc, ph = ({ 51.6, 97, 28 })[k], t * (12 + k * 3) + k * 110
            local pts = {}
            for lon = -180, 180, 4 do
                local x, y = map_xy(lon, inc * sin((lon - ph) * D2R) * (k == 2 and 0.85 or 1))
                pts[#pts + 1] = x; pts[#pts + 1] = y
            end
            out[#out + 1] = sh(({ "FFB340", "B98CFF", "7CFFAE" })[k], polyline(pts, 2), { alpha = 120 })
            local lon = ((t * (18 + k * 5) + k * 60) % 360) - 180
            local x, y = map_xy(lon, inc * sin((lon - ph) * D2R) * (k == 2 and 0.85 or 1))
            out[#out + 1] = sh(({ "FFB340", "B98CFF", "7CFFAE" })[k], circle(x, y, 7), { blur = 2 })
        end
        -- KWARTEL-1: geostationary, so it stays put above the equator
        local kx, ky = map_xy(5, 0)
        local bl = 0.5 + 0.5 * sin(t * 5)
        out[#out + 1] = sh("FF5050", circle(kx, ky, 9))
        out[#out + 1] = ln("FF5050", circle(kx, ky, 16 + 30 * bl), 2, { alpha = 60 + 180 * bl })
        out[#out + 1] = tx(kx + 22, ky + 10, 7, 24, "FF8080", "KWARTEL-1  (staat stil boven de evenaar)", { font = MONO })
        local dx, dy = map_xy(6.4, 52.8)
        local hx, hy = map_xy(4.6, 51.9)
        out[#out + 1] = sh("FFFFFF", circle(dx, dy, 6) .. circle(hx, hy, 6))
        out[#out + 1] = tx(dx + 14, dy - 22, 7, 22, S.dwingeloo and "7CFFAE" or "FFFFFF", "DWINGELOO 25 m", { font = MONO })
        out[#out + 1] = tx(hx - 14, hy + 14, 9, 22, S.kantine and "FFB340" or "BFC8D6", "JSX · kantine", { font = MONO })
        if S.dwingeloo then
            out[#out + 1] = sh("7CFFAE", seg(dx, dy, kx, ky, 3), { alpha = 60 + 80 * sin(t * 9) })
        end
        out[#out + 1] = sh("0A1830", rect(0, 0, W, 112))
        glow(out, 60, 56, 4, 48, "5FC8FF", "JSX  ·  JOINT SPACE EXPERIMENTS", { font = MONO, bold = true, sp = 3 })
        out[#out + 1] = tx(W - 60, 56, 6, 30, "8FB4D8", os.date("!%H:%M:%S UTC"), { font = MONO })
        out[#out + 1] = tx(W - 60, 140, 9, 22, "FF5050", "● GEHEIM", { font = MONO, alpha = 100 + 100 * sin(t * 3) })
        scanlines(out, 225)
    end,
}

-- in orbit: the Earth below (the real sun, city lights of 2026), the Moon, KWARTEL-1
local AIM_T = 0
SC.orbit = {
    enter = function(S) S.dish, S.lock_t, S.help = -0.3, nil, false; S.sat_x, S.sat_y = 860, 430; S.moon_x, S.moon_y = 1620, 210 end,
    update = function(S, dt)
        local target = atan2(S.moon_y - S.sat_y, S.moon_x - S.sat_x)
        local diff = (target - S.dish + pi) % (2 * pi) - pi
        S.diff = diff
        if S.mini and not S.done then
            local t = now() - S.mini_t
            local d = 0
            if S.auto or t > 14 then
                d = diff > 0 and 1 or -1
                if t > 14 and not S.auto and not S.help then S.help = true end
                if abs(diff) < 0.02 then d = 0 end
                d = d * 0.7
            else
                d = (A.down("right") and 1 or 0) - (A.down("left") and 1 or 0)
            end
            S.dish = S.dish + d * 1.1 * dt
            if abs(diff) < 0.07 then
                S.lock_t = S.lock_t or now()
                if now() - S.lock_t > 0.7 then S.done, S.locked = true, true end
            else S.lock_t = nil end
        elseif S.auto then
            S.dish = S.dish + ((diff > 0) and 1 or -1) * min(abs(diff), 0.6 * dt)
            S.locked = abs(diff) < 0.05
        end
    end,
    draw = function(out, S, t)
        out[#out + 1] = sh("02040A", rect(0, 0, W, H))
        stars(out, -t * 4, 0)
        moon(out, S.moon_x, S.moon_y, 78, true)
        globe(out, 760, 1820, 1150, 5 - 30 + t * 1.2, 22, { lights = true })
        local sx, sy = S.sat_x, S.sat_y + sin(t * 0.8) * 8
        if S.locked then
            local p = {}
            for i = 0, 18 do
                if (i + floor(t * 12)) % 3 ~= 0 then
                    local f0, f1 = i / 19, (i + 0.6) / 19
                    p[#p + 1] = seg(lerp(S.moon_x, sx, f0), lerp(S.moon_y, sy, f0), lerp(S.moon_x, sx, f1), lerp(S.moon_y, sy, f1), 4)
                end
            end
            out[#out + 1] = sh("7CFFB8", table.concat(p), { alpha = 60, blur = 2 })
        end
        satellite(out, sx, sy, 0.9, -0.12 + sin(t * 0.3) * 0.04, S.dish, t, S.locked)
        out[#out + 1] = tx(sx, sy + 90, 5, 24, "D8E0EA", "JSX  KWARTEL-1", { font = MONO, alpha = 60 })
        -- the signal meter
        local q = max(0, cos(S.diff or 1)) ^ 24
        if S.mini or S.locked then
            local x0, y0 = 1560, 420
            out[#out + 1] = tx(x0, y0 - 20, 1, 26, "9FE8FF", "SIGNAAL", { font = MONO, sp = 4 })
            local b = {}
            for i = 0, 15 do
                if i / 16 < q then b[#b + 1] = rect(x0 + i * 20, y0, 14, 46 - i * 1.5) end
            end
            out[#out + 1] = sh(q > 0.9 and "7CFFB8" or "FFB340", table.concat(b))
            out[#out + 1] = sh("3A4A5E", rect(x0 - 6, y0 - 6, 330, 58), { alpha = 210, bord = 2, bcol = "6F86B8", balpha = 120 })
            local wv = {}
            for i = 0, 60 do
                local x = x0 + i * 5.3
                wv[#wv + 1] = x; wv[#wv + 1] = y0 + 110 + sin(i * 0.7 + t * 14) * 26 * q + sin(i * 2.3 + t * 31) * 7 * (1 - q)
            end
            out[#out + 1] = sh("9FE8FF", polyline(wv, 3), { alpha = 40, blur = 1 })
            if S.mini and not S.done and not S.auto then
                out[#out + 1] = tx(x0 + 160, y0 + 190, 5, 26, "FFFFFF", S.help and "autopiloot helpt..." or "houd LINKS / RECHTS ingedrukt", { alpha = 40 })
            end
        end
    end,
}

-- the printout: a strip of paper, and something written on it by hand
local PRINT = {}
do
    local r = rnd(1977)
    local cs = "1111111111111123456   "
    for i = 1, 40 do
        local row = {}
        for c = 1, 6 do local k = floor(r() * #cs) + 1; row[c] = cs:sub(k, k) end
        PRINT[i] = table.concat(row, " ")
    end
    PRINT[20] = "1 1 6 1 1 1"; PRINT[21] = "1 1 E 1 1 1"; PRINT[22] = "1 1 Q 1 1 1"
    PRINT[23] = "1 1 U 1 1 1"; PRINT[24] = "1 1 J 1 1 1"; PRINT[25] = "1 1 5 1 1 1"
end
SC.signal = {
    draw = function(out, S, t)
        out[#out + 1] = sh("0B0D12", rect(0, 0, W, H))
        out[#out + 1] = sh("2A2620", ellipse(700, 560, 700, 520), { alpha = 200, blur = 100 })
        local scroll = min(1, t / 6) * 520
        out[#out + 1] = sh("EFE7CF", tpoly({ -170, -700, 170, -700, 170, 800, -170, 800 }, 640, 540, 1, -0.05), { bord = 2, bcol = "BDB39A" })
        local holes = {}
        for i = -12, 14 do holes[#holes + 1] = circle(640 - 150 + i * 4, 540 + i * 62 - (scroll % 62), 7); holes[#holes + 1] = circle(640 + 150 + i * 4, 540 + i * 62 - (scroll % 62), 7) end
        out[#out + 1] = sh("0B0D12", table.concat(holes), { alpha = 30 })
        local lines = {}
        for i, row in ipairs(PRINT) do
            local y = 300 + i * 38 - scroll
            if y > -40 and y < H + 40 then
                lines[#lines + 1] = tx(640 + (y - 540) * 0.05, y, 5, 34, "3A3A48", row, { font = MONO, rot = 2.9 })
            end
        end
        for _, l in ipairs(lines) do out[#out + 1] = l end
        if t > 5.5 then
            local k = ease((t - 5.5) / 0.8)
            local cy = 300 + 22.5 * 38 - scroll
            out[#out + 1] = ln("D42020", rot_ellipse(642 + (cy - 540) * 0.05, cy, 40, 140, -0.05, 40), 5, { alpha = 255 - 235 * k })
            out[#out + 1] = tx(760, cy - 120, 7, 80, "D42020", "Wow!", { italic = true, bold = true, rot = 12, alpha = 255 - 255 * k })
        end
        -- a scope beside it
        local x0, y0 = 1080, 300
        out[#out + 1] = sh("03140C", rect(x0, y0, 700, 420), { bord = 3, bcol = "2E7A4A" })
        local gp = {}
        for i = 1, 6 do gp[#gp + 1] = rect(x0 + i * 100, y0, 1, 420) end
        for i = 1, 3 do gp[#gp + 1] = rect(x0, y0 + i * 105, 700, 1) end
        out[#out + 1] = sh("2E7A4A", table.concat(gp), { alpha = 120 })
        local wv = {}
        for i = 0, 140 do
            local x = x0 + i * 5
            local bump = math.exp(-((i - 70 - sin(t) * 10) / 14) ^ 2)
            wv[#wv + 1] = x; wv[#wv + 1] = y0 + 330 - bump * 230 - sin(i * 1.7 + t * 23) * 10
        end
        out[#out + 1] = sh("7CFFAE", polyline(wv, 3), { blur = 1 })
        out[#out + 1] = sh("7CFFAE", polyline(wv, 9), { alpha = 210, blur = 8 })
        out[#out + 1] = tx(x0, y0 + 450, 7, 26, "7CFFAE", "1420 MHz  ·  bron: ACHTER DE MAAN", { font = MONO })
        scanlines(out, 230)
    end,
}

-- the Moon close, and the probe coming out from behind it; it flashes 2, 3, 5, 7
local PRIMES = { 2, 3, 5, 7 }
SC.moon = {
    enter = function(S) S.flash = 0; S.seq = {}; S.shown = 0 end,
    update = function(S, dt)
        local t = now() - S.t0
        S.rise = ease((t - 1) / 4)
        if S.mini and not S.done then
            local m = now() - S.mini_t
            -- each number: n flashes of 0.3 s, then 1.1 s quiet
            local acc = 0.6
            S.flash = 0
            for i, n in ipairs(PRIMES) do
                local len = n * 0.3 + 1.1
                if m >= acc and m < acc + len then
                    local k = m - acc
                    if k < n * 0.3 then S.flash = (k % 0.3) < 0.15 and 1 or 0 end
                    S.shown = max(S.shown, i - (k < n * 0.3 and 1 or 0))
                end
                acc = acc + len
            end
            if m >= acc then S.shown, S.done = #PRIMES, true end
        elseif S.happy then
            local k = now() - S.happy
            S.flash = (k < 2) and ((k % 0.16 < 0.08) and 1 or 0) or 0
        elseif S.auto then
            local k = (now() - S.t0) % 3.2
            S.flash = (k < 1.8 and (k % 0.36) < 0.18) and 1 or 0
        end
    end,
    draw = function(out, S, t)
        out[#out + 1] = sh("02040A", rect(0, 0, W, H))
        stars(out, -t * 3, 0, 30)
        local px, py = 1220 + (S.rise or 0) * 160, 640 - (S.rise or 0) * 330
        probe(out, px, py, 1.25, t, S.flash)
        moon(out, 900, 900, 560, true)
        if (S.shown or 0) > 0 or S.mini then
            local s = {}
            for i = 1, S.shown or 0 do s[#s + 1] = tostring(PRIMES[i]) end
            local str = table.concat(s, "  ·  ") .. ((S.done or (S.shown or 0) >= #PRIMES) and "  ·  ?" or "")
            glow(out, px, py - 190, 5, 64, "9FFFE8", str, { font = MONO, bold = true })
        end
    end,
}

-- one line from here to Ooglo: two particles that belong together, 354 light years apart
SC.quantum = {
    enter = function(S) S.meas_t = now(); S.up = true end,
    update = function(S, dt)
        if now() - S.meas_t > 2.4 then S.meas_t = now(); S.up = math.random() < 0.5 end
    end,
    draw = function(out, S, t)
        out[#out + 1] = sh("03040C", rect(0, 0, W, H))
        stars(out, 0, 0, 40)
        globe(out, 240, 520, 70, -20 + t * 8, 20, { lights = false })
        probe(out, 340, 420, 0.32, t, 0)
        ringed_planet(out, 1680, 520, 86, 1)
        out[#out + 1] = tx(1680, 650, 5, 30, "C9A8FF", "OOGLO", { font = MONO, sp = 6 })
        out[#out + 1] = tx(240, 650, 5, 30, "9FD8FF", "AARDE", { font = MONO, sp = 6 })
        -- the link
        local lx, rx, y = 470, 1520, 400
        local w1, w2 = {}, {}
        for i = 0, 80 do
            local x = lerp(lx, rx, i / 80)
            local a = sin(i / 80 * pi) * 34
            w1[#w1 + 1] = x; w1[#w1 + 1] = y + sin(i * 0.25 - t * 4) * a
            w2[#w2 + 1] = x; w2[#w2 + 1] = y - sin(i * 0.25 - t * 4) * a
        end
        out[#out + 1] = sh("9F7BFF", polyline(w1, 3) .. polyline(w2, 3), { alpha = 90, blur = 2 })
        local m = now() - S.meas_t
        local f = max(0, 1 - m / 0.6)
        for side = 0, 1 do
            local x = side == 0 and lx or rx
            local col = side == 0 and "5FC8FF" or "FFB340"
            out[#out + 1] = sh(col, circle(x, y, 40 + 20 * f), { alpha = 160 - 100 * f, blur = 24 })
            out[#out + 1] = sh("FFFFFF", circle(x, y, 18))
            local up = (side == 0) == S.up
            glow(out, x, y - 80, 5, 64, col, up and "↑" or "↓", { bold = true })
        end
        if m < 1.2 then glow(out, W / 2, y - 100, 5, 30, "FFFFFF", "meet hier ... en daar weet je het meteen", { alpha = 255 * (m / 1.2) }) end
        -- the ruler: 354 light years
        local ry = 760
        out[#out + 1] = sh("8FA0C0", rect(lx, ry, rx - lx, 3))
        local ticks = {}
        for ly = 0, LY, 50 do
            local x = lerp(lx, rx, ly / LY)
            ticks[#ticks + 1] = rect(x, ry - 10, 2, 23)
            out[#out + 1] = tx(x, ry + 34, 5, 22, "8FA0C0", tostring(ly), { font = MONO })
        end
        ticks[#ticks + 1] = rect(rx - 1, ry - 14, 3, 31)
        out[#out + 1] = sh("8FA0C0", table.concat(ticks))
        out[#out + 1] = tx(rx, ry + 64, 6, 26, "C9D6F0", "354 lichtjaar", { font = MONO })
        if S.photon then
            local k = min(1, (now() - S.photon) / 7)
            local x = lerp(lx, rx, k)
            out[#out + 1] = sh("FFF6C0", circle(x, ry, 8), { blur = 2 })
            out[#out + 1] = sh("FFF6C0", circle(x, ry, 26), { alpha = 150, blur = 14 })
            glow(out, x, ry - 50, 5, 40, "FFF6C0", tostring(seen().now + floor(k * LY)), { font = MONO, bold = true })
        end
    end,
}

-- Ooglo: the painting (or a stand-in), and Ziezo on a video link
local function ooglo_standin(out, t)
    local sky = { "1A0B2E", "2A1040", "421652", "62205E", "8A3460", "B4505A", "D8784E", "F0A04A" }
    for i, c in ipairs(sky) do out[#out + 1] = sh(c, rect(0, (i - 1) * 90, W, 92)) end
    out[#out + 1] = sh("FFE6B0", circle(1350, 640, 36), { blur = 6 })
    out[#out + 1] = sh("FFD0A0", circle(1460, 690, 22), { blur = 6 })
    out[#out + 1] = sh("7A5AA8", circle(420, 260, 150), { alpha = 40 })
    out[#out + 1] = ln("E8C25A", rot_ellipse(420, 260, 270, 44, -0.2, 48), 10, { alpha = 80 })
    out[#out + 1] = sh("140A20", poly({ 0, 760, 300, 690, 620, 740, 980, 700, 1300, 760, 1600, 710, 1920, 750, 1920, 1080, 0, 1080 }))
    local hx = {}
    for r = 0, 3 do for c = 0, 9 - r do hx[#hx + 1] = hexp(560 + r * 40 + c * 82, 860 - r * 70, 40, pi / 6) end end
    out[#out + 1] = sh("C9971C", table.concat(hx), { bord = 3, bcol = "FFE08A", balpha = 120 })
    out[#out + 1] = sh("FFE08A", table.concat(hx), { alpha = 200, blur = 20 })
end
local function hologram(out, x, y, w, h, t, label)
    out[#out + 1] = sh("04101C", rect(x, y, w, h), { alpha = 60 })
    out[#out + 1] = sh("7CE8FF", rect(x, y, w, h), { alpha = 235, blur = 30 })
    local br = {}
    for _, c in ipairs({ { x, y, 1, 1 }, { x + w, y, -1, 1 }, { x, y + h, 1, -1 }, { x + w, y + h, -1, -1 } }) do
        br[#br + 1] = rect(c[1], c[2], 60 * c[3], 4 * c[4]) .. rect(c[1], c[2], 4 * c[3], 60 * c[4])
    end
    out[#out + 1] = sh("7CE8FF", table.concat(br))
    out[#out + 1] = tx(x + 16, y + h + 10, 7, 24, "7CE8FF", label, { font = MONO, sp = 2 })
end
SC.ooglo = {
    enter = function(S) S.img = show_img("ooglo", { z0 = 0.08, z1 = 0.32, x0 = -0.04, x1 = 0.05, y0 = 0.02, y1 = -0.03, dur = 40 }) end,
    draw = function(out, S, t)
        if not S.img then ooglo_standin(out, t) end
        local x, y, w, h = 1300, 150, 540, 470
        hologram(out, x, y, w, h, t, "OOGLO · STERRENWACHT · ZIEZO")
        out[#out + 1] = sh("1A0B2E", rect(x + 4, y + 4, w - 8, h - 8), { alpha = 90 })
        alien(out, x + w / 2 - 30, y + 250, 1.0, t, S.wave)
        local sl = {}
        for yy = y, y + h, 6 do sl[#sl + 1] = rect(x, yy, w, 2) end
        out[#out + 1] = sh("7CE8FF", table.concat(sl), { alpha = 225 })
    end,
}

SC.amsterdam = {
    enter = function(S) S.img = show_img("amsterdam1672", { z0 = 0.06, z1 = 0.28, x0 = 0.05, x1 = -0.04, dur = 30 }) end,
    draw = function(out, S, t)
        if not S.img then
            local sky = { "6E8EB0", "8AA6C2", "A8BCD0", "C8D2DA" }
            for i, c in ipairs(sky) do out[#out + 1] = sh(c, rect(0, (i - 1) * 160, W, 162)) end
            local g = {}
            for i = 0, 30 do local x = i * 64; local hh = 120 + (i * 37 % 90); g[#g + 1] = poly({ x, 640, x, 640 - hh, x + 32, 600 - hh, x + 64, 640 - hh, x + 64, 640 }) end
            out[#out + 1] = sh("3A2E28", table.concat(g))
            out[#out + 1] = sh("4A6070", rect(0, 640, W, 440))
        end
        out[#out + 1] = tx(60, 60, 7, 30, "FFFFFF", "AMSTERDAM · " .. seen().year, { font = MONO, sp = 3, bord = 3, balpha = 120 })
    end,
}

-- through the Retroscoop: a hexagonal aperture, the Earth from 354 light years
local ZOOM = {
    { R = 3, lon = 5, lat = 38 }, { R = 330, lon = 5, lat = 38 }, { R = 2300, lon = 7, lat = 49 }, { R = 13000, lon = 5.15, lat = 52.25 },
}
local LINIE = { { 5.07, 52.33 }, { 5.04, 52.30 }, { 5.01, 52.20 }, { 4.95, 52.12 }, { 4.88, 52.09 }, { 4.84, 52.03 }, { 4.85, 51.95 }, { 4.97, 51.83 } }
local PLACES = { { "Amsterdam", 4.90, 52.40 }, { "Utrecht", 5.12, 52.09 }, { "Muiden", 5.07, 52.33 }, { "Gorinchem", 4.97, 51.83 },
                 { "Zuiderzee", 5.45, 52.62, true }, { "Haarlemmermeer", 4.62, 52.25, true } }
SC.retro = {
    enter = function(S) S.stage, S.from, S.zt = 0, 0, now() - 10 end,
    update = function(S, dt)
        if S.mini and not S.done then
            local idle = now() - max(S.zt, S.mini_t)
            if (S.auto and idle > 2.6) or (not S.auto and idle > 9) then SC.retro.press(S) end
            if S.stage >= #ZOOM - 1 and now() - S.zt > 3.2 then S.done = true end
        elseif S.auto and not S.mini then
            S.mini, S.mini_t = true, now()
        end
    end,
    press = function(S)
        if S.stage < #ZOOM - 1 and now() - S.zt > 2.6 then
            S.from, S.stage, S.zt = S.stage, S.stage + 1, now()
            if S.on_stage then S.on_stage(S.stage) end
        end
    end,
    draw = function(out, S, t)
        out[#out + 1] = sh("000000", rect(0, 0, W, H))
        local cx, cy = 960, 500
        local f = ease((now() - S.zt) / 2.6)
        local a, b = ZOOM[S.from + 1], ZOOM[S.stage + 1]
        local R = math.exp(lerp(math.log(a.R), math.log(b.R), f))
        local lon, lat = lerp(a.lon, b.lon, f), lerp(a.lat, b.lat, f)
        stars(out, 0, 0, 60)
        local night = holland_night()
        if R < 8 then
            local sp = {}
            for i = 0, 5 do
                local an = i * pi / 3 + pi / 6
                sp[#sp + 1] = seg(cx, cy, cx + cos(an) * 160, cy + sin(an) * 160, 3)
            end
            out[#out + 1] = sh("CFE6FF", table.concat(sp), { alpha = 120, blur = 3 })
            out[#out + 1] = sh("CFE6FF", circle(cx, cy, 10), { alpha = 60, blur = 8 })
        end
        globe(out, cx, cy, R, lon, lat, { y1672 = true, lights = false, night_alpha = night and 110 or 75 })
        if R > 6000 then
            local k = ease((R - 6000) / 7000)
            proj_setup(lon, lat)
            local lp = {}
            for _, p in ipairs(LINIE) do local x, y = proj(p[1], p[2]); lp[#lp + 1] = cx + R * x; lp[#lp + 1] = cy - R * y end
            out[#out + 1] = sh("8FE0FF", polyline(lp, 30), { alpha = 255 - 130 * k + 30 * sin(now() * 3), blur = 6 })
            local x, y = proj(4.86, 52.08)
            out[#out + 1] = tx(cx + R * x - 30, cy - R * y, 6, 30, "8FE0FF", "WATERLINIE", { font = MONO, bold = true, alpha = 255 - 255 * k, bord = 3, balpha = 100 })
            for _, p in ipairs(PLACES) do
                local px, py = proj(p[2], p[3])
                local X, Y = cx + R * px, cy - R * py
                if not p[4] then out[#out + 1] = sh("FFFFFF", circle(X, Y, 5), { alpha = 255 - 255 * k }) end
                out[#out + 1] = tx(X + (p[4] and 0 or 12), Y, p[4] and 5 or 4, p[4] and 28 or 24, p[4] and "9FD8FF" or "FFFFFF",
                    p[1], { italic = p[4], alpha = 255 - 255 * k, bord = 2, balpha = 120 })
            end
        end
        -- noise while it sharpens
        if f < 1 then grain(out, (1 - f) * 1.4) end
        -- the aperture: everything outside a hexagon dark, faint mirror segments
        local hr = 470
        local hexagon = {}
        for i = 5, 0, -1 do local an = i * pi / 3; hexagon[#hexagon + 1] = cx + hr * cos(an); hexagon[#hexagon + 1] = cy + hr * 0.92 * sin(an) end
        out[#out + 1] = sh("05060A", "m 0 0 l " .. W .. " 0 " .. W .. " " .. H .. " 0 " .. H .. " " .. poly(hexagon))
        out[#out + 1] = ln("E8C25A", poly(hexagon), 3, { alpha = 90 })
        local seg_hex = {}
        for r = -3, 3 do for c = -5, 5 do
            local x = cx + c * 96 + (r % 2) * 48
            local y = cy + r * 83
            if abs(x - cx) < hr * 0.8 and abs(y - cy) < hr * 0.78 then seg_hex[#seg_hex + 1] = hexp(x, y, 54, pi / 6) end
        end end
        out[#out + 1] = ln("E8C25A", table.concat(seg_hex), 1, { alpha = 228 })
        -- readouts
        local s = seen()
        local mono = { font = MONO }
        out[#out + 1] = tx(70, 80, 7, 26, "E8C25A", "RETROSCOOP · OOGLO", { font = MONO, sp = 4 })
        out[#out + 1] = tx(70, 130, 7, 24, "C9B07A", "doel: AARDE\\Nafstand: 354 lichtjaar\\Nvergroting: x" .. fmt("%.0f", R * 30), mono)
        out[#out + 1] = tx(W - 70, 80, 9, 24, "C9B07A", "dit licht vertrok op\\N" .. seen_text(s) .. "\\Nom " .. fmt("%02d:%02d", s.hour, s.min), mono)
        if night and R > 300 then out[#out + 1] = tx(W - 70, 230, 9, 24, "7CFFAE", "NACHT IN HOLLAND · geen enkel lampje", mono) end
    end,
}

-- LIVE: the painting of the place and season, with the Retroscoop's HUD over it
local function live_standin(out, t, winter)
    local sky = winter and { "8A96A6", "9EA8B6", "B4BCC6", "CCD0D6" } or { "6E9ACB", "8DB2D8", "B0CCE4", "D4E2EE" }
    for i, c in ipairs(sky) do out[#out + 1] = sh(c, rect(0, (i - 1) * 150, W, 152)) end
    out[#out + 1] = sh(winter and "DDE6EE" or "7FA8C8", rect(0, 600, W, 480))
    out[#out + 1] = sh(winter and "B8C4CE" or "5E8A4A", poly({ 0, 600, 500, 585, 900, 600, 1400, 580, 1920, 600, 1920, 640, 0, 640 }))
    out[#out + 1] = sh("3A3028", poly({ 1500, 600, 1512, 470, 1528, 470, 1540, 600 }) .. tpoly({ -6, -110, 6, -110, 6, 110, -6, 110 }, 1520, 470, 1, t * 0.6)
        .. tpoly({ -110, -6, 110, -6, 110, 6, -110, 6 }, 1520, 470, 1, t * 0.6))
    out[#out + 1] = sh("5A4A36", poly({ 300, 640, 380, 600, 620, 600, 700, 640 }))
    out[#out + 1] = sh("FF8A1A", rect(470, 520, 4, 80) .. rect(474, 520, 60, 14))
    out[#out + 1] = sh("FFFFFF", rect(474, 534, 60, 13))
    out[#out + 1] = sh("2A62C0", rect(474, 547, 60, 13))
end
local function live_hud(out, t)
    local s = seen()
    if floor(now() * 1.4) % 2 == 0 then out[#out + 1] = sh("FF2020", circle(84, 76, 14), { blur = 2 }) end
    out[#out + 1] = tx(110, 76, 4, 40, "FFFFFF", "LIVE", { font = MONO, bold = true, bord = 3, balpha = 100 })
    out[#out + 1] = tx(250, 76, 4, 26, "FFFFFF", "via quantumlijn · 354 lichtjaar · RETROSCOOP", { font = MONO, bord = 3, balpha = 100 })
    out[#out + 1] = tx(W - 60, 76, 6, 34, "FFFFFF", seen_text(s) .. fmt("  %02d:%02d", s.hour, s.min), { font = MONO, bold = true, bord = 3, balpha = 100 })
    local c = {}
    for _, q in ipairs({ { 40, 40, 1, 1 }, { W - 40, 40, -1, 1 }, { 40, H - 40, 1, -1 }, { W - 40, H - 40, -1, -1 } }) do
        c[#c + 1] = rect(q[1], q[2], 80 * q[3], 4 * q[4]) .. rect(q[1], q[2], 4 * q[3], 80 * q[4])
    end
    out[#out + 1] = sh("FFFFFF", table.concat(c), { alpha = 60 })
    if holland_night() then
        out[#out + 1] = sh("0A3A14", rect(0, 0, W, H), { alpha = 110 })
        out[#out + 1] = tx(W - 60, 130, 6, 24, "7CFFAE", "NACHTZICHT", { font = MONO, bord = 3, balpha = 100 })
    end
    grain(out, 0.8)
    scanlines(out, 238)
    vignette(out, 150)
end
SC.live = {
    enter = function(S) S.img = show_img("nl1672_above", { z0 = 0.0, z1 = 0.45, x0 = 0.02, x1 = -0.03, y0 = 0.02, y1 = -0.04, dur = 26 }) end,
    draw = function(out, S, t)
        if not S.img then live_standin(out, t, false) end
        live_hud(out, t)
    end,
}
SC.linie = {
    enter = function(S)
        S.winter = winter_view(seen())
        S.img = show_img(S.winter and "linie1672_winter" or "linie1672_zomer", { z0 = 0.05, z1 = 0.3, x0 = -0.05, x1 = 0.05, dur = 34 })
    end,
    draw = function(out, S, t)
        if not S.img then live_standin(out, t, S.winter) end
        if S.winter then                            -- a few flakes over the winter painting
            local r = rnd(7)
            local p = {}
            for _ = 1, 70 do
                local x, y = (r() * W + t * 20 * (r() - 0.3)) % W, (r() * H + t * (40 + r() * 50)) % H
                p[#p + 1] = rect(x, y, 3, 3)
            end
            out[#out + 1] = sh("FFFFFF", table.concat(p), { alpha = 80 })
        end
        live_hud(out, t)
    end,
}

-- the end: our light travels too
SC.final = {
    draw = function(out, S, t)
        out[#out + 1] = sh("02030A", rect(0, 0, W, H))
        stars(out, 0, 0, 20)
        local ex, ox, y = 260, 1660, 520
        local k = min(1, t / 9)
        local r = k * (ox - ex)
        out[#out + 1] = ln("FFF6C0", circle(ex, y, max(4, r)), 6, { alpha = 120, blur = 6 })
        out[#out + 1] = ln("FFF6C0", circle(ex, y, max(4, r)), 2, { alpha = 30 })
        globe(out, ex, y, 60, 5 + t * 6, 25, { lights = true })
        ringed_planet(out, ox, y, 70, 0.8)
        if k >= 1 then
            out[#out + 1] = sh("FFF6C0", circle(ox, y, 90 + 20 * sin(t * 6)), { alpha = 170, blur = 30 })
            alien(out, ox, y + 260, 0.42, t, true)
        end
        glow(out, lerp(ex, ox, k), y - 110, 5, 44, "FFF6C0", tostring(seen().now + floor(k * LY)), { font = MONO, bold = true })
    end,
}

SC.alarm = {
    draw = function(out, S, t)
        out[#out + 1] = sh("02030A", rect(0, 0, W, H))
        local on = floor(t * 4) % 2 == 0
        out[#out + 1] = sh("FF0000", rect(0, 0, W, H), { alpha = on and 170 or 235 })
        local st = {}
        for i = -4, 30 do st[#st + 1] = poly({ i * 80 + (t * 120) % 160, 0, i * 80 + 40 + (t * 120) % 160, 0, i * 80 - 60 + (t * 120) % 160, 70, i * 80 - 100 + (t * 120) % 160, 70 }) end
        out[#out + 1] = sh("FFD000", table.concat(st))
        out[#out + 1] = sh("FFD000", table.concat(st), { y = H - 70 })
        glow(out, W / 2, 300, 5, 96, "FF4040", "BEHEERDER KOMT ERAAN!", { font = MONO, bold = true, core = "FFFFFF" })
        if t > 3.5 then glitch(out, min(1, (t - 3.5) / 2), floor(now() * 24)) end
    end,
}

-- ════════════════════════ the story ════════════════════════
local function say(text) return { k = "say", text = text } end
local function sys(text) return { k = "sys", text = text } end
local function scene(name) return { k = "scene", name = name } end
local function fn(f) return { k = "fn", f = f } end
local function wait(s) return { k = "wait", s = s } end
local function mini() return { k = "mini" } end
local function card(title, lines, last_col) return { k = "card", title = title, lines = lines, last_col = last_col } end
local function choice(id, q, left, right, best, on_left, on_right)
    return { k = "choice", id = id, q = q, left = left, right = right, best = best, on_left = on_left, on_right = on_right }
end

local function build_story()
    local s = seen()
    local alm = almanac(s)
    local night = holland_night()
    local arrive, back = s.now + LY, s.now + 2 * LY
    return {
        scene("kiosk"), wait(3.2),
        scene("terminal"),
        say("Psst. Jij daar. Ja, jij."),
        say("Dit is geen gewoon museumscherm meer."),
        say("Ik ben NUL. Ik heb dit scherm even geleend."),
        say("Zin in iets wat nog niemand heeft gezien?"),
        say("Eerst moeten we erin. Het wachtwoord..."),
        choice("wachtwoord", "Hoe kom je binnen?", "Raad het wachtwoord", "Kijk onder het toetsenbord", "right",
            { sys("login: beheerder / welkom123"), { k = "warn", text = "TOEGANG GEWEIGERD" },
              say("Hmm. Raden duurt eeuwen. Maar kijk eens..."),
              fn(function() G.S.postit = now() end), wait(1),
              say("Een geeltje onder het toetsenbord. Klassiek.") },
            { fn(function() G.S.postit = now() end), wait(1),
              say("Bingo! Een geeltje: 'ww: Fort1672!'"),
              say("Beheerders. Altijd een geeltje.") }),
        sys("login: beheerder / ************  ...  TOEGANG OK"),
        say("We zijn binnen. Op naar het ruimtevaartbureau."),
        scene("jsx"),
        sys("verbinding: JSX · Joint Space eXperiments"),
        say("JSX bouwt rare satellieten. Eentje is geheim."),
        say("Om hem te bereiken hebben we een schotel nodig."),
        choice("schotel", "Welke schotel gebruiken we?", "De schotel op de kantine", "Radiotelescoop Dwingeloo", "right",
            { fn(function() G.S.kantine = true end),
              say("De kantineschotel... die vangt alleen soaps."),
              say("Geeft niks. Ik schakel door naar Dwingeloo."),
              fn(function() G.S.dwingeloo = true end),
              say("Dwingeloo, in Drenthe: 25 meter breed.") },
            { fn(function() G.S.dwingeloo = true end),
              say("Goeie keus! Dwingeloo, in Drenthe: 25 meter.") }),
        say("In 1956 de grootste radiotelescoop ter wereld."),
        say("Vrijwilligers luisteren er nog steeds mee. Wij ook."),
        scene("orbit"),
        sys("doel: KWARTEL-1 · hoogte 36.000 km"),
        say("Daar is hij: KWARTEL-1. Goudfolie, blauwe panelen."),
        say("Hij vangt een vreemd signaal op. Van achter de maan!"),
        say("Draai de schotel naar de maan. Houd een knop in."),
        mini(),
        fn(function() if G.S.help then term_add("nul", "De autopiloot hielp een handje. Mag best.") end end),
        say("Raak! Het signaal is binnen."),
        scene("signal"),
        say("Kijk naar die uitdraai."),
        say("In 1977 ving een telescoop in Ohio een raar signaal."),
        say("Iemand schreef er 'Wow!' bij. Het kwam nooit terug."),
        say("Dit signaal lijkt er verdacht veel op..."),
        scene("moon"),
        say("Het komt van achter de maan. Daar hangt iets."),
        say("Geen steen. Een sonde. En hij knippert!"),
        mini(),
        choice("priem", "2 · 3 · 5 · 7 · ... wat komt hierna?", "9", "11", "right",
            { say("9 = 3 x 3. Geen priemgetal."),
              say("De sonde knippert geduldig nog een keer: 11.") },
            { say("Ja! 11. Het zijn priemgetallen!") }),
        fn(function() G.S.happy = now() end),
        say("Priemgetallen maakt de natuur niet vanzelf."),
        say("Wie ze stuurt, kan tellen. En wil praten."),
        scene("quantum"),
        say("De sonde heeft een lijn naar huis: planeet Ooglo."),
        say("Ooglo ligt 354 lichtjaar hier vandaan."),
        say("Licht doet daar 354 jaar over. Licht! Het snelste dat er is."),
        card("ECHT WAAR?", {
            "Verstrengeling bestaat echt: twee deeltjes die",
            "bij elkaar horen, hoe ver ze ook uit elkaar zijn.",
            "In 2015 lukte het in Delft, met 1,3 km ertussen.",
            "Maar een bericht sturen kan er niet mee:",
            "de uitkomst is aan beide kanten toeval.",
            "Dat de Ooglo's het wél kunnen, is verzonnen.",
        }),
        say("De deeltjes moesten wel eerst hierheen gebracht."),
        say("Daarom was deze sonde ruim 700 jaar onderweg."),
        choice("bericht", "Hoe sturen we Ooglo een bericht?", "Met licht (radio)", "Via de quantumlijn", "right",
            { fn(function() G.S.photon = now() end), wait(7.5),
              say(fmt("Met licht? Dat komt aan in het jaar %d.", arrive)),
              say(fmt("Antwoord terug: het jaar %d. Te lang!", back)),
              say("Kom op, we nemen de quantumlijn.") },
            { say("Natuurlijk. Bericht verstuurd... en ontvangen!") }),
        say("Iemand op Ooglo neemt op..."),
        scene("ooglo"),
        sys("verbinding: OOGLO · sterrenwacht · astronoom ZIEZO"),
        fn(function() G.S.wave = true end),
        say("Dat is Ziezo. Drie ogen. Kijkt heel graag."),
        fn(function() G.S.wave = false end),
        say("De Ooglo's bouwden een telescoop zo groot als een dal."),
        say("Ze noemen hem: de RETROSCOOP."),
        card("ECHT WAAR?", {
            "Om vanaf 354 lichtjaar een boot van 10 meter",
            "te zien, moet een spiegel ruim 220 miljoen km",
            "breed zijn: anderhalf keer de afstand aarde-zon.",
            "Onze grootste ruimtetelescoop is 6,5 meter.",
            "Nog even sparen dus.",
        }),
        say("En de Retroscoop staat... op de aarde gericht."),
        choice("waar", "Waar wil je kijken?", "Amsterdam", "De Waterlinie", nil,
            { scene("amsterdam"),
              say("Amsterdam: de rijkste stad van de wereld."),
              say("Maar dit jaar is iedereen hier bang."),
              say("Waarom? Kijk maar naar de Waterlinie.") },
            { say("Goed plan. Ziezo stelt scherp.") }),
        scene("retro"),
        say("Kijk: de aarde, gezien vanaf Ooglo. Een stipje."),
        say("Zoom in: druk op een knop!"),
        mini(),
        say("Holland! Maar... waar is Flevoland?"),
        say("Flevoland bestaat nog niet. Dat is de Zuiderzee."),
        say(night and "Het is daar nacht. Geen lampje: er is nog geen stroom."
                   or "Het is daar dag. Zie je de lichtblauwe strook?"),
        say("Dit licht vertrok 354 jaar geleden van de aarde."),
        say("We zien Holland op " .. seen_text(s) .. "."),
        scene("live"),
        say("LIVE. Nou ja: live van 354 jaar geleden."),
        say(alm[1]),
        say(alm[2]),
        scene("linie"),
        say("Dit is de Waterlinie: het land onder water gezet."),
        say("Kniediep: te diep om te lopen, te ondiep voor boten."),
        say("Slim, hè? Daarom staat dit museum hier."),
        scene("final"),
        say("Nog één ding. Ons licht van nu reist ook."),
        say(fmt("In het jaar %d komt het aan op Ooglo.", arrive)),
        say("Dan zien de Ooglo's dit museum. En jou."),
        say("Zwaai maar even. Ziezo zwaait vast terug."),
        wait(2),
        card("TERUGKIJKEN", {
            "De maan zie je zoals hij 1,3 seconde geleden was.",
            "De zon: zoals hij 8 minuten geleden was.",
            "De Poolster: ruim 400 jaar geleden.",
            "Het Andromedastelsel: 2,5 miljoen jaar geleden.",
            "Wie omhoog kijkt, kijkt altijd terug in de tijd.",
        }, "FFE08A"),
        scene("alarm"),
        { k = "warn", text = "BEHEERDER KOMT ERAAN" },
        say("Oei. Snel uitloggen! Niks zeggen, hè?"),
        wait(3),
        { k = "end" },
    }
end

-- the trailer (attract): a scene, how long, a caption
local function trailer()
    local s = seen()
    return {
        { "kiosk", 4.2, nil },
        { "orbit", 7, "EEN GEHEIME SATELLIET" },
        { "moon", 7, "IETS ACHTER DE MAAN" },
        { "quantum", 6, "EEN LIJN VAN 354 LICHTJAAR" },
        { "ooglo", 7, "EEN TELESCOOP DIE TERUGKIJKT IN DE TIJD" },
        { "retro", 12, "DE AARDE ZOALS ZE WAS ..." },
        { "linie", 8, "... OP " .. seen_text(s):upper() },
        { "title", 8, nil },
    }
end
SC.title = {
    draw = function(out, S, t)
        out[#out + 1] = sh("02030A", rect(0, 0, W, H))
        stars(out, -t * 6, 0)
        local k = ease(t / 1.5)
        glow(out, W / 2, 420, 5, 150, "E8C25A", "RETROSCOOP", { font = MONO, bold = true, sp = 18 * k, alpha = 255 - 255 * k, core = "FFF2C8" })
        out[#out + 1] = tx(W / 2, 560, 5, 40, "C9D6F0", "hack mee en kijk 354 jaar terug in de tijd", { alpha = 255 - 255 * ease((t - 1) / 1.5) })
    end,
}

-- ════════════════════════ the machine ════════════════════════
local function switch_scene(name)
    G.scene = name
    G.S = { t0 = now(), auto = G.mode == "auto" }
    local sc = SC[name]
    if sc.enter then sc.enter(G.S) end
end
local function goto_scene(name)
    if not G.scene then switch_scene(name); G.trans = nil return end
    G.trans = { to = name, t0 = now() }
end

local function start_trailer()
    G.mode, G.trail, G.ti, G.choices = "auto", trailer(), 1, {}
    TERM.lines = {}
    reload_orig()
    G.scene = nil
    goto_scene(G.trail[1][1])
    G.tt0 = now()
end

local function start_story()
    G.mode, G.beats, G.bi, G.choices = "play", build_story(), 1, {}
    TERM.lines = {}
    G.card, G.choice = nil, nil
    reload_orig()
    G.scene = nil
end

local function next_beat() G.bi = G.bi + 1 end

local function finish_story()
    local good = 0
    for _, c in ipairs(G.choices) do if c.good then good = good + 1 end end
    A.report("result", { game = "retroscoop", choices = #G.choices, good = good, seen = seen_text(seen()) })
    start_trailer()
end

local function start_beat(b)
    b.started = now()
    if b.k == "say" then b.line = term_add("nul", b.text)
    elseif b.k == "sys" then b.line = term_add("sys", b.text)
    elseif b.k == "warn" then b.line = term_add("warn", b.text)
    elseif b.k == "scene" then goto_scene(b.name)
    elseif b.k == "card" then G.card = b
    elseif b.k == "choice" then G.choice = b
    elseif b.k == "mini" then G.S.mini, G.S.mini_t, G.S.done = true, now(), false
    end
end

local function beats_update()
    local b = G.beats[G.bi]
    if not b then finish_story() return end
    if not b.started then start_beat(b) end
    local t = now() - b.started
    local k = b.k
    if k == "say" or k == "sys" or k == "warn" then
        local l = b.line
        if shown(l) >= #l.c then
            b.full_t = b.full_t or now()
            local hold = 0.9 + #l.c * 0.03
            if now() - b.full_t > hold then next_beat() end
        end
    elseif k == "wait" then if t > b.s then next_beat() end
    elseif k == "scene" then if not G.trans then next_beat() end
    elseif k == "fn" then b.f(); next_beat()
    elseif k == "card" then
        if b.closed or t > 22 then G.card = nil; next_beat() end
    elseif k == "mini" then if G.S.done then G.S.mini = nil; next_beat() end
    elseif k == "choice" then
        if not b.chosen and t > 28 and A.idle() > 25 then
            term_add("nul", "Geen keuze? Dan kies ik maar.")
            b.chosen, b.chosen_t = b.best or "right", now()
        end
        if b.chosen and now() - b.chosen_t > 0.9 then
            G.choices[#G.choices + 1] = { id = b.id, side = b.chosen, good = (b.best == nil or b.best == b.chosen) }
            G.choice = nil
            next_beat()
            local list = (b.chosen == "left") and b.on_left or b.on_right
            for i = #(list or {}), 1, -1 do table.insert(G.beats, G.bi, list[i]) end
        end
    elseif k == "end" then finish_story()
    end
end

local function update(dt)
    local t = now()
    -- scene transitions: fade out, switch, wait for a painting to load, fade in
    if G.trans then
        local tr = G.trans
        if not tr.switched and t - tr.t0 >= 0.45 then
            switch_scene(tr.to)
            tr.switched = t
        end
        if tr.switched then
            local waiting = IMG.kb and not IMG.loaded and t - tr.switched < 3
            if waiting then tr.switched = t end
            if t - tr.switched > 0.5 then G.trans = nil end
        end
    end
    if G.scene and SC[G.scene].update then SC[G.scene].update(G.S, dt) end
    img_update()
    if G.mode == "auto" then
        local cur = G.trail[G.ti]
        if t - G.tt0 > cur[2] then
            G.ti = G.ti % #G.trail + 1
            if G.ti == 1 then start_trailer() return end
            goto_scene(G.trail[G.ti][1])
            G.tt0 = t
        end
    else
        if A.idle() > 150 then start_trailer() return end
        beats_update()
    end
end

local function draw(out)
    local t = now()
    if G.scene then
        local S = G.S
        SC[G.scene].draw(out, S, t - S.t0)
        if G.mode == "play" and G.scene ~= "kiosk" and G.scene ~= "terminal" then draw_term(out, false) end
    end
    if G.mode == "auto" then
        local cur = G.trail[G.ti]
        if cur and cur[3] then
            local k = ease((t - G.tt0 - 0.6) / 0.8)
            glow(out, W / 2, 900, 5, 58, "FFFFFF", cur[3], { bold = true, sp = 4, alpha = 255 - 255 * k })
        end
        A.attract_text(out, 1010, W / 2, 46)
    else
        if G.choice then draw_choice(out, G.choice) end
        if G.card then draw_card(out, G.card) end
        if not G.choice and not G.card then
            out[#out + 1] = tx(W - 30, H - 24, 3, 22, "FFFFFF", "knop: sneller", { alpha = 190 })
        end
    end
    if G.trans then
        local tr = G.trans
        local a = tr.switched and (255 * min(1, (t - tr.switched) / 0.5)) or (255 - 255 * min(1, (t - tr.t0) / 0.45))
        if not (tr.to == "kiosk") then out[#out + 1] = sh("000000", rect(0, 0, W, H), { alpha = a }) end
    end
end

local function press(side)
    if G.mode == "auto" then start_story() return end
    local b = G.beats[G.bi]
    if not b or not b.started then return end
    if b.k == "choice" then
        if not b.chosen then b.chosen, b.chosen_t = side, now() end
    elseif b.k == "card" then
        if now() - b.started > 1.2 then b.closed = true end
    elseif b.k == "say" or b.k == "sys" or b.k == "warn" then
        local l = b.line
        if shown(l) < #l.c then l.t0 = now() - 1000 else b.full_t = -1e9 end
    elseif b.k == "mini" and G.S.mini and SC[G.scene].press then
        SC[G.scene].press(G.S)
    end
end

-- remember what the player showed, and leave it as found
ORIG.path = mp.get_property("path")
ORIG.pos = mp.get_property_number("time-pos")
ORIG.idd = mp.get_property("image-display-duration")
mp.set_property("image-display-duration", "inf")
restore_view()

A.run{ name = "retroscoop", update = update, draw = draw, press = press, backdrop = false,
       reset = function() start_trailer() end,
       stop = function()
           restore_view()
           if ORIG.idd then mp.set_property("image-display-duration", ORIG.idd) end
       end }
