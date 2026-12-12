-- The pinball themes (pinball.lua): look, words, and one twist each.
--   verkeer    SPITSUUR       a motorway with live traffic: knock cars off the road; the red car that
--                             ignores every rule: from behind a green wave, head-on a jam, from the
--                             side it slides into others (bump bonus); a speed camera, roadworks
--   winter     WINTERWEER     snow falling, gusts of wind push the ball, all icicles down = black ice
--                             (bumpers x3 for a while), the gritter hole
--   kerst      KERSTFLIPPER   baubles, twinkling lights, HO-HO-HO lanes, the chimney: three times = multiball
--   kerstdief  DE KERSTDIEF   a thief walks the top of the table stealing presents; hit him to get them
--                             back, five hits and Christmas is saved
-- The table layout of each theme is data: games/tables/<key>.json (tools/pinball_layout.py).
-- Hooks (all optional): reset(G, P), tick(G, P, dt); on[<element id>] or on[<event>](G, P, el, arg)
-- for the events bumper, sling, drop, <bank>_all, target, target_done, lane, <group>_all, saucer,
-- teleport, mover, zone (arg: the ball), ramp, ramp_done, spin, turntable, kickback;
-- points(G, P, "bumper", el); draw_bg / draw_mid / draw_fg(out, G, P, put);
-- draw_bumper(out, put, bumper, i, flashing); draw_mover(out, G, P, put, m) -> true when drawn;
-- panel(out, G, P, x). Time: P.now() (the simulation runs on its own clock).
local A = require "arcade"
local PB = require "pinball"
local fmt = string.format
local now = PB.now

local TH = {}

-- shared drawing bits
local function star_path(x, y, r)
    local p = {}
    for i = 0, 9 do
        local rr = i % 2 == 0 and r or r * 0.45
        local a = math.pi * i / 5 - math.pi / 2
        p[#p + 1] = fmt("%d %d", x + rr * math.cos(a), y + rr * math.sin(a))
    end
    return "m " .. p[1] .. " l " .. table.concat(p, " ", 2) .. " "
end
local function present(x, y, s)               -- a box with a ribbon: box path, ribbon path
    return A.rect(x - s, y - s, 2 * s, 2 * s), A.rect(x - 3, y - s, 6, 2 * s) .. A.rect(x - s, y - 3, 2 * s, 6)
end

-- ════════════════════════ SPITSUUR (rush hour on the motorway) ════════════════════════
-- The table is a motorway (games/tables/verkeer.json "road", the playfield drawn by
-- tools/pinball_road.py): two lanes coming down on the left, three going up on the right, a hard
-- shoulder with roadworks. The traffic keeps its distance and never crashes by itself. The ball
-- does: a car it hits spins off the road, and a sliding car takes others with it.
-- The red car does laps: up the right carriageway on the lane lines, overtaking either side and
-- shoving whoever is in its way, round the curved top, down the left one, under the viaduct and
-- out of sight, back up on the right: RONDJE (points). It never
-- crashes and can't leave the road, but the ball moves it:
--   from behind     GROENE GOLF: all traffic fast for a while, points x2
--   from the front  FILE: all traffic crawls for a while, the jam grows (km)
--   from the side   it slides; if it shoves a car off the road: BUMP BONUS
TH.verkeer = {
    key = "verkeer", name = "flipper_verkeer", title = "SPITSUUR", subtitle = "flipperen in de file",
    colours = { backdrop = "16181C", table = "3A3D42", wall = "E8E8E8", sling = "F2C230", lit = "F2C230",
                unlit = "4A4A4A", target = "FF7A1A", bumper = "333333", bumper_top = "444444", flipper = "F2C230",
                title = "F2C230" },
    words = { lanes_all = "A12 VRIJ!", multiball = "INHAALSTROOK!", saved = "PECHHULP!" },
    lane_labels = { "A", "1", "2", "" },
    help = { "Raak een auto: van de weg!", "Rode auto van achter: groene golf", "Rode auto van voren: file!",
             "Rode auto opzij: duw hem tegen een ander",
             "Rode auto rijdt rondjes: elk rondje bonus",
             "Pick-up: laadt je bal naar de kuil = multibal", "Flitspaal links: snel = bonus", "Pylonen om: wegwerk klaar",
             "Busbaan (rechts erin): politie erachteraan", "Wegnummer bovenin rond: weg vrij!" },
}
do
    local T = TH.verkeer
    local pi, sin, cos, sqrt, abs, max, min, random = math.pi, math.sin, math.cos, math.sqrt, math.abs, math.max, math.min, math.random
    local RD, LW, LANES, TX                               -- the road, a lane's width, the lanes { x, dir }
    local CAR_COLS = { "D9DCE0", "2B2E33", "3C5A8C", "8A8F96", "F4F4F0", "2F5D3A", "C9A227", "5B6D7A", "6B4A8C", "B86A2C",
                       "1F6F8B", "A8B4C0" }                                 -- no red: red is the red car's
    local WAVE, JAM = 1.9, 0.12                           -- how fast the traffic goes in a green wave, a jam

    local function setup(P)
        if RD then return end
        local tb = P.table()
        RD, TX = tb.L.road, tb.TX
        LW = (RD.x1 - RD.x0) / (#RD.dirs + (RD.shoulder or 0))
        LANES = {}
        for i, d in ipairs(RD.dirs) do LANES[i] = { x = RD.x0 + LW * (i - 0.5), dir = d } end
    end
    local function pts(G, n) return n * (now() < (G.wave_until or 0) and 2 or 1) end

    -- ── cars ──
    local function new_car(i, y, flow)
        local truck = random() < 0.15
        local l = LANES[i]
        local c = { lane = i, x = l.x, y = y, dir = l.dir, a = l.dir > 0 and pi / 2 or -pi / 2,
                    len = truck and 124 or 78 + random(0, 8), wid = truck and 48 or 42, truck = truck,
                    col = truck and (random() < 0.6 and "ECECE6" or "3F6AA8") or CAR_COLS[random(#CAR_COLS)],
                    cab = truck and ({ "C8302A", "2B5CA8", "E8B020", "2F7A4A" })[random(4)] or nil,
                    v0 = truck and 70 + random() * 20 or 95 + random() * 70, state = "drive", cool = 0 }
        c.v = c.v0 * (flow or 1) * 0.9
        return c
    end
    local function new_red()
        return { red = true, x = RD.x0 + LW * 3, y = 600, a = -pi / 2, len = 84, wid = 46, tilt = 0, dir = -1, v = 0,
                 tx = nil, next_t = 0, rvx = 0, rvy = 0, cool = 0, bumped = {}, wait = 0 }
    end
    -- half sizes of a car's bounding box (it may be turned)
    local function ext(c)
        local ca, sa = abs(cos(c.a)), abs(sin(c.a))
        return ca * c.len / 2 + sa * c.wid / 2, sa * c.len / 2 + ca * c.wid / 2
    end
    local function overlap(a, ax, ay, b, bx, by, m)
        local ahx, ahy = ext(a)
        local bhx, bhy = ext(b)
        return abs(ax - bx) < ahx + bhx + m and abs(ay - by) < ahy + bhy + m
    end

    -- the room in front of a driving car: distance to the nearest thing in its path, and that thing's
    -- speed in the same direction
    local function gap_ahead(G, c)
        local best, lv = 1e9, 0
        local half = c.wid / 2 + 4
        local function consider(o, ov)
            if o == c or o.state == "tow" then return end
            local ohx, ohy = ext(o)
            if abs(o.x - c.x) < half + ohx and (o.y - c.y) * c.dir > 0 then
                local g = (o.y - c.y) * c.dir - c.len / 2 - ohy
                if g < best then best, lv = g, ov end
            end
        end
        for _, o in ipairs(G.cars) do
            if o.state == "drive" then
                if o.lane == c.lane then consider(o, o.v) end
            else consider(o, 0) end
        end
        if not G.red.hidden and G.red.y < RD.y1 + 10 and not G.red.park_until then consider(G.red, 0) end
        local k = G.truck
        if k and not k.hidden and k ~= c and k.y < RD.y1 + 10 then consider(k, k.path and 0 or k.v or 0) end
        return best, lv
    end
    local function drive(G, c, dt)
        local g, lv = gap_ahead(G, c)
        local want = c.v0 * G.flow
        local vt = min(want, max(0, (g - 16) * 1.8 + lv))
        if c.v < vt then c.v = min(vt, c.v + 120 * max(0.5, G.flow) * dt) else c.v = max(vt, c.v - 900 * dt) end
        c.brake = c.v < want * 0.75 or vt < c.v
        local step = c.v * dt
        if step > g - 6 then step = max(0, g - 6); c.v = step / dt end      -- never into the one ahead
        c.y = c.y + c.dir * step
    end

    -- off the road: a car spins and slides; a fast one takes others with it
    local function crash(G, c, jx, jy, w, quiet)       -- quiet: the red car nudging, not the ball
        if c.state == "drive" or c.state == "back" then
            c.vx, c.vy, c.w = cos(c.a) * c.v, sin(c.a) * c.v, 0
            if not quiet then G.crashed = G.crashed + 1 end
        end
        c.state, c.t = "crash", now()
        c.vx, c.vy, c.w = c.vx + jx, c.vy + jy, c.w + w
    end
    local recover, straighten, chase_tick, cop_land
    local function on_road(c) return c.x > RD.x0 + 10 and c.x < RD.x1 - 10 and c.y > RD.y0 and c.y < RD.y1 end
    local function slide(G, P, c, dt)
        local sp = sqrt(c.vx * c.vx + c.vy * c.vy)
        local ns = max(0, sp - (c.truck and 330 or 250) * dt)
        if sp > 0 then c.vx, c.vy = c.vx * ns / sp, c.vy * ns / sp end
        c.w = c.w * math.exp(-1.5 * dt)
        c.x, c.y, c.a = c.x + c.vx * dt, c.y + c.vy * dt, c.a + c.w * dt
        -- still on the road once it has slowed down: a twist and it drives on (no waiting)
        if ns < 110 and now() - c.t > 0.3 and on_road(c) then recover(G, c, now(), true) return end
        if (ns < 8 and abs(c.w) < 0.4) or now() - c.t > 2.5 then c.state, c.t = "wreck", now() return end
        if ns > 70 then
            for _, o in ipairs(G.cars) do
                if o.state == "drive" and overlap(c, c.x, c.y, o, o.x, o.y, -8) then
                    crash(G, o, c.vx * 0.6, c.vy * 0.6, (random() - 0.5) * 6)
                    c.vx, c.vy = c.vx * 0.55, c.vy * 0.55
                    G.chain, G.chain_t = (G.chain or 0) + 1, now() + 2
                    P.add(pts(G, 500 * min(G.chain, 4)))
                    P.msg(fmt("KETTINGBOTSING x%d!", G.chain + 1), 1.5)
                    P.sound("crash", 0.05)
                end
            end
        end
    end

    -- a car that came to rest: still on the road, it straightens out into the nearest lane and
    -- drives on (no jam behind it); off the road it is towed away
    recover = function(G, c, t, now_)
        if not now_ and t - c.t < 0.3 then return end
        if not on_road(c) then c.state, c.t = "tow", t return end
        local best, bd = 1, 1e9
        for i, l in ipairs(LANES) do
            if abs(l.x - c.x) < bd then best, bd = i, abs(l.x - c.x) end
        end
        local l = LANES[best]
        local a1 = l.dir > 0 and pi / 2 or -pi / 2
        local da = (a1 - c.a + pi) % (2 * pi) - pi                     -- the short way round
        c.state, c.t, c.lane, c.dir = "back", t, best, l.dir
        c.from_x, c.from_a, c.to_a = c.x, c.a, c.a + da
        c.v, c.brake, c.vx, c.vy, c.w = c.v0 * 0.25, false, 0, 0, 0
    end
    local BACK_S = 0.4
    straighten = function(c, t, dt)
        local k = min(1, (t - c.t) / BACK_S)
        c.v = min(c.v0 * 0.6, c.v + c.v0 * dt * 1.5)                 -- it drives off while it twists
        c.y = c.y + c.dir * c.v * dt
        local e = k * k * (3 - 2 * k)
        c.x = c.from_x + (LANES[c.lane].x - c.from_x) * e
        c.a = c.from_a + (c.to_a - c.from_a) * e
        if k >= 1 then c.state, c.a = "drive", c.dir > 0 and pi / 2 or -pi / 2 end
    end

    -- ── the red car ──
    local function red_free(G, r, x, y)
        if x < RD.x0 + 26 or x > RD.x1 - 26 or y < RD.y0 + 70 or y > RD.y1 - 70 then return false end
        for _, o in ipairs(G.cars) do
            if o.state ~= "tow" then
                if overlap(r, x, y, o, o.x, o.y, 8) then return false end
                -- and not where a car will be in a moment: it cuts in, but not under a bumper
                if o.state == "drive" and overlap(r, x, y, o, o.x, o.y + o.dir * o.v * 0.4, 4) then return false end
            end
        end
        local k = G.truck
        if k and not k.hidden and overlap(r, x, y, k, k.x, k.y, 8) then return false end
        return true
    end
    local function red_bumps(G, P, r, x, y)            -- shoved into others: they go off the road
        local hit = false
        for _, o in ipairs(G.cars) do
            if o.state ~= "tow" and overlap(r, x, y, o, o.x, o.y, -4) then
                hit = true
                crash(G, o, r.rvx * 1.4 + (o.x - x) * 2, r.rvy * 1.4 + (o.y - y) * 2, (random() - 0.5) * 9)
                if not r.bumped[o] then
                    r.bumped[o] = true
                    G.bump_t, G.bumps = now(), (G.bumps or 0) + 1
                    P.add(pts(G, 1500))
                    P.msg("BUMP BONUS!", 2)
                    P.sound("bonus", 0.2); P.sound("crash", 0.05)
                end
            end
        end
        return hit
    end
    -- its job: up the right carriageway, round, down the left one, round: a lap. It weaves along
    -- the lane lines, overtakes on either side, and shoves a car that's in its way.
    local function red_cands(d)                        -- the lines (and lanes) of carriageway d
        local c = {}
        for i = 1, #LANES do
            if LANES[i].dir == d then
                c[#c + 1] = LANES[i].x
                if LANES[i + 1] and LANES[i + 1].dir == d then        -- halfway two lanes: twice as likely
                    c[#c + 1] = RD.x0 + LW * i; c[#c + 1] = RD.x0 + LW * i
                end
            end
        end
        return c
    end
    local function red_blocker(G, r, x, look)           -- the car in its way, if any
        local y = r.y + r.dir * look
        for _, o in ipairs(G.cars) do
            if o.state ~= "tow" and overlap(r, x, y, o, o.x, o.y, 2) and (o.y - r.y) * r.dir > 0 then return o end
        end
        local k = G.truck
        if k and not k.hidden and overlap(r, x, y, k, k.x, k.y, 2) and (k.y - r.y) * r.dir > 0 then return k end
    end
    local function red_clear(G, r, x, look)
        if x < RD.x0 + 26 or x > RD.x1 - 26 then return false end
        for k = 14, look, 38 do if red_blocker(G, r, x, k) then return false end end
        return true
    end
    local function red_shove(G, P, r, o)
        if o.pickup or (o.shoved or 0) > now() then return end
        o.shoved = now() + 0.8
        local side = o.x >= r.x and 1 or -1
        crash(G, o, side * (140 + random() * 60), r.dir * 90, side * r.dir * (1 + random()), true)
        P.sound("honk", 0.4)
    end
    -- the way round at the top: up past the gantry, along the table's curved top (inside the wall),
    -- down onto the left carriageway. A list of points, driven at the car's speed.
    local ARC_X, ARC_Y, ARC_R = 320, 320, 255             -- the outline's arc (r 300) less half a car
    local function top_path(x1, y1, x2, y2)
        local function ang(x) return math.acos(max(-0.98, min(0.98, (x - ARC_X) / ARC_R))) end
        local p = { { x1, y1 } }
        local a1, a2 = ang(x1), ang(x2)
        local n = math.ceil((a2 - a1) / 0.07)
        for k = 0, n do
            local a = a1 + (a2 - a1) * k / n
            p[#p + 1] = { ARC_X + ARC_R * cos(a), ARC_Y - ARC_R * sin(a) }
        end
        p[#p + 1] = { x2, y2 }
        return p
    end
    local function follow(G, P, r, t, dt)                 -- along r.path; false when at its end
        local u = r.path
        local function at(s)
            local p = u.pts
            for k = 1, #p - 1 do
                local dx, dy = p[k + 1][1] - p[k][1], p[k + 1][2] - p[k][2]
                local l = sqrt(dx * dx + dy * dy)
                if s <= l or k == #p - 1 then
                    local f = l > 0 and min(1, s / l) or 1
                    return p[k][1] + dx * f, p[k][2] + dy * f, (math.atan2 or math.atan)(dy, dx), s > l
                end
                s = s - l
            end
        end
        local s1 = u.s + (r.speed or (r.pickup and 95 or 150)) * max(0.6, min(1.3, G.flow)) * dt
        local nx, ny, a, done = at(s1)
        local blocker, special
        for _, o in ipairs(G.cars) do
            if o.state ~= "tow" and overlap(r, nx, ny, o, o.x, o.y, -6) then blocker = o end
        end
        for _, o in ipairs({ G.red, G.truck, G.cop }) do   -- another special one just ahead: wait for it
            if o and o ~= r and not o.hidden and not o.hitched and overlap(r, nx, ny, o, o.x, o.y, -6)
               and (o.x - r.x) * cos(r.a) + (o.y - r.y) * sin(r.a) > 0 then special = o end
        end
        if special and not blocker then
            if u.wait < 1.5 then u.wait = u.wait + dt return true end   -- then it squeezes past
        elseif blocker then
            if u.wait < (r.pickup and 1.5 or 0.6) then u.wait = u.wait + dt return true end
            if not r.pickup then red_shove(G, P, r, blocker) end
        end
        u.s, r.x, r.y = s1, nx, ny
        if not (blocker or special) then u.wait = 0 end   -- (still in the way: it keeps squeezing past)
        local da = (a - r.a + pi) % (2 * pi) - pi                     -- turn smoothly onto the heading
        r.a = r.a + da * min(1, dt * 9)
        return not done
    end
    -- ── below the viaduct: the special vehicles (red car, pickup, police) drive on round the bottom:
    -- down the far left (outside the sling), under the guide rail, along the bottom edge under the
    -- flippers, up the far right, back into an up lane. They stay in sight all the way. Two parking
    -- bays in the dead corners under the guide rails: left = the red car's (and its jail), right =
    -- the pickup's and the police's. On the bottom strip under the drain a vehicle saves the ball.
    local LCOL, RCOL, BOT_Y, RESCUE_Y = 45, 555, 1055, 1000
    local BAYS
    local function bays()
        BAYS = BAYS or { l = { x = 112, y = 985 }, r = { x = 488, y = 985 } }
        return BAYS
    end
    local function arc(p, cx, cy, r, a1, a2, n)
        for k = 1, n do local a = a1 + (a2 - a1) * k / n; p[#p + 1] = { cx + r * cos(a), cy + r * sin(a) } end
    end
    local function route_main()
        local p = { { LCOL, RD.y1 + 50 }, { LCOL, 870 }, { LCOL, 1010 } }
        arc(p, LCOL + 45, 1010, 45, pi, pi / 2, 6)
        p[#p + 1] = { 420, BOT_Y }
        p[#p + 1] = { RCOL - 45, BOT_Y }
        arc(p, RCOL - 45, 1010, 45, pi / 2, 0, 6)
        p[#p + 1] = { RCOL, 890 }
        p[#p + 1] = { RCOL, RD.y1 + 30 }
        p[#p + 1] = { RCOL - 22, RD.y1 - 8 }
        p[#p + 1] = { LANES[#LANES].x, RD.y1 - 60 }
        return p
    end
    local function find(p, x, y)
        for i, q in ipairs(p) do if abs(q[1] - x) < 0.5 and abs(q[2] - y) < 0.5 then return i end end
    end
    local function join(...)
        local out = {}
        for _, l in ipairs({ ... }) do for _, q in ipairs(l) do out[#out + 1] = q end end
        return out
    end
    local function slice(p, i, j) local o = {}; for k = i, j or #p do o[#o + 1] = p[k] end; return o end
    local function path_len(p, i)                          -- along p up to its point i
        local l = 0
        for k = 1, i - 1 do l = l + sqrt((p[k + 1][1] - p[k][1]) ^ 2 + (p[k + 1][2] - p[k][2]) ^ 2) end
        return l
    end
    local function path_at(p, s)                           -- point, heading at s (before the start: straight back)
        for k = 1, #p - 1 do
            local dx, dy = p[k + 1][1] - p[k][1], p[k + 1][2] - p[k][2]
            local l = sqrt(dx * dx + dy * dy)
            if l > 0.01 and (s <= l or k == #p - 1) then
                local f = min(1, s / l)
                return p[k][1] + dx * f, p[k][2] + dy * f, (math.atan2 or math.atan)(dy, dx)
            end
            s = s - l
        end
        return p[#p][1], p[#p][2], 0
    end
    local function lead_in(v)                              -- from where it is to the left column
        local q = { { v.x, v.y } }
        if v.y < RD.y1 - 120 then q[#q + 1] = { LANES[1].x, RD.y1 - 40 }
        elseif abs(v.x - LCOL) > 20 then q[#q + 1] = { (v.x + LCOL) / 2, v.y + 45 } end
        return q
    end
    local function path_in(v, side)
        local m, b = route_main(), bays()[side]
        if side == "l" then
            return join(lead_in(v), slice(m, 1, find(m, LCOL, 870)), { { 70, 905 }, { 98, 932 }, { b.x, 958 }, { b.x, b.y } })
        end
        return join(lead_in(v), slice(m, 1, find(m, 420, BOT_Y)), { { 452, 1050 }, { 476, 1032 }, { b.x, 1008 }, { b.x, b.y } })
    end
    local function path_out(side)
        local m, b = route_main(), bays()[side]
        if side == "l" then
            return join({ { b.x, b.y }, { 116, 1015 }, { 140, 1045 }, { 172, BOT_Y } }, slice(m, find(m, 420, BOT_Y)))
        end
        return join({ { b.x, b.y }, { 492, 950 }, { 515, 918 }, { RCOL, 885 } }, slice(m, find(m, RCOL, 890) + 1))
    end
    local function route_start(G, v, side)                 -- side: park in that bay (if free), else round
        local b = side and bays()[side]
        if b and not b.by then
            b.by = v
            v.path = { pts = path_in(v, side), s = 0, wait = 0, kind = "in", bay = side }
        else v.path = { pts = join(lead_in(v), route_main()), s = 0, wait = 0, kind = "round" } end
    end
    local function parked(G, v, t)                         -- true while parked; time up: it pulls out
        if not v.park_until then return false end
        if t < v.park_until then return true end
        bays()[v.bay].by = nil
        v.path = { pts = path_out(v.bay), s = 0, wait = 0, kind = "out" }
        v.park_until, v.bay = nil, nil
        if v.jailed then v.jailed, v.no_lap = nil, true end
        return true
    end
    local function route_end(G, v, t)                      -- true: back on the road, going up
        local u = v.path
        v.path = nil
        if u.kind == "in" then
            v.bay, v.park_until = u.bay, t + (v.jailed and 8 or 5 + random() * 7)
            return false
        end
        v.dir, v.a = -1, -pi / 2
        return true
    end

    local function red_drive(G, P, dt)
        local r, t = G.red, now()
        if r.hitched then return end                      -- the police car drags it
        if parked(G, r, t) then return end
        if r.path or r.hidden then r.rvx, r.rvy = 0, 0 end  -- round the top, under the viaduct: on rails
        if r.rvx ~= 0 or r.rvy ~= 0 then                  -- shoved by the ball: a slide, then it drives on
            local sp = sqrt(r.rvx * r.rvx + r.rvy * r.rvy)
            local ns = max(0, sp - 480 * dt)
            local nx, ny = r.x + r.rvx * dt, r.y + r.rvy * dt
            if nx < RD.x0 + 26 or nx > RD.x1 - 26 then r.rvx, nx = -r.rvx * 0.4, r.x end
            if ny < RD.y0 + 70 or ny > RD.y1 - 70 then r.rvy, ny = -r.rvy * 0.4, r.y end
            if red_bumps(G, P, r, nx, ny) then ns = ns * 0.5 end
            r.x, r.y = nx, ny
            if sp > 0 then r.rvx, r.rvy = r.rvx * ns / sp, r.rvy * ns / sp end
            r.tilt = 0.25 * sin(t * 22) * min(1, ns / 250)
            r.a = (r.dir > 0 and pi / 2 or -pi / 2) + r.tilt
            if ns < 6 then r.rvx, r.rvy, r.next_t = 0, 0, t + 0.5 end
            return
        end
        if r.path then                                    -- round the top, round the bottom, a bay
            if follow(G, P, r, t, dt) then return end
            if r.path.kind then
                if not route_end(G, r, t) then return end
                r.tilt, r.tx, r.v = 0, r.x, 100
                if r.no_lap then r.no_lap = nil            -- out of jail: that round doesn't count
                else
                    G.laps = (G.laps or 0) + 1
                    local p = pts(G, 1000 + 250 * min(G.laps - 1, 6))
                    P.add(p)
                    P.msg(fmt("RONDJE %d!  +%d", G.laps, p), 2.5)
                    P.sound("bonus", 0.3)
                end
                return
            end
            r.path, r.dir, r.tilt, r.v, r.tx, r.a = nil, 1, 0, 80, r.x, pi / 2
        end
        local d = r.dir
        local function base() return d > 0 and pi / 2 or -pi / 2 end
        if d < 0 and r.y < RD.y0 + 60 then                -- at the top: round the curve
            local cands = red_cands(1)
            r.path = { pts = top_path(r.x, r.y, cands[random(#cands)], RD.y0 + 110), s = 0, wait = 0 }
            return
        end
        if d > 0 and r.y > RD.y1 - 40 then               -- at the viaduct: on round the bottom
            route_start(G, r, random() < 0.3 and "l" or nil)
            return
        end
        local below = d > 0 and r.y > RD.y1 - 90          -- heading for the viaduct: straight on
        -- where to drive: on a lane line of its own carriageway, now and then another one
        local cands = red_cands(d)
        if d > 0 and r.y > RD.y1 - 300 and LANES[1].dir > 0 then cands = { LANES[1].x } end   -- the outside lane: the bottom route
        local own = false
        for _, x in ipairs(cands) do if r.tx == x then own = true end end
        if t > r.next_t or not own then
            r.tx = cands[random(#cands)]
            r.next_t = t + 2 + random() * 2.5
        end
        -- something in front: overtake, left or right, wherever there's room
        if not red_clear(G, r, r.x, 90) then
            local best, bd = nil, 1e9
            for _, x in ipairs(cands) do
                if abs(x - r.x) > 4 and red_clear(G, r, x, 90) and abs(x - r.x) < bd then best, bd = x, abs(x - r.x) end
            end
            if best then r.tx, r.next_t = best, t + 1.5 + random() end
        end
        local dx = max(-170 * dt, min(170 * dt, r.tx - r.x))
        local vx = 0
        if below then dx = 0 end
        if abs(dx) > 0.01 then
            if red_free(G, r, r.x + dx, r.y) or r.wait > 0.6 then r.x, vx = r.x + dx, dx / dt
            else r.next_t = min(r.next_t, t + 0.3) end
        end
        -- forwards, faster than the traffic; stuck behind someone a moment: shove him out of the way
        local want = 150 * max(0.6, min(1.3, G.flow))
        local blocker = red_blocker(G, r, r.x, 14)
        if blocker then
            r.v, r.wait = 0, r.wait + dt
            if r.wait > 0.6 then red_shove(G, P, r, blocker) end
        else
            r.wait = 0
            r.v = min(want, r.v + 260 * dt)
            r.y = r.y + d * r.v * dt
        end
        r.tilt = r.tilt + (max(-0.3, min(0.3, vx * 0.0021 * -d)) - r.tilt) * min(1, dt * 7)
        r.a = base() + r.tilt
    end

    -- ── the pickup and the pothole ──
    -- A big pickup drives the red car's round (top curve, under the viaduct), but behaves: lane
    -- centres, keeps its distance, waits. Hit it empty: it loads the ball (a new one is launched)
    -- and takes it to the pothole on the left carriageway. Hit it empty again while the pothole
    -- holds a ball: it loads this one and the pothole lets go of its own. A loaded pickup only gets
    -- bumped. Multiball without a limit. No ball loose on the table: the stored one comes back.
    local HOLE_LANE, HOLE_Y = 2, 470
    local function new_truck()
        return { pickup = true, lane = 5, x = LANES[5].x, y = 660, a = -pi / 2, len = 124, wid = 54, dir = -1,
                 v = 0, v0 = 92, state = "drive", cool = 0, rvx = 0, rvy = 0 }
    end
    local function release_hole(G, P)
        local b = G.hole.ball
        if not b then return end
        G.hole.ball = nil
        b.held, b.hidden, b.eject_t = nil, nil, now() + 0.8
        b.vx, b.vy = (random() - 0.5) * 500, 260
        P.sound("bonus", 0.2)
    end
    local function truck_load(G, P, b)
        local k = G.truck
        b.held, b.vx, b.vy = math.huge, 0, 0
        k.load = b
        P.add(pts(G, 1000))
        P.multiball()
        if G.hole.ball then
            release_hole(G, P)
            P.msg("KUIL LEEG: MULTIBAL!", 2.5)
        else P.msg("OPGELADEN!", 2) end
        P.sound("boost", 0.3)
    end
    local function lane_free(G, k, x)                      -- room to change into a lane at x
        for _, o in ipairs(G.cars) do
            if o.state ~= "tow" and overlap(k, x, k.y, o, o.x, o.y, 14) then return false end
            if o.state == "drive" and overlap(k, x, k.y, o, o.x, o.y + o.dir * o.v * 0.6, 8) then return false end
        end
        return G.red.hidden or not overlap(k, x, k.y, G.red, G.red.x, G.red.y, 14)
    end
    local function truck_drive(G, P, dt)
        local k, t = G.truck, now()
        if k.check_until then                              -- the police: papers, please
            if t < k.check_until then return end
            k.check_until = nil
        end
        if parked(G, k, t) then return end
        if k.rvx ~= 0 or k.rvy ~= 0 then                   -- bumped by the ball: a short shove
            local sp = sqrt(k.rvx * k.rvx + k.rvy * k.rvy)
            local ns = max(0, sp - 600 * dt)
            local nx, ny = k.x + k.rvx * dt, k.y + k.rvy * dt
            if nx > RD.x0 + 30 and nx < RD.x1 - 30 then k.x = nx end
            if ny > RD.y0 + 70 and ny < RD.y1 - 70 then k.y = ny end
            if sp > 0 then k.rvx, k.rvy = k.rvx * ns / sp, k.rvy * ns / sp end
            if ns < 6 then k.rvx, k.rvy = 0, 0 end
            return
        end
        if k.path then
            if follow(G, P, k, t, dt) then return end
            if k.path.kind then                            -- round the bottom, a bay
                if route_end(G, k, t) then k.lane, k.v = #LANES, 40 end
                return
            end
            local best, bd = 1, 1e9
            for i, l in ipairs(LANES) do if l.dir > 0 and abs(l.x - k.x) < bd then best, bd = i, abs(l.x - k.x) end end
            k.path, k.dir, k.lane, k.v, k.a = nil, 1, best, 40, pi / 2
        end
        if k.hidden then
            if t < k.hidden then return end
            local ups = {}
            for i, l in ipairs(LANES) do if l.dir < 0 then ups[#ups + 1] = i end end
            for _ = 1, 6 do                                    -- a lane with room at the viaduct
                local i = ups[random(#ups)]
                local y = RD.y1 + k.len / 2 + 6
                local ok = true
                for _, o in ipairs(G.cars) do
                    if o.lane == i and o.state ~= "tow" and abs(o.y - y) < (o.len + k.len) / 2 + 30 then ok = false end
                end
                if ok then
                    k.hidden, k.lane, k.dir, k.x, k.y, k.a, k.v = nil, i, -1, LANES[i].x, y, -pi / 2, 50
                    break
                end
            end
            if k.hidden then k.hidden = t + 0.3 end
            return
        end
        if k.dir < 0 and k.y < RD.y0 + 60 then             -- the top: round the curve
            local downs = {}
            for i, l in ipairs(LANES) do if l.dir > 0 then downs[#downs + 1] = l.x end end
            local x2 = k.load and LANES[HOLE_LANE].x or downs[random(#downs)]
            k.path = { pts = top_path(k.x, k.y, x2, RD.y0 + 110), s = 0, wait = 0 }
            return
        end
        if k.dir > 0 and k.y > RD.y1 - 40 then             -- at the viaduct: round the bottom (empty: maybe a stop)
            route_start(G, k, (not k.load and random() < 0.35) and "r" or nil)
            return
        end
        -- loaded, on the way down: into the pothole's lane when there's room
        if k.load and k.dir > 0 and k.lane ~= HOLE_LANE and k.y < HOLE_Y - 90 and abs(k.x - LANES[k.lane].x) < 1
           and lane_free(G, k, LANES[HOLE_LANE].x) then
            k.lane = HOLE_LANE
        end
        local lx = LANES[k.lane].x
        k.x = k.x + max(-70 * dt, min(70 * dt, lx - k.x))
        drive(G, k, dt)                                    -- like all traffic: keeps its distance
        local steer = (lx - k.x) * -k.dir * 0.004
        k.a = (k.dir > 0 and pi / 2 or -pi / 2) + max(-0.25, min(0.25, steer))
    end
    local function truck_tick(G, P)
        local k, H, t = G.truck, G.hole, now()
        if k.load then
            local b = k.load
            b.x, b.y = k.x - cos(k.a) * k.len * 0.24, k.y - sin(k.a) * k.len * 0.24
            b.vx, b.vy = 0, 0
            b.hidden = k.hidden or (b.y > RD.y1 - 15 and b.y < RD.y1 + 25)   -- (under the viaduct)
            if not H.ball and k.dir > 0 and not k.path and abs(k.x - H.x) < 16 and abs(b.y - H.y) < 12 then
                k.load, H.ball = nil, b                    -- into the pothole
                b.x, b.y, b.hidden = H.x, H.y, nil
                H.t = t
                P.add(pts(G, 500))
                P.msg("IN DE KUIL!", 1.8)
                P.sound("crash", 0.1)
            end
        end
        local loose = 0
        for _, b in ipairs(G.balls) do if not b.held then loose = loose + 1 end end
        if loose == 0 and #G.balls > 0 then                -- nothing in play: a stored ball comes back
            if H.ball then release_hole(G, P); P.msg("UIT DE KUIL!", 1.5)
            elseif k.load and not k.hidden and not k.path and k.y > RD.y0 + 40 and k.y < RD.y1 - 40 then
                local b = k.load
                k.load = nil
                b.held, b.hidden, b.eject_t = nil, nil, t + 0.8
                b.vx, b.vy = (random() - 0.5) * 300, 200
                P.msg("LAADKLEP OPEN!", 1.5)
            end
        end
    end

    -- the road-name lanes at the top: four, a road's name centred in them (a shorter name leaves the
    -- outer lanes empty: not drawn, already done). All of it rolled over: the road is clear, and
    -- another one comes up.
    local ROADS = { "A12", "N234", "A4", "A1", "A2", "A10", "A13", "A15", "A20", "A27", "A28", "A50", "A58",
                    "A67", "A73", "N11", "N44", "N201", "N205", "N302", "N381" }
    local function roll(G, P, road)
        if not road then
            repeat road = ROADS[random(#ROADS)] until road ~= G.road
        end
        G.road = road
        T.words.lanes_all = road .. " VRIJ!"
        local n = #road
        local first = math.floor((4 - n) / 2) + 1
        for i = 1, 4 do
            local s = P.el("top" .. i)
            local ch = (i >= first and i < first + n) and road:sub(i - first + 1, i - first + 1) or ""
            s.label, s.blank = ch, ch == "" or nil
            G.lit[s.id] = nil
        end
    end

    -- ── the game ──
    -- ── the bus lane (the ramp): a ball on it is driving where it mustn't. It slows down, and a
    -- police car comes up the ramp behind it and chases it all the way; off the end, it's got away.
    local CHASE_V, CHASE_MIN = 430, 380                 -- the ball's ride on the bus lane (normally 650+)
    local function ramp_at(r, s)                         -- point and heading at distance s along a ramp
        s = max(0, min(r.total, s))
        local prev = 0
        for i, l in ipairs(r.len) do
            if s <= l or i == #r.len then
                local a, b = r.path[i], r.path[i + 1]
                local f = l > prev and (s - prev) / (l - prev) or 1
                return a[1] + (b[1] - a[1]) * f, a[2] + (b[2] - a[2]) * f, (math.atan2 or math.atan)(b[2] - a[2], b[1] - a[1])
            end
            prev = l
        end
    end
    local function chase_start(G, P, b, r)
        b.rv, b.rv_min = CHASE_V, CHASE_MIN
        G.chases = G.chases or {}
        G.chases[#G.chases + 1] = { b = b, r = r, s = -110, len = 62, wid = 32, x = r.path[1][1], y = r.path[1][2], a = 0 }
        P.msg("POLITIE!", 2)
        P.sound("honk", 0.3)
    end
    chase_tick = function(G, P, dt)
        if not G.chases then return end
        local keep = {}
        for _, ch in ipairs(G.chases) do
            local b, r = ch.b, ch.r
            if b.ramp == r then                         -- on its tail, but never quite there
                ch.s = min(b.rs - 195, ch.s + b.rv * 1.25 * dt)
            else ch.s = ch.s + 700 * dt end             -- it got away: the police car goes off the end
            ch.x, ch.y, ch.a = ramp_at(r, ch.s)
            if ch.s < r.total then keep[#keep + 1] = ch
            elseif not G.cop then cop_land(G, P, ch.x, ch.y, ch.a) end
        end
        G.chases = keep
    end

    -- ── the police car off the ramp: it hunts the red car or the pickup (the nearest in sight),
    -- shoving traffic aside. The red car caught: hitched and dragged off under the viaduct, to jail
    -- (back after a while, no lap). The pickup caught: a check, then it may go on, honking.
    local COP_V, COP_TURN, COP_GIVE_UP = 215, 3.2, 25
    cop_land = function(G, P, x, y, a)
        G.cop = { police = true, x = x, y = y, a = a, len = 80, wid = 42, state = "hunt", t = now(),
                  cool = 0, vx = 0, vy = 0 }
    end
    local function cop_steer(c, tx, ty, v, dt)
        local want = (math.atan2 or math.atan)(ty - c.y, tx - c.x)
        local da = (want - c.a + pi) % (2 * pi) - pi
        c.a = c.a + max(-COP_TURN * dt, min(COP_TURN * dt, da))
        local nx, ny = c.x + cos(c.a) * v * dt, c.y + sin(c.a) * v * dt
        c.vx, c.vy = (nx - c.x) / dt, (ny - c.y) / dt
        c.x, c.y = nx, ny
        if c.on_road then c.x = max(RD.x0 + 24, min(RD.x1 - 24, c.x))
        elseif c.x > RD.x0 + 30 and c.y > RD.y0 and c.y < RD.y1 then c.on_road = true end
    end
    local function in_sight(o)
        return not o.hidden and not o.path and not o.jailed and not o.park_until and not o.hitched
            and o.y > RD.y0 + 40 and o.y < RD.y1 - 40
    end
    local function cop_tick(G, P, dt)
        local c = G.cop
        if not c then return end
        local t, r, k = now(), G.red, G.truck
        if c.state == "hunt" then
            local target, bd = nil, 1e9
            for _, o in ipairs({ r, k }) do
                if in_sight(o) and (not c.want or c.want == o) then
                    local d = (o.x - c.x) ^ 2 + (o.y - c.y) ^ 2
                    if d < bd then target, bd = o, d end
                end
            end
            if target then cop_steer(c, target.x, target.y, COP_V, dt)
            else cop_steer(c, (RD.x0 + RD.x1) / 2, (RD.y0 + RD.y1) / 2, 110, dt) end
            for _, o in ipairs(G.cars) do                   -- traffic in the way: off to the side
                if o.state == "drive" and (o.shoved or 0) < t and overlap(c, c.x, c.y, o, o.x, o.y, -4) then
                    o.shoved = t + 0.8
                    local side = o.x >= c.x and 1 or -1
                    crash(G, o, side * (150 + random() * 60), sin(c.a) * 90, side * (1 + random()), true)
                end
            end
            if target and overlap(c, c.x, c.y, target, target.x, target.y, 4) then
                if target == r then                        -- hitched on, off to the jail (the left bay)
                    r.jailed, r.hitched, r.rvx, r.rvy, r.path, r.tilt = true, true, 0, 0, nil, 0
                    G.jailed = (G.jailed or 0) + 1
                    bays().l.by = r
                    local J = path_in(c, "l")
                    c.state, c.speed, c.dir = "tow", 140, 1
                    c.path = { pts = J, s = 0, wait = 0, kind = "tow" }
                    c.sA = path_len(J, find(J, LCOL, 870))
                    P.sound("jam", 0.4)
                else                                       -- the pickup: papers, please
                    c.state, c.t = "check", t
                    k.check_until, k.rvx, k.rvy = t + 2.2, 0, 0
                end
            elseif t - c.t > COP_GIVE_UP then c.state = "go" end
        elseif c.state == "tow" then
            local going = follow(G, P, c, t, dt)
            local s = c.path.s - (c.len / 2 + r.len / 2 + 6)
            if going and c.path.s < c.sA then
                local x, y, a = path_at(c.path.pts, s)
                local f = min(1, dt * 8)
                r.x, r.y = r.x + (x - r.x) * f, r.y + (y - r.y) * f
                r.a = r.a + ((a - r.a + pi) % (2 * pi) - pi) * f
            else                                           -- the jail's turn-off: in it goes, the police drive on
                r.hitched = nil
                r.path = { pts = c.path.pts, s = max(0, s), wait = 0, kind = "in", bay = "l" }
                local m = route_main()
                c.path = { pts = join({ { c.x, c.y } }, slice(m, find(m, LCOL, 870) + 1)), s = 0, wait = 0, kind = "round" }
                c.state, c.speed = "route", 190
            end
        elseif c.state == "check" then
            if t - c.t > 2.2 then                          -- all in order: the pickup honks and goes on
                c.state = "go"
                P.sound("honk", 0); P.sound("honk", 0)
            end
        elseif c.state == "go" then                        -- round the bottom, maybe a stop in the right bay
            route_start(G, c, random() < 0.5 and "r" or nil)
            c.state, c.speed, c.dir = "route", 190, 1
        elseif c.state == "route" then
            if parked(G, c, t) then return end
            if c.path and follow(G, P, c, t, dt) then return end
            if c.path and route_end(G, c, t) then c.state, c.lane, c.v0, c.v = "up", #LANES, 200, 120 end
        else                                               -- up the road and away under the gantry
            c.x = c.x + (LANES[c.lane].x - c.x) * min(1, dt * 4)
            drive(G, c, dt)
            c.a = -pi / 2
            if c.y < RD.y0 - c.len then G.cop = nil end
        end
    end

    function T.reset(G, P)
        setup(P)
        G.chases, G.fines, G.cop, G.jailed, G.rescue_fx, BAYS = {}, 0, nil, 0, nil, nil
        roll(G, P, "A12")
        G.km, G.flash_t, G.crashed, G.chain, G.bumps, G.laps = 0, 0, 0, 0, 0, 0
        G.flow, G.wave_until, G.jam_until, G.bump_t = 1, 0, 0, -10
        G.cars, G.spawn = {}, {}
        G.red = new_red()
        G.truck = new_truck()
        G.hole = { x = LANES[HOLE_LANE].x, y = HOLE_Y }
        for i in ipairs(LANES) do                         -- a busy road from the start
            G.spawn[i] = random() * 2
            local y = RD.y0 + 30 + random() * 80
            while y < RD.y1 - 30 do
                local c = new_car(i, y)
                if not overlap(G.red, G.red.x, G.red.y, c, c.x, c.y, 30)
                   and not overlap(G.truck, G.truck.x, G.truck.y, c, c.x, c.y, 30) then G.cars[#G.cars + 1] = c end
                y = y + c.len + 230 + random() * 320
            end
        end
    end
    function T.tick(G, P, dt)
        if not G.cars then T.reset(G, P) end
        local t = now()
        local target = t < G.jam_until and JAM or t < G.wave_until and WAVE or 1
        G.flow = G.flow + (target - G.flow) * min(1, dt * (target < G.flow and 2.5 or 1.2))
        -- new cars come in under the gantry and the viaduct
        local n = 0
        for _, c in ipairs(G.cars) do if c.state ~= "tow" then n = n + 1 end end
        for i, l in ipairs(LANES) do
            G.spawn[i] = G.spawn[i] - dt * max(0.3, G.flow)
            if G.spawn[i] <= 0 and n < 11 then
                local c = new_car(i, 0, G.flow)
                c.y = l.dir > 0 and RD.y0 - c.len / 2 - 4 or RD.y1 + c.len / 2 + 4
                local free = true
                for _, o in ipairs(G.cars) do
                    if o.lane == i and o.state == "drive" and abs(o.y - c.y) < (o.len + c.len) / 2 + 30 then free = false end
                end
                local k = G.truck
                if k.path and not k.path.kind and l.dir > 0 then free = false end   -- the pickup is coming down there
                for _, v in ipairs({ G.red, G.cop }) do
                    if v and abs(v.x - c.x) < LW * 0.8 and abs(v.y - c.y) < (v.len + c.len) / 2 + 40 then free = false end
                end
                if not k.hidden and abs(k.x - c.x) < LW * 0.8 and abs(k.y - c.y) < (k.len + c.len) / 2 + 30 then free = false end
                if free and not c.truck and random() < 0.1 then
                    local cops = false
                    for _, o in ipairs(G.cars) do if o.police and o.state ~= "tow" then cops = true end end
                    if not cops then c.police, c.col, c.v0 = true, "F4F4F0", 120 + random() * 25 end
                end
                if free then
                    G.cars[#G.cars + 1] = c; n = n + 1
                    G.spawn[i] = 1.8 + random() * 4.8
                else G.spawn[i] = 0.3 end
            end
        end
        for _, c in ipairs(G.cars) do
            if c.state == "drive" then drive(G, c, dt)
            elseif c.state == "crash" then slide(G, P, c, dt)
            elseif c.state == "wreck" then recover(G, c, t)
            elseif c.state == "back" then straighten(c, t, dt) end
        end
        if G.test_release and t > G.test_release then    -- (the rescue test: the red car drives on)
            G.test_release, G.red.hitched = nil, nil
            route_start(G, G.red, nil)
        end
        red_drive(G, P, dt)
        -- the red car touching a police car: fined (once per police car; it puts its lights on)
        local r = G.red
        if not r.hidden then
            for _, c in ipairs(G.cars) do
                if c.police and not c.fined and c.state ~= "tow" and overlap(r, r.x, r.y, c, c.x, c.y, 2) then
                    c.fined = t
                    local f = min(G.score or 0, 1000)
                    P.add(-f)
                    G.fines = (G.fines or 0) + 1
                    P.msg(f > 0 and fmt("BEKEURING!  -%d", f) or "BEKEURING!", 2.5)
                    P.sound("jam", 0.4)
                end
            end
        end
        chase_tick(G, P, dt)
        cop_tick(G, P, dt)
        truck_drive(G, P, dt)
        truck_tick(G, P)
        local keep = {}
        for _, c in ipairs(G.cars) do
            local gone
            if c.state == "drive" then gone = (c.dir > 0 and c.y - c.len / 2 > RD.y1 + 4) or (c.dir < 0 and c.y + c.len / 2 < RD.y0 - 4)
            elseif c.state == "tow" then gone = t - c.t > 0.8
            else gone = c.x < -160 or c.x > 800 or c.y < -160 or c.y > 1240 end
            if not gone then keep[#keep + 1] = c end
        end
        G.cars = keep
        if G.chain > 0 and t > (G.chain_t or 0) then G.chain = 0 end
    end

    -- the ball against a car: a box turned by the car's heading
    local function hit_car(P, b, c)
        local ca, sa = cos(c.a), sin(c.a)
        local dx, dy = b.x - c.x, b.y - c.y
        local u, v = dx * ca + dy * sa, -dx * sa + dy * ca
        local hl, hw, R = c.len / 2, c.wid / 2, P.R
        if abs(u) > hl + R or abs(v) > hw + R then return false end
        local cu, cv = max(-hl, min(hl, u)), max(-hw, min(hw, v))
        local eu, ev = u - cu, v - cv
        local d2 = eu * eu + ev * ev
        local lu, lv, pen
        if d2 > 1e-9 then
            if d2 >= R * R then return false end
            local d = sqrt(d2)
            lu, lv, pen = eu / d, ev / d, R - d
        elseif hl - abs(u) < hw - abs(v) then lu, lv, pen = (u < 0 and -1 or 1), 0, hl - abs(u) + R
        else lu, lv, pen = 0, (v < 0 and -1 or 1), hw - abs(v) + R end
        local nx, ny = lu * ca - lv * sa, lu * sa + lv * ca
        local cvx, cvy
        if c.red then cvx, cvy = c.rvx, c.rvy
        elseif c.state == "drive" then cvx, cvy = ca * c.v, sa * c.v
        else cvx, cvy = c.vx, c.vy end
        local hit, sp = P.respond(b, nx, ny, pen, 0.45, cvx, cvy, c.red and 260 or 190)
        return hit, sp, nx, ny, lu, cu * ca - cv * sa, cu * sa + cv * ca
    end
    function T.collide(G, P, b)
        if not G.cars then return end
        local t = now()
        for _, v in ipairs({ G.red, G.truck, G.cop }) do       -- below the viaduct: a plain bounce,
            if v and v.y > RD.y1 + 10 and not v.park_until then   -- under the drain: saved, a hard kick up
                local hit = hit_car(P, b, v)
                if hit then
                    if v.y > RESCUE_Y and t > (v.rescue_t or 0) then
                        v.rescue_t = t + 0.4
                        b.vx, b.vy = (300 - b.x) * 1.5 + (random() - 0.5) * 240, -(1350 + random() * 250)
                        G.rescues = (G.rescues or 0) + 1
                        P.add(pts(G, 250))
                        P.sound("boost", 0.2)
                        G.rescue_fx = { x = b.x, y = b.y, t = t }
                    end
                    return
                end
            end
        end
        for _, c in ipairs(G.cars) do
            if c.state ~= "tow" then
                local hit, sp, nx, ny, _, rx, ry = hit_car(P, b, c)
                if hit and t > c.cool then
                    c.cool = t + 0.25
                    local k = (sp * 0.5 + 150) * (c.truck and 0.45 or 1)
                    local jx, jy = -nx * k, -ny * k
                    local first = c.state == "drive" or c.state == "back"
                    crash(G, c, jx, jy, (rx * jy - ry * jx) / (c.len * 5) + (random() - 0.5) * 2.5)
                    if first then
                        P.add(pts(G, 300))
                        P.sound("crash", 0.08)
                        if G.crashed % 5 == 0 then P.msg(fmt("%d AUTO'S VAN DE WEG!", G.crashed), 1.5) end
                    else P.add(pts(G, 50)) end
                end
            end
        end
        local k = G.truck
        if not k.hidden and k.y < RD.y1 then
            local hit, sp, nx, ny = hit_car(P, b, k)
            if hit and t > k.cool then
                k.cool = t + 0.4
                if not k.load then truck_load(G, P, b)    -- in the back it goes; a new ball
                else                                      -- full: it only gets bumped
                    local kk = min(220, sp * 0.25 + 60)
                    k.rvx, k.rvy = -nx * kk, -ny * kk * 0.5
                    P.add(pts(G, 50))
                end
                return
            end
        end
        local c = G.cop                                   -- the police car: the ball bounces off it
        if c and c.state ~= "tow" and c.y <= RD.y1 + 10 then
            local hit = hit_car(P, b, c)
            if hit and t > c.cool then c.cool = t + 0.3; P.add(pts(G, 100)); P.sound("honk", 0.5) end
        end
        local r = G.red
        if r.hidden or r.y > RD.y1 or r.jailed or r.hitched then return end     -- under the viaduct, or hitched
        local hit, sp, nx, ny, lu = hit_car(P, b, r)
        if hit and t > r.cool then
            r.cool = t + 0.5
            r.bumped = {}
            P.add(pts(G, 500))
            if lu < -0.6 then                             -- from behind: a green wave
                G.wave_until, G.jam_until, G.fx_t = t + 8, 0, t
                r.rvx, r.rvy = -nx * 70, -ny * 70
                P.msg("GROENE GOLF!", 2); P.sound("boost", 0.5)
            elseif lu > 0.6 then                          -- head-on: everything stops
                G.jam_until, G.wave_until, G.fx_t = t + 8, 0, t
                G.km = G.km + 2 + random(0, 3)
                r.rvx, r.rvy = -nx * 70, -ny * 70
                P.msg(fmt("FILE: %d KM", G.km), 2); P.sound("jam", 0.5)
            else                                          -- from the side: it slides away
                local k = sp * 0.35 + 170
                r.rvx, r.rvy = -nx * k, -ny * k * 0.4
                P.msg("TOET TOET!", 1); P.sound("honk", 0.3)
            end
        end
    end

    -- script-message pinball-test wave|jam|bump, or keys g / j / x: the effects on demand (testing, showing)
    T.test_keys = { g = "wave", j = "jam", x = "bump", p = "pickup", c = "cop", r = "ramp", k = "patrol", a = "arrest", v = "park", d = "rescue" }   -- not b: b = both buttons
    function T.test(G, P, what)
        local t, r = now(), G.red
        if what == "wave" then G.wave_until, G.jam_until = t + 8, 0; P.msg("GROENE GOLF!", 2); P.sound("boost", 0.5)
        elseif what == "jam" then G.jam_until, G.wave_until = t + 8, 0; G.km = G.km + 3; P.msg(fmt("FILE: %d KM", G.km), 2); P.sound("jam", 0.5)
        elseif what == "pickup" then                      -- as if the ball hit the empty pickup
            if not G.truck.load then
                for _, b in ipairs(G.balls) do if not b.held and not b.lane then truck_load(G, P, b) break end end
            end
        elseif what == "cop" then                         -- a police car just in front of the red car
            if not r.hidden and not r.path then
                local best, bd = 1, 1e9
                for i, l in ipairs(LANES) do if l.dir == r.dir and abs(l.x - r.x) < bd then best, bd = i, abs(l.x - r.x) end end
                local c = new_car(best, r.y + r.dir * 150, G.flow)
                c.truck, c.len, c.wid, c.police, c.col, c.v0, c.v = false, 80, 42, true, "F4F4F0", 40, 40
                G.cars[#G.cars + 1] = c
            end
        elseif what == "patrol" or what == "arrest" then  -- the police car off the ramp's end, now
            local rp = P.el("busbaan")                    -- (arrest: it only wants the red car)
            if rp and not G.cop then
                local x, y, a = ramp_at(rp, rp.total)
                cop_land(G, P, x, y, a)
                if what == "arrest" then G.cop.want = G.red end
            end
        elseif what == "rescue" then                      -- the red car under the drain, a ball dropped on it
            r.hitched, r.path, r.park_until, r.rvx, r.rvy = true, nil, nil, 0, 0
            r.x, r.y, r.a = 300, 1055, 0
            G.test_release = t + 2.5
            for _, b in ipairs(G.balls) do
                if not b.held and not b.ramp then b.lane, b.launch_t, b.x, b.y, b.vx, b.vy = nil, nil, 300, 930, 0, 500 break end
            end
        elseif what == "park" then                        -- red car and pickup into their bays, now
            if not r.path and not r.park_until and not r.hitched then route_start(G, r, "l") end
            local k = G.truck
            if not k.path and not k.park_until and not k.load then route_start(G, k, "r") end
        elseif what == "ramp" then                        -- a loose ball onto the bus lane, as if shot up it
            local rp = P.el("busbaan")
            for _, b in ipairs(G.balls) do
                if rp and not b.held and not b.ramp then
                    b.lane, b.launch_t = nil, nil
                    b.ramp, b.rs, b.rv = rp, 0, 900
                    T.on.busbaan(G, P, rp)
                    break
                end
            end
        elseif what == "bump" then r.bumped = {}; r.rvx, r.rvy = (r.x < 300 and 1 or -1) * 420, 0; P.sound("honk", 0.3) end
    end

    T.on = {
        cone_all = function(G, P) P.msg("WEGWERK KLAAR!", 2) end,
        top_all = function(G, P) roll(G, P) end,          -- the road's clear: the next one
        flitspaal = function(G, P, z, b)        -- the speed camera on the left orbit: pays for speed
            if now() < (G.flash_t or 0) + 1.5 then return end
            local v = sqrt(b.vx * b.vx + b.vy * b.vy)
            if v > 900 then
                G.flash_t = now()
                P.add(v)
                P.msg(fmt("GEFLITST! %d km/u", math.floor(v / 10)), 2)
            end
        end,
        busbaan = function(G, P, r)                     -- the ball that's just gone onto it
            for _, b in ipairs(G.balls) do if b.ramp == r and b.rs == 0 then chase_start(G, P, b, r) end end
        end,
        busbaan_done = function(G, P) P.add(1000); G.km = max(0, (G.km or 0) - 2); P.msg("ONTSNAPT!", 2) end,
    }
    T.on.ramp_done = function(G, P, r) if r.id == "busbaan" then T.on.busbaan_done(G, P) end end

    -- ── drawing ──
    local function bgr(c) return c:sub(5, 6) .. c:sub(3, 4) .. c:sub(1, 2) end
    local function shade(c, f)                            -- lighter (f > 1) or darker (f < 1)
        local r, g, b = tonumber(c:sub(1, 2), 16), tonumber(c:sub(3, 4), 16), tonumber(c:sub(5, 6), 16)
        local function m(v) return min(255, math.floor(f > 1 and v + (255 - v) * (f - 1) or v * f)) end
        return fmt("%02X%02X%02X", m(r), m(g), m(b))
    end
    -- a polygon in a car's own frame (u forward, v to its right) -> an ASS path in table px
    local function poly(c, p, ox, oy)
        local ca, sa = cos(c.a), sin(c.a)
        local x0, y0 = c.x + (ox or 0), c.y + (oy or 0)
        local s = {}
        for i = 1, #p, 2 do s[#s + 1] = fmt("%d %d", x0 + p[i] * ca - p[i + 1] * sa, y0 + p[i] * sa + p[i + 1] * ca) end
        return "m " .. s[1] .. " l " .. table.concat(s, " ", 2) .. " "
    end
    local function box(c, u0, u1, v0, v1) return poly(c, { u0, v0, u1, v0, u1, v1, u0, v1 }) end
    -- one car into the colour buckets (each colour = one ASS event for all cars)
    -- a Dutch police car: white, blue and orange side bands, a light bar (flashing when it's after
    -- someone). sh: shadow offset (higher up on the ramp: further)
    local function police_paths(add, c, flashing, sh)
        local l, w = c.len / 2, c.wid / 2
        local body = { l - 9, -w, l, -w + 9, l, w - 9, l - 9, w, -l + 6, w, -l, w - 6, -l, -w + 6, -l + 6, -w }
        add("000000", poly(c, body, sh or 5, (sh or 5) + 2), 150)
        add("F4F4F0", poly(c, body))
        add("1F4FA8", box(c, -l + 4, l - 10, -w, -w + w * 0.3) .. box(c, -l + 4, l - 10, w - w * 0.3, w))   -- blue bands
        add("F08A1C", box(c, -l + 4, l - 10, -w + w * 0.3, -w + w * 0.42) .. box(c, -l + 4, l - 10, w - w * 0.42, w - w * 0.3))
        add("26303A", poly(c, { l * 0.22, -w + 5, l * 0.52, -w + 8, l * 0.52, w - 8, l * 0.22, w - 5 })
            .. box(c, -l * 0.66, -l * 0.46, -w + 7, w - 7))
        local on = math.floor(now() * 7) % 2 == 0
        local lit, dim = "3C8CFF", "1A2C55"
        add(flashing and (on and lit or dim) or "4A5A80", box(c, -l * 0.1, l * 0.06, -w + 5, -1))
        add(flashing and (on and dim or lit) or "4A5A80", box(c, -l * 0.1, l * 0.06, 1, w - 5))
        if flashing and on then add("3C8CFF", poly(c, { 0, -w - 10, 12, -w - 2, 0, -w + 4, -12, -w - 2 }), 140) end
        add("FFF2B0", box(c, l - 4, l, -w + 3, -w + 9) .. box(c, l - 4, l, w - 9, w - 3))
    end
    local function car_paths(add, c, braking)
        if c.police then return police_paths(add, c, c.fined ~= nil) end
        local l, w = c.len / 2, c.wid / 2
        local body = { l - 9, -w, l, -w + 9, l, w - 9, l - 9, w, -l + 6, w, -l, w - 6, -l, -w + 6, -l + 6, -w }
        add("000000", poly(c, body, 5, 7), 150)                                   -- the shadow
        if c.truck then
            add(c.col, poly(c, { l - 34, -w, l - 34, w, -l + 2, w, -l, w - 2, -l, -w + 2, -l + 2, -w }))
            add(shade(c.col, 0.82), box(c, -l + 10, l - 40, -2, 2) .. box(c, -l + 6, -l + 10, -w + 3, w - 3))
            add(c.cab, poly(c, { l - 30, -w + 2, l - 4, -w + 2, l, -w + 8, l, w - 8, l - 4, w - 2, l - 30, w - 2 }))
            add("26303A", box(c, l - 12, l - 5, -w + 6, w - 6))
            add("FFF2B0", box(c, l - 3, l, -w + 4, -w + 10) .. box(c, l - 3, l, w - 10, w - 4))
            add(braking and "FF3030" or "7A1414", box(c, -l, -l + 3, -w + 3, -w + 9) .. box(c, -l, -l + 3, w - 9, w - 3))
            return
        end
        add(c.col, poly(c, body))
        add(shade(c.col, c.col == "2B2E33" and 1.5 or 0.78), box(c, -l * 0.42, l * 0.2, -w + 6, w - 6))   -- the roof
        add("26303A", poly(c, { l * 0.22, -w + 6, l * 0.52, -w + 9, l * 0.52, w - 9, l * 0.22, w - 6 })   -- windscreen
            .. box(c, -l * 0.66, -l * 0.46, -w + 8, w - 8))                                            -- rear window
        add("FFF2B0", box(c, l - 4, l, -w + 4, -w + 11) .. box(c, l - 4, l, w - 11, w - 4))
        add(braking and "FF3030" or "7A1414", box(c, -l, -l + 4, -w + 4, -w + 11) .. box(c, -l, -l + 4, w - 11, w - 4))
    end
    local function red_paths(add, r)
        local l, w = r.len / 2, r.wid / 2
        local body = { l - 12, -w, l, -w + 12, l, w - 12, l - 12, w, -l + 6, w, -l, w - 6, -l, -w + 6, -l + 6, -w }
        add("000000", poly(r, body, 6, 8), 140)
        add("E3201B", poly(r, body))
        add("FFFFFF", box(r, -l, l, -6, -2) .. box(r, -l, l, 2, 6))              -- racing stripes
        add("A01410", box(r, -l * 0.40, l * 0.18, -w + 7, -7) .. box(r, -l * 0.40, l * 0.18, 7, w - 7))
        add("1C2229", poly(r, { l * 0.20, -w + 6, l * 0.55, -w + 10, l * 0.55, w - 10, l * 0.20, w - 6 })
            .. box(r, -l * 0.66, -l * 0.46, -w + 8, w - 8)
            .. box(r, -l - 4, -l + 3, -w - 2, w + 2))                           -- and a spoiler
        add("FFF8D0", box(r, l - 4, l, -w + 4, -w + 12) .. box(r, l - 4, l, w - 12, w - 4))
    end
    local P_thick
    local function truck_paths(add, k, t)
        local l, w = k.len / 2, k.wid / 2
        local body = { l - 10, -w, l, -w + 10, l, w - 10, l - 10, w, -l + 4, w, -l, w - 4, -l, -w + 4, -l + 4, -w }
        add("000000", poly(k, body, 7, 9), 140)
        add("E8711A", poly(k, body))                                            -- orange
        add("3A3D42", box(k, -l + 6, -l * 0.08, -w + 6, w - 6))                 -- the load bed
        add("2A2C30", box(k, -l + 14, -l * 0.12, -w + 13, -w + 16) .. box(k, -l + 14, -l * 0.12, -2, 1)
            .. box(k, -l + 14, -l * 0.12, w - 16, w - 13))                        -- its ribs
        add("C45E12", box(k, -l * 0.08, -l * 0.02, -w + 4, w - 4) .. box(k, -l, -l + 5, -w + 3, w - 3))
        add("1C2229", poly(k, { l * 0.30, -w + 7, l * 0.62, -w + 11, l * 0.62, w - 11, l * 0.30, w - 7 })
            .. box(k, l * 0.02, l * 0.10, -w + 8, w - 8))                         -- windscreen, rear window
        local on = math.floor(t * 4) % 2 == 0                                   -- the light bar
        add(k.load and (on and "FFB000" or "6A4A10") or "8A6A30", box(k, l * 0.12, l * 0.2, -w + 8, -2))
        add(k.load and (on and "6A4A10" or "FFB000") or "8A6A30", box(k, l * 0.12, l * 0.2, 2, w - 8))
        add("D8DCE2", box(k, l - 3, l + 2, -w + 6, w - 6))                       -- the bull bar
        add("FFF8D0", box(k, l - 5, l, -w + 4, -w + 13) .. box(k, l - 5, l, w - 13, w - 4))
    end
    local function hole_paths(put, H, t)
        local p = {}
        local rr = { 30, 24, 33, 27, 22, 31, 26, 34, 23, 29 }
        for i = 1, #rr do
            local a = (i - 1) / #rr * 2 * pi
            p[#p + 1] = fmt("%d %d", H.x + rr[i] * cos(a), H.y + rr[i] * 0.75 * sin(a))
        end
        put("5C5A55", "m " .. p[1] .. " l " .. table.concat(p, " ", 2) .. " ")              -- broken edge
        put("101012", A.circle(H.x + 1, H.y + 1, 19))
        put("1C1C1F", P_thick(H.x - 30, H.y - 26, H.x - 14, H.y - 16, 3) .. P_thick(H.x + 22, H.y + 18, H.x + 38, H.y + 30, 3))
        if H.ball then                                                          -- full: hit the pickup again
            local k = 0.5 + 0.5 * sin(t * 6)
            put("F2C230", A.circle(H.x, H.y, 34 + 6 * k), math.floor(150 + 80 * k))
        end
    end
    -- the cones (drop targets on the hard shoulder) as roadwork barriers: red/white striped boards
    -- with a blinking amber lamp; knocked down, one lies flat and dim until the bank comes back
    function T.draw_drop(out, put, d, t)
        local dx, dy = d.x2 - d.x1, d.y2 - d.y1
        local l = sqrt(dx * dx + dy * dy)
        if l < 1 then return false end
        local ux, uy = dx / l, dy / l
        local nx, ny = -uy, ux
        local function quad(a0, a1, b0, b1, ox, oy)       -- along a0..a1, across b0..b1 (px)
            ox, oy = ox or 0, oy or 0
            local function pt(a, b) return fmt("%d %d", d.x1 + ux * a + nx * b + ox, d.y1 + uy * a + ny * b + oy) end
            -- wound like A.circle (nonzero fill)
            local p = { pt(a0, b0), pt(a1, b0), pt(a1, b1), pt(a0, b1) }
            local cross = ux * ny - uy * nx
            if cross < 0 then p = { p[4], p[3], p[2], p[1] } end
            return "m " .. p[1] .. " l " .. p[2] .. " " .. p[3] .. " " .. p[4] .. " "
        end
        if not d.up then                                  -- fallen over: flat on the road, dim
            put("000000", quad(4, l - 4, -10, 10, 3, 4), 200)
            put("C83A2A", quad(4, l - 4, -9, 9), 170)
            return true
        end
        put("000000", quad(-2, l + 2, -8, 8, 6, 8), 140)
        put("F4F4F0", quad(-2, l + 2, -7, 7))
        local stripes = {}
        for a = 0, l - 4, 14 do                            -- diagonal-ish red bands
            stripes[#stripes + 1] = quad(a, min(l + 2, a + 7), -7, 7)
        end
        put("D8261C", table.concat(stripes))
        put("2A2A2A", quad(-4, -1, -9, 9) .. quad(l + 1, l + 4, -9, 9))      -- the feet
        local on = (math.floor(t * 2.5 + d.y1 * 0.01) % 2) == 0
        put(on and "FFB000" or "7A5410", A.circle(d.x1 + ux * 3, d.y1 + uy * 3, 6))
        if on then put("FFB000", A.circle(d.x1 + ux * 3, d.y1 + uy * 3, 13), 200) end
        return true
    end
    -- below the viaduct, under the rails and slings: the parking bays, the special vehicles, the jail
    function T.draw_under(out, G, P, put)
        if not G.cars then return end
        local t = now()
        for side, b in pairs(bays()) do                  -- bay lines and a P sign
            put("FFFFFF", P.thick(b.x - 30, b.y - 44, b.x - 30, b.y + 44, 3) .. P.thick(b.x + 30, b.y - 44, b.x + 30, b.y + 44, 3), 110)
            local sx = side == "l" and b.x + 50 or b.x - 50
            put("2457B8", A.rect(sx - 13, b.y + 15, 26, 26))
            out[#out + 1] = fmt("{\\an5\\pos(%d,%d)\\fs24\\b1\\bord0\\shad0\\1c&HFFFFFF&}P", TX + sx, b.y + 28)
        end
        local buckets, order = {}, {}
        local function add(col, path, alpha)
            local k = col .. (alpha or 0)
            if not buckets[k] then buckets[k] = { col = col, alpha = alpha or 0, p = {} }; order[#order + 1] = k end
            local bk = buckets[k]; bk.p[#bk.p + 1] = path
        end
        local r, k, c = G.red, G.truck, G.cop
        if r.y > RD.y1 then red_paths(add, r) end
        if k and k.y > RD.y1 then truck_paths(add, k, t) end
        if c and c.y > RD.y1 then police_paths(add, c, true) end
        for _, key in ipairs(order) do
            local bk = buckets[key]
            out[#out + 1] = fmt("{\\an7\\pos(%d,0)\\clip(%d,0,%d,1080)\\bord0\\shad0\\1c&H%s&\\1a&H%02X&\\p1}%s{\\p0}",
                TX, TX, TX + 640, bgr(bk.col), bk.alpha, table.concat(bk.p))
        end
        if r.jailed and r.park_until then                -- the jail: bars over the left bay
            local b, bars = bays().l, {}
            for i = -2, 2 do bars[#bars + 1] = P.thick(b.x + i * 12, b.y - 46, b.x + i * 12, b.y + 46, 4) end
            bars[#bars + 1] = P.thick(b.x - 32, b.y - 46, b.x + 32, b.y - 46, 6) .. P.thick(b.x - 32, b.y + 46, b.x + 32, b.y + 46, 6)
            put("000000", (table.concat(bars):gsub("(%d+) (%d+)", function(x, y) return (x + 3) .. " " .. (y + 4) end)), 150)
            put("8C939C", table.concat(bars))
            if math.floor(t * 3) % 2 == 0 then put("3C8CFF", A.circle(b.x, b.y - 54, 7)) end
        end
    end
    function T.draw_fg(out, G, P, put)
        local fx = G.rescue_fx                            -- a rescue: a lifebuoy, growing and fading
        if fx and now() - fx.t < 0.9 then
            local q = (now() - fx.t) / 0.9
            local rad, al = 26 + 44 * q, math.floor(230 * q)
            for i = 0, 7 do
                local seg = {}
                for j = 0, 3 do
                    local u0, u1 = (i + j / 4) * pi / 4, (i + (j + 1) / 4) * pi / 4
                    seg[#seg + 1] = P.thick(fx.x + rad * cos(u0), fx.y + rad * sin(u0), fx.x + rad * cos(u1), fx.y + rad * sin(u1), 13)
                end
                put(i % 2 == 0 and "E8341C" or "FFFFFF", table.concat(seg), al)
            end
        end
        if not G.chases or #G.chases == 0 then return end
        local buckets, order = {}, {}
        local function add(col, path, alpha)
            local k = col .. (alpha or 0)
            if not buckets[k] then buckets[k] = { col = col, alpha = alpha or 0, p = {} }; order[#order + 1] = k end
            local bk = buckets[k]; bk.p[#bk.p + 1] = path
        end
        for _, ch in ipairs(G.chases) do if ch.s > 0 then police_paths(add, ch, true, 10) end end
        for _, k in ipairs(order) do
            local bk = buckets[k]
            out[#out + 1] = fmt("{\\an7\\pos(%d,0)\\bord0\\shad0\\1c&H%s&\\1a&H%02X&\\p1}%s{\\p0}",
                TX, bgr(bk.col), bk.alpha, table.concat(bk.p))
        end
    end
    local function lane_blocked(G, l)
        for _, c in ipairs(G.cars) do
            if (c.state == "crash" or c.state == "wreck") and abs(c.x - l.x) < LW * 0.6 and c.y > RD.y0 and c.y < RD.y1 then
                return true
            end
        end
        return false
    end
    function T.draw_mid(out, G, P, put)
        if not G.cars then return end
        local t = now()
        -- the traffic on the road: only between the gantry and the viaduct (it drives under them)
        local buckets, order = {}, {}
        local function add_to(key, col, path, alpha)
            local k = key .. col .. (alpha or 0)
            if not buckets[k] then buckets[k] = { col = col, alpha = alpha or 0, clip = key == "clip", p = {} }; order[#order + 1] = k end
            local bk = buckets[k]
            bk.p[#bk.p + 1] = path
        end
        local clip = function(col, path, alpha) add_to("clip", col, path, alpha) end
        local free = function(col, path, alpha) add_to("free", col, path, alpha) end
        P_thick = P.thick
        if G.hole then hole_paths(put, G.hole, t) end
        local fast = G.flow > 1.3
        for _, c in ipairs(G.cars) do
            if c.state == "drive" then
                car_paths(clip, c, c.brake)
                if fast then                                                  -- speed streaks
                    local y = c.y - c.dir * (c.len / 2 + 10)
                    clip("FFFFFF", P.thick(c.x - 12, y, c.x - 12, y - c.dir * 34, 3) .. P.thick(c.x + 12, y, c.x + 12, y - c.dir * 26, 3), 120)
                end
            end
        end
        if G.red.y <= RD.y1 then red_paths(free, G.red) end   -- (below the viaduct: draw_under)
        if G.cop and G.cop.y <= RD.y1 then police_paths(G.cop.state == "up" and clip or free, G.cop, true) end
        local k = G.truck
        if k then
            if k.y <= RD.y1 then truck_paths(free, k, t) end
        end
        for _, k in ipairs(order) do
            local bk = buckets[k]
            if bk.clip then
                out[#out + 1] = fmt("{\\an7\\pos(%d,0)\\clip(%d,%d,%d,%d)\\bord0\\shad0\\1c&H%s&\\1a&H%02X&\\p1}%s{\\p0}",
                    TX, TX, RD.y0, TX + 640, RD.y1, bgr(bk.col), bk.alpha, table.concat(bk.p))
            else                                          -- the red car round the top: only the table's edges
                out[#out + 1] = fmt("{\\an7\\pos(%d,0)\\clip(%d,0,%d,1080)\\bord0\\shad0\\1c&H%s&\\1a&H%02X&\\p1}%s{\\p0}",
                    TX, TX, TX + 640, bgr(bk.col), bk.alpha, table.concat(bk.p))
            end
        end
        -- the viaduct at the bottom, the sign gantry at the top
        put("000000", A.rect(RD.x0, RD.y1 + 12, RD.x1 - RD.x0, 8), 160)
        put("9C9A92", A.rect(RD.x0, RD.y1 - 6, RD.x1 - RD.x0, 18))
        put("6E6C66", A.rect(RD.x0, RD.y1 - 6, RD.x1 - RD.x0, 3) .. A.rect(RD.x0, RD.y1 + 9, RD.x1 - RD.x0, 3))
        put("000000", A.rect(RD.x0, RD.y0 + 2, RD.x1 - RD.x0, 6), 170)
        put("767C84", A.rect(RD.x0, RD.y0 - 12, RD.x1 - RD.x0, 12))
        put("4A4F55", A.rect(RD.x0, RD.y0 - 3, RD.x1 - RD.x0, 3))
        -- the matrix signs over the lanes: a red cross over a lane with a wreck in it, 50 in a jam,
        -- a green arrow in a green wave
        local boxes, reds, blacks, greens, crosses, lamps = {}, {}, {}, {}, {}, {}
        local jam, wave = t < G.jam_until, t < G.wave_until
        for _, l in ipairs(LANES) do
            local x, y = l.x, RD.y0 + 4
            boxes[#boxes + 1] = A.rect(x - 22, y, 44, 38)
            if lane_blocked(G, l) then
                crosses[#crosses + 1] = P.thick(x - 12, y + 8, x + 12, y + 30, 5) .. P.thick(x + 12, y + 8, x - 12, y + 30, 5)
            elseif jam then
                reds[#reds + 1] = A.circle(x, y + 19, 16)
                blacks[#blacks + 1] = A.circle(x, y + 19, 12)
                out[#out + 1] = A.text(TX + x, y + 19, 5, 17, "FFFFFF", "50")
                if math.floor(t * 3) % 2 == 0 then lamps[#lamps + 1] = A.circle(x - 18, y + 4, 3) .. A.circle(x + 18, y + 34, 3)
                else lamps[#lamps + 1] = A.circle(x + 18, y + 4, 3) .. A.circle(x - 18, y + 34, 3) end
            elseif wave then
                local d = l.dir
                greens[#greens + 1] = P.thick(x, y + 19 - 11 * d, x, y + 19 + 9 * d, 5)
                    .. fmt("m %d %d l %d %d %d %d ", x - 9, y + 19 + 4 * d, x + 9, y + 19 + 4 * d, x, y + 19 + 15 * d)
            end
        end
        put("111214", table.concat(boxes))
        put("E02020", table.concat(reds) .. table.concat(crosses))
        put("111214", table.concat(blacks))
        put("3CE060", table.concat(greens))
        put("FFB020", table.concat(lamps))
        -- cars off the road: over everything (they fly), towed ones fade
        for _, c in ipairs(G.cars) do
            if c.state ~= "drive" then
                local a = c.state == "tow" and math.floor(min(1, (t - c.t) / 0.8) * 255) or 0
                car_paths(function(col, path, al)                      -- gone at the table's edge
                    out[#out + 1] = fmt("{\\an7\\pos(%d,0)\\clip(%d,0,%d,1080)\\bord0\\shad0\\1c&H%s&\\1a&H%02X&\\p1}%s{\\p0}",
                        TX, TX, TX + 640, bgr(col), max(al or 0, a), path)
                end, c, false)
            end
        end
        if now() - (G.flash_t or 0) < 0.12 then put("FFFFFF", A.rect(0, 0, 640, 1080), 120) end    -- flitspaal
    end

    -- the scoreboard: a green wave, a jam (a matrix board), a bump bonus
    function T.panel(out, G, P, x)
        local t = now()
        local function sh(col, path, a) out[#out + 1] = A.shape(col, path, 0, 0, a) end
        if t < (G.bump_t or -10) + 1.6 then
            local k = (t - G.bump_t) / 1.6
            local s = 1 + 0.5 * math.exp(-k * 6)
            sh("FF2AA0", star_path(x, 820, 150 * s), math.floor(k * 200))
            out[#out + 1] = A.text(x, 820, 5, math.floor(64 * s), "FFF04A", "BUMP BONUS!")
            out[#out + 1] = A.text(x, 880, 5, 40, "FFFFFF", "+1500")
        elseif t < G.wave_until then
            local left = G.wave_until - t
            local pulse = 0.5 + 0.5 * sin(t * 9)
            for i = 0, 3 do                                -- chevrons running up
                local y = 880 - ((t * 140 + i * 40) % 160)
                sh("39E15A", fmt("m %d %d l %d %d %d %d %d %d %d %d %d %d ", x - 200, y, x - 180, y - 20, x - 160, y,
                    x - 168, y + 8, x - 180, y - 4, x - 192, y + 8), 60 + i * 30)
                sh("39E15A", fmt("m %d %d l %d %d %d %d %d %d %d %d %d %d ", x + 160, y, x + 180, y - 20, x + 200, y,
                    x + 192, y + 8, x + 180, y - 4, x + 168, y + 8), 60 + i * 30)
            end
            out[#out + 1] = A.text(x, 800, 5, math.floor(62 + 8 * pulse), "39E15A", "GROENE GOLF")
            out[#out + 1] = A.text(x, 862, 5, 40, "FFFFFF", "ALLES x2")
            sh("1C3A22", A.rect(x - 200, 975, 400, 14))
            sh("39E15A", A.rect(x - 200, 975, math.floor(400 * left / 8), 14))
        elseif t < G.jam_until then
            local left = G.jam_until - t
            sh("0B0B0C", A.rect(x - 230, 770, 460, 120))
            sh("3A3A3A", A.rect(x - 230, 770, 460, 4) .. A.rect(x - 230, 886, 460, 4)
                .. A.rect(x - 230, 770, 4, 120) .. A.rect(x + 226, 770, 4, 120))
            local on = math.floor(t * 3) % 2 == 0
            sh("FFB020", A.circle(x - 205, 795, 9) .. A.circle(x + 205, 865, 9), on and 0 or 200)
            sh("FFB020", A.circle(x + 205, 795, 9) .. A.circle(x - 205, 865, 9), on and 200 or 0)
            out[#out + 1] = A.text(x, 808, 5, 50, "FFB020", "FILE")
            out[#out + 1] = A.text(x, 860, 5, 40, "FFB020", fmt("%d KM  -  STAP UIT", G.km))
            sh("3A2A0A", A.rect(x - 200, 975, 400, 14))
            sh("FFB020", A.rect(x - 200, 975, math.floor(400 * left / 8), 14))
        else
            out[#out + 1] = A.text(x, 810, 5, 36, "FF7A1A", fmt("FILE: %d km", G.km or 0))
            out[#out + 1] = A.text(x, 856, 5, 32, "D0D8E8", fmt("van de weg: %d   rondjes: %d", G.crashed or 0, G.laps or 0))
        end
    end
    -- without art: the road drawn (the art is tools/pinball_road.py)
    function T.draw_bg(out, G, P, put)
        setup(P)
        put("4A8040", A.rect(0, 0, RD.x0, 1080))
        local d = { A.rect(RD.x0 + 3, 0, 5, 1080), A.rect(RD.x1 - 8, 0, 4, 1080) }
        for i = 1, #LANES - 1 do
            local x = RD.x0 + LW * i
            if LANES[i].dir ~= LANES[i + 1].dir then d[#d + 1] = A.rect(x - 7, 0, 4, 1080) .. A.rect(x + 3, 0, 4, 1080)
            else for y = -20, 1080, 90 do d[#d + 1] = A.rect(x - 2, y, 4, 30) end end
        end
        d[#d + 1] = A.rect(RD.x0 + LW * #LANES - 3, 0, 6, 1080)
        put("E8E8E2", table.concat(d))
    end
end

-- ════════════════════════ WINTERWEER (bad winter weather) ════════════════════════
TH.winter = {
    key = "winter", name = "flipper_winter", title = "WINTERWEER", subtitle = "code oranje op de flipperkast",
    colours = { backdrop = "0E1620", table = "C8D8E8", wall = "4A6A8A", sling = "2E5A8A", lit = "FF8A2A",
                unlit = "8AA0B8", target = "E8F4FF", bumper = "F4F8FF", bumper_top = "D0E0F0", flipper = "2E5A8A",
                title = "9CD0FF", ball = "50606E", ball_hi = "B0C0D0" },
    words = { lanes_all = "IJSPRET!", multiball = "SNEEUWBAL!", saved = "GESTROOID!" },
    lane_labels = { "I", "J", "S" },
    help = { "Windstoten duwen de bal opzij", "Alle ijspegels: IJZEL!", "  (bumpers x3)", "Strooiwagen links",
             "Sneeuwpop: 3x raken", "Ijsvlakte: glad!  Sneeuw: traag", "Kleine flipper rechts" },
}
do
    local T = TH.winter
    local flakes = {}
    for i = 1, 90 do flakes[i] = { x = math.random(0, 1920), y = math.random(0, 1080), v = 40 + math.random() * 80, s = math.random(2, 5) } end
    function T.reset(G) G.gust_t = now() + 10; G.wind = nil; G.ice_until = 0; G.gritted = 0 end
    function T.tick(G, P, dt)
        local t = now()
        if not G.wind and t > G.gust_t then
            G.wind = (math.random() < 0.5 and -1 or 1) * (500 + math.random() * 300)
            G.gust_end = t + 2.5
            P.msg(G.wind < 0 and "<<< WINDSTOOT" or "WINDSTOOT >>>", 2)
        elseif G.wind and t > G.gust_end then
            G.wind, G.gust_t = nil, t + 12 + math.random() * 10
        end
        for _, f in ipairs(flakes) do
            f.y = f.y + f.v * dt
            f.x = f.x + ((G.wind or 0) * 0.15 + 10 * math.sin(f.y / 60)) * dt
            if f.y > 1085 then f.y, f.x = -5, math.random(0, 1920) end
            if f.x < -10 then f.x = 1925 elseif f.x > 1930 then f.x = -5 end
        end
    end
    function T.points(G) return now() < (G.ice_until or 0) and 300 or 100 end
    T.on = {
        ijs_all = function(G, P) G.ice_until = now() + 15; P.msg("IJZEL! BUMPERS x3", 3) end,
        strooiwagen = function(G, P) G.gritted = G.gritted + 1; P.msg("GESTROOID!", 2) end,
        sneeuwpop = function(G, P, el, left)
            P.msg(({ [2] = "HOED AF!", [1] = "HOOFD ERAF!" })[left] or "", 1.5)
        end,
        target_done = function(G, P) P.multiball(); P.msg("SNEEUWPOP OM! SNEEUWBAL!", 3) end,
        ijsvlakte = function(G, P) if now() > (G.slip_t or 0) then G.slip_t = now() + 4; P.msg("GLAD!", 1) end end,
    }
    function T.draw_bg(out, G, P, put)
        local d = {}
        for i = 0, 14 do d[#d + 1] = A.circle(60 + (i * 137) % 540, 80 + (i * 263) % 900, 30 + (i % 3) * 12) end
        put("B8CCE0", table.concat(d))                                      -- snow drifts
        if now() < (G.ice_until or 0) then put("9AD0FF", A.rect(0, 0, 640, 1080), 170) end
    end
    function T.draw_mid(out, G, P, put)                                      -- icicles on the targets
        local tbl = P.table()
        local p = {}
        for _, tg in ipairs(tbl.drops) do
            if tg.up then p[#p + 1] = fmt("m %d %d l %d %d %d %d ", tg.x1 - 4, tg.y1, tg.x1 + 8, tg.y1, tg.x1 + 30, (tg.y1 + tg.y2) / 2) end
        end
        put("E8F4FF", table.concat(p))
    end
    function T.draw_fg(out, G)
        local p = {}
        for _, f in ipairs(flakes) do p[#p + 1] = A.rect(f.x, f.y, f.s, f.s) end
        out[#out + 1] = A.shape("FFFFFF", table.concat(p), 0, 0, 40)
        A.objects = A.objects + #flakes
        if G.wind then
            local dir = G.wind < 0 and "<<<" or ">>>"
            out[#out + 1] = A.text(960, 560, 5, 120, "FFFFFF", dir)
        end
    end
    function T.panel(out, G, P, x)
        if now() < (G.ice_until or 0) then
            out[#out + 1] = A.text(x, 650, 5, 40, "9CD0FF", fmt("IJZEL nog %d s", math.ceil(G.ice_until - now())))
        end
    end
end

-- ════════════════════════ KERSTFLIPPER (Christmas) ════════════════════════
TH.kerst = {
    key = "kerst", name = "flipper_kerst", title = "KERSTFLIPPER", subtitle = "ho ho hoge score",
    colours = { backdrop = "0A1410", table = "0E3B24", wall = "D4AF37", sling = "C0392B", lit = "FFD54A",
                unlit = "2E5A40", target = "C0392B", bumper = "C0392B", bumper_top = "E05040", flipper = "D4AF37",
                title = "FFD54A" },
    words = { lanes_all = "HO HO HO!", multiball = "SLEE-MULTIBAL!", saved = "KERSTWONDER!" },
    lane_labels = { "HO", "HO", "HO" },
    help = { "HO-HO-HO: bonus x", "Alle cadeaus: 2000", "Schoorsteen (rechts): naar de boom",
             "  3x = SLEE-MULTIBAL", "Arresleeroute (rechts): rij mee", "Spinner bovenin" },
}
do
    local T = TH.kerst
    local BAUBLE = { "C0392B", "D4AF37", "2E6BD0" }
    function T.reset(G) G.chimney = 0 end
    T.on = {
        schoorsteen = function(G, P)
            G.chimney = G.chimney + 1
            if G.chimney % 3 == 0 then P.multiball() else P.msg(fmt("SCHOORSTEEN %d/3", G.chimney % 3), 2) end
        end,
        boom = function(G, P) P.add(500) end,
        cadeau_all = function(G, P) P.msg("ALLE CADEAUS!", 2) end,
        slee = function(G, P) P.msg("ARRESLEE!", 1.5) end,
        ramp_done = function(G, P) P.add(1500); P.msg("RONDJE OVER DE DAKEN!", 2) end,
    }
    function T.draw_bg(out, G, P, put)
        local s = {}
        for i = 0, 24 do s[#s + 1] = star_path(30 + (i * 151) % 580, 40 + (i * 89) % 1000, 5 + i % 3) end
        put("2E6B48", table.concat(s))
    end
    function T.draw_bumper(out, put, bu, i, fl)
        put(fl and "FFFFFF" or BAUBLE[(bu.n - 1) % 3 + 1], A.circle(bu.x, bu.y, bu.r))
        put("FFFFFF", A.circle(bu.x - 12, bu.y - 12, 8), 90)
        put("B0B0B0", A.rect(bu.x - 8, bu.y - bu.r - 8, 16, 10))
    end
    function T.draw_mid(out, G, P, put)
        -- twinkling lights along the arch
        local cols = { "FF4040", "40FF60", "FFD54A", "40A0FF" }
        local t = math.floor(now() * 3)
        local b = {}
        for i = 0, 23 do
            local a = math.pi + math.pi * (i + 0.5) / 24
            local x, y = 320 + 285 * math.cos(a), 320 + 285 * math.sin(a)
            local c = cols[(i + t) % 4 + 1]
            b[c] = (b[c] or "") .. A.circle(x, y, 6)
        end
        for c, path in pairs(b) do put(c, path) end
        -- ribbons on the present targets, a chimney at the hole
        local tbl = P.table()
        local r = {}
        for _, tg in ipairs(tbl.drops) do if tg.up then r[#r + 1] = A.rect((tg.x1 + tg.x2) / 2 - 3, tg.y1 - 7, 6, 14) end end
        put("FFD54A", table.concat(r))
        local s = P.el("schoorsteen")
        put("8A3A2A", A.rect(s.x - 28, s.y - 60, 56, 34))
        put("D8D8D8", A.rect(s.x - 32, s.y - 66, 64, 10))
    end
    function T.panel(out, G, P, x)
        out[#out + 1] = A.text(x, 650, 5, 36, "FFD54A", fmt("SCHOORSTEEN %d/3", (G.chimney or 0) % 3))
    end
end

-- ════════════════════════ DE KERSTDIEF (the Christmas thief) ════════════════════════
TH.kerstdief = {
    key = "kerstdief", name = "flipper_kerstdief", title = "DE KERSTDIEF", subtitle = "hij steelt de cadeaus!",
    colours = { backdrop = "0A0A18", table = "1A1A3A", wall = "8FA8C8", sling = "6A4C9C", lit = "7CFF7C",
                unlit = "3A3A5A", target = "E04040", bumper = "6A4C9C", bumper_top = "8A6CBC", flipper = "8FA8C8",
                title = "7CFF7C" },
    words = { lanes_all = "STER!", multiball = "ACHTERVOLGING!", saved = "NOG EEN KANS!" },
    lane_labels = { "★", "★", "★" },
    help = { "De Kerstdief steelt cadeaus", "Raak hem: hij laat er een vallen", "Raak hem 5x: KERST GERED!",
             "Buit-doelen: cadeaus terug", "De lantaarn trekt de bal", "Kickback links (1x per bal)" },
}
do
    local T = TH.kerstdief
    function T.reset(G, P)
        G.presents, G.sack, G.hits, G.steal_t = 6, 0, 0, now() + 12
        P.el("dief").gone = nil
    end
    function T.tick(G, P, dt)
        local t = now()
        local thief = P.el("dief")
        if not thief.gone then
            if t > G.steal_t and G.state == "play" then
                G.steal_t = t + 12
                if G.presents > 0 then
                    G.presents, G.sack = G.presents - 1, G.sack + 1
                    P.msg("HIJ STEELT EEN CADEAU!", 2)
                end
            end
        elseif t > (G.back_t or 0) then
            thief.gone, G.hits = nil, 0
            P.msg("DE KERSTDIEF IS TERUG!", 2)
        end
    end
    T.on = {
        dief = function(G, P, thief)
            if (G.hit_cool or 0) > now() then return end
            G.hit_cool = now() + 0.4
            G.hits = G.hits + 1
            P.add(500)
            if G.sack > 0 then G.sack, G.presents = G.sack - 1, G.presents + 1 end
            if G.hits >= 5 then
                P.add(5000 + 500 * G.presents)
                G.presents, G.sack = G.presents + G.sack, 0
                thief.gone, G.back_t = true, now() + 20
                P.msg("KERST GERED!", 3)
            else
                P.msg(fmt("BETRAPT! %d/5", G.hits), 1.5)
            end
        end,
        drop = function(G, P) G.presents = G.presents + 1 end,
        buit_all = function(G, P) P.msg("DE BUIT IS TERUG!", 2) end,
        zak = function(G, P) if G.sack > 0 then G.sack, G.presents = G.sack - 1, G.presents + 1; P.msg("UIT DE ZAK!", 1.5) end end,
        lantaarn = function(G, P) P.add(50) end,
    }
    function T.draw_bg(out, G, P, put)
        -- a village at night: rooftops along the bottom of the arch, a moon
        put("F0E8C0", A.circle(520, 120, 34))
        put("1A1A3A", A.circle(508, 112, 30))
        local h = {}
        for i = 0, 5 do
            local x = 70 + i * 90
            h[#h + 1] = A.rect(x, 640, 60, 60) .. fmt("m %d %d l %d %d %d %d ", x - 6, 640, x + 30, 610, x + 66, 640)
        end
        put("24244A", table.concat(h))
        local w = {}
        for i = 0, 5 do w[#w + 1] = A.rect(92 + i * 90, 660, 16, 16) end
        put("C8A040", table.concat(w))
    end
    function T.draw_mover(out, G, P, put, thief)
        local x, y = thief.x, thief.y
        local d = (thief.vx or 0) < 0 and -1 or 1
        put("5A4030", A.circle(x - d * 26, y - 6, 22 + 3 * math.min(6, G.sack or 0)))        -- the sack
        out[#out + 1] = A.text(P.table().TX + x - d * 26, y - 6, 5, 18, "F0E0C0", "BUIT")
        put("2A2A2A", A.circle(x, y + 2, 24))                                          -- body (dark coat)
        put("C83A3A", A.rect(x - 22, y - 14, 44, 8))                                    -- striped scarf
        put("F0F0F0", A.rect(x - 10, y - 14, 8, 8))
        put("E8C8A0", A.circle(x, y - 30, 15))                                          -- head
        put("101010", A.rect(x - 15, y - 36, 30, 8))                                    -- mask
        put("FFFFFF", A.circle(x - 6 + d * 2, y - 32, 3) .. A.circle(x + 6 + d * 2, y - 32, 3))
        put("2A2A2A", A.rect(x - 14, y - 52, 28, 10))                                   -- woolly hat
        return true
    end
    function T.panel(out, G, P, x)
        local box, rib = {}, {}
        for i = 1, math.min(12, G.presents or 0) do
            local b, r = present(x - 150 + ((i - 1) % 6) * 60, 640 + math.floor((i - 1) / 6) * 50, 18)
            box[#box + 1], rib[#rib + 1] = b, r
        end
        out[#out + 1] = A.shape("E04040", table.concat(box))
        out[#out + 1] = A.shape("FFD54A", table.concat(rib))
        out[#out + 1] = A.text(x, 1000, 5, 34, "FFFFFF", fmt("cadeaus %d   in zijn zak %d   raak %d/5",
            G.presents or 0, G.sack or 0, G.hits or 0))
    end
end

return TH
