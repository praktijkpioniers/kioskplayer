-- WAAIER: a crosswind stage through the polder. You are the leader of the orange team (you start at
-- 75% of your threshold, FTP). A short press: try to move over (left / right, a bike's width; who
-- rides there may block you). Holding: left = less power, right = more (5% every 0.3 s).
-- Your teammates ride upwind of you; the power, and so your energy, is yours.
-- Wind is everything: the air you meet is the wind plus your own speed (the apparent wind), and
-- shelter lies downwind behind another rider - straight behind in a headwind, diagonally behind
-- in a crosswind. The stage runs over a dike: up in the wind, and the road is only 5 m wide: in a crosswind the echelon (de waaier) fills it and
-- whoever doesn't fit rides in the gutter without shelter and gets dropped.
-- Energy: above FTP you burn your reserve (W'), below it you get it back slowly. Empty = no more
-- than 95% FTP. Every team has a leader (kopman: you, in orange), three domestiques (knechten)
-- who shelter their leader until they are empty, and a sprinter who saves himself for the finish.
-- Riders differ: FTP, reserve (W'), weight, sprint. The route is fixed; the wind isn't: every race
-- it blows from somewhere else, so the same polder gives another race (later: today's real wind).
local mp = require "mp"
package.path = (debug.getinfo(1, "S").source:match("^@(.*/)") or "./") .. "?.lua;" .. package.path
local A = require "arcade"

local W, H = A.W, A.H
local fmt, floor, abs, min, max, sqrt, cos, sin, rad = string.format, math.floor, math.abs, math.min, math.max, math.sqrt, math.cos, math.sin, math.rad
local RHO, CDA, G9 = 1.2, 0.30, 9.81
local ROAD = 5                                    -- m wide: a dike road (the echelon fits 6 or 7)
local HOLD_S = 0.35                               -- s: shorter = move over, longer = power

-- the stage: sections {length m, wind from (degrees, 0 = straight ahead, 90 = from the left), m/s}
-- (on the dike: a quarter more wind than down in the polder)
-- the route: sections {length m, heading (degrees, 0 = the start's direction, + = turned right),
-- how exposed (the wind's strength there)}; the wind is drawn per race (G.wf from, G.ws m/s)
local COURSE = { { 500, 0, 1.0 }, { 700, -70, 1.1 }, { 400, -160, 0.95 }, { 600, 85, 1.1 }, { 300, -10, 1.0 }, { 500, -50, 1.05 } }
local FINISH = 0
for _, c in ipairs(COURSE) do FINISH = FINISH + c[1] end
local G
local function section_wind(c)                   -- relative to the road: 0 = straight ahead, 90 = from the left
    return ((G.wf - c[2]) + 180) % 360 - 180, G.ws * c[3]
end
local function wind_at(x)
    local d = 0
    for _, c in ipairs(COURSE) do
        if x < d + c[1] then return section_wind(c) end
        d = d + c[1]
    end
    return section_wind(COURSE[#COURSE])
end
local function wind_name(phi, ws)
    local a = abs(((phi + 180) % 360) - 180)
    local kind = a < 35 and "TEGENWIND" or a > 145 and "RUGWIND" or "KANTWIND"
    return kind, floor(ws * 3.6)
end

local TEAMS = { { "oranje", "F28C28" }, { "blauw", "2A5CC8" }, { "groen", "3C9A3C" }, { "zwart", "303030" } }
local NAMES = { "de Vries", "Jansen", "Bakker", "Visser", "Smit", "Meijer", "de Boer", "Mulder", "de Groot", "Bos",
                "Vos", "Peters", "Hendriks", "van Dijk", "Kok", "Dekker", "Brouwer", "de Wit", "Dijkstra", "Smits" }
-- roles: a leader (kopman), three domestiques (knecht), a sprinter. ftp W, wp J (reserve above
-- FTP), m kg (rider + bike), sprint = the power he can hold in the final, times FTP
local ROLES = { "kopman", "knecht", "knecht", "knecht", "sprinter" }
local function stats(role)
    local r = math.random
    if role == "kopman" then return { ftp = 300 + r(0, 15), wp = 20000, m = 72, sprint = 1.45 } end
    if role == "sprinter" then return { ftp = 280 + r(0, 10), wp = 26000, m = 80, sprint = 1.8 } end
    return { ftp = 295 + r(0, 25), wp = 14000 + r(0, 3000), m = 74, sprint = 1.4 }
end

local function new_race(auto)
    local R, names = {}, {}
    for k, n in ipairs(NAMES) do names[k] = n end
    for t, team in ipairs(TEAMS) do
        for k, role in ipairs(ROLES) do
            local st = stats(role)
            local r = { team = t, col = team[2], role = role, x = -((#R) % 7) * 1.6 - math.random() * 0.6,
                        y = 0.6 + ((#R * 1.7) % (ROAD - 1.2)), v = 11, P = 230, pull = 0,
                        me = (t == 1 and k == 1), aggressive = (t == 3 or t == 2),
                        name = table.remove(names, math.random(#names)) }
            for key, v in pairs(st) do r[key] = v end
            r.e = r.wp
            R[#R + 1] = r
        end
    end
    local me = R[1]
    me.ftp, me.name = 305, "JIJ"
    local leaders = {}
    for _, r in ipairs(R) do if r.role == "kopman" then leaders[r.team] = r end end
    G = { auto = auto, riders = R, me = me, leaders = leaders, pct = 75, ty = me.y, hold = {}, t0 = A.now(),
          state = "race", msg = nil, msg_t = 0, empty = {},
          wf = math.random(0, 359), ws = 7 + math.random() * 4 }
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
        target = r.ftp * r.sprint                               -- the sprint
    elseif wheel and wheel.x - r.x < 6 then
        local gap = wheel.x - r.x - 1.0
        target = r.P + (wheel.v + 0.6 * gap - r.v) * 60
    else
        r.pull = r.pull + dt
        target = r.ftp * ((r.aggressive and cross > 5 and r.role ~= "sprinter") and 1.12
                          or r.role == "sprinter" and 0.85 or 0.95)       -- a sprinter doesn't pull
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
        if r.me and not G.auto then ty = G.ty end               -- where you asked to ride
        local lead = G.leaders[r.team]
        local guard = r.role == "knecht" and abs(lead.x - r.x) < 8 and r.e > 0.12 * r.wp
        if r.me and not G.auto then
            -- yours
        elseif guard then                               -- a teammate near the leader: upwind AND ahead of him,
            ty = lead.y - ay / n * 1.1                  -- so he rides in its shadow (against -apparent wind)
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
            local tx = lead.x - ax / n * 1.1
            r.P = r.P + ((lead.v + 0.8 * (tx - r.x) - r.v) * 60 - 0) * min(1, dt * 3)
        elseif r.role == "knecht" and lead.x - r.x > 3 and r.e > 0.12 * r.wp then
            r.P = r.ftp * 0.7                                   -- dropped behind: wait for the leader
        else
            r.P = r.P + (ai_power(r, dt, wheel, ax, ay) - r.P) * min(1, dt * 3)
        end
        if r.e <= 0 then r.P = min(r.P, r.ftp * 0.95) end
        r.P = max(80, min(r.ftp * max(1.6, r.sprint), r.P))
        r.e = r.P > r.ftp and r.e - (r.P - r.ftp) * dt or min(r.wp, r.e + (r.ftp - r.P) * dt * 0.5)
        if r.team == 1 and r.role ~= "kopman" and r.e < 0.12 * r.wp and not G.empty[r] then   -- one of yours is done
            G.empty[r] = true
            if not G.auto then G.msg, G.msg_t = r.name:upper() .. " IS LEEG", A.now() + 2.5 end
        end
        r.e = max(0, r.e)
        -- the forces: pedals, air (apparent wind, less in shelter), rolling
        r.sh = shelter(r, ax, ay)
        local air = 0.5 * RHO * CDA * (1 - r.sh) * sqrt(ax * ax + ay * ay) * ax
        local acc = (r.P / max(r.v, 2) + air - 0.004 * r.m * G9) / r.m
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
        for _, side in ipairs({ "left", "right" }) do          -- held: power in steps
            local h = G.hold[side]
            if h and A.down(side) and t - h.t0 > HOLD_S and t >= h.next then
                G.pct = max(40, min(150, G.pct + (side == "right" and 5 or -5)))
                h.next, h.stepped = t + 0.3, true
            end
        end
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
                A.game_over(function() new_race(false) end)
            end
        end
    elseif t - G.over_t > 8 then
        new_race(true)
    end
    if not G.auto and A.idle() > 60 and G.state == "race" then new_race(true) end
end

-- ── drawing: a chase view, as in POLDERPRIX ──
-- The camera rides CAMBACK m behind you, CAMH m up. Metres along the road (z, from the camera) and
-- across it (right = +) project as sx = W/2 + lateral * F / z, sy = HOR + height-below-camera * F / z.
-- The polder is flat, so the road needs no hill clipping. The true wind blows from one direction;
-- the ROAD turns between the sections (that is why the wind changes), so the road bends there and
-- the horizon slides with your heading.
local P = require "polderdraw"
local quad4 = P.quad4
local rect, SPR, new_buckets, sprite, flush = P.rect, P.SPR, P.new_buckets, P.sprite, P.flush
local F, HOR, CAMH, CAMBACK = 1200, 330, 5, 11
local SEG, VIEW, TRANS = 4, 420, 80                -- m per road segment, m drawn ahead, m a bend takes
local RIDER_W = 0.55                               -- m: a rider from behind
local DIKEH, SLOPE = 5, 1.3                        -- m the road lies above the polder; slope 1 : 1.3
local EDGE = ROAD / 2 + 0.4                        -- the crest's edge; the slope's toe:
local TOE = EDGE + DIKEH * SLOPE

-- each section's heading: the wind comes from `phi` relative to the road
local BENDS, d0 = {}, 0
for k, c in ipairs(COURSE) do
    d0 = d0 + c[1]
    local nxt = COURSE[k + 1]
    if nxt then
        local dh = ((nxt[2] - c[2]) + 180) % 360 - 180      -- the road turns: heading change
        BENDS[#BENDS + 1] = { at = d0, dh = dh }
    end
end
local function heading_at(s)                     -- degrees, the start heading = 0
    local h = 0
    for _, b in ipairs(BENDS) do
        local f = (s - (b.at - TRANS / 2)) / TRANS
        if f > 0 then h = h + b.dh * min(1, f) end
    end
    return h
end
local function kappa_at(s)                       -- curvature, rad per m
    for _, b in ipairs(BENDS) do
        if abs(s - b.at) < TRANS / 2 then return rad(b.dh) / TRANS end
    end
    return 0
end

-- a rider from behind. The traced art (games/waaier_rider.lua, tools/trace_sprites.py from the
-- rider pictures: frames of the pedal stroke, jerseys as {"team", brightness}) when it is there;
-- else drawn here. Both in units of the rider's width (y up from the road).
local ART = (function()
    local ok, art = pcall(require, "waaier_rider")
    if not ok or type(art) ~= "table" or #art == 0 then return nil end
    local function shade(hex, f)                 -- the team's colour at this brightness
        local c = {}
        for i = 1, 5, 2 do c[#c + 1] = fmt("%02X", max(0, min(255, floor(tonumber(hex:sub(i, i + 1), 16) * f + 0.5)))) end
        return table.concat(c)
    end
    local byteam = {}                            -- [team colour][frame] = parts, built once
    for _, team in ipairs(TEAMS) do
        local frames = {}
        for k, fr in ipairs(art) do
            local parts = {}
            for _, part in ipairs(fr) do
                local col = part[1]
                parts[#parts + 1] = { type(col) == "table" and shade(team[2], col[2]) or col, part[2] }
            end
            frames[k] = parts
        end
        byteam[team[2]] = frames
    end
    return { byteam = byteam, n = #art, tall = 1 / art[1].aspect }
end)()
local RIDER_TALL = ART and ART.tall or 2.75       -- the rider's height, in widths
if ART then RIDER_W = 0.62 end                   -- (the art's width includes the elbows)

local function rider_parts(r)
    local a = r.x / 7.3 * 2 * math.pi
    if ART then
        return ART.byteam[r.col][floor(a / (2 * math.pi) * ART.n) % ART.n + 1]
    end
    local a = r.x / 7.3 * 2 * math.pi
    local l, rr = 0.35 + 0.22 * (1 + sin(a)), 0.35 + 0.22 * (1 - sin(a))
    return {
        { "1A1A1A", { rect(-0.05, 0, 0.1, 1.25),                                   -- the rear wheel
                      { { -0.34, 1.2 }, { 0.34, 1.2 }, { 0.3, 1.55 }, { -0.3, 1.55 } } } },   -- shorts
        { "D9A066", { rect(-0.3, l, 0.13, 1.25 - l), rect(0.17, rr, 0.13, 1.25 - rr) } },
        { r.col, { { { -0.32, 1.5 }, { 0.32, 1.5 }, { 0.45, 2.3 }, { -0.45, 2.3 } },  -- the jersey, arms
                   rect(-0.5, 1.9, 0.12, 0.42), rect(0.38, 1.9, 0.12, 0.42) } },
        { "F4F4F4", { P.circle(0, 2.48, 0.24, 10) } },                              -- the helmet
    }
end

-- scenery along the stage (metres from the road's centre), the same every race
local SCEN = {}
math.randomseed(11)
for s = 0, FINISH + VIEW, SEG do
    local r = math.random
    if s % 24 == 0 then SCEN[#SCEN + 1] = { s = s, k = "populier", x = TOE + 3, w = 2.2 } end
    if s % 24 == 12 and floor(s / 600) % 2 == 0 then SCEN[#SCEN + 1] = { s = s, k = "populier", x = -TOE - 3, w = 2.2 } end
    if s % 40 == 0 then SCEN[#SCEN + 1] = { s = s, k = "hm", x = EDGE, w = 0.15 } end
    if r() < 0.08 then SCEN[#SCEN + 1] = { s = s, k = "schaap", x = (r() < 0.5 and -1 or 1) * (EDGE + 1 + r() * (TOE - EDGE - 1.5)), w = 1.0 } end
    if r() < 0.06 then SCEN[#SCEN + 1] = { s = s, k = "koe", x = (r() < 0.5 and -1 or 1) * (14 + r() * 25), w = 1.6 } end
    if r() < 0.05 then SCEN[#SCEN + 1] = { s = s, k = "schaap", x = (r() < 0.5 and -1 or 1) * (13 + r() * 20), w = 1.0 } end
    if s % 240 == 120 then SCEN[#SCEN + 1] = { s = s, k = "molen", x = (r() < 0.5 and -1 or 1) * (40 + r() * 40), w = 7 } end
    if s % 160 == 80 then SCEN[#SCEN + 1] = { s = s, k = "wilg", x = (r() < 0.5 and -1 or 1) * (16 + r() * 10), w = 3.5 } end
end
math.randomseed(os.time())

-- measuring (script-message waaier-skip <layer>): leave one layer out
local SKIP = {}
mp.register_script_message("waaier-skip", function(k) SKIP = {}; if k and k ~= "" then SKIP[k] = true end end)

local HORIZON
local function quad(b, xa1, xb1, y1, xa2, xb2, y2)
    b[#b + 1] = fmt("m %d %d l %d %d %d %d %d %d ", xa1, y1, xb1, y1, xb2, y2, xa2, y2)
end

local function draw(out)
    local t = A.now()
    local me = G.me
    local camz = me.x - CAMBACK
    G.camy = (G.camy or 0) + ((me.y - ROAD / 2) * 0.6 - (G.camy or 0)) * 0.05
    local head = heading_at(me.x)
    local phi, ws = wind_at(me.x)

    -- sky, the far horizon (slides with the heading)
    out[#out + 1] = A.shape("6FA8DC", A.rect(0, 0, W, 200))
    out[#out + 1] = A.shape("9CC4E6", A.rect(0, 200, W, 70))
    out[#out + 1] = A.shape("CFE3F0", A.rect(0, 270, W, HOR - 270))
    HORIZON = HORIZON or P.horizon_path()
    local off = floor(head * W / 90 + me.x * 0.3) % W
    out[#out + 1] = A.shape("6F8A7A", HORIZON, -off, HOR - 58)
    out[#out + 1] = A.shape("6F8A7A", HORIZON, W - off, HOR - 58)
    out[#out + 1] = A.shape("6FAF3C", A.rect(0, HOR, W, H - HOR))

    -- the road on its dike, segment by segment from the bottom of the screen to VIEW m ahead: the
    -- crest (road) at height 0, slopes down to the polder DIKEH m lower - the shady side darker
    local z0 = CAMH * F / (H + 20 - HOR)
    local cx, slope = 0, 0                       -- the road's centre (m, across) and its direction
    local zs, xs = { z0 }, { 0 }
    local B = { gd = {}, wa = {}, rl = {}, rd = {}, ln = {}, fin = {}, sl = {}, sd = {}, ll = {}, ld = {} }
    local z = z0
    local s = camz + z
    local CL = CAMH + DIKEH                      -- the camera above the polder
    while z < VIEW do
        local step = z < 100 and SEG or 12      -- far away a segment is a few px tall: 12 m (a stripe) will do
        local s2 = (floor(s / step) + 1) * step
        local z2 = s2 - camz
        local k = kappa_at(s)
        local cx2 = cx + slope * (z2 - z) + k * (z2 - z) ^ 2 / 2
        slope = slope + k * (z2 - z)
        local a1, a2 = F / z, F / z2
        local X1, X2 = W / 2 + (cx - G.camy) * a1, W / 2 + (cx2 - G.camy) * a2
        local Y1, Y2 = HOR + CAMH * a1, HOR + CAMH * a2
        local L1, L2 = HOR + CL * a1, HOR + CL * a2
        local stripe = floor(s2 / 12) % 2 == 0
        -- the polder (a near row below the screen is cut there, along the lines)
        local f = L1 > H + 2 and (H + 2 - L2) / (L1 - L2) or 1
        local l1, xl1, al1 = L2 + (L1 - L2) * f, X2 + (X1 - X2) * f, a2 + (a1 - a2) * f
        if L2 < H + 2 then
            if stripe then B.gd[#B.gd + 1] = fmt("m 0 %d l %d %d %d %d 0 %d ", L2, W, L2, W, l1, l1) end
            for _, sd in ipairs({ -1, 1 }) do                          -- ditches along the foot
                quad4(B.wa, xl1 + sd * TOE * al1, l1, xl1 + sd * (TOE + 1.2) * al1, l1,
                      X2 + sd * (TOE + 1.2) * a2, L2, X2 + sd * TOE * a2, L2)
                quad4(B.wa, xl1 + sd * (TOE + 14) * al1, l1, xl1 + sd * (TOE + 15) * al1, l1,
                      X2 + sd * (TOE + 15) * a2, L2, X2 + sd * (TOE + 14) * a2, L2)
            end
        end
        -- the slopes: crest edge to toe
        quad4(stripe and B.sd or B.sl, X1 - EDGE * a1, Y1, xl1 - TOE * al1, l1, X2 - TOE * a2, L2, X2 - EDGE * a2, Y2)
        quad4(stripe and B.ld or B.ll, X1 + EDGE * a1, Y1, xl1 + TOE * al1, l1, X2 + TOE * a2, L2, X2 + EDGE * a2, Y2)
        -- the crest: grass verges, the road, its lines
        quad4(stripe and B.rl or B.rd, X1 - ROAD / 2 * a1, Y1, X1 + ROAD / 2 * a1, Y1, X2 + ROAD / 2 * a2, Y2, X2 - ROAD / 2 * a2, Y2)
        quad(B.ln, X1 - (ROAD / 2 - 0.1) * a1, X1 - (ROAD / 2 - 0.22) * a1, Y1, X2 - (ROAD / 2 - 0.1) * a2, X2 - (ROAD / 2 - 0.22) * a2, Y2)
        quad(B.ln, X1 + (ROAD / 2 - 0.22) * a1, X1 + (ROAD / 2 - 0.1) * a1, Y1, X2 + (ROAD / 2 - 0.22) * a2, X2 + (ROAD / 2 - 0.1) * a2, Y2)
        if floor(s2 / SEG) % 3 == 0 then quad(B.ln, X1 - 0.06 * a1, X1 + 0.06 * a1, Y1, X2 - 0.06 * a2, X2 + 0.06 * a2, Y2) end
        if s < FINISH and s2 >= FINISH then
            for q = 0, 9 do
                local u = -ROAD / 2 + q * ROAD / 10
                if q % 2 == 0 then quad(B.fin, X2 + u * a2, X2 + (u + ROAD / 10) * a2, Y2 + 0.2 * a2, X2 + u * a2, X2 + (u + ROAD / 10) * a2, Y2) end
            end
        end
        z, s, cx = z2, s2, cx2
        zs[#zs + 1], xs[#xs + 1] = z, cx
    end
    -- (each colour its own bucket: shapes overlapping inside one event cancel out - holes)
    for _, o in ipairs({ { "64A034", B.gd }, { "4A86B8", B.wa }, { "3F7A26", B.sl }, { "467F2A", B.sd },
                         { "9ACD5A", B.ll }, { "8FC452", B.ld }, { "707070", B.rl }, { "6A6A6A", B.rd },
                         { "F4F4F4", B.ln }, { "101010", B.fin } }) do
        if #o[2] > 0 and not SKIP.road then out[#out + 1] = A.shape(o[1], table.concat(o[2])) end
    end
    -- where the road's centre is at distance z (between the segment ends)
    local seg_n = #zs
    local function centre(zz)
        if zz <= z0 then return 0 end
        local lo, hi = 1, seg_n
        if zz >= zs[hi] then return xs[hi] end
        while hi - lo > 1 do                     -- zs rises: find zs[lo] <= zz < zs[hi]
            local mid = floor((lo + hi) / 2)
            if zs[mid] <= zz then lo = mid else hi = mid end
        end
        return xs[lo] + (xs[hi] - xs[lo]) * (zz - zs[lo]) / max(0.01, zs[hi] - zs[lo])
    end
    local function ground(lat)
        local d = abs(lat)
        return d <= EDGE and 0 or d >= TOE and -DIKEH or -(d - EDGE) / SLOPE
    end
    local function project(zz, lat, h)           -- lat: m across from the road's centre; h: m up
        local a = F / zz
        return W / 2 + (centre(zz) + lat - G.camy) * a, HOR + (CAMH - (h or 0)) * a, a
    end

    -- scenery, far to near
    local bk = new_buckets()
    local molen = P.molen_parts(t)
    for i = #SCEN, 1, -1 do
        local sc = SCEN[i]
        local zz = sc.s - camz
        -- (nearer: its foot far below the screen and the sprite hundreds of px wide - expensive, unseen)
        if zz > 6 and zz < VIEW then
            local sx, sy, a = project(zz, sc.x, ground(sc.x))
            sprite(bk, SPR[sc.k] and SPR[sc.k].parts or molen, sx, sy, sc.w * a, H)
        end
    end
    if not SKIP.scen then flush(out, bk) end

    -- wind shadow: where the air is calm behind each rider (downwind of the apparent wind)
    local sh = {}
    for _, r in ipairs(G.riders) do
        local zz = r.x - camz
        if zz > CAMBACK - 2.5 and zz < 70 then
            local ax, ay = apparent(r)
            local n = sqrt(ax * ax + ay * ay) + 1e-6
            local ux, uy = ax / n, ay / n
            local px, py = -uy * 0.3, ux * 0.3       -- across the wind, half a shadow wide
            local function g(dz, dy) local x, y = project(zz + dz, r.y - ROAD / 2 + dy); return x, y end
            local x1, y1 = g(px + 0.3 * ux, py + 0.3 * uy)
            local x2, y2 = g(-px + 0.3 * ux, -py + 0.3 * uy)
            local x3, y3 = g(-px * 0.4 + 3.5 * ux, -py * 0.4 + 3.5 * uy)
            local x4, y4 = g(px * 0.4 + 3.5 * ux, py * 0.4 + 3.5 * uy)
            if zz + 3.5 * ux > CAMBACK - 4 then sh[#sh + 1] = fmt("m %d %d l %d %d %d %d %d %d ", x1, y1, x2, y2, x3, y3, x4, y4) end
        end
    end
    if #sh > 0 and not SKIP.shadow then out[#out + 1] = A.shape("30383C", table.concat(sh), 0, 0, 150) end

    -- wind streaks: bits of air carried over the land by the true wind
    G.air = G.air or {}
    local dt = min(0.1, t - (G.air_t or t)); G.air_t = t
    local fx, fy = -cos(rad(phi)) * ws, sin(rad(phi)) * ws          -- the air's flow, road coords
    local st = {}
    for k = 1, 50 do
        local p = G.air[k]
        if not p or p.z - camz < 4 or p.z - camz > 90 or abs(p.y) > 30 then
            p = { z = camz + 6 + math.random() * 84, y = (math.random() - 0.5) * 60, h = 0 }
            p.h = ground(p.y) + 0.4 + math.random() * 3
            G.air[k] = p
        end
        p.z, p.y = p.z + fx * dt, p.y + fy * dt
        local zz = p.z - camz
        local x1, y1 = project(zz, p.y, p.h)
        local x2, y2 = project(zz + fx * 0.12, p.y + fy * 0.12, p.h)
        st[#st + 1] = fmt("m %d %d l %d %d %d %d %d %d ", x1, y1, x2, y2, x2, y2 + 2, x1, y1 + 2)
    end
    if not SKIP.air then out[#out + 1] = A.shape("FFFFFF", table.concat(st), 0, 0, 120) end

    -- the riders. Colour buckets would draw a far rider's helmet over a near rider's jersey, so each
    -- rider goes one layer above the highest farther rider it overlaps on screen; a layer's riders
    -- never overlap, and the layers are drawn far to near (as many as the deepest stack, not 20)
    local order = {}
    for _, r in ipairs(G.riders) do
        local zz = r.x - camz
        if zz > CAMBACK - 2.5 and zz < VIEW then order[#order + 1] = r end
    end
    table.sort(order, function(a, b) return a.x > b.x end)
    local placed, layers = {}, {}
    local mx, my, mpx
    for _, r in ipairs(order) do
        local sx, sy, a = project(r.x - camz, r.y - ROAD / 2)
        local px = RIDER_W * a
        local box = { sx - px * 0.5, sy - px * RIDER_TALL, sx + px * 0.5, sy }
        local L = 1
        for _, o in ipairs(placed) do
            local b = o.box
            if o.L >= L and box[1] < b[3] and b[1] < box[3] and box[2] < b[4] and b[2] < box[4] then L = o.L + 1 end
        end
        placed[#placed + 1] = { box = box, L = L }
        layers[L] = layers[L] or new_buckets()
        sprite(layers[L], rider_parts(r), sx, sy, px, H)
        if r == me then mx, my, mpx = sx, sy, px end
    end
    if SKIP.riders then return end
    for _, l in ipairs(layers) do flush(out, l) end
    if mx then                                   -- you: a yellow arrow over your head
        local ty = my - mpx * (RIDER_TALL + 0.15) - 10 + sin(t * 5) * 4
        out[#out + 1] = A.shape("FFD828", fmt("m %d %d l %d %d l %d %d ", mx - 18, ty - 26, mx + 18, ty - 26, mx, ty))
        if me.sh and me.sh > 0.1 then
            out[#out + 1] = A.text(mx, ty - 50, 5, 30, "A0FFA0", fmt("uit de wind %d%%", floor(me.sh * 100 + 0.5)))
        end
    end

    -- top: the stage, its wind sections and where everyone is
    if SKIP.hud then return end
    out[#out + 1] = A.shape("102030", A.rect(0, 0, W, 150), 0, 0, 110)
    local L, R0 = 120, W - 480
    local d = 0
    for _, c in ipairs(COURSE) do
        local kind = wind_name(section_wind(c))
        local col = kind == "KANTWIND" and "E05050" or kind == "TEGENWIND" and "E0A040" or "60C060"
        out[#out + 1] = A.shape(col, A.rect(L + d / FINISH * (R0 - L), 40, c[1] / FINISH * (R0 - L) - 4, 18))
        d = d + c[1]
    end
    local dots = {}
    for _, r in ipairs(G.riders) do dots[#dots + 1] = A.rect(L + max(0, min(1, r.x / FINISH)) * (R0 - L) - 2, 64, 4, 14) end
    out[#out + 1] = A.shape("FFFFFF", table.concat(dots))
    out[#out + 1] = A.shape("FFD828", A.rect(L + max(0, min(1, me.x / FINISH)) * (R0 - L) - 4, 30, 8, 52))
    out[#out + 1] = A.text(L, 110, 4, 30, "C8C8D8", fmt("nog %.1f km", max(0, FINISH - me.x) / 1000))
    out[#out + 1] = A.text(L + 300, 110, 4, 30, "C8C8D8", "rood: kantwind   geel: tegenwind   groen: rugwind  (de echte wind)")
    -- the wind compass, the road running up: thin grey = the true wind over the polder, bold white =
    -- the wind you feel (true wind + your own speed: at 35 km/h even a side wind comes mostly from
    -- the front - which is why the echelon runs diagonally)
    local cx, cy = W - 390, 95
    out[#out + 1] = A.shape("1E3A55", A.circle(cx, cy, 70))
    out[#out + 1] = A.shape("6A6A6A", A.rect(cx - 8, cy - 70, 16, 140))
    local function arrow(col, fx, fy, len, w)    -- the air's flow (road coords: fx ahead, fy right)
        local n = sqrt(fx * fx + fy * fy) + 1e-6
        local ux, uy = fy / n * len, -fx / n * len -- on screen: right = +x, ahead = up
        out[#out + 1] = A.shape(col, fmt("m %d %d l %d %d l %d %d l %d %d ", cx - ux - uy * w, cy - uy + ux * w, cx + ux, cy + uy,
            cx - ux + uy * w, cy - uy - ux * w, cx - ux * 0.6, cy - uy * 0.6))
    end
    arrow("8AA0B8", -cos(rad(phi)) * ws, sin(rad(phi)) * ws, 50, 0.08)
    local fax, fay = apparent(me)
    arrow("FFFFFF", fax, fay, 62, 0.14)
    local kind, kmh = wind_name(phi, ws)
    out[#out + 1] = A.text(cx + 85, cy - 30, 4, 28, kind == "KANTWIND" and "FF7070" or "FFFFFF", fmt("%s %d km/u", kind, kmh))
    local felt = math.deg(math.atan2(fay, -fax))                -- 0 = from ahead, + = from the left
    local a = abs(felt)
    local side = felt > 0 and "links" or "rechts"
    local from = a < 15 and "van voren" or a < 70 and ("schuin " .. side .. "-voren") or a < 110 and ("van " .. side)
                 or a < 165 and ("schuin " .. side .. "-achter") or "van achteren"
    out[#out + 1] = A.text(cx + 90, cy + 12, 4, 26, "FFFFFF", fmt("je voelt %d km/u", floor(sqrt(fax * fax + fay * fay) * 3.6 + 0.5)))
    out[#out + 1] = A.text(cx + 90, cy + 44, 4, 26, "C8C8D8", from)

    -- your team: who is still there to shelter you, and how much they have left
    out[#out + 1] = A.shape("102030", A.rect(20, 640, 330, 300), 0, 0, 110)
    out[#out + 1] = A.text(40, 668, 4, 28, "F28C28", "PLOEG")
    local bars, empty_bars, k = {}, {}, 0
    for _, r in ipairs(G.riders) do
        if r.team == 1 and not r.me then
            local y = 710 + k * 54
            local f = max(0, r.e / r.wp)
            local gap = me.x - r.x
            out[#out + 1] = A.text(40, y, 4, 26, f < 0.12 and "FF7070" or "FFFFFF",
                r.name .. (r.role == "sprinter" and "  (sprint)" or "") .. (gap > 30 and fmt("  +%d m", floor(gap)) or ""))
            empty_bars[#empty_bars + 1] = A.rect(40, y + 18, 280, 10)
            bars[#bars + 1] = A.rect(40, y + 18, floor(280 * f), 10)
            k = k + 1
        end
    end
    out[#out + 1] = A.shape("303030", table.concat(empty_bars))
    out[#out + 1] = A.shape("40C060", table.concat(bars))

    -- bottom: power, energy, speed, place
    out[#out + 1] = A.shape("102030", A.rect(0, 960, W, 120), 0, 0, 60)
    out[#out + 1] = A.text(40, 1010, 4, 34, "FFFFFF", "VERMOGEN")
    out[#out + 1] = A.text(260, 1010, 4, 60, G.pct > 100 and "FF9050" or "FFD828", fmt("%d%%", G.pct))
    out[#out + 1] = A.text(420, 1010, 4, 30, "C8C8D8", fmt("%d W", floor(me.P)))
    out[#out + 1] = A.text(600, 1010, 4, 34, "FFFFFF", "ENERGIE")
    out[#out + 1] = A.shape("303030", A.rect(780, 990, 400, 40))
    local ef = me.e / me.wp
    out[#out + 1] = A.shape(ef < 0.2 and "E04040" or "40C060", A.rect(780, 990, floor(400 * ef), 40))
    out[#out + 1] = A.text(1240, 1010, 4, 40, "FFFFFF", fmt("%d km/u", floor(me.v * 3.6)))
    out[#out + 1] = A.text(W - 40, 1010, 6, 44, "FFD828", fmt("PLEK %d / %d", place_of(me), #G.riders))
    out[#out + 1] = A.text(W / 2, 180, 5, 30, "FFFFFF", A.has_pad() and "PIJLTJES of SCHOUDERS - kort: opzij   vasthouden: links minder, rechts meer vermogen"
        or "KORT: opzij   VASTHOUDEN: links minder, rechts meer vermogen")
    if G.msg and t < G.msg_t then out[#out + 1] = A.text(W / 2, 300, 5, 56, "FFD828", G.msg) end
    if G.auto then A.attract_text(out, 900) ; out[#out + 1] = A.text(W / 2, 250, 5, 44, "FFD828", "WAAIER - een etappe door de polder") end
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
    G.hold[side] = { t0 = A.now(), next = A.now() + HOLD_S, stepped = false }
end

local function release(side, held_s)
    local h = G.hold[side]
    G.hold[side] = nil
    if not h or G.state ~= "race" or G.auto or h.stepped or held_s >= HOLD_S then return end
    G.ty = max(0.4, min(ROAD - 0.4, G.ty + (side == "right" and 0.9 or -0.9)))   -- a short press: move over
end

-- (measuring: the Lua side of draw alone, logged with the arcade's stats)
local lua_ms, lua_t = 0, 0
local function timed_draw(out)
    local t0 = mp.get_time()
    draw(out)
    local t1 = mp.get_time()
    lua_ms = max(lua_ms * 0.95, (t1 - t0) * 1000)
    if t1 - lua_t > 5 then lua_t = t1; mp.msg.info(fmt("lua draw peak %.2f ms", lua_ms)) end
end

A.run{ name = "waaier", update = update, draw = timed_draw, press = press, release = release, backdrop = false,
       reset = function() new_race(true) end }
