-- The admin screen (BEHEER): what a staff tag with admin:toggle opens (kioskplayer: do_action).
--
-- Top half: what this player does now (the video, the volume, seasonal themes) on the left, and
-- on the right a menu to change something: the volume, the video, themes on/off, the arcade,
-- screen off, close. Bottom half: tags - hold any tag to the reader and its card appears there:
-- its id, what this screen couples it to, what the registry (track) says, when it was last seen,
-- and choices to couple it (a language, a staff function, or nothing). Using it is optional.
--
-- Buttons (A.menu_buttons): left / right scroll, both together = choose. Both held 3 s leaves
-- (gamemode.py).
--
-- THE RULE: a setting (volume, video) or a tag coupling is NOT saved by this screen. It goes to
-- the player (script-message admin-set <json>), which waits for a staff tag of its own to be shown
-- again before it writes config.json; a screen left open only shows things. Themes, arcade and
-- screen off are done at once, as their staff tags would. The player sends what to show as
-- script-message admin-info <json> (asked with admin-hello) and admin-card <json> (a tag read).
local mp = require "mp"
package.path = (debug.getinfo(1, "S").source:match("^@(.*/)") or "./") .. "?.lua;" .. package.path
local A = require "arcade"
A.always_sound = true                    -- the staff screen beeps, sound on or off
local utils = require "mp.utils"

local W, H = A.W, A.H
local GREEN, DIM, WHITE, GOLD, ROWC = "60F070", "8888A8", "FFFFFF", "FFD828", "C8C8D8"
local host = mp.get_opt("admin-host") or ""

local info = { video = "", videos = {}, volume = 100, themes = true, pending = "" }
local card = nil            -- the tag on screen (from the player)
local focus = "menu"        -- menu | volume | videos | tag | langs | actions | games | clear
local sel = { menu = 1, videos = 1, tag = 1, langs = 1, actions = 1, games = 1, clear = 2 }
local vol = 100             -- the volume being chosen
local banner, banner_ok, banner_t = nil, true, 0

local function send(t)
    -- (a local: format_json returns two values, and a nil second one would be a 4th argument)
    local js, err = utils.format_json(t)
    if js then mp.commandv("script-message", "admin-set", js)
    else require("mp.msg").error("admin-set not sent: " .. tostring(err)) end
end
local function close() mp.commandv("script-message", "game-pick", "") end
local function pending()
    return (card and card.pending ~= "" and card.pending) or (info.pending ~= "" and info.pending) or nil
end

-- the lines of a list: { label, do = function }
local function items(f)
    if f == "menu" then
        return {
            { "Volume", function() vol, focus = info.volume, "volume" end },
            { "Video kiezen", function() focus, sel.videos = "videos", (info.video_i or 0) + 1 end },
            { "Seizoensthema " .. (info.themes and "uitzetten" or "aanzetten"), function() send({ ["do"] = "themes:toggle" }) end },
            { "Arcade openen", function() send({ ["do"] = "arcade:on" }) end },
            { "Scherm uit", function() send({ ["do"] = "power:off" }) end },
            { "Sluiten", close },
        }
    elseif f == "videos" then
        local l = {}
        for i, v in ipairs(info.videos or {}) do
            l[#l + 1] = { v, function() send({ setting = "video", value = i - 1 }); focus = "menu" end }
        end
        l[#l + 1] = { "Terug", function() focus = "menu" end }
        return l
    elseif f == "tag" then
        local l = {
            { "Taal kiezen", function() focus, sel.langs = "langs", 1 end },
            { "Functie kiezen", function() focus, sel.actions = "actions", 1 end },
        }
        if card.lang ~= "" or card.action ~= "" then
            l[#l + 1] = { "Koppeling wissen", function() focus, sel.clear = "clear", 2 end }
        end
        l[#l + 1] = { "Klaar", function() card, focus = nil, "menu" end }
        return l
    elseif f == "langs" then
        local l = {}
        for _, p in ipairs(card.langs or {}) do
            l[#l + 1] = { p[2], function() send({ tag = card.tag, lang = p[1] }) end }
        end
        l[#l + 1] = { "Terug", function() focus = "tag" end }
        return l
    elseif f == "actions" then
        local l = {}
        for _, p in ipairs(card.actions or {}) do
            l[#l + 1] = { p[2], function() send({ tag = card.tag, action = p[1] }) end }
        end
        -- a tag for one game (game:<name>): that game alone, the tag again stops it
        if #(card.games or {}) > 0 then
            l[#l + 1] = { "Eén spel ...", function() focus, sel.games = "games", 1 end }
        end
        l[#l + 1] = { "Terug", function() focus = "tag" end }
        return l
    elseif f == "games" then
        local l = {}
        for _, p in ipairs(card.games or {}) do
            l[#l + 1] = { p[2], function() send({ tag = card.tag, action = p[1] }) end }
        end
        l[#l + 1] = { "Terug", function() focus = "actions" end }
        return l
    elseif f == "clear" then
        return {
            { "Ja, wissen", function() send({ tag = card.tag, clear = true }) end },
            { "Nee", function() focus = "tag" end },
        }
    end
    return {}
end

local function scroll(d)
    if pending() then return end
    if focus == "volume" then
        vol = math.max(0, math.min(100, vol + 5 * d))
        return
    end
    local l = items(focus)
    if #l > 0 then sel[focus] = (sel[focus] - 1 + d) % #l + 1 end
end

local function choose()
    if pending() then                                  -- both = cancel the waiting choice
        send({ cancel = true })
        if card then card.pending = "" end
        info.pending = ""
        return
    end
    if focus == "volume" then
        send({ setting = "volume", value = vol })
        focus = "menu"
        return
    end
    local it = items(focus)[sel[focus]]
    if it then it[2]() end
end

local function show_banner(text)
    banner, banner_t = text, A.now()
    banner_ok = not (text:find("NIET") or text:find("Te laat"))
    A.sound(banner_ok and "bonus" or "crash")
end

mp.register_script_message("admin-info", function(js)
    local t = utils.parse_json(js or "")
    if type(t) ~= "table" then return end
    info = t
    if t.saved and t.saved ~= "" then show_banner(t.saved) end
end)

mp.register_script_message("admin-card", function(js)
    local c = utils.parse_json(js or "")
    if type(c) ~= "table" then return end
    local new = not card or card.tag ~= c.tag
    card = c
    if c.saved and c.saved ~= "" then
        show_banner(c.saved)
        focus, sel.tag = "tag", 1
    elseif new then
        focus, sel.tag = "tag", 1
        A.sound("honk")
    end
end)

local game = { name = "admin", backdrop = "0A1420" }
game.press, game.release = A.menu_buttons(scroll, choose)

function game.reset() mp.commandv("script-message", "admin-hello") end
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

-- a list in a box; the chosen line marked when this list has the focus
local function list(out, f, x, y, w, rows, title)
    out[#out + 1] = A.text(x + 20, y + 18, 4, 28, DIM, title)
    local l = items(f)
    local s, ROW = sel[f], 56
    local first = math.max(1, math.min(s - math.floor(rows / 2), #l - rows + 1))
    local marks = {}
    for i = first, math.min(#l, first + rows - 1) do
        local yy = y + 40 + (i - first) * ROW
        local on = i == s and focus == f
        if on then
            out[#out + 1] = A.shape("2A3A60", A.rect(x, yy, w, ROW - 6))
            marks[#marks + 1] = string.format("m %d %d l %d %d l %d %d ", x + 14, yy + 10, x + 38, yy + 25, x + 14, yy + 40)
        end
        out[#out + 1] = A.text(x + 56, yy + 25, 4, on and 40 or 34, on and GOLD or ROWC, l[i][1])
    end
    out[#out + 1] = A.shape(GOLD, table.concat(marks))
    if first > 1 then out[#out + 1] = A.text(x + w - 30, y + 18, 5, 26, DIM, "▲") end
    if first + rows - 1 < #l then out[#out + 1] = A.text(x + w - 30, y + 40 + rows * ROW, 5, 26, DIM, "▼") end
end

local function waiting(out, x, y, w, h, what)
    out[#out + 1] = A.shape("3A2A08", A.rect(x, y, w, h))
    out[#out + 1] = A.text(x + w / 2, y + h * 0.22, 5, 38, GOLD, what)
    out[#out + 1] = A.text(x + w / 2, y + h * 0.5, 5, 46, WHITE, "Houd je beheertag voor de lezer")
    out[#out + 1] = A.text(x + w / 2, y + h * 0.75, 5, 28, DIM, "pas dan wordt het opgeslagen (binnen een minuut)")
end

function game.draw(out)
    out[#out + 1] = A.text(60, 60, 4, 52, GOLD, "BEHEER")
    out[#out + 1] = A.text(W - 60, 50, 6, 30, DIM, host)
    out[#out + 1] = A.text(W - 60, 88, 6, 22, DIM, "sluit vanzelf na anderhalve minuut zonder knop of tag")
    if banner and A.now() - banner_t < 3 then
        out[#out + 1] = A.shape(banner_ok and "1E6A2A" or "7A1E1E", A.rect(0, 112, W, 56))
        out[#out + 1] = A.text(W / 2, 140, 5, 34, WHITE, (banner_ok and "OPGESLAGEN - " or "") .. banner)
    end

    -- ── top half: now, left; the menu, right ──
    out[#out + 1] = A.shape("14283C", A.rect(50, 180, 860, 370))
    out[#out + 1] = A.text(80, 215, 4, 26, DIM, "VIDEO")
    local vname = info.video ~= "" and info.video or "(geen video)"
    if #vname > 44 then vname = vname:sub(1, 42) .. "..." end
    out[#out + 1] = A.text(80, 258, 4, #vname > 30 and 32 or 40, WHITE, vname)
    out[#out + 1] = A.text(80, 320, 4, 26, DIM, "VOLUME")
    local v = focus == "volume" and vol or info.volume
    out[#out + 1] = A.shape("0A1420", A.rect(80, 345, 600, 34))
    if v > 0 then out[#out + 1] = A.shape(focus == "volume" and GOLD or GREEN, A.rect(80, 345, math.floor(6 * v), 34)) end
    out[#out + 1] = A.text(700, 362, 4, 36, focus == "volume" and GOLD or WHITE, v .. " %")
    out[#out + 1] = A.text(80, 425, 4, 26, DIM, "SEIZOENSTHEMA")
    out[#out + 1] = A.text(80, 466, 4, 36, info.themes and GREEN or WHITE, info.themes and "aan" or "uit")

    if info.pending ~= "" then
        waiting(out, 960, 180, 910, 370, info.pending)
    elseif focus == "volume" then
        out[#out + 1] = A.shape("14283C", A.rect(960, 180, 910, 370))
        out[#out + 1] = A.text(1415, 250, 5, 30, DIM, "VOLUME")
        out[#out + 1] = A.text(1415, 355, 5, 110, GOLD, vol .. " %")
        out[#out + 1] = A.text(1415, 470, 5, 30, DIM, "◀ zachter   ▶ harder   samen = kiezen")
    elseif focus == "videos" then
        list(out, "videos", 960, 180, 910, 5, "WELKE VIDEO SPEELT")
    else
        list(out, "menu", 960, 180, 910, 6, "WAT WIL JE VERANDEREN?")
    end

    -- ── bottom half: tags ──
    out[#out + 1] = A.shape("1E3048", A.rect(50, 572, W - 100, 3))
    if not card then
        out[#out + 1] = A.text(W / 2, 680, 5, 48, WHITE, "Tags instellen: houd een tag voor de lezer")
        out[#out + 1] = A.text(W / 2, 750, 5, 30, DIM, "een bandje, een kaart of een andere beheertag: je ziet wat eraan gekoppeld is")
        out[#out + 1] = A.text(W / 2, 800, 5, 26, DIM, "(de beheertag zelf sluit dit scherm, of keurt een keuze goed)")
    else
        local x, y = 80, 610
        out[#out + 1] = A.shape("14283C", A.rect(50, 592, 860, 380))
        out[#out + 1] = A.text(x, y + 10, 4, 24, DIM, "TAG")
        out[#out + 1] = A.text(x, y + 48, 4, 46, WHITE, card.id)
        local here = card.lang ~= "" and ("Taal: " .. card.lang_label)
            or card.action ~= "" and ("Functie: " .. card.action_label) or "niets gekoppeld"
        out[#out + 1] = A.text(x, y + 110, 4, 24, DIM, "OP DIT SCHERM")
        out[#out + 1] = A.text(x, y + 146, 4, 36, card.lang ~= "" and GREEN or card.action ~= "" and GOLD or WHITE, here)
        out[#out + 1] = A.text(x, y + 205, 4, 24, DIM, "REGISTER (TRACK)")
        out[#out + 1] = A.text(x, y + 240, 4, 32, WHITE, reg_text(card.registry))
        out[#out + 1] = A.text(x, y + 295, 4, 24, DIM, "EERDER GEZIEN")
        out[#out + 1] = A.text(x, y + 330, 4, 32, WHITE, card.seen ~= "" and card.seen or "-")
        if card.pending ~= "" then
            waiting(out, 960, 592, 910, 380, card.pending)
        else
            local f = (focus == "langs" or focus == "actions" or focus == "games" or focus == "clear") and focus or "tag"
            local title = f == "tag" and "DEZE TAG" or f == "langs" and "TAAL VOOR DEZE TAG"
                or f == "actions" and "FUNCTIE VOOR DEZE TAG" or f == "games" and "SPEL VOOR DEZE TAG"
                or "KOPPELING WISSEN?"
            list(out, f, 960, 592, 910, 5, title)
        end
    end

    -- ── the buttons ──
    if pending() then
        out[#out + 1] = A.text(W / 2, H - 45, 5, 34, "E0E0F0", "beide knoppen samen = annuleren")
    else
        A.menu_hint(out, H - 45, "kiezen")
    end
end

A.run(game)
