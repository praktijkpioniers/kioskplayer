-- The admin screen (BEHEER): what a staff tag with admin:toggle opens (kioskplayer: do_action).
-- Hold any tag to the reader: the player sends its card (script-message admin-card <json>): its id,
-- what this screen couples it to (a language or a staff function), what the registry (track)
-- says, when it was last seen. Couple it here: a language, a function, or nothing.
-- A choice is NOT saved by this screen: it goes to the player (script-message admin-set <json>),
-- which waits for a staff tag of its own to be shown again before it writes config.json. So a
-- screen left open only shows things. It closes after games_timeout_s without a button or a tag.
--
-- Buttons: left = GREEN = choose, right = RED = next; RED held 0.8 s = back (on the first page:
-- close). The bar at the bottom always says what they do now.
local mp = require "mp"
package.path = (debug.getinfo(1, "S").source:match("^@(.*/)") or "./") .. "?.lua;" .. package.path
local A = require "arcade"
local utils = require "mp.utils"

local W, H = A.W, A.H
local LONG = 0.8
local GREEN, RED, DIM, WHITE, GOLD = "60F070", "FF7070", "8888A8", "FFFFFF", "FFD828"
local host = mp.get_opt("admin-host") or ""

local card = nil            -- the tag on screen (from the player)
local view = "wait"         -- wait | card | langs | actions | clear | approve
local sel = 1
local banner, banner_ok, banner_t = nil, true, 0
local red_down_t = nil

local function send(t)
    -- (a local: format_json returns two values, and a nil second one would be a 4th argument)
    local js, err = utils.format_json(t)
    if js then mp.commandv("script-message", "admin-set", js)
    else require("mp.msg").error("admin-set not sent: " .. tostring(err)) end
end
local function close() mp.commandv("script-message", "game-pick", "") end

-- the lines of the current view: { label, do = function } (the last one is always a way back)
local function items()
    if view == "card" then
        local l = {
            { "Taal kiezen", function() view, sel = "langs", 1 end },
            { "Functie kiezen", function() view, sel = "actions", 1 end },
        }
        if card.lang ~= "" or card.action ~= "" then
            l[#l + 1] = { "Koppeling wissen", function() view, sel = "clear", 2 end }
        end
        l[#l + 1] = { "Klaar - volgende tag", function() card, view, sel = nil, "wait", 1 end }
        return l
    elseif view == "langs" then
        local l = {}
        for _, p in ipairs(card.langs or {}) do
            l[#l + 1] = { p[2], function() send({ tag = card.tag, lang = p[1] }) end }
        end
        l[#l + 1] = { "Terug", function() view, sel = "card", 1 end }
        return l
    elseif view == "actions" then
        local l = {}
        for _, p in ipairs(card.actions or {}) do
            l[#l + 1] = { p[2], function() send({ tag = card.tag, action = p[1] }) end }
        end
        l[#l + 1] = { "Terug", function() view, sel = "card", 2 end }
        return l
    elseif view == "clear" then
        return {
            { "Ja, wissen", function() send({ tag = card.tag, clear = true }) end },
            { "Nee", function() view, sel = "card", 1 end },
        }
    end
    return {}
end

local function back()
    if view == "wait" then close()
    elseif view == "card" then card, view, sel = nil, "wait", 1
    elseif view == "approve" then send({ cancel = true }); view, sel = "card", 1
    else view, sel = "card", 1 end
end

mp.register_script_message("admin-card", function(js)
    local c = utils.parse_json(js or "")
    if type(c) ~= "table" then return end
    local new = not card or card.tag ~= c.tag
    card = c
    if c.saved and c.saved ~= "" then
        banner, banner_t = c.saved, A.now()
        banner_ok = not (c.saved:find("NIET") or c.saved:find("Te laat"))
        view, sel = "card", 1
        A.sound(banner_ok and "bonus" or "crash")
    elseif c.pending and c.pending ~= "" then
        view = "approve"
    elseif new then
        view, sel = "card", 1
        A.sound("honk")
    end
end)

local game = { name = "admin", backdrop = "0A1420" }

function game.reset() end

function game.press(side)
    if side == "right" then red_down_t = A.now() end
end

function game.release(side, held)
    if side == "right" then
        red_down_t = nil
        if held >= LONG or view == "approve" then return back() end
        local l = items()
        if #l > 0 then sel = sel % #l + 1 end
    else
        local l = items()
        if l[sel] then l[sel][2]() end
    end
end

function game.update(dt) end

local function reg_text(r)
    if not r then return "-" end
    local s = r.status
    if s == "busy" then return "zoeken..." end
    if s == "off" then return "geen register op dit scherm" end
    if s == "error" then return "niet bereikbaar" end
    if s == "unknown" then return "niet bekend" end
    local p = {}
    if r.lang ~= "" then p[#p + 1] = "taal " .. r.lang:upper() .. (r.fallback ~= "" and (" (anders " .. r.fallback:upper() .. ")") or "") end
    if r.action ~= "" then p[#p + 1] = "functie " .. r.action end
    return #p > 0 and table.concat(p, ", ") or "bekend, niets gekoppeld"
end

local function bar(out, green, red)
    local y = H - 64
    out[#out + 1] = A.shape("102030", A.rect(0, H - 120, W, 120))
    out[#out + 1] = A.shape("30C040", A.circle(120, y, 30))
    out[#out + 1] = A.text(170, y, 4, 42, GREEN, "GROEN: " .. green)
    local long = red_down_t and A.now() - red_down_t >= LONG
    out[#out + 1] = A.shape("E03030", A.circle(W / 2 + 120, y, 30))
    out[#out + 1] = A.text(W / 2 + 170, y, 4, 42, long and WHITE or RED, long and "LOSLATEN = TERUG" or ("ROOD: " .. red))
end

function game.draw(out)
    out[#out + 1] = A.text(60, 60, 4, 56, GOLD, "BEHEER")
    out[#out + 1] = A.text(W - 60, 60, 6, 32, DIM, host)
    out[#out + 1] = A.text(W - 60, 100, 6, 24, DIM, "sluit vanzelf na anderhalve minuut zonder knop of tag")

    if banner and A.now() - banner_t < 3 then
        out[#out + 1] = A.shape(banner_ok and "1E6A2A" or "7A1E1E", A.rect(0, 130, W, 70))
        out[#out + 1] = A.text(W / 2, 165, 5, 40, WHITE, (banner_ok and "OPGESLAGEN - " or "") .. banner)
    end

    if view == "wait" then
        out[#out + 1] = A.text(W / 2, 440, 5, 72, WHITE, "Houd een tag voor de lezer")
        out[#out + 1] = A.text(W / 2, 530, 5, 34, DIM, "een bandje, een kaart of een andere beheertag: je ziet wat eraan gekoppeld is")
        out[#out + 1] = A.text(W / 2, 600, 5, 30, DIM, "(de beheertag zelf sluit dit scherm, of keurt een keuze goed)")
        bar(out, "-", "lang vasthouden = sluiten")
        return
    end

    -- the tag's card, left
    local x, y = 80, 260
    out[#out + 1] = A.shape("14283C", A.rect(50, 220, 860, 600))
    out[#out + 1] = A.text(x, y, 4, 30, DIM, "TAG")
    out[#out + 1] = A.text(x, y + 45, 4, 56, WHITE, card.id)
    local here = card.lang ~= "" and ("Taal: " .. card.lang_label)
        or card.action ~= "" and ("Functie: " .. card.action_label) or "niets gekoppeld"
    out[#out + 1] = A.text(x, y + 130, 4, 30, DIM, "OP DIT SCHERM")
    out[#out + 1] = A.text(x, y + 172, 4, 42, card.lang ~= "" and GREEN or card.action ~= "" and GOLD or WHITE, here)
    out[#out + 1] = A.text(x, y + 250, 4, 30, DIM, "REGISTER (TRACK)")
    out[#out + 1] = A.text(x, y + 292, 4, 36, WHITE, reg_text(card.registry))
    out[#out + 1] = A.text(x, y + 370, 4, 30, DIM, "EERDER GEZIEN")
    out[#out + 1] = A.text(x, y + 412, 4, 36, WHITE, card.seen ~= "" and card.seen or "-")
    out[#out + 1] = A.text(x, y + 490, 4, 24, DIM, "op dit scherm gaat voor het register")

    if view == "approve" then
        out[#out + 1] = A.shape("3A2A08", A.rect(980, 220, 890, 600))
        out[#out + 1] = A.text(1425, 330, 5, 40, GOLD, card.pending)
        out[#out + 1] = A.text(1425, 470, 5, 52, WHITE, "Houd je beheertag")
        out[#out + 1] = A.text(1425, 540, 5, 52, WHITE, "voor de lezer")
        out[#out + 1] = A.text(1425, 640, 5, 30, DIM, "pas dan wordt het opgeslagen (binnen een minuut)")
        bar(out, "-", "annuleren")
        return
    end

    -- the choices, right
    local l = items()
    local title = view == "card" and "WAT WIL JE DOEN?" or view == "langs" and "TAAL VOOR DEZE TAG"
        or view == "actions" and "FUNCTIE VOOR DEZE TAG" or "KOPPELING WISSEN?"
    out[#out + 1] = A.text(1000, 250, 4, 32, DIM, title)
    local ROW = 64
    local visible = 8
    local first = math.max(1, math.min(sel - 4, #l - visible + 1))
    local marks = {}
    for i = first, math.min(#l, first + visible - 1) do
        local yy = 300 + (i - first) * ROW
        if i == sel then
            out[#out + 1] = A.shape("2A3A60", A.rect(980, yy, 890, ROW - 8))
            marks[#marks + 1] = string.format("m %d %d l %d %d l %d %d ", 995, yy + 12, 1020, yy + 28, 995, yy + 44)
        end
        out[#out + 1] = A.text(1040, yy + 28, 4, i == sel and 44 or 38, i == sel and GOLD or "C8C8D8", l[i][1])
    end
    out[#out + 1] = A.shape(GOLD, table.concat(marks))
    bar(out, view == "langs" and "deze taal" or view == "actions" and "deze functie" or "kiezen",
        "volgende  (lang: terug)")
end

A.run(game)
