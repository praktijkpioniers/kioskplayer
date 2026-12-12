-- pinball.lua: a 2D pinball engine for mpv (module). The table (games/tables/<key>.json, built by
-- tools/pinball_layout.py) stands full height in the middle of the screen; the panels left and
-- right hold score, balls, bonus, high scores and messages. A theme (pinball_themes.lua) gives the
-- words, the look and the rules on top: hooks per element id or type.
--   require("pinball").run(require("pinball_themes").winter)
--
-- Two buttons: the left and the right flippers (every flipper on that side), hold to keep them up.
-- The ball launches by itself, or sooner with a press.
--
-- Physics (table px, y down, ~1000 px = 1 m): a rolling ball on a table sloping `slope` degrees
-- (6.5 like a real one: ~0.8 m/s²), rolling resistance `drag`, bounce per material (rubber lively,
-- metal and wood dead), 12 substeps a frame. Flippers pass on their own speed at the contact point.
-- Element types: see tools/pinball_layout.py.
--
-- Simulation (no drawing): script-message pinball-sim <balls> plays that many balls with the robot
-- at a fixed time step and logs "SIM {json}": hits per element, where balls got stuck, how long a
-- ball lives, and how much of the time the ball is slow / medium / fast.
local mp = require "mp"
local utils = require "mp.utils"
local msg = require "mp.msg"
local A = require "arcade"

local P = {}
local W, H = A.W, A.H
local TW, TH = 640, 1080
local TX = (W - TW) / 2
local R = 14
local PXM = 1000                                -- px per metre
local SUB = 12
local VMAX = 2600
local FLIP_W_UP, FLIP_W_DOWN, FLIP_R = 22, 12, 11
local fmt = string.format
local DIR = (debug.getinfo(1, "S").source:match("^@(.*/)") or "./")

local T                                          -- the theme
local L                                          -- the layout (json)
local G = {}
local CLOCK                                      -- simulated time (nil: real time)
local function now() return CLOCK or A.now() end
P.now = now

-- ── the table, from json ──
local walls, circles, drops, targets, sensors, movers, flippers, ramps, zones, byid = {}, {}, {}, {}, {}, {}, {}, {}, {}, {}
local GRAV, DRAG = 790, 0.06

local function seg(ax, ay, bx, by, e, kind, el)
    walls[#walls + 1] = { ax = ax, ay = ay, bx = bx, by = by, e = e or 0.3, kind = kind or "wall", el = el }
end

local function load_table(key)
    local f = assert(io.open(DIR .. "tables/" .. key .. ".json"), "no table " .. key)
    L = utils.parse_json(f:read("*a")); f:close()
    GRAV = 5 / 7 * 9.81 * math.sin(math.rad(L.slope or 6.5)) * PXM
    DRAG = L.drag or 0.06
    for _, w in ipairs(L.base.walls) do seg(w[1], w[2], w[3], w[4], w[5], w[6]) end
    for _, f in ipairs(L.base.flippers) do flippers[#flippers + 1] = f end
    for _, el in ipairs(L.elements) do
        byid[el.id] = el
        local t = el.type
        if t == "wall" then
            for i = 1, #el.points - 1 do
                local a, b = el.points[i], el.points[i + 1]
                seg(a[1], a[2], b[1], b[2], el.e or 0.3, "wall", el)
            end
        elseif t == "sling" then seg(el.a[1], el.a[2], el.b[1], el.b[2], 0.3, "sling", el)
        elseif t == "gate" then seg(el.x1, el.y1, el.x2, el.y2, 0.2, "gate", el)
        elseif t == "post" then circles[#circles + 1] = el; el.e = el.e or 0.55
        elseif t == "bumper" then circles[#circles + 1] = el; el.e = 0.3; el.kick = el.kick or 450
            el.n = tonumber(el.id:match("(%d+)$")) or 1                 -- its number, for themes
        elseif t == "drop" then drops[#drops + 1] = el; el.up = true
        elseif t == "target" then targets[#targets + 1] = el; el.left = el.hits or 1
        elseif t == "mover" then movers[#movers + 1] = el; el.s, el.dirn = 0, 1; el.x, el.y = el.path[1][1], el.path[1][2]
        elseif t == "flipper" then flippers[#flippers + 1] = el
        elseif t == "ramp" then ramps[#ramps + 1] = el
        elseif t == "zone" then zones[#zones + 1] = el
        else sensors[#sensors + 1] = el end            -- lane, saucer, teleport, spinner, turntable, kickback
        if t == "kickback" then el.lit = true end
        if t == "spinner" then el.spin, el.angle = 0, 0 end
    end
    for _, f in ipairs(flippers) do f.a, f.w = f.rest, 0 end
    -- ramp path lengths
    for _, r in ipairs(ramps) do
        r.len = {}
        local tot = 0
        for i = 1, #r.path - 1 do
            local a, b = r.path[i], r.path[i + 1]
            tot = tot + math.sqrt((b[1] - a[1]) ^ 2 + (b[2] - a[2]) ^ 2)
            r.len[i] = tot
        end
        r.total = tot
    end
end

function P.table() return { TW = TW, TH = TH, TX = TX, L = L, byid = byid, drops = drops } end
function P.el(id) return byid[id] end

-- ── score, messages, events ──
-- a sound effect, only for a person playing (never in attract mode or the simulation)
local SOUND_ATTRACT = false                     -- script-message pinball-sound on: the robot too (a demo)
function P.sound(name, gap)
    if CLOCK or (G.auto and not SOUND_ATTRACT) then return end
    A.sound(name, gap)
end
local function message(text, s) G.msg, G.msg_t = text, now() + (s or 2.5) end
P.msg = message
local function add(points) G.score = G.score + math.floor(points) end
P.add = add
local function count(id) if G.stats then G.stats.hits[id] = (G.stats.hits[id] or 0) + 1 end end

local function event(name, el, arg)
    if el then count(el.id) end
    local on = T.on or {}
    local fn = (el and on[el.id]) or on[name]
    if fn then fn(G, P, el, arg) end
end

-- ── balls ──
local function new_ball(x, y, vx, vy)
    local b = { x = x or L.base.lane_x, y = y or L.base.launch_y, vx = vx or 0, vy = vy or 0, lane = (x == nil),
                still_t = now(), still_x = x or 0, still_y = y or 0 }
    G.balls[#G.balls + 1] = b
    return b
end
function P.multiball()
    local b = new_ball(); b.launch_t = now() + 0.4
    message(T.words.multiball or "MULTIBAL!", 3)
end

local function serve()
    G.balls = {}
    local b = new_ball()
    b.launch_t = now() + (G.auto and 1.0 or 2.5)
    G.save_until = nil
    for _, s in ipairs(sensors) do if s.type == "kickback" then s.lit = true end end
end

local function reset_table()
    for _, d in ipairs(drops) do d.up = true end
    for _, t in ipairs(targets) do t.left = t.hits or 1 end
    for _, f in ipairs(flippers) do f.a, f.w = f.rest, 0 end
    for _, m in ipairs(movers) do m.s, m.dirn, m.gone = 0, 1, nil end
end

local function new_game(auto)
    G = { auto = auto, score = 0, ball_no = 1, balls = {}, bonus = 0, mult = 1, state = "play", lit = {},
          high = A.scores(T.name), robot = {}, robot_cool = {}, banks_back = {}, stats = G.stats }
    reset_table()
    if T.reset then T.reset(G, P) end
    serve()
end

-- ── collisions ──
local function closest(ax, ay, bx, by, x, y)
    local dx, dy = bx - ax, by - ay
    local l2 = dx * dx + dy * dy
    local t = l2 > 0 and math.max(0, math.min(1, ((x - ax) * dx + (y - ay) * dy) / l2)) or 0
    return ax + t * dx, ay + t * dy, t
end

local function respond(b, nx, ny, pen, e, cvx, cvy, kick)
    b.x, b.y = b.x + nx * pen, b.y + ny * pen
    local rvx, rvy = b.vx - (cvx or 0), b.vy - (cvy or 0)
    local vn = rvx * nx + rvy * ny
    if vn < 0 then
        b.vx, b.vy = b.vx - (1 + e) * vn * nx, b.vy - (1 + e) * vn * ny
        if kick then b.vx, b.vy = b.vx + nx * kick, b.vy + ny * kick end
        return true, -vn
    end
    return false, 0
end

P.respond, P.R = respond, R

local function hit_seg(b, ax, ay, bx, by, rr)
    local cx, cy = closest(ax, ay, bx, by, b.x, b.y)
    local dx, dy = b.x - cx, b.y - cy
    local d2 = dx * dx + dy * dy
    local lim = R + rr
    if d2 < lim * lim and d2 > 1e-9 then
        local d = math.sqrt(d2)
        return dx / d, dy / d, lim - d, cx, cy
    end
end

local function hit_circle(b, x, y, r)
    local dx, dy = b.x - x, b.y - y
    local d2 = dx * dx + dy * dy
    if d2 < (R + r) ^ 2 and d2 > 1e-9 then
        local d = math.sqrt(d2)
        return dx / d, dy / d, R + r - d
    end
end

local function collide(b)
    for _, w in ipairs(walls) do
        -- gates: the base gate shuts once the ball is out of the shooter lane; a layout gate is
        -- solid only for a ball on the left of a -> b
        local skip = w.kind == "gate" and (b.lane or (w.el and ((w.bx - w.ax) * (b.y - w.ay) - (w.by - w.ay) * (b.x - w.ax)) < 0))
        if not skip then
            local nx, ny, pen = hit_seg(b, w.ax, w.ay, w.bx, w.by, 4)
            if nx then
                local hit, speed = respond(b, nx, ny, pen, w.e)
                if hit and w.kind == "sling" and speed > 150 then
                    -- the kick always goes a bit downward and varies: a flat kick balances gravity
                    -- and two slings then play ping-pong forever (found by the simulation)
                    local kx, ky = nx, math.max(ny, 0.15)
                    local kl = math.sqrt(kx * kx + ky * ky)
                    local k = 330 * (0.85 + 0.3 * math.random())
                    b.vx, b.vy = b.vx + kx / kl * k, b.vy + ky / kl * k
                    w.flash = now() + 0.1
                    add(10); event("sling", w.el)
                end
            end
        end
    end
    for _, c in ipairs(circles) do
        local nx, ny, pen = hit_circle(b, c.x, c.y, c.r)
        if nx then
            local hit, speed = respond(b, nx, ny, pen, c.e, 0, 0, c.type == "bumper" and c.kick or nil)
            if hit and c.type == "bumper" then
                c.flash = now() + 0.15
                add(T.points and T.points(G, P, "bumper", c) or 100)
                event("bumper", c)
            end
        end
    end
    for _, d in ipairs(drops) do
        if d.up then
            local nx, ny, pen = hit_seg(b, d.x1, d.y1, d.x2, d.y2, 6)
            if nx and respond(b, nx, ny, pen, 0.2) then
                d.up = false
                add(250); G.bonus = G.bonus + 1
                event("drop", d)
                local all = true
                for _, o in ipairs(drops) do if o.bank == d.bank and o.up then all = false end end
                if all then
                    add(2000)
                    G.banks_back[d.bank] = now() + 2.5
                    event(d.bank .. "_all", { id = d.bank .. "_all" })
                end
            end
        end
    end
    for _, t in ipairs(targets) do
        local nx, ny, pen = hit_seg(b, t.x1, t.y1, t.x2, t.y2, 6)
        if nx then
            local hit, speed = respond(b, nx, ny, pen, 0.25)
            if hit and speed > 120 and now() > (t.cool or 0) then
                t.cool = now() + 0.3
                t.left = t.left - 1
                t.flash = now() + 0.15
                add(300)
                event("target", t, t.left)
                if t.left <= 0 then add(1500); event("target_done", t); t.left = t.hits or 1 end
            end
        end
    end
    for _, m in ipairs(movers) do
        if not m.gone then
            local nx, ny, pen = hit_circle(b, m.x, m.y, m.r)
            if nx and respond(b, nx, ny, pen, 0.3, m.vx or 0, m.vy or 0, m.kick or 300) and now() > (m.cool or 0) then
                m.cool = now() + 0.4
                add(200)
                event("mover", m)
            end
        end
    end
    if T.collide then T.collide(G, P, b) end        -- the theme's own moving things (SPITSUUR's traffic)
    for _, f in ipairs(flippers) do
        local tx, ty = f.x + f.len * math.cos(f.a), f.y + f.len * math.sin(f.a)
        local nx, ny, pen, cx, cy = hit_seg(b, f.x, f.y, tx, ty, FLIP_R)
        if nx then
            local rx, ry = cx - f.x, cy - f.y
            respond(b, nx, ny, pen, 0.25, -f.w * ry, f.w * rx)
        end
    end
end

-- sensors, zones, ramps: things the ball passes over
local function in_zone(z, b)
    if z.rect then
        return b.x >= z.rect[1] and b.x <= z.rect[1] + z.rect[3] and b.y >= z.rect[2] and b.y <= z.rect[2] + z.rect[4]
    end
    return (b.x - z.x) ^ 2 + (b.y - z.y) ^ 2 < z.r * z.r
end

local function capture(b, el, hold)
    b.held, b.held_el = now() + (hold or el.hold or 1.5), el
    b.vx, b.vy = 0, 0
    b.x, b.y = el.x, el.y
end

local function pass_over(b, h)
    local t = now()
    for _, s in ipairs(sensors) do
        local typ = s.type
        local dx, dy = b.x - s.x, b.y - s.y
        local d2 = dx * dx + dy * dy
        if typ == "lane" then
            local inside = d2 < 20 * 20
            if inside and not b["in_" .. s.id] then
                G.lit[s.id] = true
                add(50)
                event("lane", s)
                local all = true
                for _, o in ipairs(sensors) do
                    if o.type == "lane" and o.group == s.group and not G.lit[o.id] and not o.blank then all = false end
                end
                if all then
                    for _, o in ipairs(sensors) do if o.group == s.group then G.lit[o.id] = nil end end
                    G.mult = math.min(5, G.mult + 1)
                    add(1000)
                    message(fmt("%s  BONUS x%d", T.words.lanes_all or "", G.mult))
                    event(s.group .. "_all", { id = s.group .. "_all" })
                end
            end
            b["in_" .. s.id] = inside
        elseif (typ == "saucer" or typ == "teleport") and not b.held and t > (b.eject_t or 0) and d2 < 16 * 16 then
            add(typ == "saucer" and 1000 or 500)
            if typ == "teleport" then
                local to = byid[s.to]
                capture(b, s, 0.6)
                b.teleport = to
            else
                capture(b, s)
            end
            event(typ, s)
        elseif typ == "kickback" and d2 < 26 * 26 and s.lit and b.vy > 0 then
            s.lit = false
            b.vx, b.vy = 0, -(s.v or 1500)
            add(200)
            message(T.words.kickback or "KICKBACK!", 1.5)
            event("kickback", s)
        elseif typ == "spinner" then
            if math.abs(b.y - s.y) < 8 and math.abs(b.x - s.x) < s.w / 2 then
                s.spin = math.max(s.spin, math.abs(b.vy) / 60)      -- turns per second
            end
        elseif typ == "turntable" and d2 < s.r * s.r then
            local a = (s.omega or 3) * h * (1 - math.sqrt(d2) / s.r)
            local c, sn = math.cos(a), math.sin(a)
            b.vx, b.vy = b.vx * c - b.vy * sn, b.vx * sn + b.vy * c
            if not b.on_tt then b.on_tt = true; event("turntable", s) end
        elseif typ == "turntable" then b.on_tt = nil
        end
    end
    b.drag = DRAG
    for _, z in ipairs(zones) do
        local inside = in_zone(z, b) and z.active ~= false
        if inside then
            local e = z.effect
            if e == "drag" then b.drag = DRAG + (z.strength or 2)
            elseif e == "ice" then b.drag = 0
            elseif e == "magnet" then
                local dx, dy = z.x - b.x, z.y - b.y
                local d = math.sqrt(dx * dx + dy * dy) + 1
                local f = (z.strength or 800) * (1 - d / z.r)
                b.vx, b.vy = b.vx + dx / d * f * h, b.vy + dy / d * f * h
            elseif e == "wind" or e == "boost" then
                local dir = z.dir or { 1, 0 }
                b.vx, b.vy = b.vx + dir[1] * (z.strength or 400) * h, b.vy + dir[2] * (z.strength or 400) * h
            end
        end
        if inside and not b["in_" .. z.id] then event("zone", z, b) end
        b["in_" .. z.id] = inside
    end
    -- ramps: crossing the entry line fast enough, going in
    for _, r in ipairs(ramps) do
        local e = r.entry
        local side = (e[3] - e[1]) * (b.y - e[2]) - (e[4] - e[2]) * (b.x - e[1])
        local prev = b["rs_" .. r.id]
        b["rs_" .. r.id] = side
        local cx, cy, tt = closest(e[1], e[2], e[3], e[4], b.x, b.y)
        if prev and (prev > 0) ~= (side > 0) and tt > 0 and tt < 1 then
            local v = math.sqrt(b.vx * b.vx + b.vy * b.vy)
            -- going in = towards the path's first point side
            local p1 = r.path[2]
            local want = (e[3] - e[1]) * (p1[2] - e[2]) - (e[4] - e[2]) * (p1[1] - e[1])
            if (side > 0) == (want > 0) and v >= (r.min_v or 800) then
                b.ramp, b.rs, b.rv = r, 0, math.max(700, v * 0.8)
                add(500)
                event("ramp", r)
            end
        end
    end
end

local function ride(b, h)
    local r = b.ramp
    b.rs = b.rs + b.rv * h
    b.rv = math.max(b.rv_min or 650, b.rv - 120 * h)     -- a theme may slow a ride down (b.rv_min)
    if b.rs >= r.total then
        local p = r.path[#r.path]
        b.x, b.y, b.ramp, b.rv_min = p[1], p[2], nil, nil
        local ev = r.exit_v or { 0, 300 }
        b.vx, b.vy = ev[1], ev[2]
        for k in pairs(b) do if type(k) == "string" and k:sub(1, 3) == "rs_" then b[k] = nil end end
        event("ramp_done", r)
        return
    end
    for i, l in ipairs(r.len) do
        if b.rs <= l then
            local a, c = r.path[i], r.path[i + 1]
            local l0 = (i > 1) and r.len[i - 1] or 0
            local f = (b.rs - l0) / (l - l0)
            b.x, b.y = a[1] + (c[1] - a[1]) * f, a[2] + (c[2] - a[2]) * f
            return
        end
    end
end

-- ── the loop ──
local function flip(f, h, down)
    local target = down and f.up or f.rest
    if math.abs(target - f.a) < 1e-4 then f.w = 0 return end
    local sgn = (target > f.a) and 1 or -1
    local w = (down and FLIP_W_UP or FLIP_W_DOWN) * sgn
    local na = f.a + w * h
    if (sgn > 0 and na >= target) or (sgn < 0 and na <= target) then na, w = target, 0 end
    f.a, f.w = na, w
end

local function robot(t)
    for _, f in ipairs(flippers) do
        local cool = G.robot_cool[f.id] or 0
        if t > cool then
            local tx, ty = f.x + f.len * math.cos(f.rest), f.y + f.len * math.sin(f.rest)
            for _, b in ipairs(G.balls) do
                if not b.lane and not b.held and not b.ramp and b.vy > -100 then
                    local cx, cy, along = closest(f.x, f.y, tx, ty, b.x, b.y)
                    local d = math.sqrt((b.x - cx) ^ 2 + (b.y - cy) ^ 2)
                    -- one decision per approach: like a person it misses now and then, and its
                    -- timing varies (without that a slow table never drains)
                    b.robot_plan = b.robot_plan or {}
                    if d < 90 and not b.robot_plan[f.id] then
                        b.robot_plan[f.id] = { miss = math.random() < 0.15, extra = (math.random() - 0.3) * 14 }
                    elseif d > 140 then b.robot_plan[f.id] = nil end
                    local plan = b.robot_plan[f.id]
                    if plan and not plan.miss and d < R + FLIP_R + 18 + plan.extra and along > 0.25 then
                        G.robot[f.side] = t + 0.22
                        G.robot_cool[f.id] = t + 0.5
                    end
                end
            end
        end
    end
end

local function step_movers(dt)
    for _, m in ipairs(movers) do
        if not m.gone then
            local spd = m.speed or 100
            local n = #m.path
            -- position along the polyline by distance m.s, back and forth (loop: round)
            local seglen = {}
            local tot = 0
            for i = 1, n - 1 do
                local a, c = m.path[i], m.path[i + 1]
                seglen[i] = math.sqrt((c[1] - a[1]) ^ 2 + (c[2] - a[2]) ^ 2); tot = tot + seglen[i]
            end
            m.s = m.s + m.dirn * spd * dt
            if m.loop then m.s = m.s % tot
            elseif m.s > tot then m.s, m.dirn = tot, -1
            elseif m.s < 0 then m.s, m.dirn = 0, 1 end
            local s, ox, oy = m.s, m.x, m.y
            for i = 1, n - 1 do
                if s <= seglen[i] or i == n - 1 then
                    local a, c = m.path[i], m.path[i + 1]
                    local f = math.min(1, s / seglen[i])
                    m.x, m.y = a[1] + (c[1] - a[1]) * f, a[2] + (c[2] - a[2]) * f
                    break
                end
                s = s - seglen[i]
            end
            m.vx, m.vy = (m.x - ox) / math.max(dt, 1e-6), (m.y - oy) / math.max(dt, 1e-6)
        end
    end
end

local function update(dt)
    local t = now()
    if G.state == "over" then
        if t - G.over_t > 8 then new_game(true) end
        return
    end
    if G.auto then robot(t) end
    local down = {}
    for _, side in ipairs({ "left", "right" }) do
        down[side] = G.auto and ((G.robot[side] or 0) > t) or ((not G.auto) and A.down(side))
    end
    if T.tick then T.tick(G, P, dt) end
    step_movers(dt)
    for _, s in ipairs(sensors) do
        if s.type == "spinner" and s.spin > 0 then
            local before = math.floor(s.angle)
            s.angle = s.angle + s.spin * dt
            s.spin = math.max(0, s.spin - 6 * dt)
            for _ = 1, math.floor(s.angle) - before do add(100); event("spin", s) end
        end
    end
    local h = dt / SUB
    for _ = 1, SUB do
        for _, f in ipairs(flippers) do flip(f, h, down[f.side]) end
        for _, b in ipairs(G.balls) do
            if b.held then
                if t > b.held then
                    local el = b.held_el
                    if b.teleport then
                        local to = b.teleport
                        b.teleport = nil
                        b.x, b.y = to.x, to.y
                        if to.type == "saucer" then capture(b, to); event("saucer", to)
                        else b.held = nil end
                        b.eject_t = t + 0.8
                        if not b.held then b.vx, b.vy = el.eject[1], el.eject[2] end
                    else
                        b.held, b.eject_t = nil, t + 0.8
                        local ej = el.eject or { -500, -300 }
                        b.vx, b.vy = ej[1] * (0.9 + 0.2 * math.random()), ej[2]
                    end
                end
            elseif b.ramp then
                ride(b, h)
            elseif b.lane and b.launch_t then
                b.x, b.vx = L.base.lane_x, 0
                if t >= b.launch_t then
                    b.vy, b.launch_t = -(1380 + math.random() * 120), nil
                    G.save_until = G.save_until or (t + 6)
                else
                    b.y, b.vy = L.base.launch_y, 0
                end
            else
                b.vy = b.vy + GRAV * h
                if G.wind then b.vx = b.vx + G.wind * h end
                local k = 1 - (b.drag or DRAG) * h
                b.vx, b.vy = b.vx * k, b.vy * k
                local v = math.sqrt(b.vx * b.vx + b.vy * b.vy)
                if v > VMAX then b.vx, b.vy = b.vx / v * VMAX, b.vy / v * VMAX end
                b.x, b.y = b.x + b.vx * h, b.y + b.vy * h
                if b.lane and b.y < L.base.gate_y then b.lane = false end
                collide(b)
                pass_over(b, h)
            end
        end
    end
    -- speed statistics, and the stuck-ball rescue (a nudge, like a player shaking the table)
    for _, b in ipairs(G.balls) do
        if not b.held and not b.lane and not b.ramp then
            local v = math.sqrt(b.vx * b.vx + b.vy * b.vy)
            if G.stats then
                local k = v < 400 and "slow" or (v < 1200 and "medium" or "fast")
                local hb = math.min(15, math.floor(v / 200))
                G.stats.hist[hb + 1] = G.stats.hist[hb + 1] + dt
                G.stats.speed[k] = G.stats.speed[k] + dt
                local tr = G.stats.trace
                if math.floor(t * 60) % 3 == 0 then                -- the last 2 s, 20 samples a second
                    tr[#tr + 1] = { math.floor(b.x), math.floor(b.y), math.floor(b.vx), math.floor(b.vy) }
                    if #tr > 40 then table.remove(tr, 1) end
                end
            end
            if (b.x - b.still_x) ^ 2 + (b.y - b.still_y) ^ 2 > 30 * 30 then
                b.still_t, b.still_x, b.still_y = t, b.x, b.y
            elseif t - b.still_t > 3 then
                if G.stats then G.stats.stuck[#G.stats.stuck + 1] = { math.floor(b.x), math.floor(b.y) } end
                msg.warn(fmt("pinball %s: ball stuck at %d,%d - nudged", T.name, b.x, b.y))
                b.vx, b.vy = (math.random() - 0.5) * 600, -500
                b.still_t = t
                message(T.words.nudge or "SCHUDDEN!", 1.2)
            end
        end
    end
    for i = #G.balls, 1, -1 do
        if G.balls[i].y > TH + 30 then
            if G.stats then G.stats.drain[#G.stats.drain + 1] = math.floor(G.balls[i].x) end
            table.remove(G.balls, i)
        end
    end
    if #G.balls == 0 then
        if G.save_until and t < G.save_until then
            message(T.words.saved or "BAL TERUG!", 2)
            local b = new_ball(); b.launch_t = t + 1
        else
            local bonus = G.bonus * 100 * G.mult
            add(bonus)
            if bonus > 0 then message(fmt("BONUS %d x %d", G.bonus * 100, G.mult), 2.5) end
            G.bonus, G.mult = 0, 1
            G.ball_no = G.ball_no + 1
            if G.ball_no > 3 then
                G.state, G.over_t = "over", t
                if not G.auto and not CLOCK then
                    G.place = A.add_score(T.name, G.score)
                    G.high = A.scores(T.name)
                    A.report("result", { game = T.name, score = G.score })
                    A.game_over(function() new_game(false) end)
                end
            else
                serve()
            end
        end
    end
    for bank, at in pairs(G.banks_back) do
        if t > at then
            for _, d in ipairs(drops) do if d.bank == bank then d.up = true end end
            G.banks_back[bank] = nil
        end
    end
    if not G.auto and not CLOCK and A.idle() > 60 and G.state == "play" then new_game(true) end
end

-- ── art (tools/pinball_art.py build): a backdrop image and sprites for moving things ──
local ART
local function load_art()
    local f = io.open(DIR .. "art/build/" .. T.key .. ".json")
    if not f then return end
    ART = utils.parse_json(f:read("*a")); f:close()
    if ART and ART.backdrop then
        mp.commandv("loadfile", DIR .. "art/build/" .. ART.backdrop)
        mp.set_property_bool("pause", true)
    end
end
local shown = {}
local function sprite(id, name, x, y, slot)
    local s = ART and ART.sprites and ART.sprites[name]
    if not s then return false end
    local px, py = math.floor(TX + x - s.w / 2), math.floor(y - s.h / 2)
    local key = px .. "," .. py
    if shown[slot] ~= key then
        mp.command_native({ "overlay-add", slot, px, py, DIR .. "art/build/" .. s.file, 0, "bgra", s.w, s.h, s.w * 4 })
        shown[slot] = key
    end
    return true
end
local function sprite_off(slot)
    if shown[slot] then mp.command_native({ "overlay-remove", slot }); shown[slot] = nil end
end

-- ── drawing ──
local function thick(ax, ay, bx, by, w)
    local dx, dy = bx - ax, by - ay
    local l = math.sqrt(dx * dx + dy * dy)
    if l < 1e-6 then return "" end
    local nx, ny = -dy / l * w / 2, dx / l * w / 2
    -- wound like A.circle / A.rect: libass fills nonzero, so a path wound the other way cancels
    -- where it overlaps them (the flippers' and the ramp's round ends came out as holes)
    return fmt("m %d %d l %d %d %d %d %d %d ", ax - nx, ay - ny, bx - nx, by - ny, bx + nx, by + ny, ax + nx, ay + ny)
end
P.thick = thick

local function flipper_path(f, grow, ox, oy)
    grow, ox, oy = grow or 0, ox or 0, oy or 0
    local c, s = math.cos(f.a), math.sin(f.a)
    local x, y = f.x + ox, f.y + oy
    local tx, ty = x + f.len * c, y + f.len * s
    local nx, ny = -s, c
    local r0, r1 = FLIP_R + 3 + grow, FLIP_R - 4 + grow
    return fmt("m %d %d l %d %d %d %d %d %d ", x - nx * r0, y - ny * r0, tx - nx * r1, ty - ny * r1,
        tx + nx * r1, ty + ny * r1, x + nx * r0, y + ny * r0) .. A.circle(x, y, r0) .. A.circle(tx, ty, r1)
end
-- light from the top left: things standing on the table cast a shadow down-right
local SHX, SHY = 6, 8

-- slingshots: the whole kicker - a cover over its triangle with hazard stripes in the table's
-- colour, two lamps that flash on a kick, metal posts, and a rubber band that bows out when it
-- kicks and springs back
local function draw_slings(out, put, t)
    local C = T.colours
    for _, w in ipairs(walls) do
        if w.kind == "sling" then
            local back = w.el and byid[(w.el.id or ""):gsub("^sling_", "sling_back_")]
            local pts = {}                                -- the triangle: the back wall's points
            if back and back.points then for _, q in ipairs(back.points) do pts[#pts + 1] = q end end
            local cx, cy = (w.ax + w.bx) / 2, (w.ay + w.by) / 2
            if #pts >= 3 then
                local sx, sy = 0, 0
                for _, q in ipairs(pts) do sx, sy = sx + q[1], sy + q[2] end
                cx, cy = sx / #pts, sy / #pts
                local function poly(dx, dy, shrink)
                    local o = {}
                    for _, q in ipairs(pts) do
                        local x = cx + (q[1] - cx) * shrink + dx
                        local y = cy + (q[2] - cy) * shrink + dy
                        o[#o + 1] = fmt("%d %d", TX + x, y)
                    end
                    return "m " .. o[1] .. " l " .. table.concat(o, " ", 2) .. " "
                end
                local function local_poly(shrink)          -- the same in table px (for put)
                    local o = {}
                    for _, q in ipairs(pts) do o[#o + 1] = fmt("%d %d", cx + (q[1] - cx) * shrink, cy + (q[2] - cy) * shrink) end
                    return "m " .. o[1] .. " l " .. table.concat(o, " ", 2) .. " "
                end
                put("000000", (local_poly(1.0):gsub("(%-?%d+) (%-?%d+)", function(x, y) return (x + SHX) .. " " .. (y + SHY) end)), 150)
                put(C.sling_cover or "26282C", local_poly(0.92))
                -- hazard stripes, clipped to the cover
                local st = {}
                local minx, maxx, miny, maxy = 1e9, -1e9, 1e9, -1e9
                for _, q in ipairs(pts) do
                    minx, maxx = math.min(minx, q[1]), math.max(maxx, q[1])
                    miny, maxy = math.min(miny, q[2]), math.max(maxy, q[2])
                end
                for k = minx - (maxy - miny), maxx, 22 do
                    st[#st + 1] = fmt("m %d %d l %d %d %d %d %d %d ", k, maxy, k + 11, maxy, k + 11 + (maxy - miny), miny, k + (maxy - miny), miny)
                end
                out[#out + 1] = fmt("{\\an7\\pos(%d,0)\\clip(%s)\\bord0\\shad0\\1c&H%s&\\1a&H%02X&\\p1}%s{\\p0}",
                    TX, poly(0, 0, 0.8), A.ass_col(C.sling), 60, table.concat(st))
                -- two lamps
                local on = (w.flash or 0) > t - 0.15
                for k = 1, 2 do
                    local f = k == 1 and 0.35 or 0.65
                    local lx = cx + ((w.ax + (w.bx - w.ax) * f) - cx) * 0.45
                    local ly = cy + ((w.ay + (w.by - w.ay) * f) - cy) * 0.45
                    if on then put(C.lit or "FFFFFF", A.circle(lx, ly, 14), 170) end
                    put(on and "FFFFFF" or "5A5040", A.circle(lx, ly, 6))
                end
            end
            -- the rubber band, bowed out towards the play after a kick
            local dx, dy = w.bx - w.ax, w.by - w.ay
            local l = math.sqrt(dx * dx + dy * dy)
            local nx, ny = -dy / l, dx / l
            if (cx - w.ax) * nx + (cy - w.ay) * ny > 0 then nx, ny = -nx, -ny end   -- away from the triangle
            local since = t - ((w.flash or -10) - 0.1)
            local bow = since < 0.5 and 16 * math.exp(-since * 9) * math.cos(since * 38) or 0
            local band, hi = {}, {}
            local px, py = w.ax, w.ay
            for k = 1, 10 do
                local f = k / 10
                local b = bow * 4 * f * (1 - f)
                local x, y = w.ax + dx * f + nx * b, w.ay + dy * f + ny * b
                band[#band + 1] = thick(px, py, x, y, 9) .. A.circle(x, y, 4.5)
                hi[#hi + 1] = thick(px - 1, py - 2, x - 1, y - 2, 2)
                px, py = x, y
            end
            put("000000", thick(w.ax + SHX, w.ay + SHY, w.bx + SHX, w.by + SHY, 10), 150)
            put("141414", table.concat(band))
            put("FFFFFF", table.concat(hi), 150)
            -- the posts at its ends
            for _, q in ipairs({ { w.ax, w.ay }, { w.bx, w.by } }) do
                put("151515", A.circle(q[1], q[2], 10))
                put("B8C0CA", A.circle(q[1], q[2], 6))
                put("FFFFFF", A.circle(q[1] - 2, q[2] - 2, 2), 40)
            end
        end
    end
end

local function draw(out)
    local t = now()
    local C = T.colours
    local art = ART ~= nil
    local function put(col, path, a) out[#out + 1] = A.shape(col, path, TX, 0, a) end
    if not art then
        put(C.table, A.rect(0, 0, TW, TH))
        if T.draw_bg then T.draw_bg(out, G, P, put) end
    end
    -- zones and turntables under everything
    for _, z in ipairs(zones) do
        if z.effect ~= "sensor" and not (ART and ART.baked and ART.baked[z.id]) then
            local col = (C.zones or {})[z.effect] or "FFFFFF"
            put(col, z.rect and A.rect(z.rect[1], z.rect[2], z.rect[3], z.rect[4]) or A.circle(z.x, z.y, z.r), art and 200 or 170)
        end
    end
    for _, s in ipairs(sensors) do
        if s.type == "turntable" then
            put(C.unlit, A.circle(s.x, s.y, s.r), art and 160 or 60)
            local a = t * (s.omega or 3)
            local sp = {}
            for k = 0, 2 do
                local aa = a + k * 2.094
                sp[#sp + 1] = thick(s.x, s.y, s.x + s.r * 0.85 * math.cos(aa), s.y + s.r * 0.85 * math.sin(aa), 8)
            end
            put(C.lit, table.concat(sp), 60)
        end
    end
    if T.draw_under then T.draw_under(out, G, P, put) end    -- under the rails and slings (SPITSUUR: the bottom route)
    -- walls (one shape), posts
    -- a rail: shadow, a dark edge, the body, a light streak along the top, bolts where pieces meet
    local sh, edge, body, hi, bolts, nuts = {}, {}, {}, {}, {}, {}
    local seen = {}
    local function bolt(x, y)
        local k = math.floor(x / 6) .. "," .. math.floor(y / 6)
        if seen[k] then return end
        seen[k] = true
        bolts[#bolts + 1] = A.circle(x, y, 7)
        nuts[#nuts + 1] = A.circle(x - 1, y - 1, 3)
    end
    for _, w in ipairs(walls) do
        if w.kind ~= "sling" and not (w.kind == "gate" and not w.el and G.balls[1] and G.balls[1].lane) then
            sh[#sh + 1] = thick(w.ax + SHX, w.ay + SHY, w.bx + SHX, w.by + SHY, 12)
            edge[#edge + 1] = thick(w.ax, w.ay, w.bx, w.by, 12)
            body[#body + 1] = thick(w.ax, w.ay, w.bx, w.by, 7)
            hi[#hi + 1] = thick(w.ax - 1, w.ay - 2, w.bx - 1, w.by - 2, 2)
            if (w.ax - w.bx) ^ 2 + (w.ay - w.by) ^ 2 > 900 then bolt(w.ax, w.ay); bolt(w.bx, w.by) end
        end
    end
    -- posts: a metal post in a black rubber ring
    local pr, pm, ph = {}, {}, {}
    for _, c in ipairs(circles) do
        if c.type == "post" then
            sh[#sh + 1] = A.circle(c.x + SHX, c.y + SHY, c.r + 5)
            pr[#pr + 1] = A.circle(c.x, c.y, c.r + 5)
            pm[#pm + 1] = A.circle(c.x, c.y, c.r)
            ph[#ph + 1] = A.circle(c.x - c.r * 0.3, c.y - c.r * 0.35, c.r * 0.4)
        end
    end
    put("000000", table.concat(sh), 150)
    put(C.wall_edge or "5E636B", table.concat(edge))
    put(C.wall, table.concat(body))
    put("FFFFFF", table.concat(hi), 70)
    put(C.wall_edge or "5E636B", table.concat(bolts))
    put("F4F6F8", table.concat(nuts), 40)
    put("151515", table.concat(pr))
    put("B8C0CA", table.concat(pm))
    put("FFFFFF", table.concat(ph), 40)
    draw_slings(out, put, t)
    -- lanes, saucers, teleports, kickbacks, spinners
    for _, s in ipairs(sensors) do
        if s.type == "lane" and s.blank then             -- an empty lane (SPITSUUR's shorter road names)
        elseif s.type == "lane" then
            put(G.lit[s.id] and C.lit or C.unlit, A.circle(s.x, s.y + 12, 12))
            out[#out + 1] = A.text(TX + s.x, s.y - 18, 5, 26, G.lit[s.id] and C.lit or "FFFFFF", s.label or "")
        elseif s.type == "saucer" or s.type == "teleport" then
            put(C.lit, A.circle(s.x, s.y, 28), 170)
            put("101010", A.circle(s.x, s.y, 20))
        elseif s.type == "kickback" then
            put(s.lit and C.lit or C.unlit, A.circle(s.x, s.y, 12))
        elseif s.type == "spinner" then
            local hgt = math.abs(math.cos(s.angle * math.pi)) * 10 + 2
            put("D8E0F0", A.rect(s.x - s.w / 2, s.y - hgt / 2, s.w, hgt))
        end
    end
    -- targets
    local tp = {}
    for _, d in ipairs(drops) do
        if not (T.draw_drop and T.draw_drop(out, put, d, t)) and d.up then tp[#tp + 1] = thick(d.x1, d.y1, d.x2, d.y2, 12) end
    end
    put(C.target, table.concat(tp))
    for _, tg in ipairs(targets) do
        put((tg.flash or 0) > t and "FFFFFF" or C.target, thick(tg.x1, tg.y1, tg.x2, tg.y2, 12))
        if (tg.hits or 1) > 1 then
            out[#out + 1] = A.text(TX + (tg.x1 + tg.x2) / 2, (tg.y1 + tg.y2) / 2 - 26, 5, 26, "FFFFFF", tostring(tg.left))
        end
    end
    -- bumpers: art baked in the backdrop (a flash on top), or drawn
    for i, c in ipairs(circles) do
        if c.type == "bumper" then
            local fl = (c.flash or 0) > t
            if art and ART.baked and ART.baked[c.id] then
                if fl then put("FFFFFF", A.circle(c.x, c.y, c.r + 4), 120) end
            elseif T.draw_bumper then T.draw_bumper(out, put, c, i, fl)
            else                                  -- a pop bumper: skirt, body, metal ring, cap, a shine
                local r = c.r
                put("000000", A.circle(c.x + SHX, c.y + SHY, r + 6), 140)
                put(C.bumper_skirt or "E8ECF0", A.circle(c.x, c.y, r + 6), 90)
                put(fl and "FFFFFF" or C.bumper, A.circle(c.x, c.y, r))
                put("2A2C30", A.circle(c.x, c.y, r * 0.84))
                put("C8CED6", A.circle(c.x, c.y, r * 0.78))
                put(fl and "FFFFFF" or C.bumper_top, A.circle(c.x, c.y, r * 0.66))
                put("FFFFFF", A.circle(c.x, c.y, r * 0.48), fl and 0 or 200)
                put("FFFFFF", A.circle(c.x - r * 0.26, c.y - r * 0.3, r * 0.2), 60)
                if fl then put("FFFFFF", A.circle(c.x, c.y, r + 14), 200) end
            end
        end
    end
    if T.draw_mid then T.draw_mid(out, G, P, put) end
    -- movers: a sprite, or the theme draws them, or a disc
    for i, m in ipairs(movers) do
        if m.gone then sprite_off(40 + i)
        elseif not (m.art and sprite(m.id, m.art, m.x, m.y, 40 + i)) then
            if not (T.draw_mover and T.draw_mover(out, G, P, put, m)) then put(C.bumper, A.circle(m.x, m.y, m.r)) end
        end
    end
    -- flippers
    local fs, fr, fp, fh, fc = {}, {}, {}, {}, {}
    for _, f in ipairs(flippers) do
        fs[#fs + 1] = flipper_path(f, 2, SHX, SHY)
        fr[#fr + 1] = flipper_path(f, 3)                  -- the rubber round it
        fp[#fp + 1] = flipper_path(f)
        fh[#fh + 1] = flipper_path(f, -FLIP_R + 4, -1, -3)
        fc[#fc + 1] = A.circle(f.x, f.y, 7)               -- the pivot
    end
    put("000000", table.concat(fs), 140)
    put(C.flipper_rubber or "B81E1E", table.concat(fr))
    put(C.flipper, table.concat(fp))
    put("FFFFFF", table.concat(fh), 110)
    put("D6DBE2", table.concat(fc))
    -- balls (on a ramp: a shadow and a bit bigger, it is higher up). Those on the table go under
    -- the ramps, those riding one over them.
    local function draw_balls(riding)
        local bp, hp, sh = {}, {}, {}
        for _, b in ipairs(G.balls) do
            if not b.hidden and (b.ramp ~= nil) == riding then   -- hidden: a theme carries it (SPITSUUR's pickup)
                local rr = b.ramp and R * 1.2 or R
                if b.ramp then sh[#sh + 1] = A.circle(b.x + 8, b.y + 10, R) end
                bp[#bp + 1] = A.circle(b.x, b.y, rr)
                hp[#hp + 1] = A.circle(b.x - 4, b.y - 5, rr * 0.36)
            end
        end
        if #bp == 0 then return end
        put("000000", table.concat(sh), 140)
        put(C.ball or "D8DCE4", table.concat(bp))
        put(C.ball_hi or "FFFFFF", table.concat(hp))
    end
    draw_balls(false)
    -- ramps above the table: a raised track - its shadow on the table, a dark rim, the translucent
    -- deck, chrome rails, a shine, and chevrons drifting the way the ball rides
    for _, r in ipairs(ramps) do
        local function band(w, ox, oy)
            local out = {}
            for i = 1, #r.path - 1 do
                local a, c = r.path[i], r.path[i + 1]
                out[#out + 1] = thick(a[1] + ox, a[2] + oy, c[1] + ox, c[2] + oy, w) .. A.circle(c[1] + ox, c[2] + oy, w / 2)
            end
            return table.concat(out)
        end
        local function side(off, w)                       -- a line alongside, off px to the right
            local out = {}
            for i = 1, #r.path - 1 do
                local a, c = r.path[i], r.path[i + 1]
                local dx, dy = c[1] - a[1], c[2] - a[2]
                local l = math.sqrt(dx * dx + dy * dy)
                if l > 1 then
                    local nx, ny = -dy / l * off, dx / l * off
                    out[#out + 1] = thick(a[1] + nx, a[2] + ny, c[1] + nx, c[2] + ny, w) .. A.circle(c[1] + nx, c[2] + ny, w / 2)
                end
            end
            return table.concat(out)
        end
        local col = C.ramp or "A080FF"
        put("000000", band(34, 12, 16), 175)
        put(C.ramp_rim or "2A2050", band(42, 0, 0), 70)
        put(col, band(30, 0, 0), 120)
        put("DCE2EE", side(17, 4) .. side(-17, 4), 30)
        put("FFFFFF", side(-9, 2), 170)
        -- chevrons: every 48 px along the track, moving at 140 px/s - only while a ball rides it
        local riding = false
        for _, b in ipairs(G.balls) do if b.ramp == r then riding = true end end
        local ch, phase = {}, (t * 140) % 48
        local k = 1
        for s0 = phase, riding and r.total - 10 or -1, 48 do
            while r.len[k] < s0 and k < #r.len do k = k + 1 end
            local a, c = r.path[k], r.path[k + 1]
            local l0 = k > 1 and r.len[k - 1] or 0
            local seg = r.len[k] - l0
            if seg > 0.5 then
                local f = (s0 - l0) / seg
                local x, y = a[1] + (c[1] - a[1]) * f, a[2] + (c[2] - a[2]) * f
                local dx, dy = (c[1] - a[1]) / seg, (c[2] - a[2]) / seg
                local bx, by, nx, ny = x - dx * 8, y - dy * 8, -dy * 9, dx * 9
                ch[#ch + 1] = thick(bx + nx, by + ny, x, y, 4) .. thick(bx - nx, by - ny, x, y, 4)
            end
        end
        put("FFFFFF", table.concat(ch), 140)
        put("FFFFFF", thick(r.entry[1], r.entry[2], r.entry[3], r.entry[4], 4), 60)
    end
    draw_balls(true)                                       -- the ones riding a ramp: over it
    A.objects = A.objects + #walls + #G.balls + #L.elements
    if T.draw_fg then T.draw_fg(out, G, P, put) end

    -- left panel: title, score, ball, bonus, messages
    local lx = TX / 2
    out[#out + 1] = A.text(lx, 110, 5, 84, C.title, T.title)
    out[#out + 1] = A.text(lx, 190, 5, 34, "FFFFFF", T.subtitle or "")
    out[#out + 1] = A.text(lx, 330, 5, 40, "D0D8E8", "SCORE")
    out[#out + 1] = A.text(lx, 400, 5, 96, "FFFFFF", tostring(G.score))
    out[#out + 1] = A.text(lx, 520, 5, 40, "D0D8E8", fmt("BAL %d / 3", math.min(3, G.ball_no)))
    out[#out + 1] = A.text(lx, 580, 5, 40, "D0D8E8", fmt("BONUS %d  x%d", G.bonus * 100, G.mult))
    if G.msg and t < G.msg_t then out[#out + 1] = A.text(lx, 740, 5, 64, C.lit, G.msg) end
    if T.panel then T.panel(out, G, P, lx) end
    -- right panel: high scores and the rules
    local rx = TX + TW + (W - TX - TW) / 2
    out[#out + 1] = A.text(rx, 110, 5, 50, C.title, "HIGHSCORES")
    for i = 1, 5 do
        local e = G.high[i]
        local mine = G.state == "over" and G.place == i
        out[#out + 1] = A.text(rx, 150 + i * 58, 5, 42, mine and C.lit or "FFFFFF",
            e and fmt("%d.  %d   %s", i, e.score, e.date or "") or fmt("%d.  -", i))
    end
    local help = T.help or {}
    local gap = #help > 8 and 40 or 46                   -- a long list: closer together, clear of the keys line
    for i, line in ipairs(help) do out[#out + 1] = A.text(rx, (#help > 8 and 540 or 560) + i * gap, 5, 32, "D0D8E8", line) end
    out[#out + 1] = A.text(rx, 1000, 5, 32, "FFFFFF", "LINKS / RECHTS: flippers")
    if G.state == "over" then
        out[#out + 1] = A.text(W / 2, 460, 5, 110, C.lit, "GAME OVER")
        out[#out + 1] = A.text(W / 2, 580, 5, 70, "FFFFFF", tostring(G.score))
        if G.place then out[#out + 1] = A.text(W / 2, 680, 5, 56, C.title, fmt("HIGHSCORE #%d!", G.place)) end
    end
    if G.auto then A.attract_text(out, 900, TX / 2, 60) end
end

local function press()
    if G.auto or (G.state == "over" and now() - G.over_t > 1.5) then new_game(false) return end
    for _, b in ipairs(G.balls) do
        if b.lane and b.launch_t and b.launch_t - now() > 0.3 then b.launch_t = now() + 0.2 end
    end
end

-- ── simulation ──
local function simulate(n_balls)
    local dt = 1 / 60
    CLOCK = 0
    G.stats = { hits = {}, stuck = {}, drain = {}, speed = { slow = 0, medium = 0, fast = 0 }, life = {}, trace = {}, hist = {} }
    for i = 1, 16 do G.stats.hist[i] = 0 end
    local stats = G.stats
    local balls_done, t_ball = 0, 0
    new_game(true)
    G.stats = stats
    local last_no = G.ball_no
    local wall0 = os.clock()
    while balls_done < n_balls and CLOCK < n_balls * 300 do
        CLOCK = CLOCK + dt
        update(dt)
        if G.state == "over" then new_game(true); G.stats = stats; last_no = 0 end
        if G.ball_no ~= last_no then
            if last_no ~= 0 then balls_done = balls_done + 1; stats.life[#stats.life + 1] = CLOCK - t_ball end
            t_ball, last_no = CLOCK, G.ball_no
        end
    end
    local life = 0
    for _, l in ipairs(stats.life) do life = life + l end
    local tot = stats.speed.slow + stats.speed.medium + stats.speed.fast
    local out = { table = T.key, balls = balls_done, sim_s = math.floor(CLOCK), cpu_s = os.clock() - wall0,
                  ball_life_s = #stats.life > 0 and life / #stats.life or 0,
                  speed = { slow = stats.speed.slow / tot, medium = stats.speed.medium / tot, fast = stats.speed.fast / tot },
                  hits = stats.hits, stuck = stats.stuck, drain = stats.drain, trace = stats.trace, hist = stats.hist }
    local tr = {}
    for _, p in ipairs(stats.trace) do tr[#tr + 1] = table.concat(p, ",") end
    local hs = {}
    for i = 1, 16 do hs[i] = fmt("%.3f", stats.hist[i] / math.max(tot, 1e-9)) end
    msg.info("TRACE " .. table.concat(tr, " "))
    msg.info("HIST " .. table.concat(hs, " "))
    out.trace, out.hist = nil, nil
    msg.info("SIM " .. (utils.format_json(out) or "{}"))
    CLOCK = nil
    G.stats = nil
    new_game(true)
end

function P.run(theme)
    T = theme
    load_table(T.key)
    load_art()
    mp.register_script_message("pinball-sim", function(n) simulate(tonumber(n) or 50) end)
    mp.register_script_message("pinball-sound", function(v) SOUND_ATTRACT = v == "on" end)
    mp.register_script_message("pinball-test", function(what) if T.test then T.test(G, P, what) end end)
    -- demo keys (letters: they survive RustDesk): s = sound in attract mode on/off, and the theme's
    -- tests (SPITSUUR: g = green wave, j = jam, x = bump the red car)
    local keys = { s = function() SOUND_ATTRACT = not SOUND_ATTRACT; message(SOUND_ATTRACT and "GELUID AAN" or "GELUID UIT", 1.5) end }
    for k, what in pairs(T.test_keys or {}) do keys[k] = function() if T.test then T.test(G, P, what) end end end
    A.run{ name = theme.name, update = update, draw = draw, press = press, backdrop = not ART and theme.colours.backdrop or false, keys = keys,
           reset = function() new_game(true) end,
           stop = function() for slot in pairs(shown) do sprite_off(slot) end end }
end

return P
