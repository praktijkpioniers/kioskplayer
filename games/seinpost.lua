-- SEINPOST: send a word in Morse from the fort. Two buttons: left = short (·), right = long (–).
-- A letter is done after a short pause; right -> it lights up green and the next one comes.
-- The fort's lamp flashes with every press; the code of the letter at hand is shown as a hint,
-- the whole alphabet on the right. Five words a round, scored on time.
-- Nobody playing: the robot sends words (attract mode).
--
--   mpv --idle=yes --force-window=yes --no-osc --script=games/seinpost.lua
local mp = require "mp"
package.path = (debug.getinfo(1, "S").source:match("^@(.*/)") or "./") .. "?.lua;" .. package.path
local A = require "arcade"

local W, H = A.W, A.H
local GAP_S = 1.1                               -- a pause this long ends the letter
local WORDS = { "FORT", "WATER", "SLUIS", "DIJK", "KANON", "VIJAND", "1672", "POLDER", "SEIN", "DAM",
                "MUUR", "BOOT", "HULP", "KAART", "VLAG" }
local MORSE = {
    A = ".-", B = "-...", C = "-.-.", D = "-..", E = ".", F = "..-.", G = "--.", H = "....", I = "..",
    J = ".---", K = "-.-", L = ".-..", M = "--", N = "-.", O = "---", P = ".--.", Q = "--.-", R = ".-.",
    S = "...", T = "-", U = "..-", V = "...-", W = ".--", X = "-..-", Y = "-.--", Z = "--..",
    ["0"] = "-----", ["1"] = ".----", ["2"] = "..---", ["3"] = "...--", ["4"] = "....-",
    ["5"] = ".....", ["6"] = "-....", ["7"] = "--...", ["8"] = "---..", ["9"] = "----.",
}
local WORDS_PER_ROUND = 5

local G = {}

local function pretty(code) return (code:gsub("%.", "· "):gsub("%-", "– ")) end

local function new_word()
    local w
    repeat w = WORDS[math.random(1, #WORDS)] until w ~= G.word
    G.word, G.pos, G.code, G.last_key, G.word_t = w, 1, "", nil, A.now()
    G.flash, G.wrong_t = {}, 0
end

local function new_game(auto)
    G = { auto = auto, score = 0, n = 0, state = "play", best = G.best or 0, lamp_until = 0,
          robot_q = {}, robot_t = 0 }
    new_word()
end

local function letter() return G.word:sub(G.pos, G.pos) end

local function finish_letter()
    if G.code == "" then return end
    if G.code == MORSE[letter()] then
        G.flash[G.pos] = "good"
        G.pos = G.pos + 1
        if G.pos > #G.word then
            local s = math.max(10, math.floor(200 - 10 * (A.now() - G.word_t)))
            G.score = G.score + s
            G.n = G.n + 1
            G.state, G.state_t, G.gain = "word", A.now(), s
        end
    else
        G.wrong_t = A.now()
        G.wrong_code = G.code
    end
    G.code = ""
end

local function key(sym)
    if G.state ~= "play" then return end
    G.code = G.code .. sym
    G.last_key = A.now()
    G.lamp_until = A.now() + (sym == "." and 0.18 or 0.5)
    if #G.code > 5 then finish_letter() end
end

-- the robot keys the letters with a human-ish rhythm
local function robot()
    local t = A.now()
    if t < G.robot_t or G.state ~= "play" then return end
    if #G.robot_q == 0 then
        for c in MORSE[letter()]:gmatch(".") do G.robot_q[#G.robot_q + 1] = c end
        if math.random() < 0.08 then G.robot_q[#G.robot_q + 1] = "." end      -- a slip now and then
        G.robot_q[#G.robot_q + 1] = "pause"
    end
    local s = table.remove(G.robot_q, 1)
    if s == "pause" then G.robot_t = t + GAP_S + 0.2
    else key(s); G.robot_t = t + (s == "." and 0.35 or 0.7) end
end

local function update()
    local t = A.now()
    if G.auto then robot() end
    if G.state == "play" then
        if G.code ~= "" and G.last_key and t - G.last_key > GAP_S then finish_letter() end
        if not G.auto and A.idle() > 45 then new_game(true) end
    elseif G.state == "word" and t - G.state_t > 2 then
        if G.n >= WORDS_PER_ROUND then
            G.state, G.state_t = "done", t
            if not G.auto then
                G.best = math.max(G.best, G.score)
                A.report("result", { game = "seinpost", score = G.score, words = G.n })
                A.game_over(function() new_game(false) end)
            end
        else
            G.state = "play"
            new_word()
        end
    elseif G.state == "done" and t - G.state_t > 7 then
        new_game(true)
    end
end

local function draw(out)
    local t = A.now()
    -- the fort with its signal mast and lamp
    out[#out + 1] = A.shape("2E4A2E", A.rect(0, 860, W, 220))
    out[#out + 1] = A.shape("6E5A44", "m 140 860 l 260 760 l 520 760 l 640 860 ")
    out[#out + 1] = A.shape("4A3A2A", A.rect(380, 420, 16, 340))
    local on = t < G.lamp_until or (not G.auto and (A.held.left or A.held.right))
    if on then
        out[#out + 1] = A.shape("FFF4B0", A.circle(388, 400, 120), 0, 0, 200)
        out[#out + 1] = A.shape("FFF4B0", A.circle(388, 400, 70), 0, 0, 120)
    end
    out[#out + 1] = A.shape(on and "FFFFE0" or "5A5A4A", A.circle(388, 400, 36))
    out[#out + 1] = A.text(388, 900, 5, 36, "FFFFFF", "SEINPOST")
    -- the word: letter boxes
    local n = #G.word
    local bw = 130
    local x0 = 1060 - n * bw / 2
    for i = 1, n do
        local x = x0 + (i - 1) * bw
        local col = (G.flash[i] == "good") and "3FB950" or (i == G.pos and "FFD828" or "404858")
        if i == G.pos and t - G.wrong_t < 0.6 then col = "E5484D" end
        out[#out + 1] = A.shape(col, A.rect(x, 250, bw - 16, 150))
        out[#out + 1] = A.text(x + (bw - 16) / 2, 325, 5, 110, (i == G.pos) and "101018" or "FFFFFF", G.word:sub(i, i))
    end
    if G.state == "play" then
        -- hint for the letter at hand, and what has been keyed so far
        out[#out + 1] = A.text(1060, 470, 5, 70, "FFD828", pretty(MORSE[letter()]))
        out[#out + 1] = A.text(1060, 580, 5, 90, "FFFFFF", G.code == "" and " " or pretty(G.code))
        if t - G.wrong_t < 1.2 then
            out[#out + 1] = A.text(1060, 680, 5, 44, "E5484D", pretty(G.wrong_code or "") .. " is niet " .. letter())
        end
    elseif G.state == "word" then
        out[#out + 1] = A.text(1060, 520, 5, 90, "3FB950", "VERSTUURD!  +" .. G.gain)
    elseif G.state == "done" then
        out[#out + 1] = A.text(1060, 520, 5, 90, "FFFFFF", "BERICHT AANGEKOMEN")
        out[#out + 1] = A.text(1060, 630, 5, 60, "FFD828", "SCORE " .. G.score)
    end
    -- the Morse table (letters, two columns)
    local keys = {}
    for k in pairs(MORSE) do if k:match("%a") then keys[#keys + 1] = k end end
    table.sort(keys)
    local col1 = {}
    for i, k in ipairs(keys) do
        local cx = 1620 + (i > 13 and 150 or 0)
        local cy = 140 + ((i - 1) % 13) * 52
        local hl = (G.state == "play" and k == letter()) and "FFD828" or "B0B8C8"
        out[#out + 1] = A.text(cx, cy, 4, 32, hl, k .. "  " .. MORSE[k]:gsub("%.", "·"):gsub("%-", "–"))
    end
    -- HUD and help
    out[#out + 1] = A.text(40, 45, 4, 46, "FFFFFF", "SCORE " .. G.score)
    out[#out + 1] = A.text(1060, 45, 5, 46, "FFFFFF", string.format("WOORD %d / %d", math.min(G.n + 1, WORDS_PER_ROUND), WORDS_PER_ROUND))
    out[#out + 1] = A.text(1060, 800, 5, 36, "FFFFFF", "LINKS: kort  ·        RECHTS: lang  –        even wachten: volgende letter")
    if G.auto then A.attract_text(out, 740) end
end

local function press(side)
    if G.auto or G.state == "done" then new_game(false) return end
    key(side == "left" and "." or "-")
end

A.run{ name = "seinpost", update = update, draw = draw, press = press, backdrop = "141C2A",
       reset = function() new_game(true) end }
