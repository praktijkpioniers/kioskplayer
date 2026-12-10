-- POLDERPRIX: race over the dikes of the Waterlinie. Two buttons: steer left / right (hold); both
-- together = brake; the car speeds up by itself. (Both held 6 s, not 3: back to the arcade menu.) Off the asphalt you slow down, into a tractor, a cyclist or a car you
-- slow down a lot. The clock runs down: every checkpoint (CONTROLEPOST) gives time back.
-- Score: metres driven + 50 for each one you pass. Nobody playing: the robot drives (attract mode).
--
-- A pseudo-3D road: segments projected near to far, each clipped below the nearest hill so no
-- two overlap; all road parts of one colour go in ONE ASS event (grass, water, ditch, kerb, road,
-- line), drawn in a fixed order. Sprites (trees, windmills, forts, sheep, traffic) are scaled in
-- Lua and drawn far to near, each clipped below the hill in front of it. See arcade.lua.
local mp = require "mp"
package.path = (debug.getinfo(1, "S").source:match("^@(.*/)") or "./") .. "?.lua;" .. package.path
local A = require "arcade"

local W, H = A.W, A.H
local fmt, floor, abs, min, max, sin, cos, pi = string.format, math.floor, math.abs, math.min, math.max, math.sin, math.cos, math.pi

-- ── the road ──
local SEG, ROADW, CAMH = 200, 2000, 1000
local DEPTH = 1 / math.tan(math.rad(50))          -- field of view 100°
local DRAW = 130                                  -- segments drawn ahead
local MAXV = 9000                                 -- units per second at full speed (shown as 120 km/h)
local ACCEL, DECEL, OFFV = MAXV / 4.5, MAXV / 1.2, MAXV / 3
local CENTRIFUGAL = 0.28
local PLAYER_Z = CAMH * DEPTH                      -- the car's distance in front of the camera
local CAR_W = 0.16                                 -- the player's car (300 px), in road half-widths

local segs = {}
local function last_y() return #segs > 0 and segs[#segs].y2 or 0 end
local function add_seg(curve, y, kind)
    local n = #segs
    segs[n + 1] = { i = n, curve = curve, y1 = last_y(), y2 = y, kind = kind, sprites = {} }
end
local function ease_in(a, b, p) return a + (b - a) * p * p end
local function ease_out(a, b, p) return a + (b - a) * (1 - (1 - p) * (1 - p)) end
local function ease_io(a, b, p) return a + (b - a) * ((-cos(p * pi) / 2) + 0.5) end
-- a stretch: enter, hold, leave (segments), its curve, the height at its end, the kind of land
local function road(enter, hold, leave, curve, height, kind)
    local y0, y1, total = last_y(), (height or 0) * SEG, enter + hold + leave
    for n = 1, enter do add_seg(ease_in(0, curve, n / enter), ease_io(y0, y1, n / total), kind) end
    for n = 1, hold do add_seg(curve, ease_io(y0, y1, (enter + n) / total), kind) end
    for n = 1, leave do add_seg(ease_out(curve, 0, n / leave), ease_io(y0, y1, (enter + hold + n) / total), kind) end
end
-- kinds: "dijk" = water on the left (the inundation), "polder" = meadows and ditches both sides,
-- "fort" = a fort in the water on the left, "dorp" = houses
road(25, 50, 25, 0, 0, "polder")
road(25, 50, 25, 2, 0, "polder")
road(25, 25, 25, 0, 6, "dijk")                     -- up onto the dike
road(25, 75, 25, -2.5, 6, "dijk")
road(25, 60, 25, 0, 6, "fort")
road(25, 50, 25, 3, 6, "dijk")
road(20, 20, 20, -3, 6, "dijk")
road(25, 25, 25, 0, 0, "polder")                    -- down into the polder
road(25, 50, 25, 0, 0, "dorp")
road(20, 30, 20, -4, 0, "dorp")
road(25, 40, 25, 2, 3, "polder")                    -- over a bridge
road(25, 40, 25, 0, 0, "polder")
road(25, 50, 25, -1.5, 5, "dijk")
road(25, 60, 25, 0, 5, "fort")
road(20, 20, 20, 3.5, 5, "dijk")
road(25, 50, 25, 0, 0, "polder")
road(25, 100, 25, 0, 0, "polder")                   -- the finish straight
local N = #segs
local TRACK = N * SEG
local CHECKPOINTS = { [5] = true, [floor(N / 2)] = true }

-- ── sprites: polygons in units of the sprite's width (x -0.5..0.5, y up from the ground) ──
local function circle(cx, cy, r, n)
    local p = {}
    for k = 0, (n or 10) - 1 do local a = k * 2 * pi / (n or 10); p[#p + 1] = { cx + r * cos(a), cy + r * sin(a) } end
    return p
end
local function rect(x, y, w, h) return { { x, y }, { x + w, y }, { x + w, y + h }, { x, y + h } } end
local SPR = {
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
local MOLEN_W = 1400
local function molen_parts(t)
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

-- scenery along the stretches (deterministic: the same track every game)
math.randomseed(7)
for i, s in ipairs(segs) do
    local r = math.random
    if i % 10 == 0 then s.sprites[#s.sprites + 1] = { k = "hm", x = 1.25 } end           -- hectometre posts
    if s.kind == "dijk" or s.kind == "fort" then
        if i % 3 == 0 then s.sprites[#s.sprites + 1] = { k = "riet", x = -1.6 - r() * 0.6 } end
        if r() < 0.12 then s.sprites[#s.sprites + 1] = { k = "schaap", x = 1.3 + r() * 0.5 } end
        if i % 9 == 0 then s.sprites[#s.sprites + 1] = { k = "wilg", x = 2.2 + r() * 1.5 } end
        if s.kind == "fort" and i % 60 == 30 then s.sprites[#s.sprites + 1] = { k = "fort", x = -4.5 } end
        if i % 45 == 0 then s.sprites[#s.sprites + 1] = { k = "molen", x = 5 + r() * 2 } end
    elseif s.kind == "dorp" then
        if i % 6 == 0 then s.sprites[#s.sprites + 1] = { k = "huis", x = (i % 12 == 0) and -1.9 or 1.9 } end
        if i % 6 == 3 then s.sprites[#s.sprites + 1] = { k = "wilg", x = (i % 12 == 3) and 2.4 or -2.4 } end
    else
        if i % 4 == 0 then s.sprites[#s.sprites + 1] = { k = "populier", x = (i % 8 == 0) and -1.7 or 1.7 } end
        if r() < 0.05 then s.sprites[#s.sprites + 1] = { k = "koe", x = (r() < 0.5 and -1 or 1) * (3 + r() * 2) } end
        if i % 70 == 35 then s.sprites[#s.sprites + 1] = { k = "molen", x = (r() < 0.5 and -1 or 1) * (4 + r() * 2) } end
    end
end
math.randomseed(os.time())

-- ── traffic: overtake it ──
local KINDS = {
    trekker = { v = 0.22, w = 0.2, cols = { "3C8A2E" } },              -- w: width in road half-widths
    fietser = { v = 0.11, w = 0.06, lane = 0.75, cols = { "D04040", "3050C0", "E0B020" } },
    auto = { v = 0.5, w = 0.16, cols = { "2A5CC8", "E8E8E8", "202020", "C8A020", "8A2AA0" } },
    bus = { v = 0.4, w = 0.22, cols = { "F2C230" } },
}
local function car_parts(kind, col)
    if kind == "trekker" then
        return { { "202020", { rect(-0.5, 0, 0.3, 0.55), rect(0.2, 0, 0.3, 0.55) } },
                 { col, { rect(-0.24, 0.12, 0.48, 0.4), rect(-0.2, 0.52, 0.4, 0.45) } },
                 { "A8D0E8", { rect(-0.15, 0.6, 0.3, 0.3) } },
                 { "F08020", { rect(-0.05, 0.97, 0.1, 0.08) } } }
    elseif kind == "fietser" then
        return { { "202020", { circle(0, 0.25, 0.25, 10) } },
                 { col, { rect(-0.28, 0.45, 0.56, 0.75) } },
                 { "E8C8A0", { circle(0, 1.38, 0.2, 8) } } }
    elseif kind == "bus" then
        return { { col, { rect(-0.5, 0.1, 1, 0.95) } },
                 { "303A48", { rect(-0.42, 0.55, 0.84, 0.38) } },
                 { "202020", { rect(-0.45, 0, 0.18, 0.12), rect(0.27, 0, 0.18, 0.12) } },
                 { "E02020", { rect(-0.46, 0.2, 0.1, 0.08), rect(0.36, 0.2, 0.1, 0.08) } } }
    end
    return { { "202020", { rect(-0.46, 0, 0.2, 0.14), rect(0.26, 0, 0.2, 0.14) } },
             { col, { rect(-0.5, 0.1, 1, 0.38), { { -0.38, 0.48 }, { 0.38, 0.48 }, { 0.3, 0.75 }, { -0.3, 0.75 } } } },
             { "304050", { { { -0.3, 0.5 }, { 0.3, 0.5 }, { 0.25, 0.7 }, { -0.25, 0.7 } } } },
             { "E02020", { rect(-0.47, 0.28, 0.14, 0.08), rect(0.33, 0.28, 0.14, 0.08) } } }
end

-- ── the game ──
local G
local function new_traffic(n)
    local t = {}
    local names = { "trekker", "fietser", "auto", "auto", "bus", "fietser", "auto" }
    for k = 1, n do
        local kind = names[(k - 1) % #names + 1]
        local K = KINDS[kind]
        t[k] = { kind = kind, z = (k * TRACK / n + math.random() * SEG * 20) % TRACK,
                 x = K.lane and K.lane * (math.random() < 0.8 and 1 or -1) or (math.random() < 0.5 and -0.45 or 0.45),
                 v = K.v * MAXV * (0.9 + math.random() * 0.2), w = K.w, col = K.cols[math.random(#K.cols)],
                 passed = false }
    end
    return t
end

local function new_game(auto)
    G = { auto = auto, state = auto and "race" or "count", t0 = A.now(), pos = 0, x = 0, v = auto and MAXV * 0.8 or 0,
          time = 45, score = 0, metres = 0, passed = 0, traffic = new_traffic(14), msg = nil, msg_t = 0,
          shake = 0, bg = 0, cp_seen = {}, lap = 1, steer = 0 }
    if not auto then A.sound("honk") end
end

local function seg_at(z) return segs[floor(z / SEG) % N + 1] end

local function robot_dir()
    -- aim for the middle of the free side, lean into the curve, dodge what is close ahead
    local s = seg_at(G.pos + PLAYER_Z)
    local target = -s.curve * 0.08
    for _, c in ipairs(G.traffic) do
        local d = (c.z - G.pos - PLAYER_Z) % TRACK
        if d < SEG * 25 and abs(c.x - target) < (c.w + CAR_W) * 0.7 then
            target = c.x > 0 and c.x - (c.w + CAR_W) * 0.8 or c.x + (c.w + CAR_W) * 0.8
        end
    end
    local diff = target - G.x
    if abs(diff) < 0.04 then return 0 end
    return diff > 0 and 1 or -1
end

local function message(text, secs) G.msg, G.msg_t = text, A.now() + (secs or 1.6) end

local function update(dt)
    local t = A.now()
    if G.state == "count" then
        if t - G.t0 >= 3 then G.state = "race"; A.sound("boost") end
        return
    end
    local dir = 0
    G.brake = G.state == "race" and not G.auto and A.down("left") and A.down("right")
    if G.state == "race" and not G.brake then dir = G.auto and robot_dir() or A.dir() end
    G.steer = G.steer + (dir - G.steer) * min(1, dt * 10)
    local s = seg_at(G.pos + PLAYER_Z)
    local speed = G.v / MAXV
    -- steering, and the curve pushing the car out
    G.x = G.x + dir * dt * 2.2 * max(0.35, speed) - dt * speed * s.curve * CENTRIFUGAL
    G.x = max(-2.4, min(2.4, G.x))
    -- speed: up by itself, down off the road, nothing in the last seconds of a lost race
    local off = abs(G.x) > 1
    if G.brake then
        G.v = G.v - DECEL * 1.2 * dt
    elseif G.state == "race" then
        G.v = G.v + ACCEL * dt
        if off and G.v > OFFV then G.v = G.v - DECEL * dt end
    else
        G.v = G.v - DECEL * 0.4 * dt
    end
    G.v = max(0, min(MAXV, G.v))
    G.shake = off and G.v > 500 and 6 or max(0, G.shake - dt * 30)
    local before = G.pos
    G.pos = (G.pos + G.v * dt) % TRACK
    G.bg = G.bg + s.curve * speed * dt * 40
    local km_h = speed * 120
    if G.state == "race" then
        G.metres = G.metres + km_h / 3.6 * dt * 4          -- (a game's metres: a lap is ~4 km)
        G.time = G.time - dt
        if G.time <= 0 then
            G.time, G.state, G.over_t = 0, "over", t
            G.score = floor(G.metres) + 50 * G.passed
            if not G.auto then
                G.place = A.add_score("polderprix", G.score)
                A.report("result", { game = "polderprix", score = G.score, km = floor(G.metres) / 1000 })
                A.sound("jam")
            end
        end
    end
    -- checkpoints
    local ia, ib = floor((before + PLAYER_Z) / SEG) % N, floor((G.pos + PLAYER_Z) / SEG) % N
    if ia ~= ib then
        local k = ib
        if CHECKPOINTS[k] and G.state == "race" then
            G.time = G.time + 22
            if k == 5 and G.metres > 100 then G.lap = G.lap + 1 end
            message("CONTROLEPOST  +22 s", 2)
            A.sound("bonus")
        end
    end
    -- traffic: drives on; the player runs into it or passes it
    for _, c in ipairs(G.traffic) do
        c.z = (c.z + c.v * dt) % TRACK
        local d = (c.z - G.pos - PLAYER_Z) % TRACK
        if d > TRACK / 2 then d = d - TRACK end
        if d > -SEG * 0.6 and d < SEG * 0.4 and abs(c.x - G.x) < (c.w + CAR_W) / 2 and G.v > c.v then
            G.v = c.v * 0.6
            G.pos = (c.z - PLAYER_Z - SEG * 0.7) % TRACK
            G.shake = 14
            if G.state == "race" and not G.auto then A.sound("crash") end
            c.passed = true                                     -- (no points for one you hit)
        elseif d < -SEG and d > -SEG * 4 and not c.passed then
            c.passed = true
            if G.state == "race" then
                G.passed = G.passed + 1
                if not G.auto then message("INGEHAALD  +50", 0.9) end
            end
        elseif d > SEG * 4 then
            c.passed = false
        end
    end
    if G.state == "race" then G.score = floor(G.metres) + 50 * G.passed end
    if G.state == "over" and t - G.over_t > 8 then new_game(true) end
    if not G.auto and A.idle() > 45 and G.state ~= "over" then new_game(true) end
end

-- ── drawing ──
local function quad(b, x1, y1, w1, x2, y2, w2)
    b[#b + 1] = fmt("m %d %d l %d %d %d %d %d %d ", x1 - w1, y1, x1 + w1, y1, x2 + w2, y2, x2 - w2, y2)
end
local function band(b, y1, y2) b[#b + 1] = fmt("m 0 %d l %d %d %d %d 0 %d ", y2, W, y2, W, y1, y1) end
local function lquad(b, xa1, xb1, y1, xa2, xb2, y2)          -- between two edges, from a to b
    b[#b + 1] = fmt("m %d %d l %d %d %d %d %d %d ", xa1, y1, xb1, y1, xb2, y2, xa2, y2)
end

-- one sprite: parts drawn at screen (sx, sy), width px, cut off below clip_y (the hill in front;
-- points clamped, near enough for these shapes). Parts go into colour buckets `bk` (one ASS
-- event per colour: libass redraws every event each frame, ~0.5 ms each on borg's display)
local function new_buckets() return { order = {}, map = {} } end
local function sprite(bk, parts, sx, sy, px, clip_y)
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
local function flush(out, bk)
    for _, col in ipairs(bk.order) do out[#out + 1] = A.shape(col, table.concat(bk.map[col])) end
end

local HORIZON
local function horizon_path()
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

-- measuring (script-message polderprix-skip <part>): leave one layer out
local SKIP = {}
mp.register_script_message("polderprix-skip", function(k) SKIP = {}; if k and k ~= "" then SKIP[k] = true end end)

local function draw(out)
    local t = A.now()
    local shx = G.shake > 0 and (math.random() - 0.5) * G.shake or 0
    -- sky and the far horizon
    if not SKIP["sky"] then
    out[#out + 1] = A.shape("6FA8DC", A.rect(0, 0, W, 300))
    out[#out + 1] = A.shape("9CC4E6", A.rect(0, 300, W, 160))
    out[#out + 1] = A.shape("CFE3F0", A.rect(0, 460, W, 140))
    HORIZON = HORIZON or horizon_path()
    local off = floor(G.bg * 30) % W
    out[#out + 1] = A.shape("6F8A7A", HORIZON, -off, 500)
    out[#out + 1] = A.shape("6F8A7A", HORIZON, W - off, 500)
    end

    -- the road, near to far
    local base = seg_at(G.pos)
    local pct = (G.pos % SEG) / SEG
    local ps = seg_at(G.pos + PLAYER_Z)
    local ppct = ((G.pos + PLAYER_Z) % SEG) / SEG
    local py = ps.y1 + (ps.y2 - ps.y1) * ppct
    local camY, camX = py + CAMH, G.x * ROADW
    local maxy = H
    local x, dx = 0, -(base.curve * pct)
    local B = { gl = {}, gd = {}, wl = {}, wd = {}, sl = {}, kr = {}, kw = {}, rl = {}, rd = {}, ln = {} }
    local vis = {}
    for n = 0, DRAW - 1 do
        local s = segs[(base.i + n) % N + 1]
        local loop = (base.i + n) >= N and TRACK or 0
        local z1 = s.i * SEG + loop - G.pos
        local z2 = z1 + SEG
        if z1 > 1 then
            local s1, s2 = DEPTH / z1, DEPTH / z2
            local X1 = W / 2 + s1 * (x - camX) * W / 2 + shx
            local Y1 = H / 2 - s1 * (s.y1 - camY) * H / 2
            local W1 = s1 * ROADW * W / 2
            local X2 = W / 2 + s2 * (x + dx - camX) * W / 2 + shx
            local Y2 = H / 2 - s2 * (s.y2 - camY) * H / 2
            local W2 = s2 * ROADW * W / 2
            s.clip, s.sx, s.sy, s.sc = maxy, X1, Y1, s1
            vis[#vis + 1] = s
            if Y2 < Y1 and Y2 < maxy then
                if Y1 > maxy then                       -- partly behind the hill in front: cut it there
                    local f = (maxy - Y2) / (Y1 - Y2)
                    X1, W1, Y1 = X2 + (X1 - X2) * f, W2 + (W1 - W2) * f, maxy
                end
                local even = floor(s.i / 3) % 2 == 0
                band(even and B.gl or B.gd, Y1, Y2)
                if s.kind == "dijk" or s.kind == "fort" then
                    lquad(even and B.wl or B.wd, -10, X1 - W1 * 1.9, Y1, -10, X2 - W2 * 1.9, Y2)
                else
                    lquad(B.sl, X1 - W1 * 2.75, X1 - W1 * 2.55, Y1, X2 - W2 * 2.75, X2 - W2 * 2.55, Y2)
                end
                lquad(B.sl, X1 + W1 * 2.55, X1 + W1 * 2.75, Y1, X2 + W2 * 2.55, X2 + W2 * 2.75, Y2)
                quad(even and B.kr or B.kw, X1, Y1, W1 * 1.12, X2, Y2, W2 * 1.12)
                quad(even and B.rl or B.rd, X1, Y1, W1, X2, Y2, W2)
                if even then quad(B.ln, X1, Y1, W1 * 0.025, X2, Y2, W2 * 0.025) end
                if CHECKPOINTS[s.i] then quad(B.ln, X1, Y1, W1, X2, Y2, W2) end
                maxy = Y1 < maxy and Y1 or maxy
                if Y2 < maxy then maxy = Y2 end
            end
        end
        x, dx = x + dx, dx + s.curve
    end
    local order = { { "6FAF3C", B.gl }, { "64A034", B.gd }, { "4A86B8", B.wl }, { "4580B0", B.wd }, { "3D6E9A", B.sl },
                    { "C83C32", B.kr }, { "E8E8E8", B.kw }, { "707070", B.rl }, { "6A6A6A", B.rd }, { "F4F4F4", B.ln } }
    for k, o in ipairs(order) do
        if #o[2] > 0 and not SKIP["road"] and not (SKIP["grass"] and k <= 2) then out[#out + 1] = A.shape(o[1], table.concat(o[2])) end
    end

    -- sprites and traffic, far to near
    local cars_in = {}
    for _, c in ipairs(G.traffic) do
        local k = floor(c.z / SEG) % N
        cars_in[k] = cars_in[k] or {}
        table.insert(cars_in[k], c)
    end
    local molen = molen_parts(t)
    local scenery, traffic, texts = new_buckets(), new_buckets(), {}
    for v = #vis, 1, -1 do
        if SKIP["sprites"] then break end
        local s = vis[v]
        local half = s.sc * ROADW * W / 2
        for _, sp in ipairs(s.sprites) do
            local def = SPR[sp.k]
            local parts, w = def and def.parts or molen, def and def.w or MOLEN_W
            sprite(scenery, parts, s.sx + sp.x * half, s.sy, s.sc * w * W / 2, s.clip)
        end
        if CHECKPOINTS[s.i] then
            local px = half * 2.3
            sprite(scenery, { { "333333", { rect(-0.5, 0, 0.015, 0.42), rect(0.485, 0, 0.015, 0.42) } },
                          { "F2C230", { rect(-0.5, 0.32, 1, 0.1) } } }, s.sx, s.sy, px, s.clip)
            if px > 200 then
                texts[#texts + 1] = fmt("{\\an5\\pos(%d,%d)\\clip(0,0,%d,%d)\\fs%d\\b1\\bord0\\1c&H202020&}CONTROLEPOST",
                    s.sx, s.sy - px * 0.37, W, s.clip, max(8, floor(px * 0.06)))
            end
        end
        for _, c in ipairs(cars_in[s.i] or {}) do
            local cx = s.sx + c.x * half
            sprite(traffic, car_parts(c.kind, c.col), cx, s.sy, s.sc * c.w * ROADW * W / 2, s.clip)
        end
    end
    flush(out, scenery)
    for _, tx in ipairs(texts) do out[#out + 1] = tx end
    flush(out, traffic)

    -- our car
    local bx, by = W / 2 + G.steer * 30, H - 40 + (G.shake > 0 and (math.random() - 0.5) * G.shake or 0)
    local cw = 300
    local lean = G.steer * 0.05
    local function P(u, v) return { u + lean * v, v } end
    local me = new_buckets()
    sprite(me, {
        { "000000", { { P(-0.55, -0.02), P(0.55, -0.02), P(0.5, 0.05), P(-0.5, 0.05) } } },
        { "181818", { rect(-0.48, 0, 0.2, 0.16), rect(0.28, 0, 0.2, 0.16) } },
        { "D02A2A", { { P(-0.5, 0.1), P(0.5, 0.1), P(0.5, 0.42), P(-0.5, 0.42) }, { P(-0.38, 0.42), P(0.38, 0.42), P(0.3, 0.68), P(-0.3, 0.68) } } },
        { "2A3440", { { P(-0.3, 0.45), P(0.3, 0.45), P(0.25, 0.64), P(-0.25, 0.64) } } },
        { G.brake and "FFB0B0" or "FF4040", G.brake and { rect(-0.5, 0.28, 0.2, 0.11), rect(0.3, 0.28, 0.2, 0.11), rect(-0.1, 0.69, 0.2, 0.04) }
                                             or { rect(-0.47, 0.3, 0.16, 0.07), rect(0.31, 0.3, 0.16, 0.07) } },
        { "F2C230", { rect(-0.12, 0.16, 0.24, 0.07) } },
    }, bx, by, cw, H)
    flush(out, me)

    -- the dashboard
    local speed = floor(G.v / MAXV * 120)
    out[#out + 1] = A.text(40, 50, 4, 40, "FFFFFF", "TIJD")
    out[#out + 1] = A.text(40, 110, 4, 84, G.time < 10 and math.floor(t * 3) % 2 == 0 and "FF4040" or "FFD828", fmt("%d", math.ceil(G.time)))
    out[#out + 1] = A.text(W / 2, 50, 5, 56, "FFD828", "POLDERPRIX")
    out[#out + 1] = A.text(W - 40, 50, 6, 40, "FFFFFF", fmt("SCORE %d", G.score))
    out[#out + 1] = A.text(W - 40, 100, 6, 32, "E0E0E0", fmt("%.1f km  -  %d ingehaald", G.metres / 1000, G.passed))
    out[#out + 1] = A.text(40, H - 60, 4, 56, "FFFFFF", fmt("%d km/u", speed))
    if G.brake then out[#out + 1] = A.text(40, H - 120, 4, 40, "FF7070", "REMMEN") end
    if G.msg and t < G.msg_t then out[#out + 1] = A.text(W / 2, 300, 5, 72, "FFFFFF", G.msg) end
    if G.state == "count" then
        local n = 3 - floor(t - G.t0)
        out[#out + 1] = A.text(W / 2, 420, 5, 200, "FFD828", n > 0 and tostring(n) or "GO")
    end
    if G.auto then
        out[#out + 1] = A.text(W / 2, 140, 5, 34, "FFFFFF", "rijden over de dijk - links en rechts sturen, allebei = remmen")
        A.attract_text(out, 420)
    end
    if G.state == "over" and not G.auto then
        out[#out + 1] = A.shape("000000", A.rect(560, 250, 800, 560), 0, 0, 90)
        out[#out + 1] = A.text(W / 2, 320, 5, 96, "E83B3B", "TIJD OP!")
        out[#out + 1] = A.text(W / 2, 420, 5, 56, "FFFFFF", "SCORE " .. G.score)
        local list = A.scores("polderprix")
        for k = 1, min(5, #list) do
            out[#out + 1] = A.text(W / 2, 480 + k * 52, 5, 40, k == G.place and "FFD828" or "C8C8D8",
                fmt("%d.  %6d   %s", k, list[k].score, list[k].date or ""))
        end
    end
end

local function press()
    if G.auto or (G.state == "over" and A.now() - G.over_t > 1.5) then new_game(false) end
end

A.run{ name = "polderprix", update = update, draw = draw, press = press, backdrop = false,
       reset = function() new_game(true) end }
