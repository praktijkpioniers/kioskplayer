-- SCHAAK: chess against Stockfish on two buttons (user's design, 2026-12-12).
--
-- Stockfish does all the rules: the legal moves (go perft 1), the position (d: Fen, Checkers,
-- Key) and the moves (MultiPV 5 for the player's suggestions, a limited-strength search for its
-- own). It runs as a short subprocess per turn (stdin held open with a sleep, so a search isn't
-- cut off by EOF): no process to keep alive, nothing left over when the game stops. Only listed
-- when the player finds stockfish (gamemode: catalog "needs"; script-opt need-stockfish=<path>).
--
-- Choosing a move with two buttons: the engine's five best moves for you, shuffled (so always
-- taking the first one plays a mediocre game, not Stockfish's), come first: right runs through
-- them twice, then through every legal move; left the same, backwards. A long press (either
-- button) or both together = play the move shown. Both held long = the options: go on, offer a
-- draw, resign, start again, close (saved).
--
-- Persistent per tag: a game started by a chess tag (game:chess, arcade-tag=<tag>) is saved
-- after every move in kioskgames/chess-<tag>.json, so you can walk away to think and pick it up
-- later; from the arcade menu it is the screen's own game (chess-arcade.json).
local mp = require "mp"
local utils = require "mp.utils"
local msg = require "mp.msg"
package.path = (debug.getinfo(1, "S").source:match("^@(.*/)") or "./") .. "?.lua;" .. package.path
local A = require "arcade"
local W, H, fmt = A.W, A.H, string.format

local ENGINE = mp.get_opt("need-stockfish") or "stockfish"
-- a soft Elo: the engine starts at chess-elo and moves with you, per tag: a win raises it, a loss
-- lowers it (saved with the game); within what Stockfish 15 and 16 both take
local ELO0 = tonumber(mp.get_opt("chess-elo") or "") or 1500
local ELO_STEP, ELO_MIN, ELO_MAX = 50, 1350, 2850
local SLOT = ((mp.get_opt("arcade-tag") or ""):gsub("[^%w_-]", ""))
if SLOT == "" then SLOT = "arcade" end
local TOP = 5                          -- suggestions
local LONG = 0.55                      -- s: a long press plays the move
local OPTIONS_HOLD = 0.9               -- s: both held this long = the options

-- ── the saved game ──
local function state_path()
    local base = os.getenv("XDG_STATE_HOME") or ((os.getenv("HOME") or "/tmp") .. "/.local/state")
    return base .. "/kioskgames", base .. "/kioskgames/chess-" .. SLOT .. ".json"
end
local S = nil                          -- { moves = {...}, me = "w"|"b", keys = {...}, won, drawn, lost }
local function save()
    local dir, p = state_path()
    mp.command_native({ name = "subprocess", args = { "mkdir", "-p", dir }, playback_only = false })
    local js = utils.format_json(S)
    local f = js and io.open(p .. ".tmp", "w")
    if f then f:write(js); f:close(); os.rename(p .. ".tmp", p) end
end
local function load()
    local _, p = state_path()
    local f = io.open(p)
    local t = f and utils.parse_json(f:read("*a") or "")
    if f then f:close() end
    if type(t) ~= "table" then t = {} end
    t.moves = type(t.moves) == "table" and t.moves or {}
    t.keys = type(t.keys) == "table" and t.keys or {}
    t.me = (t.me == "b") and "b" or "w"
    t.won, t.drawn, t.lost = t.won or 0, t.drawn or 0, t.lost or 0
    t.elo = math.max(ELO_MIN, math.min(ELO_MAX, tonumber(t.elo) or ELO0))
    return t
end

-- ── the position (for drawing; Stockfish is the referee) ──
local G = {}                           -- board[sq] = "P".."k" | nil, sq "e4"; turn; ...
local function parse_fen(fen)
    local b, rank, file = {}, 8, 1
    local place, turn = fen:match("^(%S+)%s+(%S)")
    for ch in (place or ""):gmatch(".") do
        if ch == "/" then rank, file = rank - 1, 1
        elseif ch:match("%d") then file = file + tonumber(ch)
        else b[string.char(96 + file) .. rank] = ch; file = file + 1 end
    end
    return b, turn
end
local START = "rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1"

-- a move on our own board copy (castling, en passant, promotion), for the picture until the engine answers
local function apply(b, mv)
    local from, to, promo = mv:sub(1, 2), mv:sub(3, 4), mv:sub(5, 5)
    local p = b[from]
    if not p then return end
    if p:lower() == "k" and math.abs(from:byte(1) - to:byte(1)) == 2 then      -- castling: the rook too
        local r = to:sub(2, 2)
        if to:sub(1, 1) == "g" then b["f" .. r], b["h" .. r] = b["h" .. r], nil
        else b["d" .. r], b["a" .. r] = b["a" .. r], nil end
    end
    if p:lower() == "p" and from:sub(1, 1) ~= to:sub(1, 1) and not b[to] then  -- en passant
        b[to:sub(1, 1) .. from:sub(2, 2)] = nil
    end
    b[to], b[from] = p, nil
    if promo ~= "" then b[to] = p == "P" and promo:upper() or promo end
end

local NAME = { p = "pion", n = "paard", b = "loper", r = "toren", q = "dame", k = "koning" }
local ORDER = { p = 1, n = 2, b = 3, r = 4, q = 5, k = 6 }
local function describe(b, mv)
    local from, to, promo = mv:sub(1, 2), mv:sub(3, 4), mv:sub(5, 5)
    local p = (b[from] or "?"):lower()
    if p == "k" and math.abs(from:byte(1) - to:byte(1)) == 2 then
        return to:sub(1, 1) == "g" and "rokade (kort)" or "rokade (lang)"
    end
    local s = (NAME[p] or "?") .. " " .. from .. " → " .. to
    local victim = b[to] or (p == "p" and from:sub(1, 1) ~= to:sub(1, 1) and "p")
    if victim then s = s .. "  slaat " .. NAME[victim:lower()] end
    if promo ~= "" then s = s .. "  wordt " .. NAME[promo] end
    return s
end

-- ── Stockfish ──
local busy = false
local function engine(cmds, think_ms, done)
    busy = true
    local script = 'uci\nsetoption name Threads value 1\nsetoption name Hash value 16\n' .. cmds
    mp.command_native_async({ name = "subprocess", playback_only = false, capture_stdout = true,
        args = { "sh", "-c", '(printf "%s" "$1"; sleep "$2") | "$3"', "sh", script,
                 fmt("%.2f", think_ms / 1000 + 0.4), ENGINE } },
        function(ok, r)
            busy = false
            local out = ok and r and r.stdout or ""
            G.engine_name = G.engine_name or out:match("^%s*(%S+ [%w%.]+)")
            if out == "" then msg.error("chess: no answer from " .. ENGINE); G.error = "de computer antwoordt niet" end
            done(out)
        end)
end
local function position()
    return "position startpos" .. (#S.moves > 0 and (" moves " .. table.concat(S.moves, " ")) or "") .. "\n"
end
local function parse_d(out)
    return out:match("Fen: ([^\n]+)"), (out:match("Checkers:([^\n]*)") or ""):match("%S") ~= nil,
           out:match("Key: (%x+)")
end

-- ── moves on the board: animated ──
-- yours slides over (0.4 s); the computer's first blinks its two squares, then slides, then a dot
-- pulses where it landed (~2 s). A knight swings along its L (a curve through the corner, lifted
-- a little) instead of sliding over the pieces; castling moves the rook along.
local function copy(b) local c = {} for k, v in pairs(b) do c[k] = v end return c end
local function movers(b, mv)
    local from, to = mv:sub(1, 2), mv:sub(3, 4)
    local p = b[from]
    local list = { { p = p, from = from, to = to } }
    if p and p:lower() == "k" and math.abs(from:byte(1) - to:byte(1)) == 2 then
        local r = to:sub(2, 2)
        local rf, rt = to:sub(1, 1) == "g" and "h" or "a", to:sub(1, 1) == "g" and "f" or "d"
        list[2] = { p = b[rf .. r], from = rf .. r, to = rt .. r }
    end
    return list
end
local function animate(mv, cpu)
    G.anim = { t0 = A.now(), before = copy(G.board), movers = movers(G.board, mv), from = mv:sub(1, 2),
               to = mv:sub(3, 4), cpu = cpu, blink = cpu and 0.9 or 0, slide = cpu and 0.65 or 0.4,
               dot = cpu and 0.6 or 0.35 }
end

local finish, think_engine
-- after every move: the position, its legal moves; the game's end; then whose turn
local function settle(out, then_fn)
    local fen, check, key = parse_d(out)
    if not fen then return end
    G.board, G.turn = parse_fen(fen)
    G.check = check
    G.fen = fen
    local legal = {}
    for m in out:gmatch("\n(%l%d%l%d%l?): %d+") do legal[#legal + 1] = m end
    if key then S.keys[#S.moves + 1] = key end           -- per ply: read twice, counted once
    local reps = 0
    for i = 1, #S.moves + 1 do if S.keys[i] == key then reps = reps + 1 end end
    local half = tonumber(fen:match("%S+ %S+ %S+ %S+ (%d+)")) or 0
    -- the material left: only kings (and one bishop or knight) can't mate
    local minor, other = 0, 0
    for _, p in pairs(G.board) do
        local l = p:lower()
        if l == "b" or l == "n" then minor = minor + 1 elseif l ~= "k" then other = other + 1 end
    end
    if #legal == 0 then
        return finish(check and (G.turn == S.me and "lost" or "won") or "drawn", check and "schaakmat" or "pat")
    elseif reps >= 3 then return finish("drawn", "drie keer dezelfde stelling")
    elseif half >= 100 then return finish("drawn", "vijftig zetten zonder slaan of pion")
    elseif other == 0 and minor <= 1 then return finish("drawn", "te weinig stukken om mat te zetten")
    end
    then_fn(legal)
end

-- your turn: the legal moves, and the engine's five best (full strength), shuffled
local function think_me()
    G.phase, G.top, G.all, G.c = "thinking", {}, {}, 0
    engine("setoption name MultiPV value " .. TOP .. "\n" .. position() .. "d\ngo perft 1\ngo movetime 700\n", 700,
        function(out)
            settle(out, function(legal)
                local best, score = {}, {}
                for line in out:gmatch("info [^\n]*") do
                    local k = tonumber(line:match(" multipv (%d+)"))
                    local mv = line:match(" pv (%S+)")
                    if k and mv then
                        best[k] = mv
                        local cp, mate = line:match(" score cp (%-?%d+)"), line:match(" score mate (%-?%d+)")
                        score[k] = cp and tonumber(cp) or (tonumber(mate) or 0) > 0 and 10000 or -10000
                    end
                end
                G.eval = score[1] or 0                              -- for a draw offer (your side)
                for i = 1, TOP do if best[i] then G.top[#G.top + 1] = best[i] end end
                for i = #G.top, 2, -1 do local j = math.random(i); G.top[i], G.top[j] = G.top[j], G.top[i] end
                table.sort(legal, function(a, b)
                    local pa, pb = (G.board[a:sub(1, 2)] or "k"):lower(), (G.board[b:sub(1, 2)] or "k"):lower()
                    if pa ~= pb then return ORDER[pa] < ORDER[pb] end
                    return a < b
                end)
                G.all = legal
                if #G.top == 0 then G.top = { legal[1] } end
                G.phase = "choose"
            end)
        end)
end

-- the engine's move (limited strength)
think_engine = function()
    G.phase = "engine"
    engine("setoption name UCI_LimitStrength value true\nsetoption name UCI_Elo value " .. S.elo .. "\n" ..
           position() .. "go movetime 900\n", 900, function(out)
        local mv = out:match("bestmove (%l%d%l%d%l?)")
        if not mv then G.error = "de computer geeft geen zet"; return end
        G.last = mv
        animate(mv, true)
        apply(G.board, mv)
        S.moves[#S.moves + 1] = mv
        save()
        think_me()
    end)
end

-- the position after a move: whose turn, or the end
local function after_move()
    engine(position() .. "d\ngo perft 1\n", 0, function(out)
        settle(out, function() if G.turn == S.me then think_me() else think_engine() end end)
    end)
end

finish = function(result, why)
    G.phase, G.result, G.why = "over", result, why
    S[result] = (S[result] or 0) + 1
    local step = result == "won" and ELO_STEP or result == "lost" and -ELO_STEP or 0
    S.elo = math.max(ELO_MIN, math.min(ELO_MAX, S.elo + step))
    G.elo_note = step > 0 and fmt("de computer wordt sterker: %d elo", S.elo)
                 or step < 0 and fmt("de computer doet het rustiger aan: %d elo", S.elo) or nil
    S.moves, S.keys = {}, {}
    G.shown_me = S.me                                      -- (the finished game keeps its side up)
    S.me = S.me == "w" and "b" or "w"                      -- the next game: the other colour
    save()
    A.report("result", { game = "chess", result = result, why = why, slot = SLOT })
    A.game_over(function() G.result, G.shown_me, G.last = nil, nil, nil; after_move() end)
end

local function play(mv)
    if not mv or G.phase ~= "choose" then return end
    G.last = mv
    animate(mv, false)
    apply(G.board, mv)
    S.moves[#S.moves + 1] = mv
    save()
    G.phase = "moving"
    A.sound("bonus")
    after_move()
end

local function shown()
    local c, top, all = G.c, G.top, G.all
    if c > -2 * #top and c < 2 * #top then
        return top[c % #top + 1], fmt("suggestie %d van %d", c % #top + 1, #top)
    end
    local n = #all
    if n == 0 then return nil, "" end
    local i = c > 0 and (c - 2 * #top) % n + 1 or n - ((-c - 2 * #top) % n)
    return all[i], fmt("alle zetten: %d van %d", i, n)
end

-- ── the options (both held long) ──
local OPTS = { "Doorgaan", "Remise aanbieden", "Opgeven", "Opnieuw beginnen", "Sluiten (wordt bewaard)" }
local opt_sel = 1
local function option(i)
    G.options = false
    if i == 2 then
        -- Stockfish takes a draw when it isn't better: you are not worse, after the opening
        if G.eval and (G.eval >= 150 or (G.eval >= -30 and #S.moves >= 30)) then
            finish("drawn", "remise aangenomen")
        else
            G.note, G.note_t = "de computer speelt liever door", A.now()
        end
    elseif i == 3 then finish("lost", "opgegeven")
    elseif i == 4 then
        S.moves, S.keys = {}, {}
        save()
        G.last = nil
        after_move()
    elseif i == 5 then mp.commandv("script-message", "game-back")
    end
end

-- ── buttons ──
local down_t, chord, chord_t = {}, false, 0
local game = { name = "chess", backdrop = "15171C" }
function game.press(side)
    down_t[side] = A.now()
    if A.held.left and A.held.right and not chord then chord, chord_t = true, A.now() end
end
function game.release(side, held)
    if chord then
        if A.held.left or A.held.right then return end        -- the other one still down
        chord = false
        local long = A.now() - chord_t >= OPTIONS_HOLD
        if G.anim and not G.options then return end
        if G.options then option(opt_sel)
        elseif long and G.phase == "choose" then G.options, opt_sel = true, 1
        else play((shown())) end
        return
    end
    if G.options then opt_sel = (opt_sel - 1 + (side == "left" and -1 or 1)) % #OPTS + 1; return end
    if G.phase ~= "choose" or G.anim then return end
    if held >= LONG then play((shown())); return end
    G.c = G.c + (side == "left" and -1 or 1)
end

-- a keyboard (desktop, demo): down = play the move shown, up = the options / choose in them
game.keys = {
    DOWN = function() if G.options then option(opt_sel) elseif not G.anim then play((shown())) end end,
    UP = function() if G.options then G.options = false elseif G.phase == "choose" and not G.anim then G.options, opt_sel = true, 1 end end,
}

function game.reset()
    S = load()
    G = { board = parse_fen(START), phase = "start" }
    if #S.moves > 0 then G.last = S.moves[#S.moves] end
    after_move()
end

function game.update(dt) end

-- ── the picture ──
local SQ, BX, BY = 112, 96, 92
-- the pieces: the Cburnett set traced to vector layers (tools/trace_pieces.py), no font needed;
-- layer 1 = the silhouette (dark), then light, dark, ... drawn depth by depth for all pieces
local PIECES = require "chess_pieces"
local INK = { [0] = "F8F8F8", [1] = "1A1A1A" }               -- light, dark (by depth: odd = dark)
local function me() return G.shown_me or S.me end
local function sq_xy(sq)
    local f, r = sq:byte(1) - 96, tonumber(sq:sub(2, 2))
    if me() == "b" then f, r = 9 - f, 9 - r end
    return BX + (f - 1) * SQ, BY + (8 - r) * SQ
end
local function rect_path(x, y, w, h) return fmt("m %d %d l %d %d l %d %d l %d %d ", x, y, x + w, y, x + w, y + h, x, y + h) end

-- a piece's layers into the depth buckets, centred on cx, cy, scaled
local function put_piece(depth, p, cx, cy, scale)
    local s = SQ * (scale or 1)
    local x, y = cx - s / 2, cy - s / 2
    for d, layer in ipairs(PIECES[p] or {}) do
        local t = depth[d] or {}
        depth[d] = t
        for _, poly in ipairs(layer) do
            t[#t + 1] = fmt("m %d %d", (x + poly[1] * s) * 4, (y + poly[2] * s) * 4)
            for k = 3, #poly, 2 do t[#t + 1] = fmt(" l %d %d", (x + poly[k] * s) * 4, (y + poly[k + 1] * s) * 4) end
            t[#t + 1] = " "
        end
    end
end
local function flush_pieces(out, depth)
    for d = 1, #depth do
        out[#out + 1] = fmt("{\\an7\\pos(0,0)\\bord0\\shad0\\1c&H%s&\\p3}%s{\\p0}", A.ass_col(INK[d % 2]),
            table.concat(depth[d]))
    end
end
local function centre(sq) local x, y = sq_xy(sq); return x + SQ / 2, y + SQ / 2 end

function game.draw(out)
    local an, at = G.anim, 0
    if an then
        at = A.now() - an.t0
        if at > an.blink + an.slide + an.dot then G.anim, an = nil, nil end
    end
    local sliding = an and at < an.blink + an.slide
    local light, dark = {}, {}
    for f = 1, 8 do for r = 1, 8 do
        local x, y = BX + (f - 1) * SQ, BY + (8 - r) * SQ
        local t = ((f + r) % 2 == 1) and light or dark
        t[#t + 1] = rect_path(x, y, SQ, SQ)
    end end
    out[#out + 1] = A.shape("EED8B4", table.concat(light))
    out[#out + 1] = A.shape("B07850", table.concat(dark))
    local function mark(sq, col, alpha)
        local x, y = sq_xy(sq)
        out[#out + 1] = A.shape(col, rect_path(x, y, SQ, SQ), 0, 0, alpha)
    end
    if an and at < an.blink then                                -- the computer's move: its squares blink
        if math.floor(at / 0.15) % 2 == 0 then mark(an.from, "FF9020", 50); mark(an.to, "FF9020", 50) end
    elseif G.last then mark(G.last:sub(1, 2), "E8D040", 110); mark(G.last:sub(3, 4), "E8D040", 90) end
    local mv, where = nil, ""
    if G.phase == "choose" and not an then mv, where = shown() end
    if mv then                                                  -- the move shown: a light fill, a firm edge
        for i, sq in ipairs({ mv:sub(1, 2), mv:sub(3, 4) }) do
            local x, y = sq_xy(sq)
            out[#out + 1] = A.shape("30C040", rect_path(x, y, SQ, SQ), 0, 0, i == 1 and 175 or 150)
            local e = 6
            out[#out + 1] = A.shape("20B030", rect_path(x, y, SQ, e) .. rect_path(x, y + SQ - e, SQ, e)
                .. rect_path(x, y + e, e, SQ - 2 * e) .. rect_path(x + SQ - e, y + e, e, SQ - 2 * e), 0, 0, 25)
        end
    end
    if G.check and G.board then
        for sq, p in pairs(G.board) do
            if p == (G.turn == "w" and "K" or "k") then mark(sq, "E03030", 60) end
        end
    end
    -- the pieces: every piece's layers, depth by depth (one event per depth); \p3 = quarter pixels
    -- while a move slides: the position before it without the moving pieces (a captured piece
    -- stays until the mover lands), the movers on top
    local base, moving = G.board or {}, nil
    if sliding then
        base, moving = copy(an.before), {}
        for _, m in ipairs(an.movers) do base[m.from] = nil end
    end
    local depth = {}
    for sq, p in pairs(base) do local cx, cy = centre(sq); put_piece(depth, p, cx, cy) end
    flush_pieces(out, depth)
    if moving then
        local t = math.max(0, math.min(1, (at - an.blink) / an.slide))
        local e = t * t * (3 - 2 * t)                           -- ease in and out
        for _, m in ipairs(an.movers) do
            if m.p then
                local x1, y1 = centre(m.from)
                local x2, y2 = centre(m.to)
                local x, y, lift = x1 + (x2 - x1) * e, y1 + (y2 - y1) * e, 0.06
                if m.p:lower() == "n" then                      -- the knight: round the corner of its L
                    local f = math.abs(m.from:byte(1) - m.to:byte(1)) == 2
                    local cxr, cyr = f and x2 or x1, f and y1 or y2
                    local u = 1 - e
                    x = u * u * x1 + 2 * u * e * cxr + e * e * x2
                    y = u * u * y1 + 2 * u * e * cyr + e * e * y2
                    lift = 0.15
                end
                put_piece(moving, m.p, x, y, 1 + lift * math.sin(math.pi * e))
            end
        end
        flush_pieces(out, moving)
    elseif an then                                              -- landed: a dot pulses
        local t = (at - an.blink - an.slide) / an.dot
        local cx, cy = centre(an.to)
        out[#out + 1] = A.shape(an.cpu and "FF9020" or "30C040", A.circle(cx, cy, 10 + 22 * t), 0, 0,
            math.floor(60 + 190 * t))
    end
    if mv then                                                  -- an arrow over the move shown
        local x1, y1 = sq_xy(mv:sub(1, 2)); local x2, y2 = sq_xy(mv:sub(3, 4))
        x1, y1, x2, y2 = x1 + SQ / 2, y1 + SQ / 2, x2 + SQ / 2, y2 + SQ / 2
        local dx, dy = x2 - x1, y2 - y1
        local len = math.max(1, math.sqrt(dx * dx + dy * dy))
        local ux, uy, w = dx / len, dy / len, 9
        local hx, hy = x2 - ux * 34, y2 - uy * 34
        out[#out + 1] = A.shape("20A030", fmt("m %d %d l %d %d l %d %d l %d %d l %d %d l %d %d l %d %d",
            x1 - uy * w, y1 + ux * w, hx - uy * w, hy + ux * w, hx - uy * 26, hy + ux * 26, x2, y2,
            hx + uy * 26, hy - ux * 26, hx + uy * w, hy - ux * w, x1 + uy * w, y1 - ux * w), 0, 0, 60)
    end
    for i = 1, 8 do                                             -- a-h, 1-8
        local f = me() == "b" and 9 - i or i
        out[#out + 1] = A.text(BX + (i - 0.5) * SQ, BY + 8 * SQ + 22, 5, 26, "A0A0A8", string.char(96 + f))
        out[#out + 1] = A.text(BX - 24, BY + (i - 0.5) * SQ, 5, 26, "A0A0A8", tostring(me() == "b" and i or 9 - i))
    end

    -- the right side
    local x = 1090
    out[#out + 1] = A.text(x, 110, 4, 64, "F0F0F0", "SCHAAK")
    out[#out + 1] = A.text(x, 170, 4, 30, "A0A0B0", fmt("jij speelt %s  -  de computer (ongeveer %d elo)",
        me() == "w" and "wit" or "zwart", S.elo))
    out[#out + 1] = A.text(x, 210, 4, 26, "808090", fmt("gewonnen %d   remise %d   verloren %d   ·   zet %d",
        S.won, S.drawn, S.lost, math.floor(#S.moves / 2) + 1))
    local status
    if G.error then status = G.error
    elseif G.phase == "over" then
        status = (G.result == "won" and "GEWONNEN!" or G.result == "lost" and "VERLOREN" or "REMISE") .. "  -  " .. G.why
    elseif G.phase == "engine" then status = "de computer denkt na ..."
    elseif G.phase == "choose" then status = G.check and "Jij bent aan zet - SCHAAK!" or "Jij bent aan zet"
    else status = "even kijken ..." end
    out[#out + 1] = A.text(x, 290, 4, 46, G.phase == "over" and "FFD828" or G.check and "FF6060" or "FFFFFF", status)
    if G.phase == "over" and G.elo_note then out[#out + 1] = A.text(x, 350, 4, 32, "A0C0FF", G.elo_note) end
    if G.note and A.now() - G.note_t < 4 then out[#out + 1] = A.text(x, 350, 4, 36, "FFB040", G.note) end
    if G.last and G.phase ~= "choose" and G.board then
        out[#out + 1] = A.text(x, 400, 4, 30, "A0A0B0", "laatste zet: " .. G.last:sub(1, 2) .. " → " .. G.last:sub(3, 4))
    end

    out[#out + 1] = A.text(W - 16, H - 14, 3, 18, "5A5E6A", "schaakcomputer: " .. (G.engine_name or "Stockfish")
        .. " (stockfishchess.org, GPL)")
    if G.options then
        out[#out + 1] = A.shape("1E2638", A.rect(x - 20, 440, 800, 70 * #OPTS + 40))
        for i, o in ipairs(OPTS) do
            local on = i == opt_sel
            if on then out[#out + 1] = A.shape("34466A", A.rect(x - 10, 450 + (i - 1) * 70, 780, 62)) end
            out[#out + 1] = A.text(x + 20, 481 + (i - 1) * 70, 4, on and 44 or 38, on and "FFD828" or "D0D0E0", o)
        end
        out[#out + 1] = A.text(x, 1020, 4, 28, "A0A0B0", "◀ ▶ kiezen      beide samen = doen")
        return
    end
    if mv then
        out[#out + 1] = A.text(x, 470, 4, 50, "60E070", describe(G.board, mv))
        out[#out + 1] = A.text(x, 525, 4, 30, "A0A0B0", where)
        for i, m in ipairs(G.top) do                           -- the suggestions, the one shown marked
            local on = m == mv
            out[#out + 1] = A.text(x + 30, 570 + i * 46, 4, on and 34 or 30, on and "FFFFFF" or "8890A0",
                (on and "▶ " or "   ") .. describe(G.board, m))
        end
    end
    out[#out + 1] = A.text(x, 930, 4, 28, "C0C0D0", "◀ ▶  andere zet   (eerst 2x de suggesties, dan alle zetten)")
    out[#out + 1] = A.text(x, 972, 4, 28, "C0C0D0", "lang indrukken of beide samen  =  zet spelen")
    out[#out + 1] = A.text(x, 1014, 4, 28, "C0C0D0", "beide lang vasthouden  =  opties (remise, opgeven, opnieuw, sluiten)")
end

A.run(game)
