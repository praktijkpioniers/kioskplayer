-- ONDER WATER: the Waterlinie as a puzzle. Open and close sluices so the polders in front of the
-- fort stand knee-deep under water when the enemy comes: too deep to wade, too shallow for boats.
-- The town behind the fort must stay dry. Two buttons: left = the next sluice, right = open/close.
-- Every round the land lies differently (heights), so the same sluices do different things.
-- Nobody playing: the robot plays (attract mode).
--
--   mpv --idle=yes --force-window=yes --no-osc --script=games/water.lua
local mp = require "mp"
package.path = (debug.getinfo(1, "S").source:match("^@(.*/)") or "./") .. "?.lua;" .. package.path
local A = require "arcade"

local W, H = A.W, A.H
local ROUND_S = 80                              -- until the enemy comes
local KNEE = { 0.30, 0.60 }                     -- metres: knee-deep
local RIVER_LEVEL, DRAIN_LEVEL = 1.6, -1.2
local K = 0.16                                  -- sluice flow (m³-ish per s per √m)

-- the map (px): river on top, the drain canal below, compartments in between
local MAP_Y0, MAP_Y1 = 230, 880
local RIVER = { y0 = 112, y1 = 200 }
local DRAIN = { y0 = 900, y1 = 928 }
local FORT = { x0 = 820, x1 = 960 }

local function comp(name, x0, x1, kind)
    return { name = name, x0 = x0, x1 = x1, kind = kind, area = (x1 - x0) / 100, vol = 0, ground = 0 }
end
local C = {
    town = comp("stad", 40, 420, "town"),
    a = comp("achterland", 440, 800, "free"),
    b = comp("polder 1", 980, 1280, "zone"),
    c = comp("polder 2", 1300, 1580, "zone"),
    d = comp("polder 3", 1600, 1880, "zone"),
}
local ORDER = { "town", "a", "b", "c", "d" }
local RIVER_C = { name = "rivier", fixed = RIVER_LEVEL }
local DRAIN_C = { name = "boezem", fixed = DRAIN_LEVEL }

-- sluices: between two compartments; where it is drawn (x, y) and which way (h = in a horizontal dike)
local SLUICES = {
    { from = RIVER_C, to = C.a, x = 620, y = 215, h = true },
    { from = RIVER_C, to = C.b, x = 1130, y = 215, h = true },
    { from = RIVER_C, to = C.d, x = 1740, y = 215, h = true },
    { from = C.town, to = C.a, x = 430, y = 560, h = false },
    { from = C.b, to = C.c, x = 1290, y = 560, h = false },
    { from = C.c, to = C.d, x = 1590, y = 560, h = false },
    { from = C.a, to = DRAIN_C, x = 620, y = 890, h = true },
    { from = C.c, to = DRAIN_C, x = 1440, y = 890, h = true },
}

local G = {}

local function level(c) return c.fixed or (c.ground + c.vol / c.area) end
local function depth(c) return c.vol / c.area end

local function status(c)
    local d = depth(c)
    if c.kind == "town" then return d < 0.05 and "droog" or "ONDER WATER", d < 0.05 end
    if d < 0.05 then return "droog", false end
    if d < KNEE[1] then return "te ondiep", false end
    if d <= KNEE[2] then return "kniediep", true end
    return "te diep: boten!", false
end

local function new_round(auto)
    local best = G.best or 0
    G = { auto = auto, sel = 1, t_end = A.now() + ROUND_S, state = "play", score = G.score or 0,
          round = (G.round or 0) + 1, best = best, robot_t = 0, soldiers = {} }
    if not auto and G.round == 1 then G.score = 0 end
    -- the land differs per round (metres, relative)
    local h = { { 0.0, -0.4, 0.5 }, { 0.4, 0.0, -0.3 }, { -0.3, 0.3, 0.0 }, { 0.2, -0.2, 0.4 } }
    local pick = h[math.random(1, #h)]
    C.b.ground, C.c.ground, C.d.ground = pick[1], pick[2], pick[3]
    C.town.ground, C.a.ground = -0.2 + math.random() * 0.2, 0.1 + math.random() * 0.3
    for _, k in ipairs(ORDER) do C[k].vol = 0 end
    for _, s in ipairs(SLUICES) do s.open = false end
end

local function new_game(auto)
    G.round, G.score = 0, 0
    new_round(auto)
end

-- ── the water ──
local function flow(s, dt)
    if not s.open then return end
    local a, b = s.from, s.to
    local la, lb = level(a), level(b)
    local sill = math.max(a.fixed and -9 or a.ground, b.fixed and -9 or b.ground)
    local hi, lo = a, b
    if lb > la then hi, lo = b, a end
    local dh = math.abs(la - lb)
    local above = level(hi) - sill                 -- water above the sill on the high side
    if dh < 1e-4 or above <= 0 then return end
    local q = K * math.sqrt(dh) * math.min(1, above / 0.3) * dt
    -- not past level: what evens the two out
    local eq
    if hi.fixed then eq = dh * lo.area
    elseif lo.fixed then eq = math.min(hi.vol, dh * hi.area)
    else eq = dh * hi.area * lo.area / (hi.area + lo.area) end
    q = math.min(q, eq, hi.fixed and q or hi.vol)
    if not hi.fixed then hi.vol = hi.vol - q end
    if not lo.fixed then lo.vol = lo.vol + q end
    s.q = q / dt
end

-- the robot: is this sluice better open? (it moves water towards what each side wants)
local function want(c)
    if c.fixed then return 0 end
    local d = depth(c)
    local target = c.kind == "zone" and 0.45 or 0
    return target - d                              -- > 0: wants more water
end
local function better_open(s)
    local la, lb = level(s.from), level(s.to)
    local src, dst = s.from, s.to
    if lb > la then src, dst = s.to, s.from end
    if math.abs(la - lb) < 0.02 then return false end
    local w_dst, w_src = want(dst), want(src)
    if dst.kind == "town" then return false end
    -- (a polder that has enough may pass water on to one that needs much more)
    local pass_on = w_dst > 0.15 and w_src < 0.1
    return ((w_dst > 0.06 or dst.fixed ~= nil) and (w_src < -0.06 or src.fixed ~= nil or pass_on)) == true
end
local function robot()
    local t = A.now()
    if t < G.robot_t then return end
    G.robot_t = t + 0.7
    local s = SLUICES[G.sel]
    if better_open(s) ~= s.open then s.open = not s.open return end
    for i = 1, #SLUICES do
        local j = (G.sel + i - 1) % #SLUICES + 1
        if better_open(SLUICES[j]) ~= SLUICES[j].open then G.sel = j return end
    end
end

local function verdict()
    local ok_all, why = true, nil
    if depth(C.town) >= 0.05 then return false, "De stad is ondergelopen!" end
    for _, k in ipairs({ "b", "c", "d" }) do
        local st, ok = status(C[k])
        if not ok then
            ok_all = false
            if st == "te diep: boten!" then why = why or "Te diep: de vijand vaart er met bootjes overheen."
            else why = why or "Te ondiep: de vijand loopt er gewoon doorheen." end
        end
    end
    if ok_all then return true, "Gered! Te diep om te lopen, te ondiep om te varen." end
    return false, why
end

local function update(dt)
    local t = A.now()
    if G.state == "play" then
        if G.auto then robot() end
        for _ = 1, 4 do for _, s in ipairs(SLUICES) do flow(s, dt / 4) end end
        if t >= G.t_end then
            G.state, G.end_t = "enemy", t
            G.win, G.why = verdict()
            local deep = G.why and G.why:find("bootjes")
            for i = 1, 7 do
                G.soldiers[i] = { x = W + 40 + i * 46, y = 380 + (i % 4) * 90, boat = deep }
            end
            if G.win then G.score = G.score + 100 end
            if not G.auto then A.report("result", { game = "water", win = G.win, round = G.round, score = G.score }) end
        end
        if not G.auto and A.idle() > 60 then new_game(true) end
    elseif G.state == "enemy" then
        local stop = G.win and (C.d.x1 + 30) or (FORT.x1 + 20)
        for _, s in ipairs(G.soldiers) do
            if s.x > stop then s.x = s.x - (s.boat and 110 or 80) * dt end
        end
        if t - G.end_t > 9 then
            if G.win or G.auto then new_round(G.auto)
            else G.best = math.max(G.best, G.score); A.game_over(function() new_game(false) end) end
        end
    end
end

-- ── drawing ──
local LAND, WATER, DIKE = "5E9A45", "3D7CC9", "8B6B3D"

local function draw(out)
    local t = A.now()
    local function put(col, path, x, y, a) out[#out + 1] = A.shape(col, path, x, y, a) end
    -- river and drain, with moving glints
    put("2E6DB4", A.rect(0, RIVER.y0, W, RIVER.y1 - RIVER.y0))
    put("24548C", A.rect(0, DRAIN.y0, W, DRAIN.y1 - DRAIN.y0))
    local g = {}
    for i = 0, 24 do
        local x = (i * 90 + t * 60) % (W + 90) - 90
        g[#g + 1] = A.rect(x, RIVER.y0 + 20 + (i % 3) * 22, 40, 4)
    end
    put("8CB8E8", table.concat(g), 0, 0, 90)
    out[#out + 1] = A.text(30, RIVER.y0 + 44, 4, 34, "FFFFFF", "RIVIER")
    -- dikes: the river dike, the ground between compartments, the fort's strip
    put(DIKE, A.rect(0, RIVER.y1, W, MAP_Y0 - RIVER.y1) .. A.rect(0, MAP_Y1, W, DRAIN.y0 - MAP_Y1)
        .. A.rect(0, MAP_Y0, 40, MAP_Y1 - MAP_Y0) .. A.rect(420, MAP_Y0, 20, MAP_Y1 - MAP_Y0)
        .. A.rect(800, MAP_Y0, 20, MAP_Y1 - MAP_Y0) .. A.rect(960, MAP_Y0, 20, MAP_Y1 - MAP_Y0)
        .. A.rect(1280, MAP_Y0, 20, MAP_Y1 - MAP_Y0) .. A.rect(1580, MAP_Y0, 20, MAP_Y1 - MAP_Y0)
        .. A.rect(1880, MAP_Y0, 40, MAP_Y1 - MAP_Y0))
    -- compartments: land, ditches, water on top (alpha by depth)
    local land, ditch = {}, {}
    for _, k in ipairs(ORDER) do
        local c = C[k]
        land[#land + 1] = A.rect(c.x0, MAP_Y0, c.x1 - c.x0, MAP_Y1 - MAP_Y0)
        for y = MAP_Y0 + 50, MAP_Y1 - 20, 60 do ditch[#ditch + 1] = A.rect(c.x0 + 10, y, c.x1 - c.x0 - 20, 3) end
    end
    put(LAND, table.concat(land))
    put("3F7A30", table.concat(ditch))
    for _, k in ipairs(ORDER) do
        local c = C[k]
        local d = depth(c)
        if d > 0.005 then
            local a = math.floor(255 - math.min(1, 0.25 + d / 0.9) * 235)
            put(WATER, A.rect(c.x0, MAP_Y0, c.x1 - c.x0, MAP_Y1 - MAP_Y0), 0, 0, a)
        end
    end
    -- the fort (a star of bastions) and the town (houses)
    put("7A9A50", A.rect(FORT.x0, MAP_Y0, FORT.x1 - FORT.x0, MAP_Y1 - MAP_Y0))
    local fx, fy, r = (FORT.x0 + FORT.x1) / 2, 555, 62
    local star = {}
    for i = 0, 9 do
        local rr = i % 2 == 0 and r or r * 0.6
        local a = math.pi * i / 5 - math.pi / 2
        star[#star + 1] = string.format("%d %d", fx + rr * math.cos(a), fy + rr * math.sin(a))
    end
    put("6E5A44", "m " .. star[1] .. " l " .. table.concat(star, " ", 2) .. " ")
    put("9CC070", A.circle(fx, fy, 22))
    out[#out + 1] = A.text(fx, fy + 100, 5, 34, "FFFFFF", "FORT")
    local walls, roofs = {}, {}
    for i = 0, 11 do
        local hx, hy = 70 + (i % 4) * 88, 330 + math.floor(i / 4) * 170
        walls[#walls + 1] = A.rect(hx, hy, 56, 44)
        roofs[#roofs + 1] = string.format("m %d %d l %d %d %d %d ", hx - 6, hy, hx + 28, hy - 30, hx + 62, hy)
    end
    put("D8C8A8", table.concat(walls))
    put("B03A2E", table.concat(roofs))
    -- labels: name, depth, status per compartment
    for _, k in ipairs(ORDER) do
        local c = C[k]
        local cx = (c.x0 + c.x1) / 2
        local st, ok = status(c)
        local col = (c.kind == "free") and "FFFFFF" or (ok and "7CFF7C" or "FFB040")
        if c.kind == "town" and not ok then col = "FF5050" end
        out[#out + 1] = A.text(cx, MAP_Y1 - 96, 5, 34, "FFFFFF", c.name:upper())
        out[#out + 1] = A.text(cx, MAP_Y1 - 56, 5, 30, col,
            string.format("%d cm  %s", math.floor(depth(c) * 100 + 0.5), c.kind == "free" and "" or st))
        if c.kind == "zone" then
            out[#out + 1] = A.text(cx, MAP_Y0 + 30, 5, 24, "E8F0FF",
                string.format("land %+d cm", math.floor(c.ground * 100 + 0.5)))
        end
    end
    -- sluices: a gate in the dike; open = a gap with water running; the chosen one in yellow
    for i, s in ipairs(SLUICES) do
        local w, h = s.h and 56 or 24, s.h and 24 or 56
        if i == G.sel and G.state == "play" then
            put("FFD828", A.rect(s.x - w / 2 - 8, s.y - h / 2 - 8, w + 16, h + 16))
        end
        put(s.open and "5FA8FF" or "303030", A.rect(s.x - w / 2, s.y - h / 2, w, h))
        if s.open then put("FFFFFF", A.rect(s.x - (s.h and 3 or 10), s.y - (s.h and 10 or 3), s.h and 6 or 20, s.h and 20 or 6)) end
        A.objects = A.objects + 1
    end
    -- the enemy: soldiers (or boats) coming from the east
    if #G.soldiers > 0 then
        local p = {}
        for _, s in ipairs(G.soldiers) do
            if s.boat then
                p[#p + 1] = string.format("m %d %d l %d %d %d %d %d %d ", s.x - 30, s.y, s.x + 30, s.y, s.x + 20, s.y + 16, s.x - 20, s.y + 16)
                p[#p + 1] = A.rect(s.x - 4, s.y - 30, 8, 30)
            else
                p[#p + 1] = A.circle(s.x, s.y - 34, 9) .. A.rect(s.x - 9, s.y - 24, 18, 26)
                    .. A.rect(s.x - 9, s.y + 2, 6, 20) .. A.rect(s.x + 3, s.y + 2, 6, 20)
            end
        end
        put("2A2A40", table.concat(p))
    end
    -- HUD
    out[#out + 1] = A.text(40, 45, 4, 46, "FFFFFF", "SCORE " .. G.score)
    out[#out + 1] = A.text(W / 2, 45, 5, 46, "FFFFFF", "ONDER WATER")
    if G.state == "play" then
        local left = math.max(0, G.t_end - t)
        out[#out + 1] = A.text(W - 40, 45, 6, 46, left < 15 and "FF6060" or "FFFFFF",
            string.format("vijand over %d s", math.ceil(left)))
        out[#out + 1] = A.text(W / 2, 1000, 5, 34, "FFFFFF",
            "LINKS: volgende sluis     RECHTS: sluis open / dicht     doel: polders kniediep (30-60 cm), stad droog")
    else
        out[#out + 1] = A.text(W / 2, 1000, 5, 56, G.win and "7CFF7C" or "FF6060", G.why or "")
    end
    if G.auto and G.state == "play" then A.attract_text(out, 300) end
end

local function press(side)
    if G.auto then new_game(false) return end
    if G.state ~= "play" then return end
    if side == "left" then
        G.sel = G.sel % #SLUICES + 1
    else
        SLUICES[G.sel].open = not SLUICES[G.sel].open
    end
end

A.run{ name = "water", update = update, draw = draw, press = press, backdrop = "1A2A1A",
       reset = function() new_game(true) end }
