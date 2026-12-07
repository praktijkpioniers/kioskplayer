-- Breakout for mpv: a proof of concept of mpv + Lua as a small game engine for the kiosk.
-- Two buttons: left / right (hold to move). Nobody playing: it plays itself (attract mode);
-- any button starts a game.
--
--   mpv --idle=yes --force-window=yes --no-osc --script=games/breakout.lua
--
-- Keys: LEFT/RIGHT or a/l = the two buttons. F = frame-time meter. S = stress (+50 balls),
-- Shift+S = clear them, E = one ASS event per object instead of one per colour (to measure).
-- Everything is drawn in ONE ASS overlay on a 1920x1080 virtual screen, redrawn every tick.

local mp = require "mp"

local W, H = 1920, 1080
local TOP = 90                                  -- HUD band
local COLS, ROWS = 14, 8
local BX0, BX1, BY0 = 60, W - 60, 150           -- brick field
local BW = (BX1 - BX0) / COLS
local BH, GAP = 38, 6
local PW, PH, PY = 230, 24, 1000                -- paddle
local PADDLE_V = 1500
local R = 13                                    -- ball radius
local V0, VMAX = 720, 1350
local ROW_COLOURS = { "3B3BE8", "2F7FF0", "28B8F2", "36D9C8", "4FD15E", "D9B23A", "D96A3A", "C24FB8" }  -- BGR
local ROW_POINTS = { 7, 7, 5, 5, 3, 3, 1, 1 }

local ov = mp.create_osd_overlay("ass-events")
ov.res_x, ov.res_y = W, H

-- ── state ──
local G = {}
local held = { left = false, right = false }
local nudge = { left = 0, right = 0 }           -- a bare key "press" (no down/up): move a moment
local last_input = -1e9
local meter, per_object = false, false
local stress = {}

local function now() return mp.get_time() end

local function new_bricks()
    local b = {}
    for r = 1, ROWS do
        for c = 1, COLS do
            b[#b + 1] = { x = BX0 + (c - 1) * BW + GAP / 2, y = BY0 + (r - 1) * (BH + GAP),
                          w = BW - GAP, h = BH, row = r, alive = true }
        end
    end
    return b
end

local function serve()
    G.ball = { x = G.px, y = PY - R - 1, vx = 0, vy = 0, stuck = true }
    G.serve_t = now() + 1.2
end

local function new_game(auto)
    G = { auto = auto, score = 0, lives = 3, level = 1, px = W / 2, bricks = new_bricks(),
          left = ROWS * COLS, speed = V0, parts = {}, state = "serve", msg_t = 0 }
    serve()
end

local function launch()
    local a = math.rad(math.random(-30, 30))
    G.ball.vx, G.ball.vy, G.ball.stuck = G.speed * math.sin(a), -G.speed * math.cos(a), false
    G.state = "play"
end

local function burst(br)
    for _ = 1, 6 do
        local a = math.random() * 2 * math.pi
        local v = 150 + math.random() * 350
        G.parts[#G.parts + 1] = { x = br.x + br.w / 2, y = br.y + br.h / 2, vx = v * math.cos(a),
                                  vy = v * math.sin(a) - 200, t = 0.7, row = br.row }
    end
end

-- ── physics ──
local function hit_bricks(b, destroy)
    local c0 = math.max(1, math.floor((b.x - R - BX0) / BW) + 1)
    local c1 = math.min(COLS, math.floor((b.x + R - BX0) / BW) + 1)
    local r0 = math.max(1, math.floor((b.y - R - BY0) / (BH + GAP)) + 1)
    local r1 = math.min(ROWS, math.floor((b.y + R - BY0) / (BH + GAP)) + 1)
    for r = r0, r1 do
        for c = c0, c1 do
            local br = G.bricks[(r - 1) * COLS + c]
            if br and br.alive then
                local ox = math.min(b.x + R, br.x + br.w) - math.max(b.x - R, br.x)
                local oy = math.min(b.y + R, br.y + br.h) - math.max(b.y - R, br.y)
                if ox > 0 and oy > 0 then
                    if ox < oy then
                        b.vx = (b.x < br.x + br.w / 2) and -math.abs(b.vx) or math.abs(b.vx)
                    else
                        b.vy = (b.y < br.y + br.h / 2) and -math.abs(b.vy) or math.abs(b.vy)
                    end
                    if destroy then
                        br.alive = false
                        G.left = G.left - 1
                        G.score = G.score + ROW_POINTS[br.row] * G.level
                        burst(br)
                        return true
                    end
                    return false
                end
            end
        end
    end
    return false
end

local function bounce_walls(b)
    if b.x < R then b.x, b.vx = R, math.abs(b.vx) end
    if b.x > W - R then b.x, b.vx = W - R, -math.abs(b.vx) end
    if b.y < TOP + R then b.y, b.vy = TOP + R, math.abs(b.vy) end
end

local function hit_paddle(b, speed)
    if b.vy > 0 and b.y + R >= PY and b.y - R <= PY + PH
       and b.x >= G.px - PW / 2 - R and b.x <= G.px + PW / 2 + R then
        local off = math.max(-1, math.min(1, (b.x - G.px) / (PW / 2)))
        local a = math.rad(62 * off)
        b.vx, b.vy = speed * math.sin(a), -speed * math.cos(a)
        b.y = PY - R
        return true
    end
end

local function step_ball(b, dt)
    local n = math.max(1, math.ceil(math.max(math.abs(b.vx), math.abs(b.vy)) * dt / (R * 0.5)))
    local h = dt / n
    for _ = 1, n do
        b.x, b.y = b.x + b.vx * h, b.y + b.vy * h
        bounce_walls(b)
        if hit_bricks(b, true) then
            G.speed = math.min(VMAX, G.speed * 1.012)
            local s = math.sqrt(b.vx * b.vx + b.vy * b.vy)
            b.vx, b.vy = b.vx / s * G.speed, b.vy / s * G.speed
        end
        hit_paddle(b, G.speed)
    end
end

local function step_stress(dt)
    for _, b in ipairs(stress) do
        b.x, b.y = b.x + b.vx * dt, b.y + b.vy * dt
        bounce_walls(b)
        if b.y > H - R then b.y, b.vy = H - R, -math.abs(b.vy) end
        hit_bricks(b, false)
    end
end

-- the robot player: follow where the ball will come down, aim a bit to the side
local function auto_dir()
    local b = G.ball
    local target = W / 2
    if b.stuck then
        target = W / 2 + 200 * math.sin(now() * 0.7)
    elseif b.vy > 0 then
        local t = (PY - R - b.y) / b.vy
        local x = b.x + b.vx * t                    -- unfold the wall bounces
        local span = W - 2 * R
        x = (x - R) % (2 * span)
        if x > span then x = 2 * span - x end
        target = x + R + (G.aim or 0)
    else
        target = b.x
        G.aim = (math.random() - 0.5) * PW * 0.7
    end
    local d = target - G.px
    if math.abs(d) < 12 then return 0 end
    return d > 0 and 1 or -1
end

local function update(dt)
    local t = now()
    local dir
    if G.auto then
        dir = auto_dir()
    else
        dir = ((held.right or nudge.right > t) and 1 or 0) - ((held.left or nudge.left > t) and 1 or 0)
    end
    G.px = math.max(PW / 2, math.min(W - PW / 2, G.px + dir * PADDLE_V * dt))

    local b = G.ball
    if G.state == "serve" then
        b.x = G.px
        if t >= G.serve_t then launch() end
    elseif G.state == "play" then
        step_ball(b, dt)
        if b.y - R > H then
            G.lives = G.lives - 1
            if G.lives <= 0 then
                G.state, G.over_t = "over", t
            else
                serve()
                G.state = "serve"
            end
        elseif G.left == 0 then
            G.level = G.level + 1
            G.bricks, G.left = new_bricks(), ROWS * COLS
            G.speed = math.min(VMAX, V0 + 60 * (G.level - 1))
            G.msg, G.msg_t = "LEVEL " .. G.level, t + 2
            serve()
            G.state = "serve"
        end
    elseif G.state == "over" and t - G.over_t > 6 then
        new_game(true)
    end
    -- a real player who walked off: the robot takes over
    if not G.auto and t - last_input > 45 and G.state ~= "over" then new_game(true) end

    for i = #G.parts, 1, -1 do
        local p = G.parts[i]
        p.t = p.t - dt
        if p.t <= 0 then table.remove(G.parts, i)
        else p.x, p.y, p.vy = p.x + p.vx * dt, p.y + p.vy * dt, p.vy + 1200 * dt end
    end
    step_stress(dt)
end

-- ── drawing ──
local function rect(x, y, w, h)
    return string.format("m %d %d l %d %d %d %d %d %d ", x, y, x + w, y, x + w, y + h, x, y + h)
end

local K = 0.5523
local function circle(x, y, r)
    local k = r * K
    return string.format("m %d %d b %d %d %d %d %d %d b %d %d %d %d %d %d b %d %d %d %d %d %d b %d %d %d %d %d %d ",
        x + r, y, x + r, y + k, x + k, y + r, x, y + r, x - k, y + r, x - r, y + k, x - r, y,
        x - r, y - k, x - k, y - r, x, y - r, x + k, y - r, x + r, y - k, x + r, y)
end

local function shape(col, path, alpha)
    return string.format("{\\an7\\pos(0,0)\\bord0\\shad0\\1c&H%s&\\1a&H%s&\\p1}%s{\\p0}", col, alpha or "00", path)
end

local function text(x, y, an, size, col, s)
    return string.format("{\\an%d\\pos(%d,%d)\\fs%d\\bord3\\shad0\\1c&H%s&\\3c&H000000&\\b1}%s", an, x, y, size, col, s)
end

local stats = { fps = 0, upd = 0, ren = 0, events = 0, bytes = 0 }
local nobj = 0

local function render()
    local ev = {}
    nobj = 0
    local function put(col, path, alpha)
        if path ~= "" then ev[#ev + 1] = shape(col, path, alpha) end
    end
    -- bricks: one event per row colour (or one per brick, E)
    for r = 1, ROWS do
        local parts = {}
        for c = 1, COLS do
            local br = G.bricks[(r - 1) * COLS + c]
            if br.alive then
                nobj = nobj + 1
                local p = rect(br.x, br.y, br.w, br.h)
                if per_object then put(ROW_COLOURS[r], p) else parts[#parts + 1] = p end
            end
        end
        put(ROW_COLOURS[r], table.concat(parts))
    end
    -- particles
    local pp = {}
    for _, p in ipairs(G.parts) do
        nobj = nobj + 1
        local s = 10 * p.t / 0.7 + 3
        pp[p.row] = (pp[p.row] or "") .. rect(p.x - s / 2, p.y - s / 2, s, s)
    end
    for r, p in pairs(pp) do put(ROW_COLOURS[r], p) end
    -- paddle, ball
    put("F0F0F0", rect(G.px - PW / 2, PY, PW, PH))
    nobj = nobj + 2
    if G.state ~= "over" then put("FFFFFF", circle(G.ball.x, G.ball.y, R)) end
    -- stress balls
    if #stress > 0 then
        local sp = {}
        for _, b in ipairs(stress) do
            nobj = nobj + 1
            local p = circle(b.x, b.y, R)
            if per_object then put("40D0FF", p) else sp[#sp + 1] = p end
        end
        put("40D0FF", table.concat(sp))
    end
    -- HUD
    put("303030", rect(0, TOP - 4, W, 4))
    ev[#ev + 1] = text(40, 45, 4, 46, "FFFFFF", string.format("SCORE %d", G.score))
    ev[#ev + 1] = text(W / 2, 45, 5, 46, "FFFFFF", "LEVEL " .. G.level)
    ev[#ev + 1] = text(W - 40, 45, 6, 46, "FFFFFF", string.rep("● ", G.lives))
    local t = now()
    if G.auto and math.floor(t * 1.5) % 2 == 0 then
        ev[#ev + 1] = text(W / 2, 700, 5, 72, "28D8FF", "DRUK OP EEN KNOP")
    end
    if G.state == "over" then
        ev[#ev + 1] = text(W / 2, 600, 5, 110, "3B3BE8", "GAME OVER")
        ev[#ev + 1] = text(W / 2, 720, 5, 60, "FFFFFF", "SCORE " .. G.score)
    end
    if G.msg and t < G.msg_t then ev[#ev + 1] = text(W / 2, 700, 5, 90, "FFFFFF", G.msg) end
    if meter then
        ev[#ev + 1] = text(W - 30, H - 30, 3, 30, "40FF40", string.format(
            "%.0f fps  update %.2f ms  render %.2f ms  objects %d  events %d  ass %d kB",
            stats.fps, stats.upd * 1000, stats.ren * 1000, nobj, stats.events, stats.bytes / 1024))
    end
    ov.data = table.concat(ev, "\n")
    stats.events, stats.bytes = #ev, #ov.data
    ov:update()
end

-- ── loop ──
local last, acc_n, acc_t, log_t = now(), 0, 0, now()
local function tick()
    local t0 = now()
    local dt = math.min(0.05, t0 - last)
    last = t0
    update(dt)
    local t1 = now()
    render()
    local t2 = now()
    stats.upd = stats.upd * 0.9 + (t1 - t0) * 0.1
    stats.ren = stats.ren * 0.9 + (t2 - t1) * 0.1
    acc_n, acc_t = acc_n + 1, acc_t + dt
    if acc_t >= 0.5 then stats.fps, acc_n, acc_t = acc_n / acc_t, 0, 0 end
    if t0 - log_t >= 5 then
        log_t = t0
        mp.msg.info(string.format("stats fps=%.1f update=%.2fms render=%.2fms objects=%d events=%d bytes=%d",
            stats.fps, stats.upd * 1000, stats.ren * 1000, nobj, stats.events, stats.bytes))
    end
end

-- ── input: the two buttons ──
local function button(side)
    return function(e)
        local t = now()
        last_input = t
        if e.event == "down" then held[side] = true
        elseif e.event == "up" then held[side] = false
        else nudge[side] = t + 0.15 end
        if e.event ~= "up" and (G.auto or G.state == "over") then
            new_game(false)
            last_input = t
        elseif e.event ~= "up" and G.state == "serve" and G.serve_t - t > 0.3 then
            G.serve_t = t + 0.3                    -- a press serves sooner
        end
    end
end
for _, k in ipairs({ "LEFT", "a" }) do mp.add_forced_key_binding(k, "bo-left-" .. k, button("left"), { complex = true }) end
for _, k in ipairs({ "RIGHT", "l" }) do mp.add_forced_key_binding(k, "bo-right-" .. k, button("right"), { complex = true }) end
mp.add_forced_key_binding("f", "bo-meter", function() meter = not meter end)
mp.add_forced_key_binding("e", "bo-per-object", function() per_object = not per_object end)
mp.add_forced_key_binding("s", "bo-stress", function()
    for _ = 1, 50 do
        local a = math.random() * 2 * math.pi
        stress[#stress + 1] = { x = math.random(100, W - 100), y = math.random(TOP + 400, H - 100),
                                vx = 600 * math.cos(a), vy = 600 * math.sin(a) }
    end
    meter = true
end)
mp.add_forced_key_binding("S", "bo-stress-clear", function() stress = {} end)
-- for scripted tests: script-message breakout-stress N, breakout-meter on|off
mp.register_script_message("breakout-stress", function(n)
    stress = {}
    for _ = 1, tonumber(n) or 0 do
        local a = math.random() * 2 * math.pi
        stress[#stress + 1] = { x = math.random(100, W - 100), y = math.random(TOP + 400, H - 100),
                                vx = 600 * math.cos(a), vy = 600 * math.sin(a) }
    end
end)
mp.register_script_message("breakout-meter", function(v) meter = v ~= "off" end)
mp.register_script_message("breakout-per-object", function(v) per_object = v ~= "off" end)

math.randomseed(os.time())
new_game(true)
mp.add_periodic_timer(1 / 60, tick)
