-- Capability probe for mpv as a game engine. Driven by script-messages (see games/probe.py):
--   probe-ass on|off           a moving block + tick counter in ASS at 60 Hz
--   probe-sprites N            N bitmap overlays (overlay-add) moving at 60 Hz (N <= 63)
--   probe-http URL             fetch URL with curl in a subprocess (async), log time + size
--   probe-sound FILE           play FILE with a separate process (paplay / aplay / mpv), log spawn time
--   probe-write                write + read a JSON file (high scores) with io + mp.utils
-- Every result goes to the log as "probe: ...".
local mp = require "mp"
local utils = require "mp.utils"
local msg = require "mp.msg"

local W, H = 1920, 1080
local ov = mp.create_osd_overlay("ass-events")
ov.res_x, ov.res_y = W, H
local ass_on, n_sprites = false, 0
local tick_n, t0 = 0, mp.get_time()
local timer

-- a 64x64 premultiplied BGRA sprite file (a yellow square with a dark centre)
local SPR = "/tmp/probe_sprite.bgra"
do
    local f = assert(io.open(SPR, "wb"))
    local px = {}
    for y = 0, 63 do
        for x = 0, 63 do
            local inner = x > 16 and x < 48 and y > 16 and y < 48
            px[#px + 1] = inner and "\32\32\32\255" or "\0\216\255\255"
        end
    end
    f:write(table.concat(px)); f:close()
end

local function tick()
    tick_n = tick_n + 1
    local t = mp.get_time() - t0
    if ass_on then
        local x = math.floor((t * 600) % (W - 200))
        ov.data = string.format("{\\an7\\pos(0,0)\\bord0\\1c&H40FF40&\\p1}m %d 400 l %d 400 %d 600 %d 600{\\p0}\n" ..
            "{\\an7\\pos(40,40)\\fs80\\bord3}%d", x, x + 200, x + 200, x, tick_n)
        ov:update()
    end
    for i = 1, n_sprites do
        local x = math.floor((t * 500 + i * 97) % (W - 64))
        local y = 650 + (i % 6) * 66
        mp.command_native({ "overlay-add", i, x, y, SPR, 0, "bgra", 64, 64, 256 })
    end
end

mp.register_script_message("probe-ass", function(v)
    ass_on = v ~= "off"
    if not ass_on then ov:remove() end
end)
mp.register_script_message("probe-sprites", function(n)
    for i = 1, n_sprites do mp.command_native({ "overlay-remove", i }) end
    n_sprites = math.min(63, tonumber(n) or 0)
end)
mp.register_script_message("probe-http", function(url)
    local s = mp.get_time()
    mp.command_native_async({ name = "subprocess", args = { "curl", "-s", "-m", "10", url },
                              capture_stdout = true, playback_only = false },
        function(ok, res)
            msg.info(string.format("probe: http %s ok=%s status=%s bytes=%d %.0f ms", url, tostring(ok),
                tostring(res and res.status), res and res.stdout and #res.stdout or -1, (mp.get_time() - s) * 1000))
            local j = res and res.stdout and utils.parse_json(res.stdout)
            if j then msg.info("probe: http json keys " .. table.concat((function()
                local k = {} for kk in pairs(j) do k[#k + 1] = tostring(kk) end return k end)(), ",")) end
        end)
    msg.info(string.format("probe: http request sent, Lua blocked %.2f ms", (mp.get_time() - s) * 1000))
end)
mp.register_script_message("probe-sound", function(file)
    for _, player in ipairs({ { "paplay", file }, { "aplay", "-q", file },
                              { "mpv", "--no-video", "--really-quiet", file } }) do
        local s = mp.get_time()
        local ok = pcall(mp.command_native_async, { name = "subprocess", args = player, playback_only = false },
            function(ok2, res)
                msg.info(string.format("probe: sound %s finished ok=%s status=%s after %.0f ms", player[1],
                    tostring(ok2), tostring(res and res.status), (mp.get_time() - s) * 1000))
            end)
        msg.info(string.format("probe: sound %s spawned=%s, Lua blocked %.2f ms", player[1], tostring(ok),
            (mp.get_time() - s) * 1000))
    end
end)
mp.register_script_message("probe-write", function()
    local p = "/tmp/probe_scores.json"
    local js, err = utils.format_json({ scores = { { name = "ANNE", score = 1234 }, { name = "BOB", score = 999 } } })
    if not js then msg.info("probe: format_json failed: " .. tostring(err)) return end
    local f = io.open(p, "w"); f:write(js); f:close()
    local g = io.open(p); local back = utils.parse_json(g:read("*a")); g:close()
    msg.info("probe: write+read ok, first = " .. back.scores[1].name .. " " .. back.scores[1].score)
end)

mp.register_script_message("probe-pos", function()
    msg.info(string.format("probe: playing %s at %.1f s", tostring(mp.get_property("path")),
        mp.get_property_number("time-pos") or -1))
end)

timer = mp.add_periodic_timer(1 / 60, tick)
msg.info("probe: ready")
