-- The arcade menu: what a staff tag opens (gamemode.py open_menu). Right (red) = the next game,
-- left (green) = start it. The last line, STOPPEN, takes the screen back to the player (as does the staff tag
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
local STOP = #games + 1                  -- the last line: back to the player

local sel, chosen, chosen_t = 1, nil, 0
local pick = mp.get_opt("arcade-pick")
for i, g in ipairs(games) do if g == pick then sel = i end end

local W, H = A.W, A.H
local ROW, TOP = 66, 200
local VISIBLE = math.floor((H - TOP - 150) / ROW)     -- rows that fit; the list scrolls past that

local function send(name)
    mp.commandv("script-message", "game-pick", name)
end

local game = { name = "menu", backdrop = "0C0C1A" }

function game.reset() chosen = nil end

function game.press(side)
    if chosen then return end                          -- already on its way
    if side == "right" then
        sel = sel % STOP + 1
    else
        chosen, chosen_t = sel, A.now()
        A.sound("bonus")
    end
end

-- a controller: up/down move, A (or Start) chooses; Back leaves (arcade.lua's default)
function game.pad(name, ev)
    if ev == "up" or chosen then return chosen ~= nil end
    if name == "dpad_up" or name == "left_stick_up" then sel = (sel - 2) % STOP + 1; return true end
    if name == "dpad_down" or name == "left_stick_down" then sel = sel % STOP + 1; return true end
    if name == "action_down" or name == "start" then
        chosen, chosen_t = sel, A.now()
        A.sound("bonus")
        return true
    end
end

function game.update(dt)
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
    out[#out + 1] = A.text(W / 2, 150, 5, 30, "A0A0C0", "voor de suppoosten - na een minuut of twee zonder knop terug naar de film")

    local first = math.max(1, math.min(sel - math.floor(VISIBLE / 2), STOP - VISIBLE + 1))
    local marks = {}
    for i = first, math.min(STOP, first + VISIBLE - 1) do
        local y = TOP + (i - first) * ROW
        local on = i == sel
        local info = i == STOP and { "STOPPEN", "terug naar de film", "FF6060" }
                     or INFO[games[i]] or { games[i]:upper(), "", "FFFFFF" }
        if on then
            local flash = chosen and math.floor(t * 12) % 2 == 0
            out[#out + 1] = A.shape(flash and "FFFFFF" or "2A2A50", A.rect(360, y - 4, 1200, ROW - 8))
            marks[#marks + 1] = string.format("m %d %d l %d %d l %d %d ", 380, y + 6, 410, y + 25, 380, y + 44)
        end
        out[#out + 1] = A.text(440, y + 25, 4, on and 48 or 40, on and info[3] or "C8C8D8", info[1])
        if info[2] ~= "" then
            out[#out + 1] = A.text(1540, y + 25, 6, 28, on and "FFFFFF" or "7878A0", info[2])
        end
    end
    out[#out + 1] = A.shape("FFD828", table.concat(marks))
    if first > 1 then out[#out + 1] = A.text(W / 2, TOP - 30, 5, 30, "7878A0", "▲") end
    if first + VISIBLE - 1 < STOP then out[#out + 1] = A.text(W / 2, TOP + VISIBLE * ROW - 10, 5, 30, "7878A0", "▼") end

    -- a controller: its own labels (SDL's layout: A at the bottom of the four)
    if A.has_pad() then
        out[#out + 1] = A.text(W / 2, H - 70, 5, 36, "E0E0F0", "▲▼  kiezen      A  starten      BACK  stoppen")
        out[#out + 1] = A.text(W / 2, H - 25, 5, 24, "7878A0", "in een spel: BACK = terug naar dit menu")
        return
    end
    -- the kiosk's buttons: left is green, right is red
    out[#out + 1] = A.shape("30C040", A.circle(W / 2 - 420, H - 70, 26))
    out[#out + 1] = A.text(W / 2 - 380, H - 70, 4, 40, "60F070", "GROEN: starten")
    out[#out + 1] = A.shape("E03030", A.circle(W / 2 + 80, H - 70, 26))
    out[#out + 1] = A.text(W / 2 + 120, H - 70, 4, 40, "FF7070", "ROOD: volgende")
    out[#out + 1] = A.text(W / 2, H - 25, 5, 24, "7878A0", "in een spel: beide knoppen 3 s vasthouden = terug naar dit menu")
end

A.run(game)
