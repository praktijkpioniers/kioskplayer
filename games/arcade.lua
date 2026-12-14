-- arcade.lua: what the mpv games share. A game script does
--
--   package.path = mp.get_script_directory() .. "/?.lua;" .. package.path   (or see below)
--   local A = require "arcade"
--   A.run{ name = "snake", update = function(dt) ... end, draw = function(out) ... end,
--          press = function(side) ... end }
--
-- Screen: one ASS overlay, 1920x1080 virtual (A.W, A.H). draw(out) adds ASS events to the list
-- `out` with A.shape / A.text / A.pixels. Shapes of one colour belong in ONE event (much cheaper).
-- Buttons: the two kiosk buttons, "left" and "right" (keys LEFT/RIGHT, a/l; letters survive remote
-- desktops). game.keys = { key = function } adds a game's own keys (demo/test). A.held.left/right
-- while down; game.press(side) on each press, game.release(side, held_s) when let go (a keypress
-- without down/up counts as held 0 s). Holding is real down/up when the keys send it.
-- Game controllers (mpv --input-gamepad: SDL, hot-plug, one layout for most pads; the design rule
-- in README: every game works on the two buttons, a controller enriches): the D-pad, left stick,
-- shoulders and triggers ARE the two buttons (left side = left, right side = right), so every game
-- plays with a pad as it is. game.pad(name, event) gets every pad button first ("action_down" = A,
-- "dpad_up", "left_stick_left", "start", ...: mpv's GAMEPAD_ name in lower case; event "down" /
-- "up" / "press"); return true = handled, else the default: two-button sides, Back/Start/Menu =
-- back (script-message game-back: a game -> the menu -> out). A.pad[name] = held; A.has_pad() =
-- a controller is attached (the player says so, arcade-pad) or one was used. Pad use reports
-- game-active (at most every 10 s) so the arcade doesn't time out under a pad-only player.
-- Attract mode: A.idle() = seconds since the last press (the game decides when the robot plays).
-- Errors: update/draw/press run under pcall; an error is logged, shown, and the game restarts
-- (game.reset) instead of the script dying.
-- Meter: F toggles fps / cost / object count; "stats ..." goes to the log every 5 s.
-- In the player (gamemode.py): script-message game-stop ends the game (drawing, keys, the script);
-- A.report("result", {...}) sends script-message game-result <json> to the player.
-- Backdrop: a full-screen fill under the game (game.backdrop "RRGGBB", false = none).
-- game.stop(): called on game-stop, for the game's own cleanup (overlay-add sprites).
-- The end of a played game: A.game_over(again) (only for a person's game, not the robot's) puts
-- the end screen over the game's last picture: the game stops moving, green (left) = again(),
-- red (right) = back to the menu (a game by its own tag: stop); no choice in OVER_WAIT s = game.reset() (the robot plays).
-- Sound: off unless the script-opt arcade-sound is "on" (the player sets it off when the arcade
-- opens, the menu toggles it); A.always_sound = true for a screen that beeps regardless (admin).
local mp = require "mp"
local msg = require "mp.msg"
local utils = require "mp.utils"

local A = { W = 1920, H = 1080, held = { left = false, right = false }, pad = {} }

local ov = mp.create_osd_overlay("ass-events")
ov.res_x, ov.res_y = A.W, A.H
local nudge = { left = 0, right = 0 }
local last_press = -1e9
local meter = false

function A.now() return mp.get_time() end
function A.idle() return mp.get_time() - last_press end
-- a hold ends by itself after HOLD_MAX s: over remote desktop (RustDesk) a key-up can get lost,
-- and the flipper would stay up for good
local HOLD_MAX, held_t = 5, { left = 0, right = 0 }
function A.down(side)
    local t = mp.get_time()
    return (A.held[side] and t - held_t[side] < HOLD_MAX) or nudge[side] > t
end
local pad_seen = (tonumber(mp.get_opt("arcade-pad") or "") or 0) > 0 and 0 or -1e9
function A.has_pad() return pad_seen > -1e9 end
function A.dir() return (A.down("right") and 1 or 0) - (A.down("left") and 1 or 0) end

-- the bar that says so: green ◀ and red ▶ scroll, both = <what>
function A.menu_hint(out, y, what)
    out[#out + 1] = A.shape("30C040", A.circle(A.W / 2 - 520, y, 26))
    out[#out + 1] = A.shape("E03030", A.circle(A.W / 2 - 450, y, 26))
    out[#out + 1] = A.text(A.W / 2 - 400, y, 4, 40, "E0E0F0", "◀ ▶  bladeren")
    out[#out + 1] = A.shape("30C040", A.circle(A.W / 2 + 60, y, 26))
    out[#out + 1] = A.text(A.W / 2 + 92, y, 4, 40, "E0E0F0", "+")
    out[#out + 1] = A.shape("E03030", A.circle(A.W / 2 + 150, y, 26))
    out[#out + 1] = A.text(A.W / 2 + 200, y, 4, 40, "FFD828", "samen = " .. what)
end

-- menus with two buttons (menu.lua, admin.lua): left / right scroll, both together = select.
-- Acting on letting go tells them apart: a press that overlapped the other button is a chord
-- and selects once, when both are up again. "Together" is forgiving (René 2026-12-14: it was
-- finicky): a single press waits CHORD_GRACE after letting go before it scrolls, and the other
-- button going down in that time makes it a chord too. Returns press, release for the game
-- table. (Both held 3 s still leaves, in gamemode.py.)
local CHORD_GRACE = 0.2
function A.menu_buttons(scroll, select)
    local chord, pending = false, nil          -- pending: { side, timer } of a scroll not done yet
    local function flush()
        if pending then
            local p = pending; pending = nil
            p.timer:kill()
            scroll(p.side == "left" and -1 or 1)
        end
    end
    local function press(side)
        if pending and pending.side ~= side then          -- the other one, just after: together
            pending.timer:kill(); pending = nil
            chord = true
            return
        end
        flush()                                             -- the same side again: that scroll first
        if A.held.left and A.held.right then chord = true end
    end
    local function release(side, held)
        if chord then
            if not (A.held.left or A.held.right) then chord = false; select() end
            return
        end
        local p = { side = side }
        p.timer = mp.add_timeout(CHORD_GRACE, function()
            if pending == p then pending = nil; scroll(side == "left" and -1 or 1) end
        end)
        pending = p
    end
    return press, release
end

-- ── drawing helpers (paths are strings; concatenate many into one shape) ──
local fmt = string.format
function A.rect(x, y, w, h)
    return fmt("m %d %d l %d %d %d %d %d %d ", x, y, x + w, y, x + w, y + h, x, y + h)
end
local K = 0.5523
function A.circle(x, y, r)
    local k = r * K
    return fmt("m %d %d b %d %d %d %d %d %d b %d %d %d %d %d %d b %d %d %d %d %d %d b %d %d %d %d %d %d ",
        x + r, y, x + r, y + k, x + k, y + r, x, y + r, x - k, y + r, x - r, y + k, x - r, y,
        x - r, y - k, x - k, y - r, x, y - r, x + k, y - r, x + r, y - k, x + r, y)
end
-- colour "RRGGBB" (as on the web) -> ASS &HBBGGRR&
local function ass_col(c) return c:sub(5, 6) .. c:sub(3, 4) .. c:sub(1, 2) end
A.ass_col = ass_col
-- a shape: path drawn at (x, y) (default 0, 0), colour RRGGBB, alpha 0 (solid) .. 255
function A.shape(col, path, x, y, alpha)
    if path == nil or path == "" then return nil end
    return fmt("{\\an7\\pos(%d,%d)\\bord0\\shad0\\1c&H%s&\\1a&H%02X&\\p1}%s{\\p0}", x or 0, y or 0,
        ass_col(col), alpha or 0, path)
end
-- text: an = ASS alignment (5 = centred on x, y; 4 left; 6 right)
function A.text(x, y, an, size, col, s)
    return fmt("{\\an%d\\pos(%d,%d)\\fs%d\\bord3\\shad0\\b1\\1c&H%s&\\3c&H000000&}%s", an, x, y, size,
        ass_col(col), s)
end
-- pixel art: rows of a picture ("X" = on) as one path of squares p wide, runs merged
function A.pixels(rows, p)
    local out = {}
    for r, line in ipairs(rows) do
        local c = 1
        while c <= #line do
            if line:sub(c, c) ~= " " and line:sub(c, c) ~= "." then
                local e = c
                while e < #line and line:sub(e + 1, e + 1) ~= " " and line:sub(e + 1, e + 1) ~= "." do e = e + 1 end
                out[#out + 1] = A.rect((c - 1) * p, (r - 1) * p, (e - c + 1) * p, p)
                c = e + 1
            else
                c = c + 1
            end
        end
    end
    return table.concat(out)
end

-- tell the player something (a result: score, level ...)
function A.report(kind, t)
    local js = utils.format_json(t)
    if js then mp.commandv("script-message", "game-" .. kind, js) end
end

-- high scores, kept per game in ~/.local/state/kioskgames/<name>.json: A.scores(name) -> list of
-- {score, date}, best first; A.add_score(name, score) -> its place (1..n) or nil
local function scores_path(name)
    local base = os.getenv("XDG_STATE_HOME") or ((os.getenv("HOME") or "/tmp") .. "/.local/state")
    return base .. "/kioskgames", base .. "/kioskgames/" .. name .. ".json"
end
function A.scores(name)
    local _, p = scores_path(name)
    local f = io.open(p)
    if not f then return {} end
    local t = utils.parse_json(f:read("*a") or "")
    f:close()
    return type(t) == "table" and type(t.scores) == "table" and t.scores or {}
end
function A.add_score(name, score, keep)
    if score <= 0 then return nil end
    local list = A.scores(name)
    list[#list + 1] = { score = score, date = os.date("%d-%m") }
    table.sort(list, function(a, b) return a.score > b.score end)
    while #list > (keep or 5) do table.remove(list) end
    local place
    for i, e in ipairs(list) do if e.score == score and not place then place = i end end
    local dir, p = scores_path(name)
    mp.command_native({ name = "subprocess", args = { "mkdir", "-p", dir }, playback_only = false })
    local js = utils.format_json({ scores = list })
    local f = js and io.open(p, "w")
    if f then f:write(js); f:close() end
    return place
end

-- a sound effect: games/sfx/<name>.wav (tools/make_sfx.py), in a subprocess (no mixer in Lua; a
-- spawn costs < 0.1 ms). paplay first; if that fails once, aplay from then on. One name at most
-- every `gap` seconds, so a burst of hits doesn't stack up twenty processes.
local SFX_DIR = (debug.getinfo(1, "S").source:match("^@(.*/)") or "./") .. "sfx/"
local players, sfx_last = { { "paplay" }, { "aplay", "-q" } }, {}
function A.sound(name, gap)
    if not A.always_sound and (mp.get_opt("arcade-sound") or "on") ~= "on" then return end
    local t = mp.get_time()
    if t - (sfx_last[name] or -1) < (gap or 0.12) or not players[1] then return end
    sfx_last[name] = t
    local args = {}
    for _, a in ipairs(players[1]) do args[#args + 1] = a end
    args[#args + 1] = SFX_DIR .. name .. ".wav"
    local tried = players[1]
    mp.command_native_async({ name = "subprocess", args = args, playback_only = false, capture_stderr = true },
        function(ok, r)
            if (not ok or (r and r.status ~= 0 and r.status ~= nil)) and players[1] == tried then
                msg.warn("sound: " .. tried[1] .. " failed, " .. (players[2] and players[2][1] or "no sound from now on"))
                table.remove(players, 1)
            end
        end)
end

-- a blinking "press a button" line for the attract mode
function A.attract_text(out, y, x, size)
    if math.floor(mp.get_time() * 1.5) % 2 == 0 then
        out[#out + 1] = A.text(x or A.W / 2, y or 700, 5, size or 72, "FFD828", "DRUK OP EEN KNOP")
    end
end

-- ── the end of a played game ──
local OVER_WAIT, OVER_ARM = 20, 1.2       -- s until the robot; s before a button counts (the last
                                          -- flipper press in the game shouldn't choose)
local over = nil
function A.game_over(again)
    if not over then over = { t = mp.get_time(), again = again, pressed = {} }; msg.info("end screen") end
end
function A.is_over() return over ~= nil end

local function over_panel(out)
    local y, W = A.H - 110, A.W
    out[#out + 1] = A.shape("000000", A.rect(0, y - 70, W, 140), 0, 0, 40)
    local armed = mp.get_time() - over.t >= OVER_ARM
    local fg = armed and "FFFFFF" or "808080"
    out[#out + 1] = A.shape("30C040", A.circle(W / 2 - 560, y, 36))
    out[#out + 1] = A.text(W / 2 - 505, y, 4, 56, fg, "NOG EEN KEER")
    out[#out + 1] = A.shape("E03030", A.circle(W / 2 + 200, y, 36))
    -- a game started by its own tag (arcade-solo) has no menu around it: red stops it
    out[#out + 1] = A.text(W / 2 + 255, y, 4, 56, fg, mp.get_opt("arcade-solo") == "1" and "STOPPEN" or "NAAR HET MENU")
end

-- ── the loop ──
function A.run(game)
    local stats = { fps = 0, upd = 0, ren = 0, events = 0, bytes = 0 }
    local last, acc_n, acc_t, log_t = mp.get_time(), 0, 0, mp.get_time()
    local err_until, err_text = 0, nil
    A.objects = 0

    local function fail(where, e)
        msg.error(game.name .. " " .. where .. ": " .. tostring(e))
        err_until, err_text = mp.get_time() + 3, tostring(e):sub(1, 120)
        over = nil
        if game.reset then pcall(game.reset) end
    end

    -- the end screen's buttons: on letting go (like the menus), one side alone
    local function over_button(side, ev)
        if ev ~= "up" or mp.get_time() - over.t < OVER_ARM then return end
        if not over.pressed[side] then return end            -- held from the game: a new press counts
        if A.held.left or A.held.right then return end       -- the other one still down: wait
        if over.chord then over.chord = false; return end    -- both were down together: nothing
        local again = over.again
        over = nil
        msg.info(side == "left" and "end screen: again" or "end screen: to the menu")
        if side == "left" then
            local ok, er = pcall(again)
            if not ok then fail("again", er) end
        else
            mp.commandv("script-message", "game-back")
        end
    end

    local function tick()
        local t0 = mp.get_time()
        local dt = math.min(0.05, t0 - last)
        last = t0
        local ok, e = true, nil
        if over and t0 - over.t > OVER_WAIT then
            over = nil
            if game.reset then ok, e = pcall(game.reset) end
        elseif not over or t0 - over.t < OVER_ARM then     -- the end plays out a moment, then stands still
            ok, e = pcall(game.update, dt)
        end
        if not ok then fail("update", e) end
        local t1 = mp.get_time()
        local out = {}
        if game.backdrop ~= false then out[1] = A.shape(game.backdrop or "101018", A.rect(0, 0, A.W, A.H)) end
        A.objects = 0
        ok, e = pcall(game.draw, out)
        if not ok then fail("draw", e); out = {} end
        if over then over_panel(out) end
        if t0 < err_until then
            out[#out + 1] = A.text(A.W / 2, A.H - 60, 5, 30, "FF6060", "fout: " .. err_text)
        end
        if meter then
            out[#out + 1] = A.text(A.W - 30, A.H - 30, 3, 30, "40FF40", fmt(
                "%.0f fps  update %.2f ms  draw %.2f ms  objects %d  events %d  ass %d kB",
                stats.fps, stats.upd * 1000, stats.ren * 1000, A.objects, stats.events, stats.bytes / 1024))
        end
        local list = {}
        for _, ev in ipairs(out) do if ev then list[#list + 1] = ev end end   -- (shape of "" = nil)
        ov.data = table.concat(list, "\n")
        ov:update()
        local t2 = mp.get_time()
        stats.events, stats.bytes = #list, #ov.data
        stats.upd = stats.upd * 0.9 + (t1 - t0) * 0.1
        stats.ren = stats.ren * 0.9 + (t2 - t1) * 0.1
        acc_n, acc_t = acc_n + 1, acc_t + dt
        if acc_t >= 0.5 then stats.fps, acc_n, acc_t = acc_n / acc_t, 0, 0 end
        if t0 - log_t >= 5 then
            log_t = t0
            msg.info(fmt("stats fps=%.1f update=%.2fms draw=%.2fms objects=%d events=%d bytes=%d",
                stats.fps, stats.upd * 1000, stats.ren * 1000, A.objects, stats.events, stats.bytes))
        end
    end

    local function button(side)
        return function(e)
            local t = mp.get_time()
            if e.event == "up" then
                A.held[side] = false
                if over then return over_button(side, "up") end
                if game.release then                       -- how long it was held: long presses
                    local ok, er = pcall(game.release, side, t - held_t[side])
                    if not ok then fail("release", er) end
                end
                return
            end
            if e.event == "repeat" then return end
            if e.event == "down" then A.held[side], held_t[side] = true, t else nudge[side] = t + 0.15 end
            last_press = t
            if over then
                if A.held.left and A.held.right then over.chord = true end
                over.pressed[side] = mp.get_time() - over.t >= OVER_ARM
                if e.event ~= "down" then over_button(side, "up") end
                return
            end
            if game.press then
                local ok, er = pcall(game.press, side)
                if not ok then fail("press", er) end
            end
            if e.event ~= "down" and game.release then    -- a keypress without down/up (IPC, some remotes): a short one
                local ok, er = pcall(game.release, side, 0)
                if not ok then fail("release", er) end
            end
        end
    end
    local p = game.name .. "-"
    local bound = {}
    local function bind(k, name, fn, opts)
        mp.add_forced_key_binding(k, name, fn, opts)
        bound[#bound + 1] = name
    end
    for _, k in ipairs({ "LEFT", "a" }) do bind(k, p .. "left-" .. k, button("left"), { complex = true }) end
    for _, k in ipairs({ "RIGHT", "l" }) do bind(k, p .. "right-" .. k, button("right"), { complex = true }) end
    -- both at once, as one key (a desktop window, remote desktop: two held keys don't arrive together)
    local left, right = button("left"), button("right")
    for _, k in ipairs({ "DOWN", "b" }) do
        bind(k, p .. "both-" .. k, function(e)
            if e.event == "repeat" then return end
            if e.event == "up" then right(e); left(e)
            elseif e.event == "down" then left(e); right(e)
            else left({ event = "down" }); right({ event = "down" }); right({ event = "up" }); left({ event = "up" }) end
        end, { complex = true })
    end
    -- the player's two buttons, sent as messages (gamemode.py), not as emulated keys: mpv lets
    -- only one emulated key be down, so a second keydown would release the first and the two
    -- buttons together (a menu's choose, a brake) could never be seen
    local btn = { left = button("left"), right = button("right") }
    mp.register_script_message("arcade-button", function(side, ev)
        if btn[side] and (ev == "down" or ev == "up") then btn[side]({ event = ev }) end
    end)
    -- game controllers: see the top
    local TWO = { dpad_left = "left", left_stick_left = "left", left_shoulder = "left", left_trigger = "left",
                  dpad_right = "right", left_stick_right = "right", right_shoulder = "right", right_trigger = "right" }
    local BACK = { back = true, start = true, menu = true }
    local sides, active_t = {}, -1e9
    for side in pairs({ left = 1, right = 1 }) do sides[side] = button(side) end
    for _, key in ipairs({ "ACTION_DOWN", "ACTION_RIGHT", "ACTION_LEFT", "ACTION_UP", "BACK", "MENU", "START",
                           "LEFT_SHOULDER", "RIGHT_SHOULDER", "LEFT_TRIGGER", "RIGHT_TRIGGER", "LEFT_STICK", "RIGHT_STICK",
                           "DPAD_UP", "DPAD_DOWN", "DPAD_LEFT", "DPAD_RIGHT",
                           "LEFT_STICK_UP", "LEFT_STICK_DOWN", "LEFT_STICK_LEFT", "LEFT_STICK_RIGHT",
                           "RIGHT_STICK_UP", "RIGHT_STICK_DOWN", "RIGHT_STICK_LEFT", "RIGHT_STICK_RIGHT" }) do
        local name = key:lower()
        bind("GAMEPAD_" .. key, p .. "pad-" .. name, function(e)
            if e.event == "repeat" then return end
            local t = mp.get_time()
            local ev = e.event == "up" and "up" or e.event == "down" and "down" or "press"
            A.pad[name] = ev == "down"
            pad_seen = t
            if ev ~= "up" then
                last_press = t
                if t - active_t > 10 then active_t = t; A.report("active", {}) end
            end
            if game.pad and not over then
                local ok, used = pcall(game.pad, name, ev)
                if not ok then fail("pad", used) elseif used then return end
            end
            if TWO[name] then
                sides[TWO[name]](e)
            elseif BACK[name] and ev ~= "up" then
                mp.commandv("script-message", "game-back")
            end
        end, { complex = true })
    end
    bind("f", p .. "meter", function() meter = not meter end)
    for k, fn in pairs(game.keys or {}) do bind(k, p .. "key-" .. k, function() pcall(fn) end) end   -- a game's own
    mp.register_script_message(game.name .. "-meter", function(v) meter = v ~= "off" end)

    math.randomseed(os.time())
    if game.reset then game.reset() end
    local timer = mp.add_periodic_timer(1 / 60, tick)
    A.report("started", { game = game.name })
    mp.register_script_message("game-stop", function()
        timer:kill()
        if game.stop then pcall(game.stop) end             -- the game's own cleanup (sprites)
        for _, name in ipairs(bound) do mp.remove_key_binding(name) end
        ov:remove()
        msg.info(game.name .. " stopped")
        mp.keep_running = false                    -- the script ends here
    end)
end

return A
