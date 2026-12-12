-- SCHOOTSVELD: keep the fort's field of fire clear. Seen from above: the fort and its first ring
-- (Kringenwet, 1853: close to a fort only wooden buildings - in a war they could be pulled down
-- or burnt quickly). Stone houses and trees inside the ring must go; wooden houses may stay, and
-- outside the ring everything may stay. Two buttons: left = the next building or tree,
-- right = mark it for demolition (again: unmark). When the time is up the enemy comes and the
-- demolition crew does what was marked. Nobody playing: the robot plays (attract mode).
--
--   mpv --idle=yes --force-window=yes --no-osc --script=games/schootsveld.lua
local mp = require "mp"
package.path = (debug.getinfo(1, "S").source:match("^@(.*/)") or "./") .. "?.lua;" .. package.path
local A = require "arcade"

local W, H = A.W, A.H
local ROUND_S = 40
local FX, FY = 190, 560                         -- the fort
local RING = 640                                -- the first ring, "300 m"
local fmt = string.format

local G = {}

local function inside(o) return math.sqrt((o.x - FX) ^ 2 + (o.y - FY) ^ 2) < RING end
local function must_go(o) return inside(o) and (o.kind == "stone" or o.kind == "tree") end

local function new_round(auto)
    local keep = { score = G.score or 0, round = (G.round or 0) + 1, best = G.best or 0 }
    G = { auto = auto, objs = {}, cows = {}, sel = 1, state = "play", t_end = A.now() + ROUND_S,
          score = keep.score, round = keep.round, best = keep.best, robot_t = 0 }
    local function free(x, y, d)
        if math.sqrt((x - FX) ^ 2 + (y - FY) ^ 2) < 250 then return false end
        for _, o in ipairs(G.objs) do if math.abs(o.x - x) < d and math.abs(o.y - y) < d then return false end end
        return true
    end
    local kinds = { "wood", "stone", "tree" }
    local n_inside, tries = 0, 0
    while #G.objs < 15 and tries < 3000 do
        tries = tries + 1
        local x, y = math.random(260, 1830), math.random(190, 950)
        local want_inside = n_inside < 9
        local o = { x = x, y = y, kind = kinds[math.random(1, 3)], marked = false }
        if want_inside then                         -- inside: more often something that must go
            o.kind = math.random() < 0.6 and kinds[math.random(2, 3)] or "wood"
        end
        if free(x, y, 120) and (inside(o) == want_inside or not want_inside) then
            G.objs[#G.objs + 1] = o
            if inside(o) then n_inside = n_inside + 1 end
        end
    end
    table.sort(G.objs, function(a, b) return a.x < b.x end)
    for _ = 1, 4 do
        local x, y = math.random(300, 1800), math.random(200, 940)
        if free(x, y, 90) then G.cows[#G.cows + 1] = { x = x, y = y, d = math.random() < 0.5 and 1 or -1 } end
    end
end

local function new_game(auto)
    G.score, G.round = 0, 0
    new_round(auto)
end

local function judge()
    local good, bad, notes = 0, 0, {}
    for _, o in ipairs(G.objs) do
        if must_go(o) and o.marked then o.verdict, good = "good", good + 1
        elseif must_go(o) then o.verdict, bad = "missed", bad + 1
        elseif o.marked then o.verdict, bad = "wrong", bad + 1
        else o.verdict = "ok" end
    end
    local pts = good * 20 - bad * 15
    G.score = math.max(0, G.score + pts)
    G.good, G.bad, G.pts = good, bad, pts
end

local function robot()
    local t = A.now()
    if t < G.robot_t or G.state ~= "play" then return end
    G.robot_t = t + 0.55
    local o = G.objs[G.sel]
    local want = must_go(o)
    if math.random() < 0.07 then want = not want end        -- not perfect
    if o.marked ~= want and not o.robot_done then o.marked = want; o.robot_done = true return end
    o.robot_done = true
    if G.sel < #G.objs then G.sel = G.sel + 1 else G.t_end = math.min(G.t_end, t + 1) end
end

local function update(dt)
    local t = A.now()
    for _, c in ipairs(G.cows) do                          -- the cows graze about
        c.x = c.x + c.d * 6 * dt
        if math.random() < dt * 0.1 then c.d = -c.d end
    end
    if G.state == "play" then
        if G.auto then robot() end
        if t >= G.t_end then
            G.state, G.end_t = "judge", t
            judge()
            if not G.auto then A.report("result", { game = "schootsveld", score = G.score, round = G.round,
                                                   good = G.good, bad = G.bad }) end
        end
        if not G.auto and A.idle() > 45 then new_game(true) end
    elseif G.state == "judge" and t - G.end_t > 9 then
        if G.auto then new_round(true)
        elseif G.round >= 3 then G.best = math.max(G.best, G.score); A.game_over(function() new_game(false) end)
        else new_round(false) end
    end
end

-- ── drawing: shapes per colour ──
local function draw(out)
    local t = A.now()
    local bucket, order = {}, {}
    local function add(col, path)
        if not bucket[col] then bucket[col] = {}; order[#order + 1] = col end
        local b = bucket[col]
        b[#b + 1] = path
    end
    local function flush() for _, col in ipairs(order) do out[#out + 1] = A.shape(col, table.concat(bucket[col])) end bucket, order = {}, {} end

    -- fields: strips of slightly different green
    for i = 0, 8 do add(i % 2 == 0 and "5E9A45" or "659F4B", A.rect(0, 100 + i * 110, W, 110)) end
    flush()
    -- the first ring: a lighter disc and a dashed line
    out[#out + 1] = A.shape("FFFFFF", A.circle(FX, FY, RING), 0, 0, 225)
    for i = 0, 89 do
        local a = 2 * math.pi * i / 90
        local x, y = FX + RING * math.cos(a), FY + RING * math.sin(a)
        if y > 95 then add("F0F0D0", A.rect(x - 5, y - 5, 10, 10)) end
    end
    flush()
    out[#out + 1] = A.text(FX + 20, FY + 205, 5, 30, "FFFFE0", "1e KRING  ·  300 m")
    -- the fort: a star with a moat
    out[#out + 1] = A.shape("3D7CC9", A.circle(FX, FY, 150))
    local star = {}
    for i = 0, 9 do
        local rr = i % 2 == 0 and 130 or 80
        local a = math.pi * i / 5 - math.pi / 2
        star[#star + 1] = fmt("%d %d", FX + rr * math.cos(a), FY + rr * math.sin(a))
    end
    out[#out + 1] = A.shape("6E5A44", "m " .. star[1] .. " l " .. table.concat(star, " ", 2) .. " ")
    out[#out + 1] = A.shape("8DB060", A.circle(FX, FY, 50))
    out[#out + 1] = A.text(FX, FY, 5, 34, "FFFFFF", "FORT")
    -- cows
    for _, c in ipairs(G.cows) do
        add("F4F4F0", A.rect(c.x - 22, c.y - 12, 44, 24) .. A.rect(c.x + c.d * 22 - 6, c.y - 8, 12, 16))
        add("202020", A.circle(c.x - 8, c.y - 2, 6) .. A.circle(c.x + 10, c.y + 4, 5))
    end
    -- selection glow under the chosen one
    if G.state == "play" then
        local o = G.objs[G.sel]
        out[#out + 1] = A.shape("FFD828", A.circle(o.x, o.y, 62), 0, 0, 90)
    end
    -- buildings and trees (demolished ones are gone once judged)
    for _, o in ipairs(G.objs) do
        local x, y = o.x, o.y
        local gone = G.state == "judge" and o.marked
        if gone then
            add("8A7A60", A.rect(x - 34, y - 6, 68, 24))                      -- rubble
        elseif o.kind == "wood" then
            add("A0703C", A.rect(x - 32, y - 14, 64, 40))
            for px = x - 28, x + 26, 10 do add("7A522A", A.rect(px, y - 14, 3, 40)) end
            add("5A3A1E", fmt("m %d %d l %d %d %d %d ", x - 40, y - 14, x, y - 46, x + 40, y - 14))
        elseif o.kind == "stone" then
            add("B5452F", A.rect(x - 32, y - 14, 64, 42))
            for py = y - 6, y + 22, 9 do add("8A3020", A.rect(x - 32, py, 64, 3)) end
            add("505A64", fmt("m %d %d l %d %d %d %d ", x - 40, y - 14, x, y - 48, x + 40, y - 14))
            add("505A64", A.rect(x + 16, y - 50, 10, 24))
        else
            add("5A3A1E", A.rect(x - 6, y + 4, 12, 26))
            add("2F6B2A", A.circle(x, y - 12, 32))
            add("3F8A36", A.circle(x - 8, y - 20, 18))
        end
        A.objects = A.objects + 1
    end
    flush()
    -- marks and verdicts
    for _, o in ipairs(G.objs) do
        if G.state == "play" and o.marked then
            local x, y, s = o.x, o.y - 10, 30
            add("E5484D", fmt("m %d %d l %d %d %d %d %d %d ", x - s, y - s + 8, x - s + 8, y - s, x + s, y + s - 8, x + s - 8, y + s)
                .. fmt("m %d %d l %d %d %d %d %d %d ", x + s - 8, y - s, x + s, y - s + 8, x - s + 8, y + s, x - s, y + s - 8))
        end
    end
    flush()
    if G.state == "judge" then
        for _, o in ipairs(G.objs) do
            local txt, col = nil, nil
            if o.verdict == "good" then txt, col = "goed", "7CFF7C"
            elseif o.verdict == "missed" then txt, col = o.kind == "tree" and "boom staat in de weg" or "steen: had weg gemoeten", "FF6060"
            elseif o.verdict == "wrong" then txt, col = inside(o) and "hout mocht blijven" or "buiten de kring: mocht blijven", "FFB040" end
            if txt then out[#out + 1] = A.text(o.x, o.y + 52, 5, 26, col, txt) end
        end
    end
    -- HUD
    out[#out + 1] = A.shape("101418", A.rect(0, 0, W, 96))
    out[#out + 1] = A.shape("101418", A.rect(0, 975, W, 105))
    out[#out + 1] = A.text(40, 45, 4, 46, "FFFFFF", "SCORE " .. G.score)
    out[#out + 1] = A.text(W / 2, 45, 5, 46, "FFFFFF", "SCHOOTSVELD  -  RONDE " .. G.round)
    if G.state == "play" then
        local left = math.max(0, G.t_end - t)
        out[#out + 1] = A.text(W - 40, 45, 6, 46, left < 10 and "FF6060" or "FFFFFF", fmt("vijand over %d s", math.ceil(left)))
        out[#out + 1] = A.text(W / 2, 1025, 5, 32, "FFFFFF",
            "LINKS: volgende     RECHTS: slopen ja/nee     In de 1e kring alleen hout. Stenen huizen en bomen nemen het zicht weg.")
    else
        out[#out + 1] = A.text(W / 2, 1025, 5, 44, G.bad == 0 and "7CFF7C" or "FFD828",
            fmt("%d goed, %d fout   (%+d)   %s", G.good, G.bad, G.pts,
                G.bad == 0 and "Vrij schootsveld!" or "Houten huizen kun je in een oorlog snel weghalen."))
    end
    if G.auto and G.state == "play" then A.attract_text(out, 160) end
end

local function press(side)
    if G.auto then new_game(false) return end
    if G.state ~= "play" then return end
    if side == "left" then G.sel = G.sel % #G.objs + 1
    else G.objs[G.sel].marked = not G.objs[G.sel].marked end
end

A.run{ name = "schootsveld", update = update, draw = draw, press = press, backdrop = "1A2A1A",
       reset = function() new_game(true) end }
