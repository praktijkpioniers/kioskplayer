-- Sinterklaas: the arrival (sinterklaas-intocht) and the day before (sinterklaas-telescope). Loaded by
-- engine.lua (hooks.sint) on the St Maarten module's API (stmaarten.lua: S.install); the actors it makes
-- are ordinary engine actors. Elements (themes/sinterklaas/theme.json, filtered by "events"):
--
--   telescope (the day before): a child walks in, stops, puts a spyglass to its eye; what it sees comes
--     up in a round view above: the sea, and the steamboat small on the horizon, sailing in, smoke
--     from its funnel. "De stoomboot!" - it cheers and skips off. Now and then it looks the wrong
--     way first: nothing but sea, "Niks...", it turns round.
--   intocht (the arrival day): a tour in stages, one per screen in a room (handed on to the screen next
--     door; on one screen one after the other):
--     harbour: parents and children on the quay, waiting, waving; the steamboat sails in (now and then its
--       engine dies halfway, "Puf... puf...": the Monteurpiet swims out, climbs on the cabin roof, bangs it
--       with his spanner - klong! - a big puff and on they go), toots, (now and then overshoots its spot
--       and goes astern, "Oeps!"), Sint waves from the deck. The Pieten jump
--       ashore (the one aft now and then jumps the wrong way: into the water, "Plons!", up again,
--       dripping), Sint comes down the gangplank, waves to everyone, the Pieten throw pepernoten. Then
--       Sint and the Pieten walk on (to the town hall), the crowd waves, the empty boat sails off.
--     townhall: the town hall rises behind; Sint and the Pieten walk in, Sint appears on the balcony and
--       waves, children cheer below, a Piet throws pepernoten, then on (to the school).
--     school: the school rises; Sint goes in, comes out again with a bunch of kids running out behind him
--       (René 2026-12-04: a school, not a shop), the Pieten hand out sweets; children cheer;
--       everyone walks off.
-- Preview keys: Ctrl+F11 the arrival now (harbour), Ctrl+F12 the telescope now,
-- Alt+F11 the town hall stage, Alt+F12 the school stage.

local S = {}
local E                         -- the engine API (see stmaarten.lua: S.install)

local function rnd(a, b) return a + math.random() * (b - a) end
local function range(v, d)
    if type(v) == "table" then return v[1], v[2] end
    if v == nil then return d, d end
    return v, v
end
local function now() return mp.get_time() end
local function pick(t) return t[math.random(#t)] end

-- ── baked characters ────────────────────────────────────────────────────────

local function clip_frame(spr, name, tc, reverse)
    local C = spr.clips or {}
    local c = C[name] or C.idle or C.walk
    if not c then return 0, true end
    local k = math.floor(tc * c.fps)
    local done = (not c.loop) and k >= c.count
    if c.loop then k = k % c.count else k = math.min(k, c.count - 1) end
    if reverse then k = c.count - 1 - k end
    return c.start + k, done
end
local function clip_len(spr, name)
    local c = spr.clips and spr.clips[name]
    return c and c.count / c.fps or 0
end
local function unit(spr) return (spr.unit or 0.1) * E.H() end
local function walk_v(spr)
    local c = spr.clips and spr.clips.walk
    if not c or c.count == 0 then return 0.05 * E.H() end
    return math.max(1, (c.stride_px or 0) * c.fps / c.count)
end
local function layer(spr, frame, mirror, cx, ground, dy)
    local o = spr.origin or { spr.w / 2, spr.h }
    local x = mirror and (cx - (spr.w - o[1])) or (cx - o[1])
    return { spr = spr, frame = frame, variant = mirror and true or false, x = x, y = ground - o[2] + (dy or 0) }
end
local function sprite(name) return E.M().sprites[name] end
local function text(t) return { text = t } end
-- an ASS drawing of a circle of radius r round (0, 0)
local function circle(r)
    local c = 0.552 * r
    local P = { { 0, -r }, { c, -r }, { r, -c }, { r, 0 }, { r, c }, { c, r }, { 0, r }, { -c, r }, { -r, c },
                { -r, 0 }, { -r, -c }, { -c, -r }, { 0, -r } }
    local out = { string.format("m %d %d", P[1][1], P[1][2]) }
    for k = 2, #P, 3 do
        out[#out + 1] = string.format("b %d %d %d %d %d %d", P[k][1], P[k][2], P[k + 1][1], P[k + 1][2], P[k + 2][1], P[k + 2][2])
    end
    return table.concat(out, " ")
end
-- own drawing (a.ass) must never take the engine's frame down: errors are logged, the drawing skipped
local function safe_ass(f)
    return function(out, t)
        local ok, err = pcall(f, out, t)
        if not ok then mp.msg.warn("sinterklaas.lua drawing: " .. tostring(err)) end
    end
end

-- a talking actor: says t for dur seconds (the engine draws one balloon at a time)
local function say(a, t, dur)
    if not t then return end
    a.line, a.talking, a.say_t, a.say_end = text(t), true, now(), now() + (dur or 2.5)
end
local function hush(a) if a.say_end and now() > a.say_end then a.talking, a.say_end = false, nil end end

-- steps, as in stmaarten.lua: {clip, dur | walk_to | till the clip ends, face, on_start, on_end, v}
local function run_steps(a, dt)
    local s = a.steps[1]
    if not s then return nil end
    if not s.started then
        s.started, a.tc = true, 0
        if s.face then a.dir = s.face end
        if s.on_start then s.on_start() end
    end
    a.tc = a.tc + dt
    local done = false
    if s.walk_to then
        local d = s.walk_to - a.x
        a.dir = d >= 0 and 1 or -1
        local mv = (s.v or a.v) * dt
        if math.abs(d) <= mv then a.x, done = s.walk_to, true else a.x = a.x + a.dir * mv end
    end
    local frame, cdone = clip_frame(a.spr, s.clip, a.tc, s.reverse)
    if s.dur then done = a.tc >= s.dur elseif not s.walk_to then done = cdone end
    if done then
        table.remove(a.steps, 1)
        if s.on_end then s.on_end() end
    end
    return frame
end

-- a thing flying in an arc from (x0, y0) to (x1, y1) (middles), then done()
local function fly(spr, x0, y0, x1, y1, dur, done, el)
    if not spr or E.free_ids() < 1 then if done then done() end return end
    local a = { el = el or { type = "sint_fly", hz = 30, video_min = 0 }, spr = spr, uncounted = true }
    local t = 0
    function a.update(dt)
        t = t + dt
        local p = math.min(1, t / dur)
        if p >= 1 then if done then done() end return false end
        local x = x0 + (x1 - x0) * p
        local y = y0 + (y1 - y0) * p - math.sin(math.pi * p) * 0.1 * E.H()
        local fr = spr.frames > 1 and math.floor(t * 10) % spr.frames or 0
        return true, x - spr.w / 2, y - spr.h / 2, fr, false
    end
    E.add(a, el)
end

-- ── pepernoten on the ground (René 2026-12-03: only Pieten toss them, no rain) ──────────────
-- A Piet's throw scatters a few; most lie a little while, some stay a long time (a few per screen at
-- most). A kid walking past may pick one up (kid_person: pick_chance per pepernoot it passes).
S.nuts = {}
local NUT_EL = { type = "sint_nut", hz = 4, video_min = 0 }
local function lay_nut(spr, x, el)
    local live = {}
    for _, n in ipairs(S.nuts) do if not n.dead then live[#live + 1] = n end end
    S.nuts = live
    if not spr or #live >= ((el and el.max_lying) or 10) or E.free_ids() < 6 then return end
    local n = { el = NUT_EL, spr = spr, uncounted = true, x = x, nut = true }
    n.fr = math.random(0, math.max(0, (spr.frames or 1) - 1))
    local stay = math.random() < ((el and el.stay_chance) or 0.3)
    n.until_t = now() + (stay and rnd(300, 900) or rnd(10, 30))
    function n.update()
        if n.dead or now() > n.until_t then n.dead = true; return false end
        return true, n.x - spr.w / 2, E.H() - spr.h * 0.9, n.fr, false
    end
    if E.add(n, NUT_EL) then S.nuts[#S.nuts + 1] = n end
end
S.lay_nut = lay_nut

-- the engine's performer (a Piet) throws: a handful out of his hand, landing in front of him and to the side
-- a sprite name, or a list of them to pick from
local function one_of(v)
    if type(v) == "table" then v = #v > 0 and v[math.random(#v)] or nil end
    return v and sprite(v) or nil
end

-- a kid nobody on screen is already (and not one of `used`): twins look like a glitch
local function pick_new(list, used)
    local busy = {}
    for _, x in ipairs(E.actors()) do if not x.dead and x.spr then busy[x.spr] = true end end
    for _, u in ipairs(used or {}) do busy[u] = true end
    local free = {}
    for _, sp in ipairs(list) do if not busy[sp] then free[#free + 1] = sp end end
    return pick(#free > 0 and free or list)
end

local function toss(el, x, y, dir)
    local nut = sprite(el.toss)
    if not nut then return end
    local W = E.W()
    for k = 1, math.random(3, (el.toss_n or 6)) do
        local tx = math.max(0.02 * W, math.min(0.98 * W, x + (math.random() < 0.7 and dir or -dir) * rnd(0.03, 0.2) * W))
        -- now and then candy among the pepernoten (René's gag 4)
        local spr = (el.toss_candy and math.random() < (el.candy_chance or 0.2)) and sprite(pick(el.toss_candy)) or nut
        mp.add_timeout(0.05 * k, function()
            fly(spr, x, y, tx, E.H() - spr.h / 2, rnd(0.6, 1.0), function() lay_nut(spr, tx, el) end)
        end)
    end
end

-- ── a person in a scene: walks, stands, cheers; the director tells it what to do ──────────────

local function person(el, spr, x, dir, ground)
    local a = { el = el, spr = spr, steps = {}, tc = 0, x = x, dir = dir, v = walk_v(spr), sint = "person" }
    a.ground = ground or E.H()
    a.idle = "idle"
    function a.go(steps) a.steps = steps end
    function a.update(dt, t)
        hush(a)
        if a.dead then return false end
        local frame = run_steps(a, dt)
        if not frame then
            if a.cheering and a.spr.clips[a.cheering] then
                -- cheers on and off (the clip once, a short rest, again)
                a.ct = (a.ct or rnd(0, 1)) + dt
                local L = clip_len(a.spr, a.cheering)
                local per = L + (a.rest or 0.6)
                local k = a.ct % per
                frame = k < L and clip_frame(a.spr, a.cheering, k) or clip_frame(a.spr, a.idle, t)
            else
                frame = clip_frame(a.spr, a.idle, t)
            end
        end
        local y = a.ground
        if a.yf then y = a.yf(a) end
        if a.hidden then      -- inside somewhere (the school, a chimney): drawn off screen
            a.cx = a.x
            if a.listed or a.carry then return true, { { spr = a.spr, frame = frame, variant = false, x = -10000, y = -10000 } } end
            return true, -10000, -10000, frame, false
        end
        local l = layer(a.spr, frame, a.dir < 0, a.x, y)
        a.cx = a.x
        if a.carry then      -- on his back, over the shoulder; a bag with someone in it wriggles
            local u, c = unit(a.spr), a.carry
            local wr = a.wriggle and (math.sin(t * 9) * 0.06 + math.max(0, math.sin(t * 2.3)) * math.sin(t * 23) * 0.05) * u or 0
            local cx = a.x - a.dir * (a.carry_back or 0.35) * u + wr
            if a.carry_front then    -- in his arms, in front of him (a crate, a pile of presents)
                local bob = math.abs(math.sin(t * 6)) * 0.03 * u
                return true, { l, { spr = c, frame = 0, variant = false, x = a.x + a.dir * 0.25 * u - c.w / 2, y = y - 0.75 * u - c.h - bob } }
            end
            return true, { { spr = c, frame = 0, variant = a.dir < 0 and not a.carry_fixed, x = cx - c.w / 2, y = y - 1.45 * u - c.h * 0.55 - math.abs(wr) }, l }
        end
        if a.bike then          -- pushing his bike: on the ground beside him, front wheel ahead
            local u, bk = unit(a.spr), a.bike
            return true, { l, { spr = bk, frame = 0, variant = a.dir < 0, x = a.x + a.dir * (a.bike_ahead or 0.45) * u - bk.w / 2, y = y - bk.h } }
        end
        if a.listed then return true, { l } end     -- (added with layers for a carried sack: always a list)
        return true, l.x, l.y, l.frame, l.variant
    end
    a.leave = function() a.dead = true end
    return a
end

-- ── the telescope ───────────────────────────────────────────────────────────

local function kid_sprites(el)
    local list = {}
    for _, n in ipairs(el.kids or {}) do if sprite(n) then list[#list + 1] = sprite(n) end end
    return list
end

function S.telescope(el, lens, h)
    local kids = kid_sprites(el)
    local glass = sprite(el.glass or "spyglass")
    if #kids == 0 or not lens or not glass then return nil end
    local W, H = E.W(), E.H()
    local spr = pick(kids)
    local u = unit(spr)
    local a = { el = el, spr = spr, steps = {}, tc = 0, layers = 3, unique = true, sint = "telescope" }
    a.v = walk_v(spr)
    a.dir = math.random() < 0.5 and 1 or -1
    a.x = a.dir > 0 and -u or W + u
    local stand = E.free_x(0.25 * W, 0.75 * W)
    local looking, lens_t, lens_clip = false, nil, nil
    local wrong = math.random() < (el.wrong_way or 0.3)
    local function look(clip, dur, after)
        a.steps[#a.steps + 1] = { clip = "idle", dur = dur, on_start = function()
            looking, lens_t, lens_clip = true, now(), clip
        end, on_end = function()
            looking, lens_t = false, nil
            if after then after() end
        end }
    end
    a.steps = { { clip = "walk", walk_to = stand }, { clip = "idle", dur = rnd(0.6, 1.2) } }
    -- (it looks out to the side with more room: the view comes up over there)
    local out = stand < W / 2 and 1 or -1
    if wrong then
        a.steps[#a.steps + 1] = { clip = "idle", dur = 0.3, face = -out }
        look("sea", 3.5, function() say(a, pick(el.lines_nothing or { "Niks..." }), 2) end)
        a.steps[#a.steps + 1] = { clip = "turn_side", face = out }
    else
        a.steps[#a.steps + 1] = { clip = "idle", dur = 0.3, face = out }
    end
    look("look", clip_len(lens, "look") + 1.5, function()
        say(a, pick(el.lines or { "De stoomboot!" }), 3.5)
    end)
    a.steps[#a.steps + 1] = { clip = "cheer" }
    a.steps[#a.steps + 1] = { clip = "cheer" }
    a.steps[#a.steps + 1] = { clip = "idle", dur = 1.5 }
    a.steps[#a.steps + 1] = { clip = spr.clips.skip and "skip" or "walk", walk_to = out > 0 and W + 1.5 * u or -1.5 * u,
                              v = a.v * 1.4, on_end = function() a.dead = true end }
    function a.update(dt, t)
        hush(a)
        if a.dead then return false end
        local frame = run_steps(a, dt)
        if not frame then frame = clip_frame(spr, "idle", t) end
        local mirror = a.dir < 0
        local L = { layer(spr, frame, mirror, a.x, H) }
        if looking then
            -- the spyglass at its eye, pointing out; the view above, on that side, a little unsteady
            local ex, ey = a.x + a.dir * 0.22 * u, H - 2.25 * u
            local gx = a.dir > 0 and ex or ex - glass.w
            L[2] = { spr = glass, frame = 0, variant = mirror, x = gx, y = ey - glass.h / 2 }
            local tl = now() - lens_t
            local f = clip_frame(lens, lens_clip, tl)
            local cx = math.max(lens.w * 0.6, math.min(W - lens.w * 0.6, a.x + a.dir * (0.18 * W + lens.w / 2)))
            local cy = H * 0.08 + lens.h / 2
            local wob = math.max(0, 1 - tl / 2.5)                         -- steadier once it found it
            cx = cx + math.sin(tl * 3.1) * 0.01 * H * (0.3 + wob) + math.sin(tl * 7.3) * 0.004 * H
            cy = cy + math.sin(tl * 2.3 + 1) * 0.008 * H * (0.3 + wob)
            L[3] = { spr = lens, frame = f, variant = false, x = cx - lens.w / 2, y = cy - lens.h / 2 }
        end
        a.sx, a.sy, a.cx = L[1].x, L[1].y, a.x
        return true, L
    end
    a.leave = function() a.dead = true end
    return a
end

-- ── the arrival ─────────────────────────────────────────────────────────────

-- where the riders stand on the baked boat (tools/bake/recipes/steamboat_full.json), in boat units from
-- its origin (the keel, the middle): x forward (the boat faces right), up
local BOAT_W, BOAT_H = 437 / 47.0, 6.0
local function deck(x, d) return { (x - 0.5) * BOAT_W, (0.97 - d) * BOAT_H } end
local RIDERS = { sint = deck(0.74, 0.63), aft = deck(0.13, 0.62), roof = deck(0.56, 0.44) }

local stage_next = { harbour = "townhall", townhall = "school" }

local function crowd(el, side, xs, dir_face)
    local list = {}
    local names = el.crowd or {}
    for i, x in ipairs(xs) do
        local spr = sprite(names[(i + math.random(#names)) % #names + 1])
        if spr and E.free_ids() > 4 then
            local p = person(el, spr, side > 0 and E.W() + unit(spr) * (1 + i) or -unit(spr) * (1 + i), -side)
            p.uncounted = true
            p.go({ { clip = "walk", walk_to = x }, { clip = "idle", dur = 0.2, face = dir_face } })
            if E.add(p, el) then list[#list + 1] = p end
        end
    end
    return list
end

-- the crowd cheers (lines one at a time), then waves goodbye and walks off
local function cheer(list, on) for _, p in ipairs(list) do p.cheering = on and (p.spr.clips.cheer and "cheer") or nil end end
local function crowd_says(list, lines)
    local p = list[math.random(math.max(1, #list))]
    if p and not p.dead then say(p, pick(lines), 2.2) end
end
local function crowd_off(list, side)
    for _, p in ipairs(list) do
        if not p.dead then
            p.cheering = nil
            p.go({ { clip = "idle", dur = rnd(0, 1.5) },
                   { clip = "walk", walk_to = side > 0 and E.W() + 2 * unit(p.spr) or -2 * unit(p.spr),
                     on_end = function() p.dead = true end } })
        end
    end
end

-- a Piet who threw pepernoten at the crowd: a handful from his hand
local function throw_nuts(p, list, n)
    local pn = sprite("pepernoot")
    if not pn then return end
    local u = unit(p.spr)
    for k = 1, n do
        local q = list[math.random(math.max(1, #list))]
        local tx = q and q.x or p.x + p.dir * rnd(2, 5) * u
        mp.add_timeout(0.08 * k, function()
            local lx = tx + rnd(-0.4, 0.4) * u
            fly(pn, p.x + p.dir * 0.4 * u, p.ground - 1.9 * u, lx, E.H() - pn.h / 2, rnd(0.7, 1.0), function() lay_nut(pn, lx) end)
        end)
    end
end

-- the cast walking on: handed on to the screen next door (the next stage), or on here after a pause
local function walk_on(dir_, el, stage, cast)
    local nxt = stage_next[stage]
    for _, p in ipairs(cast) do
        p.cheering = nil
        p.go({ { clip = "walk", walk_to = dir_ > 0 and E.W() + 2 * unit(p.spr) or -2 * unit(p.spr),
                 on_end = function() p.dead = true end } })
    end
    if nxt then S.queue = { stage = nxt, dir = dir_, at = now() + 6 } end
    return nxt
end

local function new_cast(el, spr_name, x, y, dir, layers)
    local spr = sprite(spr_name)
    if not spr then return nil end
    local p = person(el, spr, x, dir, y)
    p.uncounted, p.layers, p.listed = true, layers, layers and true or nil
    if E.add(p, el) then return p end
end

-- harbour: the boat is the act's actor; everyone else is added uncounted
local function harbour(el, boat, h)
    local W, H = E.W(), E.H()
    local ub = unit(boat)
    local a = { el = el, spr = boat, tc = 0, unique = true, sint = "intocht" }
    a.dir = (h and h.dir) or (math.random() < 0.5 and 1 or -1)
    local dir = a.dir
    local half = 0.5 * BOAT_W * ub
    a.x = dir > 0 and -half - 0.1 * W or W + half + 0.1 * W
    local mark = dir > 0 and math.max(half + 0.03 * W, 0.38 * W) or math.min(W - half - 0.03 * W, 0.62 * W)
    local ground = H + 1.1 * ub                   -- the keel below the edge: in the water
    local v = walk_v(boat)
    local overshoot = math.random() < (el.overshoot or 0.35)
    local target = overshoot and mark + dir * 2.5 * ub or mark
    local clip, ph, pt = "walk", "wait", 0       -- phase and its time
    -- the breakdown: halfway in the engine dies (no smoke), the Monteurpiet swims out, climbs aboard,
    -- bangs on it with his spanner - klong! - a big puff, and on they go (he rides along and comes ashore)
    local breakdown = math.random() < (el.breakdown or 0.35) and sprite(el.monteur or "piet_monteur_s") ~= nil
    -- (where: the whole boat on screen, short of its mark)
    local stall_x = dir > 0 and math.min(mark - 0.08 * W, math.max(half + 0.02 * W, mark - 0.2 * W))
                            or math.max(mark + 0.08 * W, math.min(W - half - 0.02 * W, mark + 0.2 * W))
    local monteur, poof_t = nil, nil
    local quay_x = mark + dir * (half + 0.4 * ub) -- the quay starts past the bow
    local far = dir > 0 and W or 0
    -- the crowd on the quay, facing the water
    local n = math.random(range(el.crowd_n, 3))
    local xs = {}
    for i = 1, n do xs[i] = quay_x + (far - quay_x) * (0.15 + 0.8 * (i - 0.5) / n) + rnd(-0.03, 0.03) * W end
    local folk = crowd(el, dir, xs, -dir)
    local cast = {}
    local plank                                   -- the gangplank: {x0, y0, x1, y1}
    local function pos(r) return a.x + dir * r[1] * ub, ground - r[2] * ub end
    local function boat_spr(name) local s = sprite(name) if s then a.spr = s end end
    local ev = {}                                 -- the script: {at (phase time), fn}
    local function go(p) ph, pt = p, 0 end
    function a.update(dt, t)
        hush(a)
        pt = pt + dt
        if ph == "wait" then                      -- the crowd walks up first
            clip = "walk"
            if pt > (el.wait or 3) then go("in"); crowd_says(folk, el.lines_see or { "Daar is de stoomboot!" }) end
        elseif ph == "in" and breakdown and (a.x - stall_x) * dir >= 0 then
            breakdown = false
            go("stall")
            say(a, "Puf... puf... puf...", 2.5)
        elseif ph == "stall" then
            clip = "stall"
            if pt > 3 and not a.oh then a.oh = true; crowd_says(folk, el.lines_stall or { "Oh nee!" }) end
            if pt > 5 and not monteur then
                -- he swims out from the quay: his head in the water, strokes splashing
                local ms = sprite(el.monteur or "piet_monteur_s")
                local mu = unit(ms)
                monteur = new_cast(el, el.monteur or "piet_monteur_s", far + dir * 0.5 * mu, H + 1.55 * mu, -dir)
                if monteur then
                    local q = monteur
                    q.swim = true
                    local roof = deck(0.28, 0.44)
                    local function on_boat() return a.x + dir * roof[1] * ub, ground - roof[2] * ub end
                    q.yf = function(m)
                        if m.swim then
                            local bow = a.x + dir * (half + 0.3 * ub)
                            local tn = now()
                            m.sv = m.sv or math.max(1.2 * m.v, math.abs(m.x - bow) / (el.swim_s or 8))
                            m.x = m.x - dir * m.sv * math.min(0.2, tn - (m.lt or tn))
                            m.lt = tn
                            if (m.x - bow) * dir <= 0 then
                                m.swim, m.climb_t = false, now()
                                say(m, pick(el.lines_monteur or { "Ik kom eraan!" }), 1.8)
                            end
                            return H + 1.55 * mu + math.sin(now() * 6) * 0.06 * mu
                        end
                        local rx, ry = on_boat()
                        if m.climb_t then
                            local s2 = math.min(1, (now() - m.climb_t) / 1.2)
                            local x0 = a.x + dir * (half + 0.3 * ub)
                            m.x = x0 + (rx - x0) * s2
                            if s2 >= 1 then m.climb_t = nil; m.on_roof = true; m.go(m.fix_steps) end
                            return (H + 1.55 * mu) + (ry - H - 1.55 * mu) * s2 - math.sin(math.pi * s2) * 1.5 * ub
                        end
                        m.x = rx
                        return ry
                    end
                    q.fix_steps = {
                        { clip = "idle", dur = 0.5, face = -dir },
                        { clip = "bang", on_start = function() say(q, "Klong!", 1) end },
                        { clip = "bang", on_start = function() say(q, "Klong!", 1) end },
                        { clip = "fix", on_start = function() say(q, pick(el.lines_fix or { "Even kijken..." }), 1.8) end },
                        { clip = "bang", on_start = function() say(q, "KLONG!", 1.2) end,
                          on_end = function() poof_t = now(); say(a, "POEF!", 1.5); go("in") end },
                        { clip = "idle", dur = 0.6, face = dir }, { clip = "wave" } }
                    q.go({ { clip = "idle", dur = 999 } })    -- (swimming: the yf moves him)
                    q.ass = safe_ass(function(out)             -- strokes splashing round his head
                        if not q.swim or q.dead then return end
                        for k = 0, 2 do
                            local ph2 = (now() * 2.2 + k / 3) % 1
                            out[#out + 1] = string.format("{\\an5\\pos(%d,%d)\\bord1\\shad0\\1c&HF0D8A0&\\3c&H805020&\\1a&H%02X&\\p1}m 0 0 b 5 0 5 7 0 7 b -5 7 -5 0 0 0{\\p0}",
                                q.x + dir * (0.3 + 0.2 * k) * mu, H - 0.15 * mu - math.sin(ph2 * math.pi) * 0.35 * mu, math.floor(255 * ph2))
                        end
                    end)
                end
            end
        elseif ph == "in" then
            local d = target - a.x
            local sp = v * math.max(0.25, math.min(1, math.abs(d) / (2.5 * ub)))
            if math.abs(d) <= sp * dt then
                a.x = target
                if overshoot then
                    overshoot = false
                    target = mark
                    say(a, pick(el.lines_oops or { "Oeps!" }), 2)
                    go("astern")
                else
                    go("moored")
                    say(a, "Toet toet!", 2.5)
                    cheer(folk, true)
                end
            else
                a.x = a.x + dir * sp * dt
            end
            if ph == "in" and pt > 2 and math.random() < dt * 0.15 then crowd_says(folk, el.lines_wait or { "Dag Sinterklaas!" }) end
        elseif ph == "astern" then
            clip = "back"
            local d = target - a.x
            local sp = 0.5 * v
            if pt < 1.2 then sp = 0 clip = "idle" end
            if math.abs(d) <= sp * dt then
                a.x = target
                go("moored")
                say(a, "Toet toet!", 2.5)
                cheer(folk, true)
            else
                a.x = a.x - dir * sp * dt
            end
        elseif ph == "moored" then
            clip = pt < 2.5 and "idle" or (pt < 2.5 + 2 * clip_len(a.spr, "wave") and "wave" or "idle")
            if pt > 2.6 and not a.waved then a.waved = true; crowd_says(folk, el.lines_hello or { "Dag Sinterklaas!" }) end
            if pt > 2.5 + 2 * clip_len(a.spr, "wave") + 0.5 then go("roof") end
        elseif ph == "roof" and pt >= 0 and not a.roof_done then
            a.roof_done = true
            clip = "idle"
            boat_spr("boat_sint2")
            local rx, ry = pos(RIDERS.roof)
            local p = new_cast(el, el.piet_roof or "piet_cs", rx, ry, dir)
            if p then
                cast[#cast + 1] = p
                local lx = quay_x + dir * 0.5 * ub
                local t0
                p.yf = function(q)
                    t0 = t0 or now()
                    local s = math.min(1, (now() - t0) / 1.0)
                    q.x = rx + (lx - rx) * s
                    if s >= 1 then q.yf, q.ground = nil, H return H end
                    return ry + (H - ry) * s - math.sin(math.pi * s) * 1.2 * ub
                end
                p.go({ { clip = "hop" }, { clip = "idle", dur = 0.5, face = -dir } })
                say(p, "Hop!", 1.2)
            end
            if monteur and monteur.on_roof and not monteur.dead then
                -- the Monteurpiet comes ashore too, a moment after
                local m = monteur
                mp.add_timeout(1.0, function()
                    if m.dead then return end
                    local x0, y0 = m.x, ground - deck(0.28, 0.44)[2] * ub
                    local lx = quay_x + dir * 2.6 * ub
                    local t1 = now()
                    m.yf = function(q)
                        local s2 = math.min(1, (now() - t1) / 1.2)
                        q.x = x0 + (lx - x0) * s2
                        if s2 >= 1 then q.yf, q.ground = nil, H return H end
                        return y0 + (H - y0) * s2 - math.sin(math.pi * s2) * 1.6 * ub
                    end
                    m.go({ { clip = "hop" }, { clip = "idle", dur = 0.5, face = -dir } })
                end)
                cast[#cast + 1] = m
            end
            ev = { { at = 2.2, fn = function() go("aft") end } }
        elseif ph == "aft" and not a.aft_done then
            a.aft_done = true
            boat_spr("boat_sint1")
            local rx, ry = pos(RIDERS.aft)
            local p = new_cast(el, el.piet_aft or "piet_bs", rx, ry, dir)
            if p then
                cast[#cast + 1] = p
                local wet = math.random() < (el.splash or 0.5)
                local up = p.spr
                local pu = unit(up)
                local t0
                if wet then
                    -- the wrong way: off the stern, into the water
                    local lx = a.x - dir * (half + 1.2 * ub)
                    p.dir = -dir
                    p.yf = function(q)
                        t0 = t0 or now()
                        local s = (now() - t0) / 1.1
                        if s < 1 then
                            q.x = rx + (lx - rx) * s
                            return ry + (H + 2.2 * pu - ry) * s - math.sin(math.pi * math.min(s, 1)) * 1.0 * ub
                        end
                        if not q.splashed then
                            q.splashed = true
                            q.drops = { x = lx, y = H, t = now() }
                            say(q, "Plons!", 1.6)
                        end
                        local w = now() - t0 - 1.1
                        if w < 1.5 then return H + 2.4 * pu end                     -- under
                        if w < 4.5 then                                             -- head up, bobbing
                            if not q.brr then q.brr = true; say(q, pick(el.lines_wet or { "Brrr!" }), 2) end
                            return H + 1.6 * pu + math.sin(w * 4) * 0.08 * pu
                        end
                        if w < 5.3 then                                             -- out, onto the quay side
                            local s2 = (w - 4.5) / 0.8
                            return H + 1.6 * pu * (1 - s2) - math.sin(math.pi * s2) * 0.8 * pu
                        end
                        q.yf, q.ground = nil, H
                        q.dripping = now() + 8
                        q.dir = dir
                        return H
                    end
                    p.go({ { clip = "hop" }, { clip = "idle", dur = 5.3 },
                           { clip = "walk", walk_to = quay_x + dir * 1.6 * ub, v = p.v * 1.2 },
                           { clip = "idle", dur = 0.3, face = -dir } })
                else
                    local lx = quay_x + dir * 1.6 * ub
                    p.yf = function(q)
                        t0 = t0 or now()
                        local s = math.min(1, (now() - t0) / 1.6)
                        q.x = rx + (lx - rx) * s
                        if s >= 1 then q.yf, q.ground = nil, H return H end
                        return ry + (H - ry) * s - math.sin(math.pi * s) * 2.2 * ub
                    end
                    p.go({ { clip = "hop" }, { clip = "idle", dur = 0.5, face = -dir } })
                    say(p, "Hoepla!", 1.4)
                end
                -- drops off him (ASS circles), while he's wet
                p.ass = safe_ass(function(out)
                    local d = p.drops
                    if d and now() - d.t < 1.2 then          -- the splash
                        local s = (now() - d.t) / 1.2
                        for k = 0, 9 do
                            local ang = math.pi * (0.1 + 0.8 * k / 9)
                            local r = s * 0.12 * H
                            local x = d.x + math.cos(ang) * r
                            local y = d.y - math.sin(ang) * r * 1.4 + s * s * 0.08 * H
                            out[#out + 1] = string.format("{\\an5\\pos(%d,%d)\\bord1\\shad0\\1c&HF0D8A0&\\3c&H805020&\\1a&H%02X&\\p1}m 0 0 b 6 0 6 9 0 9 b -6 9 -6 0 0 0{\\p0}",
                                x, y, math.floor(255 * s))
                        end
                    end
                    if p.dripping and now() < p.dripping and not p.dead then
                        local u2 = unit(p.spr)
                        for k = 0, 2 do
                            local q = (now() * 1.3 + k / 3) % 1
                            out[#out + 1] = string.format("{\\an5\\pos(%d,%d)\\bord1\\shad0\\1c&HF0D8A0&\\3c&H805020&\\p1}m 0 0 b 4 0 4 6 0 6 b -4 6 -4 0 0 0{\\p0}",
                                p.x + (k - 1) * 0.25 * u2, H - (1.4 - 1.3 * q) * u2)
                        end
                    end
                end)
            end
            ev = { { at = (p and p.yf and 7.5) or 3, fn = function() go("sint") end } }
        elseif ph == "sint" and not a.sint_done then
            a.sint_done = true
            boat_spr("boat_empty")
            local rx, ry = pos(RIDERS.sint)
            local gx = quay_x + dir * 0.9 * ub
            plank = { rx - dir * 0.3 * ub, ry, gx + dir * 0.4 * ub, H }
            local p = new_cast(el, el.sint or "sint_s", rx, ry, dir)
            if p then
                cast[#cast + 1] = p
                a.sint_p = p
                p.yf = function(q)        -- down the plank
                    local s = math.max(0, math.min(1, (q.x - rx) / (gx - rx)))
                    if s >= 1 then q.yf = nil return H end
                    return ry + (H - ry) * s
                end
                p.go({ { clip = "walk", walk_to = gx, v = p.v * 0.7 },
                       { clip = "turn_front", on_end = function()
                           say(p, pick(el.lines_sint or { "Dag allemaal!" }), 3)
                           crowd_says(folk, { "Hoera!!" })
                       end },
                       { clip = "wave" }, { clip = "nod" }, { clip = "idle", dur = 1 } })
            end
            ev = { { at = 3.5, fn = function()
                       -- the Pieten throw pepernoten at the crowd
                       for _, q in ipairs(cast) do
                           if q ~= a.sint_p and q.spr.clips.throw then
                               q.go({ { clip = "throw", face = dir, on_start = function()
                                   mp.add_timeout(0.6, function() throw_nuts(q, folk, 5) end)
                               end }, { clip = "idle", dur = 1 } })
                           end
                       end
                   end },
                   { at = 11, fn = function() plank = nil; go("on") end } }
        elseif ph == "on" and not a.on_done then
            a.on_done = true
            cheer(folk, false)
            crowd_says(folk, el.lines_bye or { "Dag Sint!" })
            local nxt = walk_on(dir, el, "harbour", cast)
            ev = { { at = 3, fn = function() crowd_off(folk, dir) end },
                   { at = 5, fn = function() say(a, "Toet!", 1.5); go("off") end } }
            if not nxt then S.queue = nil end
        elseif ph == "off" then
            clip = "walk"
            a.x = a.x + dir * v * math.min(1, pt / 3) * dt
            if (dir > 0 and a.x - half > W) or (dir < 0 and a.x + half < 0) then a.dead = true end
        end
        if ph ~= "wait" and ph ~= "in" and ph ~= "astern" and ph ~= "off" and ph ~= "stall" then clip = clip == "wave" and "wave" or "idle" end
        for i = #ev, 1, -1 do
            local e = ev[i]
            if pt >= e.at then table.remove(ev, i); e.fn() end
        end
        if a.dead then return false end
        local frame = clip_frame(a.spr, clip, ph == "moored" and math.max(0, pt - 2.5) % (clip_len(a.spr, "wave") + 0.01) or t)
        local l = layer(a.spr, frame, dir < 0, a.x, ground)
        a.cx = a.x
        return true, l.x, l.y, l.frame, l.variant
    end
    -- the gangplank, drawn under the people; the big puff when the engine starts again
    a.ass = safe_ass(function(out)
        if poof_t and now() - poof_t < 2.5 then
            local s2 = (now() - poof_t) / 2.5
            local fx_ = a.x + dir * (0.40 - 0.5) * BOAT_W * ub
            local fy_ = ground - (0.97 - 0.04) * BOAT_H * ub
            for k = 0, 5 do
                local r = (0.25 + 0.9 * s2) * ub * (1 - k * 0.1)
                local x = fx_ - dir * k * 0.35 * ub * s2 + math.sin(k * 2.1) * 0.3 * ub
                local y = fy_ - (0.4 + 2.2 * s2) * ub * (1 + k * 0.25)
                out[#out + 1] = string.format("{\\an7\\pos(%d,%d)\\bord0\\shad0\\blur3\\1c&H505050&\\1a&H%02X&\\p1}%s{\\p0}",
                    x, y, math.floor(40 + 200 * s2), circle(r))
            end
        end
        if not plank then return end
        local x0, y0, x1, y1 = plank[1], plank[2], plank[3], plank[4]
        local th = 0.012 * H
        out[#out + 1] = string.format("{\\an7\\pos(0,0)\\bord2\\shad0\\1c&H2A5A8C&\\3c&H10203A&\\p1}m %d %d l %d %d l %d %d l %d %d{\\p0}",
            x0, y0, x1, y1, x1, y1 + th, x0, y0 + th)
    end)
    a.leave = function() go("off") end
    return a
end

-- town hall / school: a building rises behind (when its art is there), Sint and the Pieten walk in
local function visit(el, stage, h)
    local W, H = E.W(), E.H()
    local dir = (h and h.dir) or (math.random() < 0.5 and 1 or -1)
    local bspr = stage == "townhall" and sprite(el.townhall or "townhall") or one_of(el.school or "school")
    local sint = sprite(el.sint or "sint_s")
    if not sint then return nil end
    local a = { el = el, spr = bspr or sint, tc = 0, unique = true, sint = "intocht", backdrop = 1 }
    local bx = W * (dir > 0 and 0.6 or 0.4)
    local rise = 0
    local folk = {}
    local n = math.random(range(el.crowd_n, 3))
    local xs = {}
    for i = 1, n do xs[i] = W * (0.1 + 0.8 * (i - 0.5) / n) + rnd(-0.03, 0.03) * W end
    folk = crowd(el, -dir, xs, nil)
    local cast = {}
    local function enter(name, x, delay)
        local p = new_cast(el, name, dir > 0 and -unit(sprite(name) or sint) * (1 + delay) or W + unit(sprite(name) or sint) * (1 + delay), H, dir)
        if p then
            p.go({ { clip = "walk", walk_to = x }, { clip = "idle", dur = 0.3, face = -dir } })
            cast[#cast + 1] = p
        end
        return p
    end
    local ph, pt = "rise", 0
    local s_p, ev = nil, {}
    function a.update(dt, t)
        pt = pt + dt
        if ph == "rise" then
            rise = math.min(1, pt / 3)
            if pt > 3 then
                ph, pt = "come", 0
                s_p = enter(el.sint or "sint_s", bx, 0)
                enter(el.piet_roof or "piet_cs", bx - dir * 0.12 * W, 1.2)
                enter(el.piet_aft or "piet_bs", bx + dir * 0.12 * W, 2.4)
                for _, f in ipairs(folk) do f.dir = dir > 0 and (f.x < bx and 1 or -1) or (f.x < bx and 1 or -1) end
                cheer(folk, true)
                crowd_says(folk, el.lines_hello or { "Dag Sinterklaas!" })
            end
        elseif ph == "come" and s_p and not s_p.steps[1] then
            ph, pt = "show", 0
            if stage == "townhall" and bspr then
                -- Sint on the balcony: in at the door, up there a moment later
                local by = H - (bspr.h * (el.balcony or 0.52))
                s_p.go({ { clip = "turn_front" }, { clip = "idle", dur = 0.4, on_end = function()
                            s_p.yf = function() return by end
                        end },
                         { clip = "wave" }, { clip = "wave" }, { clip = "nod" },
                         { clip = "idle", dur = 1.5, on_end = function() s_p.yf = nil end } })
                ev = { { at = 2, fn = function() say(s_p, pick(el.lines_balcony or { "Dag kinderen!" }), 3) end } }
            elseif bspr then
                -- the school: Sint goes in (gone a moment), comes out again, the kids run out behind him
                s_p.go({ { clip = "turn_front" }, { clip = "idle", dur = 0.3, on_end = function() s_p.hidden = true end },
                         { clip = "idle", dur = 4, on_end = function()
                             s_p.hidden = false
                             say(s_p, pick(el.lines_school or { "Dag kinderen!" }), 3)
                             local names = el.school_kids or el.crowd or {}
                             for i = 1, math.random(range(el.school_n, 3)) do
                                 mp.add_timeout(0.5 + 0.45 * i, function()
                                     local spr = sprite(names[math.random(math.max(1, #names))])
                                     if not spr or a.dead or E.free_ids() <= 4 then return end
                                     local side = (i % 2 == 0) and 1 or -1
                                     local k = person(el, spr, bx + rnd(-0.02, 0.02) * W, side)
                                     k.uncounted = true
                                     k.go({ { clip = "walk", walk_to = bx + side * rnd(0.12, 0.3) * W },
                                            { clip = "idle", dur = 0.2, face = -side } })
                                     if E.add(k, el) then k.cheering = k.spr.clips.cheer and "cheer"; folk[#folk + 1] = k end
                                 end)
                             end
                         end },
                         { clip = "wave" }, { clip = "nod" } })
                ev = {}
            else
                s_p.go({ { clip = "turn_front" }, { clip = "wave" }, { clip = "nod" } })
            end
            for _, q in ipairs(cast) do
                if q ~= s_p and q.spr.clips.throw then
                    ev[#ev + 1] = { at = rnd(2, 5), fn = function()
                        q.go({ { clip = "throw", face = q.x < W / 2 and 1 or -1, on_start = function()
                            mp.add_timeout(0.6, function() throw_nuts(q, folk, 4) end)
                        end }, { clip = "idle", dur = 1 } })
                    end }
                end
            end
            ev[#ev + 1] = { at = 12, fn = function()
                cheer(folk, false)
                crowd_says(folk, el.lines_bye or { "Dag Sint!" })
                walk_on(dir, el, stage, cast)
                ph = "sink"
            end }
            ev[#ev + 1] = { at = 15, fn = function() crowd_off(folk, -dir) end }
        elseif ph == "sink" then
            if pt > 18 then rise = math.max(0, rise - dt / 3) end
            if pt > 22 then a.dead = true end
        end
        for i = #ev, 1, -1 do
            local e = ev[i]
            if pt >= e.at then table.remove(ev, i); e.fn() end
        end
        if a.dead then return false end
        if not bspr then return true, -10000, -10000, 0, false end
        local l = layer(bspr, 0, false, bx, H + bspr.h * (1 - rise))
        a.cx = bx
        return true, l.x, l.y, l.frame, l.variant
    end
    a.leave = function() ph, pt = "sink", 17 end
    return a
end

-- ── meetings (René 2026-12-03): a kid meets a Piet (he throws candy), Sint (the kids sing; sometimes he
-- gives a present), or another kid (they swap a surprise, a poem scroll pops up). No balloons: all shown.
-- One scene per element (theme.json "meet", with = piet | sint | kid); the director is an invisible actor
-- that holds the element's groups (one Sint in the room) while its cast is on.

-- which clip frame fr belongs to (for the tracked hand)
local function clip_of(spr, fr, names)
    for _, n in ipairs(names) do
        local c = spr.clips[n]
        if c and fr >= c.start and fr < c.start + c.count then return c end
    end
end

-- a kid in a meeting: a person that can hold a thing in its tracked left hand, and sing (notes rise)
local function kid_person(el, spr, x, dir)
    local p = person(el, spr, x, dir)
    p.uncounted, p.layers, p.ph = true, 3, rnd(0, 6.28)
    local notes = {}
    for _, n in ipairs(el.notes or {}) do if sprite(n) then notes[#notes + 1] = sprite(n) end end
    p.note = #notes > 0 and pick(notes) or nil
    local base = p.update
    p.passed = {}
    function p.update(dt, t)
        local s = p.steps[1]
        -- walking past a pepernoot on the ground: now and then it stops and picks it up (the PickUp clip)
        if s and s.clip == "walk" and p.spr.clips.give and not p.picking then
            for _, n in ipairs(S.nuts) do
                if not n.dead and not p.passed[n] and math.abs(n.x - p.x) < 0.25 * unit(p.spr) then
                    p.passed[n] = true
                    if math.random() < (el.pick_chance or 0.1) then
                        p.picking = true
                        table.insert(p.steps, 1, { clip = "give", face = p.dir, on_end = function()
                            n.dead, p.picking = true, nil
                            if not p.hold then p.hold = n.spr end
                        end })
                        s = p.steps[1]
                    end
                    break
                end
            end
        end
        local ok, lx, ly, fr, var = base(dt, t)
        if not ok then return false end
        local L = { { spr = p.spr, frame = fr, variant = var, x = lx, y = ly } }
        local u = unit(p.spr)
        if p.hold then
            local c = clip_of(p.spr, fr, { s and s.clip or p.idle, "cheer", p.idle, "idle", "walk", "give", "sing" })
            local tr = c and c.track and c.track["hand.l"]
            local q = tr and tr[fr - c.start + 1]
            if q then
                local hx = var and (p.x - q[1]) or (p.x + q[1])
                L[2] = { spr = p.hold, frame = 0, variant = var, x = hx - p.hold.w / 2, y = p.ground + q[2] - p.hold.h * 0.6 }
            end
        end
        if p.singing and p.note then
            local k = (t * 0.45 + p.ph) % 1
            if k < 0.8 then
                L[3] = { spr = p.note, frame = 0, variant = false,
                         x = p.x + math.sin(t * 2 + p.ph) * 0.15 * u - p.note.w / 2, y = p.ground - 2.3 * u - k * 1.2 * u }
            end
        end
        p.sx, p.sy = lx, ly
        return true, L
    end
    return p
end

local function sprites_of(names)
    local list = {}
    for _, n in ipairs(names or {}) do if sprite(n) then list[#list + 1] = sprite(n) end end
    return list
end

function S.meet(el, _, h)
    local W, H = E.W(), E.H()
    local kids = sprites_of(el.kids)
    local with = el.with or "piet"
    if #kids == 0 or E.free_ids() < 10 then return nil end
    local thing = function(list) local l = sprites_of(list); return #l > 0 and pick(l) or nil end
    local side = math.random() < 0.5 and 1 or -1          -- the kid(s) come from this side's far edge
    local mx = E.free_x(0.3 * W, 0.7 * W)
    local cast, kidlist, other = {}, {}, nil
    local a = { el = el, spr = ks or kids[1], sint = "meet", director = true }
    local function enter(p) if E.add(p, el) then cast[#cast + 1] = p; return p end end
    local function off(p, d)
        if p.dead then return end
        p.cheering, p.singing = nil, nil
        p.go({ { clip = "walk", walk_to = d > 0 and W + 2 * unit(p.spr) or -2 * unit(p.spr), on_end = function() p.dead = true end } })
    end
    -- the kids: one, or a few for Sint, side by side
    local n = with == "sint" and math.random(1, el.max_kids or 3) or 1
    local ks = pick_new(kids)
    local uk = unit(ks)
    local used = { ks }
    for i = 1, n do
        local spr = i == 1 and ks or pick_new(kids, used)
        used[#used + 1] = spr
        local stand = mx - side * (1.1 * uk + (i - 1) * 0.9 * uk)
        local p = kid_person(el, spr, side > 0 and -uk * (1.5 + i) or W + uk * (1.5 + i), side)
        p.go({ { clip = "walk", walk_to = stand }, { clip = "idle", dur = 0.2, face = side } })
        if enter(p) then kidlist[#kidlist + 1] = p end
    end
    if #kidlist == 0 then return nil end
    -- the other one, from the far side
    if with == "kid" then
        local spr = pick_new(kids, used)
        other = kid_person(el, spr, side > 0 and W + 1.5 * unit(spr) or -1.5 * unit(spr), -side)
        other.go({ { clip = "walk", walk_to = mx + side * 1.1 * unit(spr) }, { clip = "idle", dur = 0.2, face = -side } })
        local sp = thing(el.surprises)
        kidlist[1].hold, other.hold = sp, thing(el.surprises) or sp
    else
        local spr = thing(with == "sint" and el.sints or el.piets)
        if not spr then return nil end
        other = person(el, spr, side > 0 and W + 1.5 * unit(spr) or -1.5 * unit(spr), -side)
        other.uncounted = true
        if with == "sint" then other.v = other.v * (el.speed or 0.9) end
        other.go({ { clip = "walk", walk_to = mx + side * 1.3 * unit(spr) }, { clip = "idle", dur = 0.2, face = -side } })
    end
    if not enter(other) then return nil end

    local ph, pt, ev = "come", 0, {}
    local function at(t, fn) ev[#ev + 1] = { at = t, fn = fn } end
    local function arrived()
        for _, p in ipairs(cast) do if p.steps[1] then return false end end
        return true
    end
    local k1 = kidlist[1]
    local function hand_y(p) return p.ground - 1.3 * unit(p.spr) end
    local function act()
        if with == "piet" then
            -- the Piet throws a handful of candy to the kid; it catches one, cheers
            other.go({ { clip = "throw" }, { clip = "idle", dur = 1.2 } })
            local candy = thing(el.candy)
            for i = 1, 3 do
                at(0.6 + 0.12 * i, function()
                    if candy then fly(candy, other.x - side * 0.4 * unit(other.spr), hand_y(other) - 0.4 * unit(other.spr),
                                      k1.x + rnd(-0.3, 0.3) * uk, i == 1 and hand_y(k1) or H - candy.h / 2, rnd(0.6, 0.8)) end
                end)
            end
            at(1.4, function() k1.hold = thing(el.candy_held) or candy; k1.go({ { clip = "cheer" }, { clip = "cheer" }, { clip = "idle", dur = 0.6 } }) end)
            at(4.5, function() off(other, -side); off(k1, side) end)
        elseif with == "sint" then
            -- the kids sing for Sint; he nods along, waves; sometimes a present for the first one
            for _, p in ipairs(kidlist) do p.singing, p.idle = true, "sing" end
            other.go({ { clip = "idle", dur = 1.5 }, { clip = "nod" }, { clip = "idle", dur = 1.5 }, { clip = "nod" } })
            local gift = math.random() < (el.gift_chance or 0.5) and thing(el.gifts) or nil
            at(6, function()
                for _, p in ipairs(kidlist) do p.singing, p.idle = false, "idle" end
                other.go({ { clip = "wave" }, { clip = "idle", dur = 0.8 } })
            end)
            if gift then
                at(7.2, function() fly(gift, other.x - side * 0.5 * unit(other.spr), hand_y(other), k1.x, hand_y(k1), 0.7,
                                       function() k1.hold = gift end) end)
                at(8.0, function() k1.go({ { clip = "cheer" }, { clip = "cheer" }, { clip = "skip", dur = 0.6 } }) end)
            end
            at(gift and 10.5 or 8.5, function()
                for _, p in ipairs(kidlist) do if p ~= k1 then p.go({ { clip = "cheer" } }) end end
            end)
            at(gift and 11.5 or 9.5, function()
                off(other, -side)
                for _, p in ipairs(kidlist) do off(p, side) end
            end)
        else
            -- two kids swap their surprises; a poem scroll pops out of one; both cheer
            k1.go({ { clip = "give" }, { clip = "idle", dur = 0.5 } })
            other.go({ { clip = "give" }, { clip = "idle", dur = 0.5 } })
            at(0.7, function()
                local s1, s2 = k1.hold, other.hold
                k1.hold, other.hold = nil, nil
                if s1 then fly(s1, k1.x, hand_y(k1), other.x, hand_y(other), 0.6, function() other.hold = s1 end) end
                if s2 then fly(s2, other.x, hand_y(other), k1.x, hand_y(k1), 0.6, function() k1.hold = s2 end) end
            end)
            local poem = thing(el.poems)
            at(2.0, function()
                local p = math.random() < 0.5 and k1 or other
                if poem then fly(poem, p.x, hand_y(p), p.x + rnd(-0.3, 0.3) * uk, hand_y(p) - 1.6 * uk, 1.6) end
            end)
            at(2.6, function()
                k1.go({ { clip = "cheer" }, { clip = "cheer" } }); other.go({ { clip = "cheer" }, { clip = "idle", dur = 0.4 }, { clip = "cheer" } })
            end)
            at(6, function() off(k1, side); off(other, -side) end)
        end
    end
    function a.update(dt)
        pt = pt + dt
        if ph == "come" then
            if arrived() then ph, pt = "act", 0; act()
            elseif pt > 40 then ph = "go" end                         -- (stuck: give up)
        elseif ph == "act" then
            for i = #ev, 1, -1 do
                local e = ev[i]
                if pt >= e.at then table.remove(ev, i); e.fn() end
            end
            if #ev == 0 then ph = "go" end
        else
            local alive = false
            for _, p in ipairs(cast) do
                if not p.dead then
                    alive = true
                    if not p.steps[1] and pt > 50 then p.dead = true end  -- (stuck)
                end
            end
            if not alive then return false end
        end
        return true, -10000, -10000, 0, false
    end
    a.leave = function()
        for _, p in ipairs(cast) do off(p, p.x < W / 2 and -1 or 1) end
        ph = "go"
    end
    return a
end

-- is someone of these groups about (another scene, a performer), apart from mine?
local function busy(groups, mine)
    for _, x in ipairs(E.actors()) do
        if not mine[x] and not x.dead then
            for _, g in ipairs(x.groups or {}) do
                for _, w in ipairs(groups) do if g == w then return true end end
            end
        end
    end
    return false
end

-- ── shoe night (René 2026-12-03): a kid puts its shoe out (a carrot in it for Ozosnel), goes; now and then
-- Ozosnel comes by alone and eats the carrot; a Piet comes and puts candy, a present or a chocolate letter
-- in it; the kid comes back, finds it and cheers. A naughty kid (a slingshot in its hand) finds it empty.
-- Between the visits the shoe stands there alone and the screen is free for others (no groups held).
function S.shoenight(el, _, h)
    local W, H = E.W(), E.H()
    local kids = sprites_of(el.kids)
    local shoes = sprites_of(el.shoes)
    if #kids == 0 or #shoes == 0 or E.free_ids() < 10 then return nil end
    local thing = function(list) local l = sprites_of(list); return #l > 0 and pick(l) or nil end
    local naughty = math.random() < (el.naughty_chance or 0.15)
    local rascals = sprites_of(el.rascals)
    local ks = (naughty and #rascals > 0) and pick_new(rascals) or pick_new(kids)    -- (the naughty one: the rascal)
    local uk = unit(ks)
    local side = math.random() < 0.5 and 1 or -1
    local sx = E.free_x(0.15 * W, 0.85 * W)
    local carrot = math.random() < (el.carrot_chance or 0.7)
    local sling = naughty and thing(el.slingshot) or nil
    local mine, cast = {}, {}
    local a = { el = el, spr = ks, sint = "shoenight", director = true, puffs = {} }
    mine[a] = true
    a.ass = safe_ass(function(out)          -- soot puffs: at the chimney pot, then out of the fireplace
        for i = #a.puffs, 1, -1 do
            local f = a.puffs[i]
            local s2 = (now() - f.t) / 1.6
            if s2 >= 1 then table.remove(a.puffs, i) else
                for k = 0, 4 do
                    local r = f.r * (0.5 + 0.9 * s2) * (1 - k * 0.12)
                    local x = f.x + math.sin(k * 2.3) * f.r * (0.4 + s2)
                    local y = f.y - f.r * (0.2 + 1.2 * s2) * (1 + k * 0.3)
                    out[#out + 1] = string.format("{\\an7\\pos(%d,%d)\\bord0\\shad0\\blur3\\1c&H303030&\\1a&H%02X&\\p1}%s{\\p0}",
                        x, y, math.floor(60 + 190 * s2), circle(r))
                end
            end
        end
    end)
    local function enter(p) if E.add(p, el) then cast[#cast + 1] = p; mine[p] = true; return p end end
    local function edge(d, u) return d > 0 and W + 2 * u or -2 * u end

    -- the shoe on the ground: drawn with what is in it
    local shoe = { el = { type = "sint_shoe", hz = 4, video_min = el.video_min or 0 }, uncounted = true, layers = 3, back = true }   -- (on the ground: everyone walks in front of it)
    if math.random() < (el.fireplace_chance or 0) then shoe.fire = one_of(el.fireplace) end
    -- now and then the chimney above the fireplace: the Piet comes down it (René's gag: the impossibly
    -- small chimney, in at the top, out at the bottom)
    if shoe.fire and math.random() < (el.chimney_chance or 0) then shoe.chim = one_of(el.chimney) end
    local fire_x = shoe.fire and sx + side * 0.25 * shoe.fire.w
    local function chim_y() return H - shoe.fire.h - shoe.chim.h * (el.chimney_sink or 0.9) end   -- (its top)
    shoe.spr = carrot and pick(shoes) or (thing(el.shoes_plain) or pick(shoes))
    function shoe.update()
        if shoe.dead or now() - (a.seen or now()) > 5 then return false end   -- (its scene is gone)
        local sp = shoe.spr
        local L = {}
        if shoe.fire then         -- the shoe stands by the fireplace, in front of it
            local f = shoe.fire
            L[#L + 1] = { spr = f, frame = 0, variant = false, x = fire_x - f.w / 2, y = H - f.h }
        end
        if shoe.chim then         -- the roof with its chimney, right above
            local c = shoe.chim
            L[#L + 1] = { spr = c, frame = 0, variant = false, x = fire_x - c.w / 2, y = chim_y() }
        end
        L[#L + 1] = { spr = sp, frame = 0, variant = side < 0, x = sx - sp.w / 2, y = H - sp.h }
        if shoe.item then
            local it = shoe.item
            L[#L + 1] = { spr = it, frame = 0, variant = false, x = sx - it.w / 2 + (side > 0 and -0.15 or 0.15) * sp.w, y = H - sp.h * 0.75 - it.h * 0.6 }
        end
        return true, L
    end

    local ph, pt, wait_till = "kid", 0, 0
    local kid, visitor
    local function phase(name, groups) ph, pt = name, 0; a.groups = groups end
    local function start_kid(back)
        kid = kid_person(el, ks, edge(-side, uk), side)
        kid.hold = sling
        local stand = sx - side * 0.55 * uk
        if back then
            kid.go({ { clip = "walk", walk_to = stand }, { clip = "give", face = side, on_end = function()
                local got = shoe.item
                shoe.dead = true
                if got then
                    kid.hold = got
                    kid.go({ { clip = "cheer" }, { clip = "cheer" }, { clip = kid.spr.clips.skip and "skip" or "walk", walk_to = edge(-side, uk), v = kid.v * 1.4,
                               on_end = function() kid.dead = true end } })
                else          -- nothing: a long look, then off, slowly
                    kid.go({ { clip = "idle", dur = 1.5 }, { clip = "turn_front" }, { clip = "idle", dur = 1.8 },
                             { clip = "walk", walk_to = edge(-side, uk), v = kid.v * 0.6, on_end = function() kid.dead = true end } })
                end
            end } })
        else
            kid.go({ { clip = "walk", walk_to = stand }, { clip = "give", face = side, on_start = function()
                        mp.add_timeout(0.5, function() if not E.add(shoe, shoe.el) then shoe.dead = true end end)
                    end },
                     { clip = "idle", dur = 0.8 }, { clip = "cheer" },
                     { clip = "walk", walk_to = edge(-side, uk), on_end = function() kid.dead = true end } })
        end
        enter(kid)
    end
    start_kid(false)
    a.groups = { "walker" }

    local function next_wait() phase("wait", {}); wait_till = rnd(range(el.gap, 10)) end
    local plan = {}
    if carrot and math.random() < (el.horse_chance or 0.6) and sprite(el.horse or "") then plan[#plan + 1] = "horse" end
    plan[#plan + 1] = "piet"
    plan[#plan + 1] = "back"

    local function start(what)
        if what == "horse" then
            local hs = sprite(el.horse)
            local uh = unit(hs)
            local d = math.random() < 0.5 and 1 or -1
            visitor = person(el, hs, edge(-d, 3 * uh), d)
            visitor.uncounted = true
            -- its head (the front, about a body length forward of the origin) over the shoe
            visitor.go({ { clip = "walk", walk_to = sx - d * (el.horse_reach or 1.6) * uh },
                         { clip = "headlow", dur = 0.8 },
                         { clip = "graze", on_end = function() shoe.spr = thing(el.shoes_plain) or shoe.spr end },
                         { clip = "graze" }, { clip = "shake" },
                         { clip = "walk", walk_to = edge(d, 3 * uh), on_end = function() visitor.dead = true end } })
            enter(visitor)
            phase("horse", { "walker" })
        elseif what == "piet" then
            local ps = thing(el.piets)
            local up = unit(ps)
            local d = math.random() < 0.5 and 1 or -1
            visitor = person(el, ps, edge(-d, up), d)
            local gift = (not naughty) and thing(el.gifts) or nil
            local down = {}
            if shoe.chim then   -- on the roof, a hop, into the chimney; out of the fireplace below
                local c = shoe.chim
                d = -side       -- (from the fireplace to the shoe)
                local mouth = fire_x + (el.chimney_mouth or 0.1) * c.w        -- the chimney pot's middle
                local roof = chim_y() + c.h * (el.chimney_roof or 0.62)       -- where he stands
                visitor = person(el, ps, mouth + side * 0.6 * up, d)
                visitor.dir = -side
                visitor.hidden, visitor.yf = true, function() return roof end
                down = { { clip = "idle", dur = 0.2, on_end = function() visitor.hidden = false end },
                         { clip = "hop" }, { clip = "idle", dur = 0.4, face = -side },
                         { clip = "hop", on_end = function()
                             visitor.hidden = true
                             a.puffs[#a.puffs + 1] = { t = now(), x = mouth, y = chim_y(), r = 0.4 * up }
                         end },
                         { clip = "idle", dur = el.chimney_time or 1.8, on_end = function()
                             visitor.yf, visitor.x, visitor.hidden = nil, fire_x, false
                             a.puffs[#a.puffs + 1] = { t = now(), x = fire_x, y = H - 0.3 * shoe.fire.h, r = 0.6 * up }
                         end },
                         { clip = "hop" } }
            end
            visitor.uncounted = true
            local steps = { { clip = "walk", walk_to = sx - d * 0.5 * up },
                         { clip = "pick", face = d, on_start = function()
                             mp.add_timeout(0.6, function() if gift then shoe.item = gift end end)
                         end },
                         { clip = "idle", dur = naughty and 1.6 or 0.4 }, { clip = naughty and "turn_front" or "hop" },
                         { clip = "walk", walk_to = edge(d, up), on_end = function() visitor.dead = true end } }
            for i = #down, 1, -1 do table.insert(steps, 1, down[i]) end
            visitor.go(steps)
            enter(visitor)
            phase("piet", { "walker", "piet" })
        else
            start_kid(true)
            phase("back", { "walker" })
        end
    end

    function a.update(dt)
        pt = pt + dt
        a.seen = now()
        if shoe.dead and ph ~= "back" and ph ~= "kid" then return false end      -- (cleared away)
        if ph == "kid" or ph == "horse" or ph == "piet" then
            local who = ph == "kid" and kid or visitor
            if who.dead then next_wait() elseif pt > 60 then who.dead = true end
        elseif ph == "wait" then
            if pt >= wait_till then
                local what = plan[1]
                local groups = what == "piet" and { "walker", "piet" } or { "walker" }
                if not busy(groups, mine) then table.remove(plan, 1); start(what) end
            end
        elseif ph == "back" then
            if kid.dead then return false end
            if pt > 60 then kid.dead = true; shoe.dead = true end
        end
        return true, -10000, -10000, 0, false
    end
    a.leave = function()
        for _, p in ipairs(cast) do p.dead = true end
        shoe.dead = true
        ph = "back"
        if kid then kid.dead = true end
    end
    return a
end

-- ── the rascal (René 2026-12-04): a naughty kid (bandit mask, striped jumper) plants himself and keeps
-- shooting pepernoten with his slingshot - at whoever walks by, or just about; between shots he gloats.
-- Meanwhile a Piet with a sack (the mail sack from Spain) sneaks up behind him; at the last moment the
-- rascal turns round - too late: into the sack, carried off wriggling.
function S.naughty(el, _, h)
    local W, H = E.W(), E.H()
    local kids = sprites_of(el.rascals or el.kids)
    local ps = sprites_of(el.piets)
    local sack = one_of(el.sack)
    if #kids == 0 or #ps == 0 or not sack or E.free_ids() < 10 then return nil end
    local side = math.random() < 0.5 and 1 or -1           -- he comes from -side, shoots towards +side
    local mx = E.free_x(0.3 * W, 0.7 * W)
    local ks, pspr = pick_new(kids), pick_new(ps)
    local uk, up = unit(ks), unit(pspr)
    local cast, mine = {}, {}
    local a = { el = el, spr = ks, sint = "naughty", director = true }
    mine[a] = true
    local kid = kid_person(el, ks, side > 0 and -1.5 * uk or W + 1.5 * uk, side)
    kid.hold = one_of(el.slingshot)
    kid.go({ { clip = "walk", walk_to = mx }, { clip = "idle", dur = 0.3, face = side } })
    if E.add(kid, el) then cast[#cast + 1] = kid; mine[kid] = true else return nil end
    local nut = sprite(el.ammo or "pepernoot")
    local piet
    local ph, pt, next_shot = "come", 0, 0
    local shots, n_shots = 0, math.random(range(el.shots, 5))

    -- at someone walking by on his side if there is one, else just out there
    local function target()
        local best
        for _, x in ipairs(E.actors()) do
            if not mine[x] and not x.dead and x.cx and x.spr and x.spr.clips and (x.cx - kid.x) * side > 0.1 * W
                and x.cx > 0 and x.cx < W and (not best or math.abs(x.cx - kid.x) < math.abs(best.cx - kid.x)) then
                best = x
            end
        end
        if best then return best.cx, (best.ground or H) - 1.3 * unit(best.spr) end
        return kid.x + side * rnd(0.15, 0.45) * W, H - rnd(0.02, 0.1) * H
    end
    local function shoot()
        shots = shots + 1
        kid.go({ { clip = "give", face = side }, { clip = "idle", dur = 0.2 } })
        mp.add_timeout(0.45, function()
            if kid.dead or not nut then return end
            local tx, ty = target()
            local x0, y0 = kid.x + side * 0.3 * uk, kid.ground - 1.3 * uk
            fly(nut, x0, y0, tx, ty, 0.25 + math.abs(tx - x0) / W * 0.6, function()
                -- off the target, onto the ground
                local lx = tx + side * rnd(0.01, 0.05) * W
                fly(nut, tx, ty, lx, H - nut.h / 2, 0.35, function() lay_nut(nut, lx, el) end)
            end)
        end)
        if math.random() < 0.5 then          -- gloats
            mp.add_timeout(1.0, function() if not kid.dead and ph == "shoot" then kid.go({ { clip = "cheer" }, { clip = "idle", dur = 0.2, face = side } }) end end)
        end
    end
    local function send_piet()
        piet = person(el, pspr, side > 0 and -1.5 * up or W + 1.5 * up, side)   -- from behind him
        piet.uncounted, piet.layers, piet.listed = true, 2, true
        piet.v = piet.v * 0.7                                                    -- (on tiptoe)
        piet.go({ { clip = "walk", walk_to = kid.x - side * 0.75 * up }, { clip = "idle", dur = 0.2, face = side } })
        if E.add(piet, el) then cast[#cast + 1] = piet; mine[piet] = true else piet = nil end
    end

    function a.update(dt)
        pt = pt + dt
        if ph == "come" then
            if not kid.steps[1] then ph, pt, next_shot = "shoot", 0, 0.5 end
            if pt > 40 then ph = "go" end
        elseif ph == "shoot" then
            if pt >= next_shot and not kid.steps[1] then
                shoot()
                next_shot = pt + rnd(range(el.shot_gap, 1.6))
                if shots == n_shots - 2 then send_piet() end
            end
            if piet and not piet.steps[1] then
                ph, pt = "caught", 0
                kid.go({ { clip = "turn_front" }, { clip = "turn_side", face = -side }, { clip = "idle", dur = 0.6 } })   -- oops
                piet.go({ { clip = "idle", dur = 0.9 }, { clip = "pick", face = side, on_start = function()
                    mp.add_timeout(0.5, function() kid.dead = true; piet.carry, piet.wriggle, piet.carry_fixed, piet.carry_back = sack, true, el.sack_fixed, el.sack_back end)
                end }, { clip = "hop" },
                { clip = "walk", walk_to = side > 0 and -2 * up or W + 2 * up, on_end = function() piet.dead = true end } })
            elseif pt > 60 then ph = "go" end
            if shots > n_shots + 4 and not piet then ph = "go" end      -- (no room for a Piet: off he goes)
        elseif ph == "caught" then
            if piet.dead then return false end
            if pt > 40 then piet.dead, kid.dead = true, true end
        else
            if not kid.steps[1] or kid.dead then
                if kid.dead and (not piet or piet.dead) then return false end
                if not kid.leaving then
                    kid.leaving = true
                    kid.go({ { clip = "walk", walk_to = side > 0 and W + 2 * uk or -2 * uk, on_end = function() kid.dead = true end } })
                    if piet then piet.dead = true end
                end
            end
            if pt > 40 then kid.dead = true; if piet then piet.dead = true end end
        end
        return true, -10000, -10000, 0, false
    end
    a.leave = function() kid.dead = true; if piet then piet.dead = true end end
    return a
end

-- ── Fietspiet (René's gag 6), for now on foot: a Piet pushes his bicycle across - a flat tyre; halfway he
-- stops, crouches by the front wheel, has a look, and pushes on. (Riding: needs a riding clip baked.)
function S.fiets(el, _, h)
    local W, H = E.W(), E.H()
    local ps = sprites_of(el.piets)
    local bike = one_of(el.bikes)
    if #ps == 0 or not bike or E.free_ids() < 6 then return nil end
    local pspr = pick_new(ps)
    local up = unit(pspr)
    local d = math.random() < 0.5 and 1 or -1
    local p = person(el, pspr, d > 0 and -2 * up or W + 2 * up, d)
    p.uncounted, p.layers, p.listed, p.bike = true, 2, true, bike
    p.v = p.v * 0.8
    local mid = E.free_x(0.35 * W, 0.65 * W)
    p.go({ { clip = "walk", walk_to = mid }, { clip = "idle", dur = 0.6 },
           { clip = "turn_front" }, { clip = "idle", dur = 0.8 }, { clip = "turn_side", face = d },
           { clip = "pick" }, { clip = "idle", dur = 1.2 }, { clip = "pick" },
           { clip = "walk", walk_to = d > 0 and W + 2 * up or -2 * up, on_end = function() p.dead = true end } })
    if not E.add(p, el) then return nil end
    local a = { el = el, spr = pspr, sint = "fiets", director = true }
    local t0 = now()
    function a.update()
        if p.dead or now() - t0 > 120 then p.dead = true; return false end
        return true, -10000, -10000, 0, false
    end
    a.leave = function() p.dead = true end
    return a
end

-- ── Sunday 12-06: the departure (René 2026-12-03) ───────────────────────────
-- The empty steamboat sails in and moors; the crowd on the quay. Pieten carry sacks aboard, one naughty
-- kid in each (the sack wriggles); now and then one wriggles free and runs off, its Piet after it, back a
-- little later with the sack wriggling again. Then Sint walks up, waves to the crowd and goes aboard;
-- someone on the quay calls the Waterlinie joke (in the visitor's language); the boat, everyone on deck,
-- toots silently (smoke) and sails off; the crowd waves it out and walks off.
local function say_always(p, dur)
    local l = E.always_line and E.always_line()
    if l and p and not p.dead then p.line, p.talking, p.say_t, p.say_end = l, true, now(), now() + (dur or 4) end
end

function S.vertrek(el, boat, h)
    local W, H = E.W(), E.H()
    if not boat or E.free_ids() < 14 then return nil end
    local ub = unit(boat)
    local a = { el = el, spr = boat, tc = 0, unique = true, sint = "vertrek" }
    local dir = math.random() < 0.5 and 1 or -1
    a.dir = dir
    local half = 0.5 * BOAT_W * ub
    a.x = dir > 0 and -half - 0.1 * W or W + half + 0.1 * W
    local mark = dir > 0 and math.max(half + 0.03 * W, 0.4 * W) or math.min(W - half - 0.03 * W, 0.6 * W)
    local ground = H + 1.1 * ub
    local v = walk_v(boat)
    local quay_x = mark + dir * (half + 0.4 * ub)          -- the quay starts past the bow
    local far = dir > 0 and W or 0
    local n = math.random(range(el.crowd_n, 3))
    local xs = {}
    for i = 1, n do xs[i] = quay_x + (far - quay_x) * (0.45 + 0.5 * (i - 0.5) / n) + rnd(-0.03, 0.03) * W end
    local folk = crowd(el, dir, xs, -dir)
    local clip, ph, pt = "walk", "in", 0
    local ev = {}
    local function at(t, fn) ev[#ev + 1] = { at = t, fn = fn } end
    local cast = {}
    local sack = one_of(el.sack)
    local gang = quay_x - dir * 0.2 * ub                      -- where they step aboard
    local function edge(u) return dir > 0 and W + 2 * u or -2 * u end   -- the far side (the town)

    -- a Piet with a sack: from the town to the boat, aboard; maybe the kid gets out and runs
    local function piet_with_sack(i)
        local names = el.piets or {}
        local p = new_cast(el, names[(i % math.max(1, #names)) + 1] or "piet_bs", edge(0.1 * W), H, -dir, 2)
        if not p then return end
        local u = unit(p.spr)
        p.carry, p.wriggle = sack, true
        cast[#cast + 1] = p
        local escape = math.random() < (el.escape_chance or 0.3) and sprite(pick(el.kids or { "" })) ~= nil
        if escape then
            local stop = gang + dir * rnd(0.25, 0.45) * W
            p.go({ { clip = "walk", walk_to = stop, on_end = function()
                -- the sack goes limp, a kid tumbles out behind him and runs back to town; he runs after
                p.carry = nil
                local k = new_cast(el, pick(el.kids), p.x + dir * 0.4 * u, H, dir)
                if k then
                    local ku = unit(k.spr)
                    k.v = k.v * 1.8
                    k.go({ { clip = "idle", dur = 0.4 }, { clip = k.spr.clips.skip and "skip" or "walk", walk_to = edge(ku), on_end = function() k.dead = true end } })
                end
                p.go({ { clip = "turn_front" }, { clip = "idle", dur = 0.6 }, { clip = "turn_side", face = dir },
                       { clip = p.spr.clips.run and "run" or "walk", walk_to = edge(u), v = p.v * 2.2, on_end = function()
                           -- caught: back in, the sack wriggling again, and aboard
                           p.carry = sack
                           p.go({ { clip = "walk", walk_to = gang, v = p.v * 1.1 }, { clip = "idle", dur = 0.3, on_end = function() p.dead = true end } })
                       end } })
            end } })
        else
            p.go({ { clip = "walk", walk_to = gang }, { clip = "idle", dur = 0.3, on_end = function() p.dead = true end } })
        end
    end

    local sint_p
    function a.update(dt, t)
        hush(a)
        pt = pt + dt
        if ph == "in" then                                   -- sails in, empty, and moors
            clip = "walk"
            local d = mark - a.x
            local sp = v * math.max(0.25, math.min(1, math.abs(d) / (2.5 * ub)))
            if math.abs(d) <= sp * dt then
                a.x = mark
                ph, pt, clip = "moored", 0, "idle"
                local k = math.random(range(el.sacks, 3))
                for i = 1, k do at(1 + (i - 1) * rnd(4, 7), function() piet_with_sack(i) end) end
                at(3 + k * 6, function()
                    sint_p = new_cast(el, el.sint or "sint_s", edge(0.1 * W), H, -dir)
                    if sint_p then
                        local su = unit(sint_p.spr)
                        local face_crowd = quay_x + dir * 0.35 * W
                        sint_p.go({ { clip = "walk", walk_to = gang + dir * 0.8 * su },
                                    { clip = "turn_front" }, { clip = "wave" }, { clip = "wave" }, { clip = "nod" },
                                    { clip = "turn_side", face = -dir },
                                    { clip = "walk", walk_to = gang, on_end = function() sint_p.dead = true end } })
                        cast[#cast + 1] = sint_p
                    end
                    cheer(folk, true)
                end)
            else
                a.x = a.x + dir * sp * dt
            end
        elseif ph == "moored" then
            for i = #ev, 1, -1 do local e = ev[i]; if pt >= e.at then table.remove(ev, i); e.fn() end end
            local aboard = #ev == 0
            for _, p in ipairs(cast) do if not p.dead then aboard = false end end
            if aboard and sint_p then
                ph, pt = "off", 0
                local full = sprite(el.boat_full or "boat_full")
                if full then a.spr = full end
                say_always(folk[math.random(math.max(1, #folk))], 4.5)
            elseif pt > 150 then ph, pt = "off", 0 end
        elseif ph == "off" then                              -- everyone on deck: waves, then off it goes
            clip = pt < 3 and "wave" or "walk"
            if pt >= 3 then a.x = a.x + dir * v * math.min(1, (pt - 3) / 2) * dt end
            if pt > 6 and not a.bye then a.bye = true; cheer(folk, false); crowd_off(folk, dir) end
            if (dir > 0 and a.x - half > W + 0.05 * W) or (dir < 0 and a.x + half < -0.05 * W) then return false end
        end
        local fr = clip_frame(a.spr, a.spr.clips[clip] and clip or "idle", t)
        local l = layer(a.spr, fr, dir < 0, a.x, ground)
        a.cx = a.x
        return true, l.x, l.y, l.frame, l.variant
    end
    a.leave = function() ph, pt = "off", 3 end
    return a
end

-- ── an ordinary day: the steamboat comes in with goods (René's gag 13) ─────────────
-- It moors; Pieten come ashore one after another with a crate of oranges or a pile of presents on their
-- back and carry it off into town; the last one waves, the boat sails on. No Sint (he's busy elsewhere).
function S.levering(el, boat, h)
    local W, H = E.W(), E.H()
    if not boat or E.free_ids() < 10 then return nil end
    local ub = unit(boat)
    local a = { el = el, spr = boat, tc = 0, unique = true, sint = "levering" }
    local dir = math.random() < 0.5 and 1 or -1
    a.dir = dir
    local half = 0.5 * BOAT_W * ub
    a.x = dir > 0 and -half - 0.1 * W or W + half + 0.1 * W
    local mark = dir > 0 and math.max(half + 0.03 * W, 0.4 * W) or math.min(W - half - 0.03 * W, 0.6 * W)
    local ground = H + 1.1 * ub
    local v = walk_v(boat)
    local gang = mark + dir * (half + 0.2 * ub)
    local function edge(u) return dir > 0 and W + 2 * u or -2 * u end
    local clip, ph, pt = "walk", "in", 0
    local ev, cast = {}, {}
    local function at(t, fn) ev[#ev + 1] = { at = t, fn = fn } end
    local loads = el.loads or {}
    local function porter(i, last)
        local names = el.piets or {}
        local p = new_cast(el, names[math.random(math.max(1, #names))] or "piet_bs", gang, H, dir, 2)
        if not p then return end
        local u = unit(p.spr)
        p.carry, p.carry_front = sprite(pick(loads)), true
        cast[#cast + 1] = p
        local steps = { { clip = "walk", walk_to = gang + dir * rnd(0.1, 0.25) * W } }
        if last then steps[#steps + 1] = { clip = "turn_side", face = -dir }; steps[#steps + 1] = { clip = "wave" }; steps[#steps + 1] = { clip = "turn_side", face = dir } end
        if math.random() < (el.stumble or 0.2) then             -- staggers under the load a moment
            steps[#steps + 1] = { clip = "hop" }; steps[#steps + 1] = { clip = "idle", dur = 0.5 }
        end
        steps[#steps + 1] = { clip = "walk", walk_to = edge(u), on_end = function() p.dead = true end }
        p.go(steps)
    end
    function a.update(dt, t)
        hush(a)
        pt = pt + dt
        if ph == "in" then
            clip = "walk"
            local d = mark - a.x
            local sp = v * math.max(0.25, math.min(1, math.abs(d) / (2.5 * ub)))
            if math.abs(d) <= sp * dt then
                a.x, ph, pt, clip = mark, "moored", 0, "idle"
                local k = math.random(range(el.porters, 3))
                for i = 1, k do at(1 + (i - 1) * rnd(2.5, 5), function() porter(i, i == k) end) end
            else a.x = a.x + dir * sp * dt end
        elseif ph == "moored" then
            for i = #ev, 1, -1 do local e = ev[i]; if pt >= e.at then table.remove(ev, i); e.fn() end end
            local done = #ev == 0
            for _, p in ipairs(cast) do if not p.dead and (p.x - gang) * dir < 0.08 * W then done = false end end
            if (done and pt > 4) or pt > 90 then ph, pt = "off", 0 end
        else
            clip = "walk"
            a.x = a.x + dir * v * math.min(1, pt / 2) * dt
            if (dir > 0 and a.x - half > W + 0.05 * W) or (dir < 0 and a.x + half < -0.05 * W) then return false end
        end
        local fr = clip_frame(a.spr, a.spr.clips[clip] and clip or "idle", t)
        local l = layer(a.spr, fr, dir < 0, a.x, ground)
        a.cx = a.x
        return true, l.x, l.y, l.frame, l.variant
    end
    a.leave = function() ph, pt = "off", 0 end
    return a
end

function S.intocht(el, spr, h)
    local stage = (h and h.stage) or S.force_stage or "harbour"
    S.force_stage = nil
    if stage == "harbour" then return harbour(el, spr, h) end
    return visit(el, stage, h)
end

-- the next stage: on this screen after a pause (a room hands it on: see walk_on)
local function tick_queue()
    local q = S.queue
    if not q or now() < q.at then return end
    S.queue = nil
    for _, el in ipairs(E.M() and E.M().elements or {}) do
        if el.type == "intocht" and E.elements()[el] then
            local a = visit(el, q.stage, { dir = q.dir })
            if a then E.add(a, el) end
            return
        end
    end
end

local function force(t, stage)
    for _, el in ipairs(E.M() and E.M().elements or {}) do
        if el.type == t and E.elements()[el] then
            S.force_stage = stage
            E.elements()[el].next, E.elements()[el].force = 0, true
            return el
        end
    end
end

function S.install(api)
    E = api
    E.spawn.telescope = S.telescope
    E.spawn.intocht = S.intocht
    E.spawn.meet = S.meet
    E.spawn.shoenight = S.shoenight
    E.spawn.naughty = S.naughty
    E.spawn.vertrek = S.vertrek
    E.spawn.levering = S.levering
    E.spawn.fiets = S.fiets
    mp.add_forced_key_binding("Ctrl+F7", "sint-fiets", function() force("fiets") end)
    mp.add_forced_key_binding("Alt+F8", "sint-levering", function() force("levering") end)
    mp.add_forced_key_binding("Ctrl+F8", "sint-vertrek", function() force("vertrek") end)
    mp.add_forced_key_binding("Ctrl+F9", "sint-shoenight", function() force("shoenight") end)
    mp.add_forced_key_binding("Alt+F9", "sint-naughty", function() force("naughty") end)
    if E.set_hook then E.set_hook("toss", toss) end
    mp.add_forced_key_binding("Ctrl+F10", "sint-meet", function()      -- the next meeting now (each kind in turn)
        local list = {}
        for _, el in ipairs(E.M() and E.M().elements or {}) do if el.type == "meet" and E.elements()[el] then list[#list + 1] = el end end
        if #list == 0 then return end
        S.meet_k = (S.meet_k or 0) % #list + 1
        E.elements()[list[S.meet_k]].next, E.elements()[list[S.meet_k]].force = 0, true
    end)
    mp.add_forced_key_binding("Ctrl+F11", "sint-intocht", function() force("intocht", "harbour") end)
    mp.add_forced_key_binding("Alt+F11", "sint-townhall", function() force("intocht", "townhall") end)
    mp.add_forced_key_binding("Alt+F12", "sint-school", function() force("intocht", "school") end)
    mp.add_forced_key_binding("Ctrl+F12", "sint-telescope", function() force("telescope") end)
    mp.add_periodic_timer(0.5, function() if E.M() then pcall(tick_queue) end end)
end

return S
