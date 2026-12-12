-- Snake for mpv (two buttons: turn left / turn right, as the snake sees it). Nobody playing: the
-- robot plays (attract mode); any button starts a game. See arcade.lua for the shared parts.
--
--   mpv --idle=yes --force-window=yes --no-osc --script=games/snake.lua
local mp = require "mp"
package.path = (debug.getinfo(1, "S").source:match("^@(.*/)") or "./") .. "?.lua;" .. package.path
local A = require "arcade"

local W, H = A.W, A.H
local TOP = 90
local C = 40                                  -- cell size
local COLS, ROWS = math.floor(W / C), math.floor((H - TOP - 10) / C)
local X0, Y0 = (W - COLS * C) / 2, TOP + 6
local DIRS = { { 1, 0 }, { 0, 1 }, { -1, 0 }, { 0, -1 } }   -- right, down, left, up (clockwise)

local G = {}

local function key(x, y) return y * COLS + x end

local function place_food()
    for _ = 1, 2000 do
        local x, y = math.random(0, COLS - 1), math.random(0, ROWS - 1)
        if not G.occ[key(x, y)] then G.food = { x = x, y = y } return end
    end
end

local function new_game(auto)
    G = { auto = auto, dir = 1, turns = {}, body = {}, occ = {}, grow = 3, score = 0,
          step = 0.13, acc = 0, state = "play", best = G.best or 0 }
    local x, y = math.floor(COLS / 4), math.floor(ROWS / 2)
    for i = 0, 2 do
        table.insert(G.body, 1, { x = x + i, y = y })
        G.occ[key(x + i, y)] = true
    end
    place_food()
end

local function free(x, y)
    return x >= 0 and y >= 0 and x < COLS and y < ROWS and not G.occ[key(x, y)]
end

-- how many cells the snake could still reach from (x, y) (flood fill, capped)
local function room_from(x, y, cap)
    if not free(x, y) then return 0 end
    local seen, stack, n = { [key(x, y)] = true }, { { x, y } }, 0
    while #stack > 0 and n < cap do
        local c = table.remove(stack)
        n = n + 1
        for _, d in ipairs(DIRS) do
            local nx, ny = c[1] + d[1], c[2] + d[2]
            local k = key(nx, ny)
            if not seen[k] and free(nx, ny) then seen[k] = true; stack[#stack + 1] = { nx, ny } end
        end
    end
    return n
end

-- the robot: of straight / left / right, a move that keeps room to live, nearest the food
local function robot()
    local h = G.body[1]
    local best, best_score
    for _, turn in ipairs({ 0, -1, 1 }) do
        local d = (G.dir - 1 + turn) % 4 + 1
        local nx, ny = h.x + DIRS[d][1], h.y + DIRS[d][2]
        local room = room_from(nx, ny, #G.body + 10)
        if room > 0 then
            local dist = math.abs(nx - G.food.x) + math.abs(ny - G.food.y)
            local s = (room >= #G.body + 5 and 0 or 1000 - room) + dist + (turn == 0 and 0 or 0.5)
            if not best_score or s < best_score then best, best_score = d, s end
        end
    end
    if best then G.dir = best end
end

local function step()
    if G.auto then robot()
    elseif #G.turns > 0 then G.dir = (G.dir - 1 + table.remove(G.turns, 1)) % 4 + 1 end
    local h = G.body[1]
    local nx, ny = h.x + DIRS[G.dir][1], h.y + DIRS[G.dir][2]
    -- the tail moves away this step (unless growing), so the head may take its cell
    local tail = G.body[#G.body]
    if G.grow == 0 then G.occ[key(tail.x, tail.y)] = nil end
    if not free(nx, ny) then
        if G.grow == 0 then G.occ[key(tail.x, tail.y)] = true end
        G.state, G.over_t = "over", A.now()
        if not G.auto then
            G.best = math.max(G.best, G.score)
            A.report("result", { game = "snake", score = G.score, length = #G.body })
            A.game_over(function() new_game(false) end)
        end
        return
    end
    table.insert(G.body, 1, { x = nx, y = ny })
    G.occ[key(nx, ny)] = true
    if G.grow > 0 then G.grow = G.grow - 1 else table.remove(G.body) end
    if nx == G.food.x and ny == G.food.y then
        G.score = G.score + 10
        G.grow = G.grow + 3
        G.step = math.max(0.055, G.step * 0.97)
        place_food()
    end
end

local function update(dt)
    if G.state == "play" then
        G.acc = G.acc + dt
        while G.acc >= G.step and G.state == "play" do
            G.acc = G.acc - G.step
            step()
        end
        if not G.auto and A.idle() > 45 then new_game(true) end
    elseif A.now() - G.over_t > (G.auto and 2.5 or 5) then
        new_game(true)
    end
end

local function cell(x, y, inset)
    return A.rect(X0 + x * C + inset, Y0 + y * C + inset, C - 2 * inset, C - 2 * inset)
end

local function draw(out)
    -- the field
    out[#out + 1] = A.shape("1C2030", A.rect(X0, Y0, COLS * C, ROWS * C))
    -- the snake: body in one shape, the head on top with eyes
    local dead = G.state == "over" and math.floor(A.now() * 6) % 2 == 0
    local parts = {}
    for i = 2, #G.body do parts[#parts + 1] = cell(G.body[i].x, G.body[i].y, 3) end
    A.objects = A.objects + #G.body + 1
    out[#out + 1] = A.shape(dead and "A03030" or "3FB950", table.concat(parts))
    local h = G.body[1]
    out[#out + 1] = A.shape(dead and "FF5050" or "7EE787", cell(h.x, h.y, 1))
    local d = DIRS[G.dir]
    local cx, cy = X0 + h.x * C + C / 2 + d[1] * 8, Y0 + h.y * C + C / 2 + d[2] * 8
    local ex, ey = -d[2] * 9, d[1] * 9
    out[#out + 1] = A.shape("102010", A.circle(cx + ex, cy + ey, 5) .. A.circle(cx - ex, cy - ey, 5))
    -- the food: an apple
    local fx, fy = X0 + G.food.x * C + C / 2, Y0 + G.food.y * C + C / 2 + 2
    out[#out + 1] = A.shape("E5484D", A.circle(fx, fy, 15))
    out[#out + 1] = A.shape("3FB950", A.rect(fx + 1, fy - 22, 9, 6))
    -- HUD
    out[#out + 1] = A.text(40, 45, 4, 46, "FFFFFF", "SCORE " .. G.score)
    out[#out + 1] = A.text(W / 2, 45, 5, 46, "FFFFFF", "SNAKE")
    out[#out + 1] = A.text(W - 40, 45, 6, 46, "FFFFFF", "BEST " .. (G.best or 0))
    if G.auto then A.attract_text(out, 640) end
    if G.state == "over" and not G.auto then
        out[#out + 1] = A.text(W / 2, 520, 5, 110, "E5484D", "GAME OVER")
        out[#out + 1] = A.text(W / 2, 640, 5, 60, "FFFFFF", "SCORE " .. G.score)
    end
end

local function press(side)
    if G.auto or (G.state == "over" and A.now() - G.over_t > 1) then
        new_game(false)
        return
    end
    if G.state == "play" and #G.turns < 2 then
        G.turns[#G.turns + 1] = side == "left" and -1 or 1
    end
end

A.run{ name = "snake", update = update, draw = draw, press = press,
       reset = function() new_game(true) end }
