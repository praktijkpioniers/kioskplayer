-- INVASIE: a shoot-'em-up in the marching-formation style, own art. Two buttons: left / right
-- (hold); the cannon fires by itself. Nobody playing: the robot plays (attract mode).
--
--   mpv --idle=yes --force-window=yes --no-osc --script=games/invasie.lua
--
-- Drawing: each alien row is ONE ASS event placed with \pos - its path is rebuilt only when an
-- alien in it dies or the legs move, so a marching formation costs next to nothing.
local mp = require "mp"
package.path = (debug.getinfo(1, "S").source:match("^@(.*/)") or "./") .. "?.lua;" .. package.path
local A = require "arcade"

local W, H = A.W, A.H
local TOP = 90
local P = 7                                    -- pixel size of the aliens
local COLS, ROWS = 10, 5
local CW, RH = 112, 78                         -- formation grid
local GROUND = 1040
local CANNON_Y = 975
local SHIELD_Y = 860

-- own designs: a jelly, a beetle, an eye (two frames each)
local ART = {
    jelly = { {
        "...XXXX...", ".XXXXXXXX.", "XX.XXXX.XX", "XXXXXXXXXX", "..X.XX.X..", ".X......X.", "X.X....X.X" }, {
        "...XXXX...", ".XXXXXXXX.", "XX.XXXX.XX", "XXXXXXXXXX", "..X.XX.X..", "..X....X..", ".X.X..X.X." } },
    beetle = { {
        "X..XXXX..X", ".XXXXXXXX.", "XXX.XX.XXX", "XXXXXXXXXX", ".XX....XX.", "X..X..X..X" }, {
        "...XXXX...", "XXXXXXXXXX", "XXX.XX.XXX", "XXXXXXXXXX", ".XX....XX.", ".X......X." } },
    eye = { {
        "...XXXX...", ".XXXXXXXX.", "XXX....XXX", "XXX.XX.XXX", "XXX....XXX", ".XXXXXXXX.", "X.X.XX.X.X" }, {
        "...XXXX...", ".XXXXXXXX.", "XXX....XXX", "XXX.XX.XXX", "XXX....XXX", ".XXXXXXXX.", ".X.X..X.X." } },
}
local ROW_KIND = { "jelly", "beetle", "beetle", "eye", "eye" }
local ROW_COL = { "E070F0", "40D8F0", "40D8F0", "70E060", "70E060" }
local ROW_PTS = { 30, 20, 20, 10, 10 }
local CANNON = A.pixels({ "....XX....", "...XXXX...", ".XXXXXXXX.", "XXXXXXXXXX", "XXXXXXXXXX" }, 8)
local CANNON_W = 80
local SAUCER = A.pixels({ "....XXXXXX....", "..XXXXXXXXXX..", ".XX.XX..XX.XX.", "XXXXXXXXXXXXXX", "..XXX....XXX.." }, 7)
local SAUCER_W = 98
local ALIEN_W, ALIEN_H = 10 * P, 7 * P

local G = {}
local PATHS = {}                               -- [kind][frame] -> path of one alien

for kind, frames in pairs(ART) do
    PATHS[kind] = { A.pixels(frames[1], P), A.pixels(frames[2], P) }
end

-- one shield: a block with an arch cut out, cells of 10 px
local SHIELD = { "..XXXXXXXXXX..", ".XXXXXXXXXXXX.", "XXXXXXXXXXXXXX", "XXXXXXXXXXXXXX",
                 "XXXXXXXXXXXXXX", "XXXX......XXXX", "XXX........XXX" }
local SC = 10

local function new_shields()
    local s = {}
    for i = 1, 4 do
        local x0 = W * i / 5 - #SHIELD[1] * SC / 2
        for r, line in ipairs(SHIELD) do
            for c = 1, #line do
                if line:sub(c, c) == "X" then
                    s[#s + 1] = { x = x0 + (c - 1) * SC, y = SHIELD_Y + (r - 1) * SC, alive = true }
                end
            end
        end
    end
    return s
end

local function new_wave()
    G.alive, G.left = {}, ROWS * COLS
    for r = 1, ROWS do G.alive[r] = {} for c = 1, COLS do G.alive[r][c] = true end end
    G.fx, G.fy = (W - COLS * CW) / 2, TOP + 80 + math.min(4, G.wave - 1) * 30
    G.fdir, G.frame, G.step_t = 1, 1, 0
    G.bombs, G.shot = {}, nil
    G.row_path = {}
    G.shields = new_shields()
    G.shield_path = nil
end

local function new_game(auto)
    G = { auto = auto, score = 0, lives = 3, wave = 1, px = W / 2, parts = {}, state = "play",
          saucer = nil, saucer_t = A.now() + 15, best = G.best or 0, hit_t = 0 }
    new_wave()
end

local function alien_rect(r, c)
    return G.fx + (c - 1) * CW + (CW - ALIEN_W) / 2, G.fy + (r - 1) * RH
end

local function burst(x, y, col, n)
    for _ = 1, n or 8 do
        local a = math.random() * 2 * math.pi
        local v = 120 + math.random() * 320
        G.parts[#G.parts + 1] = { x = x, y = y, vx = v * math.cos(a), vy = v * math.sin(a), t = 0.6, col = col }
    end
end

-- the formation's step time: slow when full, fast when few are left
local function step_time() return 0.04 + 0.6 * G.left / (ROWS * COLS) end

local function formation_edges()
    local lo, hi, bottom = nil, nil, nil
    for r = 1, ROWS do
        for c = 1, COLS do
            if G.alive[r][c] then
                lo = math.min(lo or c, c); hi = math.max(hi or c, c); bottom = r
            end
        end
    end
    return lo, hi, bottom
end

local function hit_shield(x, y, w, h)
    for _, s in ipairs(G.shields) do
        if s.alive and x < s.x + SC and x + w > s.x and y < s.y + SC and y + h > s.y then
            s.alive = false
            G.shield_path = nil
            -- crumble a neighbour or two
            for _, n in ipairs(G.shields) do
                if n.alive and math.abs(n.x - s.x) <= SC and math.abs(n.y - s.y) <= SC and math.random() < 0.35 then
                    n.alive = false
                end
            end
            return true
        end
    end
end

-- auto-fire holds while the cannon is under a piece of shield (it would shoot its own cover away)
local function under_shield(x)
    for _, s in ipairs(G.shields) do
        if s.alive and x > s.x - 4 and x < s.x + SC + 4 then return true end
    end
end

-- the robot: under the nearest column, out from under bombs
local function robot()
    local target = G.px
    local best = 1e9
    for c = 1, COLS do
        for r = ROWS, 1, -1 do
            if G.alive[r][c] then
                local x = alien_rect(r, c) + ALIEN_W / 2 + G.fdir * 30
                if math.abs(x - G.px) < best then best, target = math.abs(x - G.px), x end
                break
            end
        end
    end
    for _, b in ipairs(G.bombs) do
        if b.y > CANNON_Y - 260 and math.abs(b.x - G.px) < CANNON_W then
            target = G.px + (b.x < G.px and 200 or -200)
        end
    end
    local d = target - G.px
    if math.abs(d) < 10 then return 0 end
    return d > 0 and 1 or -1
end

local function update(dt)
    local t = A.now()
    if G.state == "over" then
        if t - G.over_t > (G.auto and 3 or 6) then new_game(true) end
        return
    end
    if G.state == "cleared" then
        if t - G.cleared_t > 2 then G.wave = G.wave + 1; new_wave(); G.state = "play" end
    end
    if not G.auto and A.idle() > 45 then new_game(true) return end

    -- the cannon (frozen a moment after a hit)
    if t > G.hit_t then
        local dir = G.auto and robot() or A.dir()
        G.px = math.max(CANNON_W / 2 + 20, math.min(W - CANNON_W / 2 - 20, G.px + dir * 650 * dt))
        if not G.shot and G.state == "play" and not under_shield(G.px) then G.shot = { x = G.px, y = CANNON_Y - 10 } end
    end

    if G.state == "play" then
        -- the formation marches
        G.step_t = G.step_t - dt
        if G.step_t <= 0 then
            G.step_t = step_time()
            G.frame = 3 - G.frame
            G.row_path = {}
            local lo, hi, bottom = formation_edges()
            local nx = G.fx + G.fdir * 18
            if nx + (lo - 1) * CW < 20 or nx + hi * CW > W - 20 then
                G.fdir, G.fy = -G.fdir, G.fy + 32
            else
                G.fx = nx
            end
            if G.fy + (bottom - 1) * RH + ALIEN_H >= CANNON_Y then
                G.state, G.over_t = "over", t
                if not G.auto then
                    G.best = math.max(G.best, G.score)
                    A.report("result", { game = "invasie", score = G.score, wave = G.wave })
                    A.game_over(function() new_game(false) end)
                end
            end
        end
        -- bombs: from the lowest alien of a random column
        if #G.bombs < 3 + G.wave and math.random() < dt * (0.9 + 0.2 * G.wave) then
            local c = math.random(1, COLS)
            for r = ROWS, 1, -1 do
                if G.alive[r][c] then
                    local x, y = alien_rect(r, c)
                    G.bombs[#G.bombs + 1] = { x = x + ALIEN_W / 2, y = y + ALIEN_H, v = 380 + 30 * G.wave }
                    break
                end
            end
        end
    end

    -- the shot
    local s = G.shot
    if s then
        s.y = s.y - 1500 * dt
        local gone = s.y < TOP or hit_shield(s.x - 3, s.y, 6, 24)
        if not gone then
            for r = 1, ROWS do
                for c = 1, COLS do
                    if G.alive[r][c] then
                        local x, y = alien_rect(r, c)
                        if s.x > x and s.x < x + ALIEN_W and s.y < y + ALIEN_H and s.y + 24 > y then
                            G.alive[r][c], gone = false, true
                            G.left = G.left - 1
                            G.score = G.score + ROW_PTS[r]
                            G.row_path[r] = nil
                            burst(x + ALIEN_W / 2, y + ALIEN_H / 2, ROW_COL[r], 10)
                            break
                        end
                    end
                end
                if gone then break end
            end
        end
        local sc = G.saucer
        if not gone and sc and s.y < 150 and math.abs(s.x - sc.x) < SAUCER_W / 2 then
            local pts = ({ 50, 100, 150, 300 })[math.random(1, 4)]
            G.score = G.score + pts
            burst(sc.x, 130, "FF5050", 20)
            G.pop = { x = sc.x, t = t + 1.2, pts = pts }
            G.saucer, gone = nil, true
        end
        if gone then G.shot = nil end
        if G.left == 0 and G.state == "play" then G.state, G.cleared_t = "cleared", t end
    end

    -- bombs fall
    for i = #G.bombs, 1, -1 do
        local b = G.bombs[i]
        b.y = b.y + b.v * dt
        local gone = b.y > GROUND or hit_shield(b.x - 4, b.y, 8, 20)
        if not gone and t > G.hit_t and b.y + 20 > CANNON_Y and b.y < CANNON_Y + 40
           and math.abs(b.x - G.px) < CANNON_W / 2 then
            gone = true
            G.lives = G.lives - 1
            burst(G.px, CANNON_Y + 20, "FFFFFF", 24)
            G.hit_t = t + 1.5
            G.bombs = {}
            if G.lives <= 0 then
                G.state, G.over_t = "over", t
                if not G.auto then
                    G.best = math.max(G.best, G.score)
                    A.report("result", { game = "invasie", score = G.score, wave = G.wave })
                    A.game_over(function() new_game(false) end)
                end
            end
            break
        end
        if gone then table.remove(G.bombs, i) end
    end

    -- the saucer
    if not G.saucer and t > G.saucer_t and G.state == "play" then
        local d = math.random() < 0.5 and 1 or -1
        G.saucer = { x = d > 0 and -SAUCER_W or W + SAUCER_W, d = d }
    end
    if G.saucer then
        G.saucer.x = G.saucer.x + G.saucer.d * 260 * dt
        if G.saucer.x < -2 * SAUCER_W or G.saucer.x > W + 2 * SAUCER_W then
            G.saucer, G.saucer_t = nil, t + 15 + math.random() * 15
        end
    elseif G.saucer_t < t then
        G.saucer_t = t + 15 + math.random() * 15
    end

    for i = #G.parts, 1, -1 do
        local p = G.parts[i]
        p.t = p.t - dt
        if p.t <= 0 then table.remove(G.parts, i)
        else p.x, p.y = p.x + p.vx * dt, p.y + p.vy * dt end
    end
end

local function draw(out)
    local t = A.now()
    -- the formation: one event per row, cached path, placed with \pos
    for r = 1, ROWS do
        if not G.row_path[r] then
            local parts = {}
            for c = 1, COLS do
                if G.alive[r][c] then
                    local ox = (c - 1) * CW + (CW - ALIEN_W) / 2
                    -- shift a whole alien: move each "m/l" point by ox (paths start at 0,0)
                    parts[#parts + 1] = PATHS[ROW_KIND[r]][G.frame]:gsub("(%-?%d+) (%-?%d+)", function(x, y)
                        return (tonumber(x) + ox) .. " " .. y
                    end)
                end
            end
            G.row_path[r] = table.concat(parts)
        end
        out[#out + 1] = A.shape(ROW_COL[r], G.row_path[r], G.fx, G.fy + (r - 1) * RH)
    end
    A.objects = A.objects + G.left
    -- shields (cached until a cell goes)
    if not G.shield_path then
        local parts = {}
        for _, s in ipairs(G.shields) do if s.alive then parts[#parts + 1] = A.rect(s.x, s.y, SC, SC) end end
        G.shield_path = table.concat(parts)
        G.shield_n = #parts
    end
    out[#out + 1] = A.shape("40C040", G.shield_path)
    A.objects = A.objects + (G.shield_n or 0)
    -- cannon (blinking after a hit), shot, bombs
    if G.state ~= "over" and (t > G.hit_t or math.floor(t * 8) % 2 == 0) then
        out[#out + 1] = A.shape("60F0A0", CANNON, G.px - CANNON_W / 2, CANNON_Y)
    end
    if G.shot then out[#out + 1] = A.shape("FFFFFF", A.rect(G.shot.x - 3, G.shot.y, 6, 24)) end
    local bp = {}
    for _, b in ipairs(G.bombs) do
        local z = math.floor(b.y / 12) % 2 == 0 and 4 or -4    -- a zigzag
        bp[#bp + 1] = string.format("m %d %d l %d %d %d %d %d %d ", b.x - 3 + z, b.y, b.x + 3 + z, b.y,
            b.x + 3 - z, b.y + 20, b.x - 3 - z, b.y + 20)
    end
    out[#out + 1] = A.shape("FFE060", table.concat(bp))
    A.objects = A.objects + #G.bombs + 2
    if G.saucer then out[#out + 1] = A.shape("FF5050", SAUCER, G.saucer.x - SAUCER_W / 2, 110) end
    if G.pop and t < G.pop.t then out[#out + 1] = A.text(G.pop.x, 130, 5, 40, "FF5050", tostring(G.pop.pts)) end
    -- particles, by colour
    local pp = {}
    for _, p in ipairs(G.parts) do
        local s = 4 + 8 * p.t / 0.6
        pp[p.col] = (pp[p.col] or "") .. A.rect(p.x - s / 2, p.y - s / 2, s, s)
    end
    for col, path in pairs(pp) do out[#out + 1] = A.shape(col, path) end
    A.objects = A.objects + #G.parts
    -- ground + HUD
    out[#out + 1] = A.shape("40C040", A.rect(0, GROUND, W, 4))
    out[#out + 1] = A.text(40, 45, 4, 46, "FFFFFF", "SCORE " .. G.score)
    out[#out + 1] = A.text(W / 2, 45, 5, 46, "FFFFFF", "INVASIE  -  GOLF " .. G.wave)
    out[#out + 1] = A.text(W - 40, 45, 6, 46, "FFFFFF", "BEST " .. G.best)
    local lp = {}
    for i = 1, G.lives - 1 do lp[#lp + 1] = A.pixels({ "..XX..", "XXXXXX", "XXXXXX" }, 6):gsub("(%-?%d+) (%-?%d+)",
        function(x, y) return (tonumber(x) + (i - 1) * 50) .. " " .. y end) end
    out[#out + 1] = A.shape("60F0A0", table.concat(lp), 40, GROUND + 14)
    if G.auto then A.attract_text(out, 560) end
    if G.state == "over" and not G.auto then
        out[#out + 1] = A.text(W / 2, 480, 5, 110, "FF5050", "GAME OVER")
        out[#out + 1] = A.text(W / 2, 600, 5, 60, "FFFFFF", "SCORE " .. G.score)
    end
    if G.state == "cleared" then out[#out + 1] = A.text(W / 2, 540, 5, 90, "FFFFFF", "GOLF " .. (G.wave + 1)) end
end

local function press()
    if G.auto or (G.state == "over" and A.now() - G.over_t > 1) then new_game(false) end
end

A.run{ name = "invasie", update = update, draw = draw, press = press,
       reset = function() new_game(true) end }
