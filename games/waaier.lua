-- WAAIER: a crosswind stage through the polder. You are the leader of the orange team. Left = 5%
-- less power, right = 5% more (you start at 75% of your threshold, FTP). Where you ride in the
-- bunch your team sorts out; the power, and so your energy, is yours.
-- Wind is everything: the air you meet is the wind plus your own speed (the apparent wind), and
-- shelter lies downwind behind another rider - straight behind in a headwind, diagonally behind
-- in a crosswind. The road is only 8 m wide: in a crosswind the echelon (de waaier) fills it and
-- whoever doesn't fit rides in the gutter without shelter and gets dropped.
-- Energy: above FTP you burn your reserve (W'), below it you get it back slowly. Empty = no more
-- than 95% FTP. The other teams ride for themselves, take turns, attack in crosswinds, sprint.
local mp = require "mp"
package.path = (debug.getinfo(1, "S").source:match("^@(.*/)") or "./") .. "?.lua;" .. package.path
local A = require "arcade"

local W, H = A.W, A.H
local fmt, floor, abs, min, max, sqrt, cos, sin, rad = string.format, math.floor, math.abs, math.min, math.max, math.sqrt, math.cos, math.sin, math.rad
local RHO, CDA, MASS, CRR = 1.2, 0.30, 75, 0.004 * 75 * 9.81
local ROAD = 8                                    -- m wide
local SX, SY, TOP = 26, 56, 360                   -- px per m along / across, the road's top edge
local WPRIME = 18000                              -- J above FTP

-- the stage: sections {length m, wind from (degrees, 0 = straight ahead, 90 = from the left), m/s}
local COURSE = { { 500, 10, 6 }, { 700, 80, 9 }, { 400, 170, 6 }, { 600, -75, 9 }, { 300, 20, 7 }, { 500, 60, 8 } }
local FINISH = 0
for _, c in ipairs(COURSE) do FINISH = FINISH + c[1] end
local function wind_at(x)
    local d = 0
    for _, c in ipairs(COURSE) do
        if x < d + c[1] then return c[2], c[3] end
        d = d + c[1]
    end
    return COURSE[#COURSE][2], COURSE[#COURSE][3]
end
local function wind_name(phi, ws)
    local a = abs(((phi + 180) % 360) - 180)
    local kind = a < 35 and "TEGENWIND" or a > 145 and "RUGWIND" or "KANTWIND"
    return kind, floor(ws * 3.6)
end

local TEAMS = { { "oranje", "F28C28" }, { "blauw", "2A5CC8" }, { "groen", "3C9A3C" }, { "zwart", "303030" } }

local G
local function new_race(auto)
    local R = {}
    for t, team in ipairs(TEAMS) do
        for k = 1, 5 do
            R[#R + 1] = { team = t, col = team[2], x = -((#R) % 7) * 1.6 - math.random() * 0.6,
                          y = 1 + ((#R * 1.7) % 6), v = 11, P = 230, ftp = 290 + math.random(0, 30),
                          e = WPRIME, pull = 0, me = (t == 1 and k == 1), aggressive = (t == 3 or t == 2) }
        end
    end
    local me = R[1]
    me.ftp = 305
    G = { auto = auto, riders = R, me = me, pct = 75, t0 = A.now(), state = "race", wind_t = 0, msg = nil, msg_t = 0 }
end

-- the apparent wind (air relative to the rider, road coords: x ahead, y to the right) and shelter
local function apparent(r)
    local phi, ws = wind_at(r.x)
    local fx, fy = -cos(rad(phi)) * ws, sin(rad(phi)) * ws     -- the air's flow (from the left: +y)
    return fx - r.v, fy
end
local function shelter(r, ax, ay)
    local n = sqrt(ax * ax + ay * ay) + 1e-6
    local ux, uy = ax / n, ay / n                               -- downwind, as the rider feels it
    local best = 0
    for _, o in ipairs(G.riders) do
        if o ~= r then
            local dx, dy = r.x - o.x, r.y - o.y
            local along = dx * ux + dy * uy
            if along > 0.3 and along < 4 then
                local perp = abs(dx * uy - dy * ux)
                local s = 0.45 * min(1, (4 - along) / 3) * math.exp(-(perp / 0.5) ^ 2)
                if s > best then best = s end
            end
        end
    end
    return best
end

-- where a rider wants to be across the road: in a wheel's shelter (teammates: upwind of the leader)
local function wheel_of(r)
    local w, bd = nil, 12
    for _, o in ipairs(G.riders) do
        local d = o.x - r.x
        if o ~= r and d > 0.2 and d < bd then w, bd = o, d end
    end
    return w
end

local function ai_power(r, dt, wheel, ax, ay)
    local phi, ws = wind_at(r.x)
    local cross = abs(sin(rad(phi))) * ws
    local target
    if G.state == "race" and FINISH - r.x < 250 and r.e > 3000 then
        target = r.ftp * 1.45                                   -- the sprint
    elseif wheel and wheel.x - r.x < 6 then
        local gap = wheel.x - r.x - 1.0
        target = r.P + (wheel.v + 0.6 * gap - r.v) * 60
    else
        r.pull = r.pull + dt
        target = r.ftp * ((r.aggressive and cross > 5) and 1.12 or 0.95)
        if r.pull > 20 then target = r.ftp * 0.75 end           -- done at the front: let them through
        if r.pull > 26 then r.pull = 0 end
    end
    return target
end

local function step(dt)
    local R = G.riders
    for _, r in ipairs(R) do
        local ax, ay = apparent(r)
        local wheel = wheel_of(r)
        -- across the road: into the wheel's shelter (downwind of it), teammates upwind of the leader
        local n = sqrt(ax * ax + ay * ay) + 1e-6
        local ty = r.y
        local guard = r.team == 1 and not r.me and abs(G.me.x - r.x) < 8 and r.e > 2000
        if guard then                                   -- a teammate near the leader: upwind AND ahead of him,
            ty = G.me.y - ay / n * 1.1                  -- so he rides in its shadow (against -apparent wind)
        elseif wheel and wheel.x - r.x < 6 then
            ty = wheel.y + ay / n * 1.0
        elseif abs(ay) / n > 0.3 then                   -- at the front in a crosswind: the windward side,
            ty = ay > 0 and 0.6 or ROAD - 0.6           -- so the echelon has the road to fan out over
        end
        ty = max(0.4, min(ROAD - 0.4, ty))
        r.y = r.y + max(-1.2 * dt, min(1.2 * dt, ty - r.y))
        -- power
        if r.me and not G.auto then
            r.P = r.ftp * G.pct / 100
        elseif r.me then                                        -- the robot: sit in a wheel, never lead
            local want = (wheel and wheel.x - r.x < 6) and ai_power(r, dt, wheel, ax, ay) or r.ftp * 0.85
            if FINISH - r.x < 250 then want = r.ftp * 1.4 end
            G.robot_p = (G.robot_p or r.P) + (want - (G.robot_p or r.P)) * min(1, dt * 2)
            G.pct = max(60, min(140, floor(G.robot_p / r.ftp * 20 + 0.5) * 5))
            r.P = r.ftp * G.pct / 100
        elseif guard then                                       -- hold the spot that shelters the leader
            local tx = G.me.x - ax / n * 1.1
            r.P = r.P + ((G.me.v + 0.8 * (tx - r.x) - r.v) * 60 - 0) * min(1, dt * 3)
        elseif r.team == 1 and G.me.x - r.x > 3 then
            r.P = r.ftp * 0.7                                   -- dropped: wait for the leader
        else
            r.P = r.P + (ai_power(r, dt, wheel, ax, ay) - r.P) * min(1, dt * 3)
        end
        if r.e <= 0 then r.P = min(r.P, r.ftp * 0.95) end
        r.P = max(80, min(r.ftp * 1.6, r.P))
        r.e = r.P > r.ftp and r.e - (r.P - r.ftp) * dt or min(WPRIME, r.e + (r.ftp - r.P) * dt * 0.5)
        r.e = max(0, r.e)
        -- the forces: pedals, air (apparent wind, less in shelter), rolling
        r.sh = shelter(r, ax, ay)
        local air = 0.5 * RHO * CDA * (1 - r.sh) * sqrt(ax * ax + ay * ay) * ax
        local acc = (r.P / max(r.v, 2) + air - CRR) / MASS
        r.v = max(2, r.v + acc * dt)
        r.x = r.x + r.v * dt
    end
    -- no two riders on top of each other
    for i = 1, #R do
        for j = i + 1, #R do
            local a, b = R[i], R[j]
            if abs(a.x - b.x) < 0.9 and abs(a.y - b.y) < 0.55 then
                local push = (0.55 - abs(a.y - b.y)) / 2 * (a.y < b.y and -1 or 1)
                a.y, b.y = max(0.3, min(ROAD - 0.3, a.y + push)), max(0.3, min(ROAD - 0.3, b.y - push))
            end
        end
    end
end

local function place_of(r)
    local n = 1
    for _, o in ipairs(G.riders) do if o.x > r.x then n = n + 1 end end
    return n
end

local function update(dt)
    local t = A.now()
    if G.state == "race" then
        step(dt)
        local phi, ws = wind_at(G.me.x)
        local kind = wind_name(phi, ws)
        if kind ~= G.kind then
            G.kind = kind
            G.msg, G.msg_t = kind == "KANTWIND" and "KANTWIND! ZOEK DE WAAIER" or kind, t + 2.5
        end
        if G.me.x >= FINISH then
            G.state, G.over_t, G.place = "over", t, place_of(G.me)
            G.score = (#G.riders + 1 - G.place) * 100
            if not G.auto then
                G.rank = A.add_score("waaier", G.score)
                A.report("result", { game = "waaier", place = G.place, score = G.score })
                A.sound(G.place <= 3 and "bonus" or "jam")
            end
        end
    elseif t - G.over_t > 8 then
        new_race(true)
    end
    if not G.auto and A.idle() > 60 and G.state == "race" then new_race(true) end
end

-- ── drawing ──
local function ellipse(x, y, rx, ry)
    local k = 0.5523
    return fmt("m %d %d b %d %d %d %d %d %d b %d %d %d %d %d %d b %d %d %d %d %d %d b %d %d %d %d %d %d ",
        x + rx, y, x + rx, y + ry * k, x + rx * k, y + ry, x, y + ry, x - rx * k, y + ry, x - rx, y + ry * k, x - rx, y,
        x - rx, y - ry * k, x - rx * k, y - ry, x, y - ry, x + rx * k, y - ry, x + rx, y - ry * k, x + rx, y)
end

local function draw(out)
    local t = A.now()
    local me = G.me
    local cam = me.x
    local function px(x) return W / 2 - 200 + (x - cam) * SX end
    local function py(y) return TOP + y * SY end
    -- grass, the road, its edges, metre stripes that move
    out[#out + 1] = A.shape("6FAF3C", A.rect(0, 200, W, 760))
    out[#out + 1] = A.shape("4A86B8", A.rect(0, TOP - 90, W, 26))          -- a ditch
    out[#out + 1] = A.shape("4A86B8", A.rect(0, TOP + ROAD * SY + 64, W, 26))
    out[#out + 1] = A.shape("6A6A6A", A.rect(0, TOP, W, ROAD * SY))
    local lines = {}
    local off = (cam * SX) % 120
    for x = -off, W, 120 do lines[#lines + 1] = A.rect(x, TOP + ROAD * SY / 2 - 3, 60, 6) end
    lines[#lines + 1] = A.rect(0, TOP + 4, W, 5) .. A.rect(0, TOP + ROAD * SY - 9, W, 5)
    out[#out + 1] = A.shape("E8E8E8", table.concat(lines))
    -- the finish line
    if FINISH - cam < 80 then
        local fx = px(FINISH)
        local sq = {}
        for k = 0, ROAD * SY / 28 do sq[#sq + 1] = A.rect(fx + (k % 2) * 14, TOP + k * 28, 14, 14) .. A.rect(fx + ((k + 1) % 2) * 14, TOP + k * 28 + 14, 14, 14) end
        out[#out + 1] = A.shape("FFFFFF", table.concat(sq))
    end
    -- wind streaks: the air's own flow over the land
    local phi, ws = wind_at(me.x)
    local fx, fy = -cos(rad(phi)), sin(rad(phi))
    local st = {}
    for k = 0, 40 do
        local u = (k * 137.5 + t * ws * 40) % 2400 - 240
        local v = (k * 71.3) % 700 + 220
        local x0, y0 = (u * fx + (k * 211) % W) % (W + 200) - 100, (v + u * fy * 0.5) % 760 + 200
        st[#st + 1] = fmt("m %d %d l %d %d %d %d %d %d ", x0, y0, x0 + fx * ws * 9, y0 + fy * ws * 9, x0 + fx * ws * 9 + 2, y0 + fy * ws * 9 + 2, x0 + 2, y0 + 2)
    end
    out[#out + 1] = A.shape("FFFFFF", table.concat(st), 0, 0, 170)
    -- the riders: one event per colour (bike + body), helmets, our ring
    local by, bikes, helmets = {}, {}, {}
    for _, r in ipairs(G.riders) do
        local x, y = px(r.x), py(r.y)
        if x > -40 and x < W + 40 then
            by[r.col] = (by[r.col] or "") .. ellipse(x, y, 22, 13)
            bikes[#bikes + 1] = A.rect(x - 34, y - 2, 68, 4)
            helmets[#helmets + 1] = A.circle(x + 12, y, 7)
            A.objects = A.objects + 1
        end
    end
    out[#out + 1] = A.shape("FFD828", A.circle(px(me.x), py(me.y), 32), 0, 0, 60)     -- you, underneath
    out[#out + 1] = A.shape("202020", table.concat(bikes))
    for col, p in pairs(by) do out[#out + 1] = A.shape(col, p) end
    out[#out + 1] = A.shape("F4F4F4", table.concat(helmets))
    if me.sh and me.sh > 0.1 then
        out[#out + 1] = A.text(px(me.x), py(me.y) - 52, 5, 28, "A0FFA0", fmt("uit de wind %d%%", floor(me.sh * 100 + 0.5)))
    end

    -- top: the stage, its wind sections and where everyone is
    out[#out + 1] = A.shape("102030", A.rect(0, 0, W, 190))
    local L, R0 = 120, W - 420
    local d = 0
    for _, c in ipairs(COURSE) do
        local kind = wind_name(c[2], c[3])
        local col = kind == "KANTWIND" and "E05050" or kind == "TEGENWIND" and "E0A040" or "60C060"
        out[#out + 1] = A.shape(col, A.rect(L + d / FINISH * (R0 - L), 40, c[1] / FINISH * (R0 - L) - 4, 18))
        d = d + c[1]
    end
    local dots = {}
    for _, r in ipairs(G.riders) do dots[#dots + 1] = A.rect(L + max(0, min(1, r.x / FINISH)) * (R0 - L) - 2, 64, 4, 14) end
    out[#out + 1] = A.shape("FFFFFF", table.concat(dots))
    out[#out + 1] = A.shape("FFD828", A.rect(L + max(0, min(1, me.x / FINISH)) * (R0 - L) - 4, 30, 8, 52))
    out[#out + 1] = A.text(L, 110, 4, 30, "C8C8D8", fmt("nog %.1f km", max(0, FINISH - me.x) / 1000))
    out[#out + 1] = A.text(L + 300, 110, 4, 30, "C8C8D8", "rood: kantwind   geel: tegenwind   groen: rugwind")
    -- the wind compass, relative to the road (the road runs to the right)
    local cx, cy = W - 230, 95
    out[#out + 1] = A.shape("1E3A55", A.circle(cx, cy, 70))
    out[#out + 1] = A.shape("6A6A6A", A.rect(cx - 70, cy - 8, 140, 16))
    local ax, ay = fx * 55, fy * 55
    out[#out + 1] = A.shape("FFFFFF", fmt("m %d %d l %d %d l %d %d l %d %d ", cx - ax - ay * 0.12, cy - ay + ax * 0.12, cx + ax, cy + ay,
        cx - ax + ay * 0.12, cy - ay - ax * 0.12, cx - ax * 0.6, cy - ay * 0.6))
    local kind, kmh = wind_name(phi, ws)
    out[#out + 1] = A.text(cx + 90, cy - 20, 4, 30, kind == "KANTWIND" and "FF7070" or "FFFFFF", kind)
    out[#out + 1] = A.text(cx + 90, cy + 20, 4, 30, "FFFFFF", kmh .. " km/u")

    -- bottom: power, energy, speed, place
    out[#out + 1] = A.shape("102030", A.rect(0, 960, W, 120))
    out[#out + 1] = A.text(40, 1010, 4, 34, "FFFFFF", "VERMOGEN")
    out[#out + 1] = A.text(260, 1010, 4, 60, G.pct > 100 and "FF9050" or "FFD828", fmt("%d%%", G.pct))
    out[#out + 1] = A.text(420, 1010, 4, 30, "C8C8D8", fmt("%d W", floor(me.P)))
    out[#out + 1] = A.text(600, 1010, 4, 34, "FFFFFF", "ENERGIE")
    out[#out + 1] = A.shape("303030", A.rect(780, 990, 400, 40))
    local ef = me.e / WPRIME
    out[#out + 1] = A.shape(ef < 0.2 and "E04040" or "40C060", A.rect(780, 990, floor(400 * ef), 40))
    out[#out + 1] = A.text(1240, 1010, 4, 40, "FFFFFF", fmt("%d km/u", floor(me.v * 3.6)))
    out[#out + 1] = A.text(W - 40, 1010, 6, 44, "FFD828", fmt("PLEK %d / %d", place_of(me), #G.riders))
    out[#out + 1] = A.text(W / 2, 230, 5, 30, "FFFFFF", "LINKS: minder vermogen   RECHTS: meer")
    if G.msg and t < G.msg_t then out[#out + 1] = A.text(W / 2, 300, 5, 56, "FFD828", G.msg) end
    if G.auto then A.attract_text(out, 900) ; out[#out + 1] = A.text(W / 2, 170, 5, 40, "FFD828", "WAAIER - een etappe door de polder") end
    if G.state == "over" and not G.auto then
        out[#out + 1] = A.shape("000000", A.rect(560, 250, 800, 600), 0, 0, 80)
        out[#out + 1] = A.text(W / 2, 320, 5, 90, "FFD828", G.place == 1 and "ETAPPEWINST!" or ("PLEK " .. G.place))
        out[#out + 1] = A.text(W / 2, 420, 5, 50, "FFFFFF", "SCORE " .. G.score)
        local list = A.scores("waaier")
        for k = 1, min(5, #list) do
            out[#out + 1] = A.text(W / 2, 480 + k * 52, 5, 40, k == G.rank and "FFD828" or "C8C8D8",
                fmt("%d.  %5d   %s", k, list[k].score, list[k].date or ""))
        end
    end
end

local function press(side)
    if G.auto or (G.state == "over" and A.now() - G.over_t > 1.5) then new_race(false); return end
    if G.state == "race" then G.pct = max(40, min(150, G.pct + (side == "right" and 5 or -5))) end
end

A.run{ name = "waaier", update = update, draw = draw, press = press, backdrop = "101820",
       reset = function() new_race(true) end }
