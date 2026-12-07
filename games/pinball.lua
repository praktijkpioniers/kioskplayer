-- pinball.lua: a 2D pinball table for mpv (module). The table stands full height in the middle of
-- the screen, the panels left and right hold score, balls, bonus, high scores and messages.
-- Two buttons: the left and the right flipper (hold). A ball is launched by itself, or sooner with
-- a press. Themes (pinball_themes.lua) give the look, the words and one twist each; a game file
-- is just:   require("pinball").run(require("pinball_themes").winter)
--
-- Physics: table coordinates (640 x 1080, y down), gravity down the table, 10 substeps a frame.
-- Walls are segments, bumpers and posts circles, flippers capsules that turn about a pivot (the
-- ball takes the flipper's own speed at the contact point). Several balls may be in play.
local mp = require "mp"
local A = require "arcade"

local P = {}
local W, H = A.W, A.H
local TW, TH = 640, 1080
local TX = (W - TW) / 2                          -- the table's left edge on the screen
local R = 14                                     -- ball radius
local GRAV = 1500
local SUB = 10
local VMAX = 2800
local fmt = string.format

-- ── the table ──
local walls, bumpers, posts, targets, lanes, slings = {}, {}, {}, {}, {}, {}
local function wall(ax, ay, bx, by, e, kind)
    local w = { ax = ax, ay = ay, bx = bx, by = by, e = e or 0.45, kind = kind }
    walls[#walls + 1] = w
    return w
end
local function arc(cx, cy, r, a0, a1, n, e)
    local px, py
    for i = 0, n do
        local a = a0 + (a1 - a0) * i / n
        local x, y = cx + r * math.cos(a), cy + r * math.sin(a)
        if px then wall(px, py, x, y, e) end
        px, py = x, y
    end
end

-- outer walls: left side, the top arch, the right side (outside the shooter lane)
wall(20, 1100, 20, 320)
arc(320, 320, 300, math.pi, 2 * math.pi, 28)
wall(620, 320, 620, 1100)
-- the shooter lane's inner wall, and its one-way gate (shut once the ball is out)
wall(580, 1100, 580, 370)
local GATE = wall(580, 370, 620, 330, 0.3, "gate")
-- guides down to the flippers, and the slingshots above them
wall(20, 860, 168, 962)
wall(580, 860, 432, 962)
-- (the inlane between a slingshot and its guide is wider than the ball: no pocket to get stuck in)
wall(92, 740, 92, 840); wall(92, 840, 152, 880)
wall(548, 740, 548, 840); wall(548, 840, 488, 880)
slings[1] = wall(94, 738, 154, 872, 0.2, "sling")
slings[2] = wall(546, 738, 486, 872, 0.2, "sling")
-- bumpers, top lanes with their separator posts, the drop targets, the kicker hole
bumpers = { { x = 220, y = 430, r = 36 }, { x = 420, y = 430, r = 36 }, { x = 320, y = 545, r = 36 } }
lanes = { { x = 240, y = 175 }, { x = 320, y = 160 }, { x = 400, y = 175 } }
posts = { { x = 280, y = 165, r = 7 }, { x = 360, y = 165, r = 7 }, { x = 200, y = 190, r = 7 }, { x = 440, y = 190, r = 7 } }
for i = 0, 3 do
    targets[#targets + 1] = { ax = 44, ay = 560 + i * 52, bx = 44, by = 600 + i * 52, up = true }
end
local SAUCER = { x = 520, y = 640, r = 22 }

-- flippers: pivot, length, rest and up angle (screen y down: positive angle = downward)
local FLIPPERS = {
    left = { px = 192, py = 982, len = 100, rest = 0.52, up = -0.48, a = 0.52, w = 0 },
    right = { px = 408, py = 982, len = 100, rest = math.pi - 0.52, up = math.pi + 0.48, a = math.pi - 0.52, w = 0 },
}
local FLIP_W_UP, FLIP_W_DOWN, FLIP_R = 26, 14, 11

-- ── state ──
local T                                          -- the theme
local G = {}

function P.table() return { TW = TW, TH = TH, TX = TX, bumpers = bumpers, targets = targets, lanes = lanes, saucer = SAUCER } end

local function msg(text, s) G.msg, G.msg_t = text, A.now() + (s or 2.5) end
P.msg = function(...) msg(...) end
local function add(points) G.score = G.score + math.floor(points * (G.mult_score or 1)) end
P.add = function(p) add(p) end

local function new_ball(x, y, vx, vy)
    local b = { x = x or 600, y = y or 1040, vx = vx or 0, vy = vy or 0, lane = (x == nil), held = nil }
    G.balls[#G.balls + 1] = b
    return b
end
P.multiball = function()
    local b = new_ball(600, 1040)
    b.launch_t = A.now() + 0.4
    msg(T.words.multiball or "MULTIBAL!", 3)
end

local function serve()
    G.balls = {}
    local b = new_ball()
    b.launch_t = A.now() + (G.auto and 1.0 or 2.5)
    G.save_until = nil
end

local function new_game(auto)
    G = { auto = auto, score = 0, ball_no = 1, balls = {}, bonus = 0, mult = 1, state = "play",
          lanes_lit = {}, high = A.scores(T.name), robot = {}, robot_cool = { left = 0, right = 0 } }
    for _, t in ipairs(targets) do t.up = true end
    for _, f in pairs(FLIPPERS) do f.a, f.w = f.rest, 0 end
    if T.reset then T.reset(G, P) end
    serve()
end

-- ── collisions ──
local function closest(ax, ay, bx, by, x, y)
    local dx, dy = bx - ax, by - ay
    local l2 = dx * dx + dy * dy
    local t = l2 > 0 and math.max(0, math.min(1, ((x - ax) * dx + (y - ay) * dy) / l2)) or 0
    return ax + t * dx, ay + t * dy
end

-- push the ball out along n and bounce it (cvx, cvy: the surface's own velocity)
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

local function hit_segment(b, ax, ay, bx, by, rr)
    local cx, cy = closest(ax, ay, bx, by, b.x, b.y)
    local dx, dy = b.x - cx, b.y - cy
    local d = math.sqrt(dx * dx + dy * dy)
    if d < R + rr and d > 1e-6 then return dx / d, dy / d, R + rr - d, cx, cy end
end

local function event(name, arg)
    if T.on and T.on[name] then T.on[name](G, P, arg) end
end

local function collide(b)
    for _, w in ipairs(walls) do
        if not (w.kind == "gate" and b.lane) then
            local nx, ny, pen = hit_segment(b, w.ax, w.ay, w.bx, w.by, 4)
            if nx then
                local hit, speed = respond(b, nx, ny, pen, w.e)
                if hit and w.kind == "sling" and speed > 150 then
                    -- a slingshot kicks sideways (a little up at most), not up the table
                    local kx, ky = nx, math.max(ny, -0.2)
                    local kl = math.sqrt(kx * kx + ky * ky)
                    b.vx, b.vy = b.vx + kx / kl * 420, b.vy + ky / kl * 420
                    add(10); event("sling", w)
                end
            end
        end
    end
    for _, p in ipairs(posts) do
        local dx, dy = b.x - p.x, b.y - p.y
        local d = math.sqrt(dx * dx + dy * dy)
        if d < R + p.r and d > 1e-6 then respond(b, dx / d, dy / d, R + p.r - d, 0.4) end
    end
    for _, bu in ipairs(bumpers) do
        local dx, dy = b.x - bu.x, b.y - bu.y
        local d = math.sqrt(dx * dx + dy * dy)
        if d < R + bu.r and d > 1e-6 then
            local hit = respond(b, dx / d, dy / d, R + bu.r - d, 0.3, 0, 0, 700)
            if hit then
                bu.flash = A.now() + 0.15
                add(T.points and T.points(G, P, "bumper", bu) or 100)
                event("bumper", bu)
            end
        end
    end
    for i, t in ipairs(targets) do
        if t.up then
            local nx, ny, pen = hit_segment(b, t.ax, t.ay, t.bx, t.by, 6)
            if nx then
                respond(b, nx, ny, pen, 0.3)
                t.up = false
                add(250); G.bonus = G.bonus + 1
                event("target", i)
                local all = true
                for _, o in ipairs(targets) do if o.up then all = false end end
                if all then
                    add(2000)
                    event("targets_all")
                    G.targets_back = A.now() + 2
                end
            end
        end
    end
    for _, m in ipairs(T.movers or {}) do                  -- a theme's moving bumper (the thief...)
        if m.alive then
            local dx, dy = b.x - m.x, b.y - m.y
            local d = math.sqrt(dx * dx + dy * dy)
            if d < R + m.r and d > 1e-6 then
                if respond(b, dx / d, dy / d, R + m.r - d, 0.3, m.vx or 0, 0, 500) then event("mover", m) end
            end
        end
    end
    -- flippers
    for _, f in pairs(FLIPPERS) do
        local tx, ty = f.px + f.len * math.cos(f.a), f.py + f.len * math.sin(f.a)
        local nx, ny, pen, cx, cy = hit_segment(b, f.px, f.py, tx, ty, FLIP_R)
        if nx then
            local rx, ry = cx - f.px, cy - f.py
            respond(b, nx, ny, pen, 0.3, -f.w * ry, f.w * rx)
        end
    end
end

local function sensors(b)
    for i, l in ipairs(lanes) do
        local inside = math.abs(b.x - l.x) < 20 and math.abs(b.y - l.y) < 20
        if inside and not b["lane" .. i] then
            G.lanes_lit[i] = true
            add(50)
            event("lane", i)
            if G.lanes_lit[1] and G.lanes_lit[2] and G.lanes_lit[3] then
                G.lanes_lit = {}
                G.mult = math.min(5, G.mult + 1)
                add(1000)
                event("lanes_all")
                msg(fmt("%s  BONUS x%d", T.words.lanes_all or "", G.mult))
            end
        end
        b["lane" .. i] = inside
    end
    local dx, dy = b.x - SAUCER.x, b.y - SAUCER.y
    if not b.held and (b.eject_t or 0) < A.now() and dx * dx + dy * dy < 16 * 16 then
        b.held = A.now() + 1.6
        b.vx, b.vy = 0, 0
        add(1000)
        event("saucer", b)
    end
    if T.sense then T.sense(G, P, b) end
end

-- ── the loop ──
local function flip(dt, side, down)
    local f = FLIPPERS[side]
    local target = down and f.up or f.rest
    local sgn = (target > f.a) and 1 or -1
    if math.abs(target - f.a) < 1e-4 then f.w = 0 return end
    local w = (down and FLIP_W_UP or FLIP_W_DOWN) * sgn
    local na = f.a + w * dt
    if (sgn > 0 and na >= target) or (sgn < 0 and na <= target) then na, w = target, 0 end
    f.a, f.w = na, w
end

local function robot(t)
    -- flip when a falling ball is about to land on the outer part of a flipper (at rest)
    for side, f in pairs(FLIPPERS) do
        if t > G.robot_cool[side] then
            local tx, ty = f.px + f.len * math.cos(f.rest), f.py + f.len * math.sin(f.rest)
            for _, b in ipairs(G.balls) do
                if not b.lane and not b.held and b.vy > -100 then
                    local cx, cy = closest(f.px, f.py, tx, ty, b.x, b.y)
                    local along = math.sqrt((cx - f.px) ^ 2 + (cy - f.py) ^ 2) / f.len
                    local d = math.sqrt((b.x - cx) ^ 2 + (b.y - cy) ^ 2)
                    if d < R + FLIP_R + 18 and along > 0.25 then
                        G.robot[side], G.robot_cool[side] = t + 0.22, t + 0.5
                    end
                end
            end
        end
    end
end

local function update(dt)
    local t = A.now()
    if G.state == "over" then
        if t - G.over_t > 8 then new_game(true) end
        return
    end
    if G.auto then robot(t) end
    local down = {
        left = G.auto and (G.robot.left or 0) > t or (not G.auto and A.down("left")),
        right = G.auto and (G.robot.right or 0) > t or (not G.auto and A.down("right")),
    }
    if T.tick then T.tick(G, P, dt) end
    local h = dt / SUB
    for _ = 1, SUB do
        flip(h, "left", down.left)
        flip(h, "right", down.right)
        for _, b in ipairs(G.balls) do
            if b.held then
                b.x, b.y = SAUCER.x, SAUCER.y
                if t > b.held then
                    b.held, b.eject_t = nil, t + 0.8
                    b.vx, b.vy = -650 - math.random() * 200, -380
                end
            elseif b.lane and b.launch_t then
                b.x, b.vx = 600, 0
                if t >= b.launch_t then
                    b.vy, b.launch_t = -2350 - math.random() * 150, nil
                    G.save_until = G.save_until or (t + 6)
                else
                    b.y, b.vy = 1040, 0
                end
            else
                b.vy = b.vy + GRAV * h
                if G.wind then b.vx = b.vx + G.wind * h end
                local v = math.sqrt(b.vx * b.vx + b.vy * b.vy)
                if v > VMAX then b.vx, b.vy = b.vx / v * VMAX, b.vy / v * VMAX end
                b.x, b.y = b.x + b.vx * h, b.y + b.vy * h
                if b.lane and b.y < 330 then b.lane = false end
                collide(b)
                sensors(b)
            end
        end
    end
    -- drained balls
    for i = #G.balls, 1, -1 do
        if G.balls[i].y > TH + 30 then table.remove(G.balls, i) end
    end
    if #G.balls == 0 then
        if G.save_until and t < G.save_until then
            msg(T.words.saved or "BAL TERUG!", 2)
            local b = new_ball(); b.launch_t = t + 1
        else
            local bonus = G.bonus * 100 * G.mult
            add(bonus)
            if bonus > 0 then msg(fmt("BONUS %d x %d", G.bonus * 100, G.mult), 2.5) end
            G.bonus, G.mult = 0, 1
            G.ball_no = G.ball_no + 1
            if G.ball_no > 3 then
                G.state, G.over_t = "over", t
                if not G.auto then
                    G.place = A.add_score(T.name, G.score)
                    G.high = A.scores(T.name)
                    A.report("result", { game = T.name, score = G.score })
                end
            else
                serve()
            end
        end
    end
    if G.targets_back and t > G.targets_back then
        for _, tg in ipairs(targets) do tg.up = true end
        G.targets_back = nil
    end
    if not G.auto and A.idle() > 60 and G.state == "play" then new_game(true) end
end

-- ── drawing ──
local function thick(ax, ay, bx, by, w)
    local dx, dy = bx - ax, by - ay
    local l = math.sqrt(dx * dx + dy * dy)
    if l < 1e-6 then return "" end
    local nx, ny = -dy / l * w / 2, dx / l * w / 2
    return fmt("m %d %d l %d %d %d %d %d %d ", ax + nx, ay + ny, bx + nx, by + ny, bx - nx, by - ny, ax - nx, ay - ny)
end
P.thick = thick

local function flipper_path(f)
    local c, s = math.cos(f.a), math.sin(f.a)
    local tx, ty = f.px + f.len * c, f.py + f.len * s
    local nx, ny = -s, c
    local r0, r1 = FLIP_R + 3, FLIP_R - 4
    return fmt("m %d %d l %d %d %d %d %d %d ", f.px + nx * r0, f.py + ny * r0, tx + nx * r1, ty + ny * r1,
        tx - nx * r1, ty - ny * r1, f.px - nx * r0, f.py - ny * r0) .. A.circle(f.px, f.py, r0) .. A.circle(tx, ty, r1)
end

local function draw(out)
    local t = A.now()
    local C = T.colours
    local function put(col, path, a) out[#out + 1] = A.shape(col, path, TX, 0, a) end
    -- the table
    put(C.table, A.rect(0, 0, TW, TH))
    if T.draw_bg then T.draw_bg(out, G, P, put) end
    -- walls (one shape), the lane, posts
    local wp = {}
    for _, w in ipairs(walls) do
        if w.kind ~= "sling" and not (w.kind == "gate" and (G.balls[1] and G.balls[1].lane)) then
            wp[#wp + 1] = thick(w.ax, w.ay, w.bx, w.by, 8)
        end
    end
    for _, p in ipairs(posts) do wp[#wp + 1] = A.circle(p.x, p.y, p.r) end
    put(C.wall, table.concat(wp))
    -- slingshots: a rubber band, flashing
    for _, s in ipairs(slings) do put(C.sling, thick(s.ax, s.ay, s.bx, s.by, 10)) end
    -- lanes: lit or not
    for i, l in ipairs(lanes) do
        put(G.lanes_lit[i] and C.lit or C.unlit, A.circle(l.x, l.y + 12, 12))
        out[#out + 1] = A.text(TX + l.x, l.y - 18, 5, 26, G.lanes_lit[i] and C.lit or "FFFFFF", T.lane_labels and T.lane_labels[i] or "")
    end
    -- drop targets
    local tp = {}
    for _, tg in ipairs(targets) do
        if tg.up then tp[#tp + 1] = A.rect(tg.ax - 6, tg.ay, 14, tg.by - tg.ay) end
    end
    put(C.target, table.concat(tp))
    -- the kicker hole
    put("101010", A.circle(SAUCER.x, SAUCER.y, SAUCER.r))
    put(C.lit, A.circle(SAUCER.x, SAUCER.y, SAUCER.r + 6), 170)
    -- bumpers (the theme may draw them)
    for i, bu in ipairs(bumpers) do
        if T.draw_bumper then T.draw_bumper(out, put, bu, i, (bu.flash or 0) > t)
        else
            put((bu.flash or 0) > t and "FFFFFF" or C.bumper, A.circle(bu.x, bu.y, bu.r))
            put(C.bumper_top, A.circle(bu.x, bu.y, bu.r * 0.6))
        end
    end
    if T.draw_mid then T.draw_mid(out, G, P, put) end
    -- flippers and balls
    put(C.flipper, flipper_path(FLIPPERS.left) .. flipper_path(FLIPPERS.right))
    local bp, hp = {}, {}
    for _, b in ipairs(G.balls) do
        bp[#bp + 1] = A.circle(b.x, b.y, R)
        hp[#hp + 1] = A.circle(b.x - 4, b.y - 5, 5)
    end
    put(C.ball or "D8DCE4", table.concat(bp))
    put(C.ball_hi or "FFFFFF", table.concat(hp))
    A.objects = A.objects + #walls + #G.balls + 10
    if T.draw_fg then T.draw_fg(out, G, P, put) end

    -- left panel: title, score, ball, bonus, messages
    local lx = TX / 2
    out[#out + 1] = A.text(lx, 110, 5, 84, C.title, T.title)
    out[#out + 1] = A.text(lx, 190, 5, 34, "FFFFFF", T.subtitle or "")
    out[#out + 1] = A.text(lx, 330, 5, 40, "B0B8C8", "SCORE")
    out[#out + 1] = A.text(lx, 400, 5, 96, "FFFFFF", tostring(G.score))
    out[#out + 1] = A.text(lx, 520, 5, 40, "B0B8C8", fmt("BAL %d / 3", math.min(3, G.ball_no)))
    out[#out + 1] = A.text(lx, 580, 5, 40, "B0B8C8", fmt("BONUS %d  x%d", G.bonus * 100, G.mult))
    if G.msg and t < G.msg_t then
        out[#out + 1] = A.text(lx, 740, 5, 64, C.lit, G.msg)
    end
    if T.panel then T.panel(out, G, P, lx) end
    -- right panel: high scores and the theme's goal
    local rx = TX + TW + (W - TX - TW) / 2
    out[#out + 1] = A.text(rx, 110, 5, 50, C.title, "HIGHSCORES")
    for i = 1, 5 do
        local e = G.high[i]
        local mine = G.state == "over" and G.place == i
        out[#out + 1] = A.text(rx, 150 + i * 58, 5, 42, mine and C.lit or "FFFFFF",
            e and fmt("%d.  %d   %s", i, e.score, e.date or "") or fmt("%d.  -", i))
    end
    for i, line in ipairs(T.help or {}) do
        out[#out + 1] = A.text(rx, 560 + i * 46, 5, 32, "B0B8C8", line)
    end
    out[#out + 1] = A.text(rx, 1000, 5, 32, "FFFFFF", "LINKS / RECHTS: flippers")
    if G.state == "over" then
        out[#out + 1] = A.text(W / 2, 460, 5, 110, C.lit, "GAME OVER")
        out[#out + 1] = A.text(W / 2, 580, 5, 70, "FFFFFF", tostring(G.score))
        if G.place then out[#out + 1] = A.text(W / 2, 680, 5, 56, C.title, fmt("HIGHSCORE #%d!", G.place)) end
    end
    if G.auto then A.attract_text(out, 900, TX / 2, 60) end
end

local function press(side)
    if G.auto or (G.state == "over" and A.now() - G.over_t > 1.5) then new_game(false) return end
    for _, b in ipairs(G.balls) do                 -- a press launches a waiting ball
        if b.lane and b.launch_t and b.launch_t - A.now() > 0.3 then b.launch_t = A.now() + 0.2 end
    end
end

function P.run(theme)
    T = theme
    A.run{ name = theme.name, update = update, draw = draw, press = press, backdrop = theme.colours.backdrop,
           reset = function() new_game(true) end }
end

return P
