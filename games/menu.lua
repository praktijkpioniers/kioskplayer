-- The arcade menu: what a staff tag opens (gamemode.py open_menu). Left / right scroll, both
-- together start the game (A.menu_buttons). The last line, STOPPEN, takes the screen back to the player (as does the staff tag
-- again, or nobody pressing a button for games_timeout_s). In a game, both buttons held 3 s come
-- back here.
-- The player gives the games as script-opts: arcade-games=a+b+c ("+": mpv splits script-opts on commas; only those with a .lua file) and
-- arcade-pick=<the one played last, highlighted first>. Without them (mpv --script=games/menu.lua
-- on a desktop) it lists every game it knows. A choice goes to the player as
-- script-message game-pick <name> ("" = stop); gamemode.py loads that game.
local mp = require "mp"
package.path = (debug.getinfo(1, "S").source:match("^@(.*/)") or "./") .. "?.lua;" .. package.path
local A = require "arcade"

-- titles and a line each; a game not listed here shows its file name
local INFO = {
    retroscoop        = { "RETROSCOOP",   "kijk 354 jaar terug in de tijd",   "7CFFB0" },
    water             = { "ONDER WATER",  "zet de polders onder water",       "6CC8FF" },
    schootsveld       = { "SCHOOTSVELD",  "houd het schootsveld vrij",        "E8C070" },
    seinpost          = { "SEINPOST",     "sein een woord in morse",          "FFE070" },
    waaier            = { "WAAIER",       "kantwind: een etappe door de polder", "F28C28" },
    polderprix        = { "POLDERPRIX",   "racen over de dijk",               "FF5A5A" },
    flipper_verkeer   = { "SPITSUUR",     "flipperen in de file",             "F2C230" },
    flipper_winter    = { "WINTERWEER",   "code oranje op de flipperkast",    "9CD0FF" },
    flipper_kerst     = { "KERSTFLIPPER", "ho ho hoge score",                 "FFD54A" },
    flipper_kerstdief = { "DE KERSTDIEF", "hij steelt de cadeaus!",           "7CFF7C" },
    breakout          = { "BREAKOUT",     "kaats de muur kapot",              "FF9A5A" },
    snake             = { "SNAKE",        "eet, groei, bijt jezelf niet",     "8CFF6A" },
    invasie           = { "INVASIE",      "houd ze tegen",                    "FF7AD0" },
}
local ORDER = { "retroscoop", "water", "schootsveld", "seinpost", "polderprix", "waaier", "flipper_verkeer", "flipper_winter",
                "flipper_kerst", "flipper_kerstdief", "breakout", "snake", "invasie" }

local games = {}
local opt = mp.get_opt("arcade-games")
if opt and opt ~= "" then
    for g in opt:gmatch("[^+,%s]+") do games[#games + 1] = g end
else
    for _, g in ipairs(ORDER) do games[#games + 1] = g end
end
local sel, chosen, chosen_t = 1, nil, 0
local SOUND = #games + 1                 -- sound on / off for the games (off when the arcade opens)
local STOP = #games + 2                  -- the last line: back to the player
local function sound_on() return mp.get_opt("arcade-sound") == "on" end
local function sound_info()
    return sound_on() and { "GELUID: AAN", "kiezen = geluid uit", "60D0FF" }
                      or { "GELUID: UIT", "kiezen = geluid aan", "8090A0" }
end
local function line_info(i)
    if i == STOP then return { "STOPPEN", "terug naar de film", "FF6060" } end
    if i == SOUND then return sound_info() end
    return INFO[games[i]] or { games[i]:upper(), "", "FFFFFF" }
end
-- a choice: the sound line switches here, at once; a game or STOPPEN goes to the player
local function choose(i)
    if i == SOUND then
        mp.commandv("change-list", "script-opts", "append", "arcade-sound=" .. (sound_on() and "off" or "on"))
        A.sound("bonus")
        return
    end
    chosen, chosen_t = i, A.now()
    A.sound("bonus")
end

local pick = mp.get_opt("arcade-pick")
for i, g in ipairs(games) do if g == pick then sel = i end end

-- the miniatures (games/thumbs, made by tools/shoot_thumbs.py): the player hands them over as raw
-- BGRA at the screen's pixel size, arcade-thumbs=<dir>:<x>:<y>:<w>:<h>; one bitmap overlay, the
-- chosen game's, replaced when the choice moves
local TH = nil
do
    local d, x, y, w, h = (mp.get_opt("arcade-thumbs") or ""):match("^(.+):(%d+):(%d+):(%d+):(%d+)$")
    if d then TH = { dir = d, x = tonumber(x), y = tonumber(y), w = tonumber(w), h = tonumber(h) } end
end
local THUMB_ID, thumb_shown = 7, false
local PX, PY, PW, PH = 1200, 220, 640, 360            -- the miniature's place (gamemode.THUMB_RECT)

local W, H = A.W, A.H
local ROW, TOP = 66, 200
local VISIBLE = math.floor((H - TOP - 150) / ROW)     -- rows that fit; the list scrolls past that

local function send(name)
    mp.commandv("script-message", "game-pick", name)
end

local game = { name = "menu", backdrop = "0C0C1A" }

function game.reset() chosen = nil end

game.press, game.release = A.menu_buttons(
    function(d) if not chosen then sel = (sel - 1 + d) % STOP + 1 end end,
    function() if not chosen then choose(sel) end end)

-- a controller: up/down move, A (or Start) chooses; Back leaves (arcade.lua's default)
function game.pad(name, ev)
    if ev == "up" or chosen then return chosen ~= nil end
    if name == "dpad_up" or name == "left_stick_up" then sel = (sel - 2) % STOP + 1; return true end
    if name == "dpad_down" or name == "left_stick_down" then sel = sel % STOP + 1; return true end
    if name == "action_down" or name == "start" then
        choose(sel)
        return true
    end
end

local function show_thumb()
    local g = sel <= #games and games[sel] or nil
    if thumb_shown == g then return end
    thumb_shown = g
    local f = TH and g and (TH.dir .. "/" .. g .. ".bgra")
    if f and require("mp.utils").file_info(f) then
        mp.command_native({ "overlay-add", THUMB_ID, TH.x, TH.y, f, 0, "bgra", TH.w, TH.h, TH.w * 4 })
    else
        mp.command_native({ "overlay-remove", THUMB_ID })
    end
end

function game.stop() mp.command_native({ "overlay-remove", THUMB_ID }) end

function game.update(dt)
    show_thumb()
    -- a short flash on the chosen line, then hand it to the player
    if chosen and A.now() - chosen_t > 0.35 then
        local c = chosen
        chosen = false                                 -- (false: sent; nil: free)
        send(c == STOP and "" or games[c])
    end
end

function game.draw(out)
    local t = A.now()
    out[#out + 1] = A.text(W / 2, 90, 5, 84, "FFD828", "ARCADE")
    out[#out + 1] = A.text(W / 2, 140, 5, 30, "A0A0C0", "voor de suppoosten - na een minuut of twee zonder knop terug naar de film")

    local first = math.max(1, math.min(sel - math.floor(VISIBLE / 2), STOP - VISIBLE + 1))
    local marks = {}
    for i = first, math.min(STOP, first + VISIBLE - 1) do
        local y = TOP + (i - first) * ROW
        local on = i == sel
        local info = line_info(i)
        if on then
            local flash = chosen and math.floor(t * 12) % 2 == 0
            out[#out + 1] = A.shape(flash and "FFFFFF" or "2A2A50", A.rect(80, y - 4, 1020, ROW - 8))
            marks[#marks + 1] = string.format("m %d %d l %d %d l %d %d ", 100, y + 6, 130, y + 25, 100, y + 44)
        end
        out[#out + 1] = A.text(160, y + 25, 4, on and 48 or 40, on and info[3] or "C8C8D8", info[1])
    end
    -- the chosen game: its miniature (a bitmap overlay, show_thumb) in a frame, its line below
    local info = line_info(sel)
    out[#out + 1] = A.shape(info[3], A.rect(PX - 6, PY - 6, PW + 12, PH + 12))
    out[#out + 1] = A.shape("101024", A.rect(PX, PY, PW, PH))
    if sel > #games or not TH then
        out[#out + 1] = A.text(PX + PW / 2, PY + PH / 2, 5, 56, info[3], info[1])
    end
    out[#out + 1] = A.text(PX + PW / 2, PY + PH + 60, 5, 52, info[3], info[1])
    out[#out + 1] = A.text(PX + PW / 2, PY + PH + 120, 5, 32, "E0E0F0", info[2])
    out[#out + 1] = A.shape("FFD828", table.concat(marks))
    if first > 1 then out[#out + 1] = A.text(590, TOP - 18, 5, 26, "7878A0", "▲") end
    if first + VISIBLE - 1 < STOP then out[#out + 1] = A.text(590, TOP + VISIBLE * ROW - 10, 5, 30, "7878A0", "▼") end

    -- a controller: its own labels (SDL's layout: A at the bottom of the four)
    if A.has_pad() then
        out[#out + 1] = A.text(W / 2, H - 70, 5, 36, "E0E0F0", "▲▼  kiezen      A  starten      BACK  stoppen")
        out[#out + 1] = A.text(W / 2, H - 25, 5, 24, "7878A0", "in een spel: BACK = terug naar dit menu")
        return
    end
    -- the kiosk's buttons: left is green, right is red
    A.menu_hint(out, H - 70, "starten")
    out[#out + 1] = A.text(W / 2, H - 25, 5, 24, "7878A0", "in een spel: beide knoppen 3 s vasthouden = terug naar dit menu")
end

A.run(game)
