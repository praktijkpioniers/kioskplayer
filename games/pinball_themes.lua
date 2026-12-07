-- The pinball themes (pinball.lua): look, words, and one twist each.
--   verkeer    SPITSUUR       traffic-light bumpers (green pays double, red: "door rood!"), a speed
--                             camera that pays for speed, the A-1-2 lanes, the traffic-jam hole
--   winter     WINTERWEER     snow falling, gusts of wind push the ball, all icicles down = black ice
--                             (bumpers x3 for a while), the gritter hole
--   kerst      KERSTFLIPPER   baubles, twinkling lights, HO-HO-HO lanes, the chimney: three times = multiball
--   kerstdief  DE KERSTDIEF   a thief walks the top of the table stealing presents; hit him to get them
--                             back, five hits and Christmas is saved
-- Hooks (all optional): reset(G, P), tick(G, P, dt), on.<event>(G, P, arg) for bumper, sling,
-- target, targets_all, lane, lanes_all, saucer, mover; points(G, P, kind, obj); sense(G, P, ball);
-- draw_bg / draw_mid / draw_fg(out, G, P, put); draw_bumper(out, put, bumper, i, flashing);
-- panel(out, G, P, x); movers = { {x, y, r, vx, alive} } (bumpers that move).
local A = require "arcade"
local fmt = string.format
local now = A.now

local TH = {}

-- shared drawing bits
local function star_path(x, y, r)
    local p = {}
    for i = 0, 9 do
        local rr = i % 2 == 0 and r or r * 0.45
        local a = math.pi * i / 5 - math.pi / 2
        p[#p + 1] = fmt("%d %d", x + rr * math.cos(a), y + rr * math.sin(a))
    end
    return "m " .. p[1] .. " l " .. table.concat(p, " ", 2) .. " "
end
local function present(x, y, s)               -- a box with a ribbon: box path, ribbon path
    return A.rect(x - s, y - s, 2 * s, 2 * s), A.rect(x - 3, y - s, 6, 2 * s) .. A.rect(x - s, y - 3, 2 * s, 6)
end

-- ════════════════════════ SPITSUUR (bad traffic) ════════════════════════
TH.verkeer = {
    name = "flipper_verkeer", title = "SPITSUUR", subtitle = "flipperen in de file",
    colours = { backdrop = "16181C", table = "2A2D33", wall = "E8E8E8", sling = "F2C230", lit = "F2C230",
                unlit = "4A4A4A", target = "FF7A1A", bumper = "333333", bumper_top = "444444", flipper = "F2C230",
                title = "F2C230" },
    words = { lanes_all = "A12 VRIJ!", multiball = "INHAALSTROOK!", saved = "PECHHULP!" },
    lane_labels = { "A", "1", "2" },
    help = { "Groen licht: dubbele punten", "Door rood: boete (en punten)", "Flitspaal links: snel = bonus",
             "Alle pylonen om: wegwerk klaar", "A-1-2 rijstroken: bonus x" },
}
do
    local T = TH.verkeer
    local function light(i) return math.floor((now() / 2.2) + i) % 3 end   -- 0 red, 1 orange, 2 green
    function T.reset(G) G.km, G.flash_t = 0, 0 end
    function T.points(G, P, kind, bu)
        local l = light(bu.i or 0)
        if l == 2 then P.msg("GROEN! x2", 1) return 200 end
        if l == 0 then P.msg("DOOR ROOD!", 1) return 300 end
        return 100
    end
    T.on = {
        saucer = function(G, P) G.km = G.km + 3; P.msg(fmt("FILE: %d KM", G.km), 2) end,
        targets_all = function(G, P) P.msg("WEGWERK KLAAR!", 2) end,
    }
    function T.sense(G, P, b)                    -- the speed camera on the left
        if b.x < 130 and b.y > 360 and b.y < 520 and now() > (G.flash_t or 0) + 1.5 then
            local v = math.sqrt(b.vx * b.vx + b.vy * b.vy)
            if v > 1500 then
                G.flash_t = now()
                P.add(1500)
                P.msg(fmt("GEFLITST! %d km/u", math.floor(v / 12)), 2)
            end
        end
    end
    function T.draw_bg(out, G, P, put)
        local d = {}
        for y = 0, 1080, 60 do d[#d + 1] = A.rect(212, y, 6, 32) .. A.rect(422, y, 6, 32) end
        put("5A5D63", table.concat(d))
        local z = {}
        for x = 180, 420, 40 do z[#z + 1] = A.rect(x, 700, 22, 60) end   -- a zebra crossing
        put("3E4148", table.concat(z))
        put("3A3A3A", A.rect(26, 420, 30, 70))                             -- the speed camera
        put(now() - (G.flash_t or 0) < 0.25 and "FFFFFF" or "8A8A8A", A.circle(41, 440, 8))
        if now() - (G.flash_t or 0) < 0.12 then put("FFFFFF", A.rect(0, 0, 640, 1080), 120) end
    end
    function T.draw_bumper(out, put, bu, i, fl)
        bu.i = i
        local l = light(i)
        put(fl and "FFFFFF" or "202020", A.rect(bu.x - 22, bu.y - 36, 44, 72))
        local cols = { "E53935", "FFA726", "43A047" }
        for k = 0, 2 do
            local on = (k == 0 and l == 0) or (k == 1 and l == 1) or (k == 2 and l == 2)
            put(on and cols[k + 1] or "3A3A3A", A.circle(bu.x, bu.y - 22 + k * 22, 9))
        end
    end
    function T.panel(out, G, P, x)
        out[#out + 1] = A.text(x, 650, 5, 36, "FF7A1A", fmt("FILE: %d km", G.km or 0))
    end
end

-- ════════════════════════ WINTERWEER (bad winter weather) ════════════════════════
TH.winter = {
    name = "flipper_winter", title = "WINTERWEER", subtitle = "code oranje op de flipperkast",
    colours = { backdrop = "0E1620", table = "C8D8E8", wall = "4A6A8A", sling = "2E5A8A", lit = "FF8A2A",
                unlit = "8AA0B8", target = "E8F4FF", bumper = "F4F8FF", bumper_top = "D0E0F0", flipper = "2E5A8A",
                title = "9CD0FF", ball = "50606E", ball_hi = "B0C0D0" },
    words = { lanes_all = "IJSPRET!", multiball = "SNEEUWBAL!", saved = "GESTROOID!" },
    lane_labels = { "I", "J", "S" },
    help = { "Windstoten duwen de bal opzij", "Alle ijspegels: IJZEL!", "  (bumpers x3)", "Strooiwagen rechts",
             "I-J-S: bonus x" },
}
do
    local T = TH.winter
    local flakes = {}
    for i = 1, 90 do flakes[i] = { x = math.random(0, 1920), y = math.random(0, 1080), v = 40 + math.random() * 80, s = math.random(2, 5) } end
    function T.reset(G) G.gust_t = now() + 10; G.wind = nil; G.ice_until = 0; G.gritted = 0 end
    function T.tick(G, P, dt)
        local t = now()
        if not G.wind and t > G.gust_t then
            G.wind = (math.random() < 0.5 and -1 or 1) * (500 + math.random() * 300)
            G.gust_end = t + 2.5
            P.msg(G.wind < 0 and "<<< WINDSTOOT" or "WINDSTOOT >>>", 2)
        elseif G.wind and t > G.gust_end then
            G.wind, G.gust_t = nil, t + 12 + math.random() * 10
        end
        for _, f in ipairs(flakes) do
            f.y = f.y + f.v * dt
            f.x = f.x + ((G.wind or 0) * 0.15 + 10 * math.sin(f.y / 60)) * dt
            if f.y > 1085 then f.y, f.x = -5, math.random(0, 1920) end
            if f.x < -10 then f.x = 1925 elseif f.x > 1930 then f.x = -5 end
        end
    end
    function T.points(G) return now() < (G.ice_until or 0) and 300 or 100 end
    T.on = {
        targets_all = function(G, P) G.ice_until = now() + 15; P.msg("IJZEL! BUMPERS x3", 3) end,
        saucer = function(G, P) G.gritted = G.gritted + 1; P.msg("GESTROOID!", 2) end,
    }
    function T.draw_bg(out, G, P, put)
        local d = {}
        for i = 0, 14 do d[#d + 1] = A.circle(60 + (i * 137) % 540, 80 + (i * 263) % 900, 30 + (i % 3) * 12) end
        put("B8CCE0", table.concat(d))                                      -- snow drifts
        if now() < (G.ice_until or 0) then put("9AD0FF", A.rect(0, 0, 640, 1080), 170) end
    end
    function T.draw_mid(out, G, P, put)                                      -- icicles on the targets
        local tbl = P.table()
        local p = {}
        for _, tg in ipairs(tbl.targets) do
            if tg.up then p[#p + 1] = fmt("m %d %d l %d %d %d %d ", tg.ax - 6, tg.ay, tg.ax + 8, tg.ay, tg.ax + 26, (tg.ay + tg.by) / 2) end
        end
        put("E8F4FF", table.concat(p))
    end
    function T.draw_fg(out, G)
        local p = {}
        for _, f in ipairs(flakes) do p[#p + 1] = A.rect(f.x, f.y, f.s, f.s) end
        out[#out + 1] = A.shape("FFFFFF", table.concat(p), 0, 0, 40)
        A.objects = A.objects + #flakes
        if G.wind then
            local dir = G.wind < 0 and "<<<" or ">>>"
            out[#out + 1] = A.text(960, 560, 5, 120, "FFFFFF", dir)
        end
    end
    function T.panel(out, G, P, x)
        if now() < (G.ice_until or 0) then
            out[#out + 1] = A.text(x, 650, 5, 40, "9CD0FF", fmt("IJZEL nog %d s", math.ceil(G.ice_until - now())))
        end
    end
end

-- ════════════════════════ KERSTFLIPPER (Christmas) ════════════════════════
TH.kerst = {
    name = "flipper_kerst", title = "KERSTFLIPPER", subtitle = "ho ho hoge score",
    colours = { backdrop = "0A1410", table = "0E3B24", wall = "D4AF37", sling = "C0392B", lit = "FFD54A",
                unlit = "2E5A40", target = "C0392B", bumper = "C0392B", bumper_top = "E05040", flipper = "D4AF37",
                title = "FFD54A" },
    words = { lanes_all = "HO HO HO!", multiball = "SLEE-MULTIBAL!", saved = "KERSTWONDER!" },
    lane_labels = { "HO", "HO", "HO" },
    help = { "HO-HO-HO: bonus x", "Alle cadeaus: 2000", "Schoorsteen (rechts)", "  3x = SLEE-MULTIBAL" },
}
do
    local T = TH.kerst
    local BAUBLE = { "C0392B", "D4AF37", "2E6BD0" }
    function T.reset(G) G.chimney = 0 end
    T.on = {
        saucer = function(G, P)
            G.chimney = G.chimney + 1
            if G.chimney % 3 == 0 then P.multiball() else P.msg(fmt("SCHOORSTEEN %d/3", G.chimney % 3), 2) end
        end,
        targets_all = function(G, P) P.msg("ALLE CADEAUS!", 2) end,
    }
    function T.draw_bg(out, G, P, put)
        local s = {}
        for i = 0, 24 do s[#s + 1] = star_path(30 + (i * 151) % 580, 40 + (i * 89) % 1000, 5 + i % 3) end
        put("2E6B48", table.concat(s))
    end
    function T.draw_bumper(out, put, bu, i, fl)
        put(fl and "FFFFFF" or BAUBLE[i], A.circle(bu.x, bu.y, bu.r))
        put("FFFFFF", A.circle(bu.x - 12, bu.y - 12, 8), 90)
        put("B0B0B0", A.rect(bu.x - 8, bu.y - bu.r - 8, 16, 10))
    end
    function T.draw_mid(out, G, P, put)
        -- twinkling lights along the arch
        local cols = { "FF4040", "40FF60", "FFD54A", "40A0FF" }
        local t = math.floor(now() * 3)
        local b = {}
        for i = 0, 23 do
            local a = math.pi + math.pi * (i + 0.5) / 24
            local x, y = 320 + 285 * math.cos(a), 320 + 285 * math.sin(a)
            local c = cols[(i + t) % 4 + 1]
            b[c] = (b[c] or "") .. A.circle(x, y, 6)
        end
        for c, path in pairs(b) do put(c, path) end
        -- ribbons on the present targets, a chimney at the hole
        local tbl = P.table()
        local r = {}
        for _, tg in ipairs(tbl.targets) do if tg.up then r[#r + 1] = A.rect(tg.ax - 6, (tg.ay + tg.by) / 2 - 3, 14, 6) end end
        put("FFD54A", table.concat(r))
        local s = tbl.saucer
        put("8A3A2A", A.rect(s.x - 28, s.y - 60, 56, 34))
        put("D8D8D8", A.rect(s.x - 32, s.y - 66, 64, 10))
    end
    function T.panel(out, G, P, x)
        out[#out + 1] = A.text(x, 650, 5, 36, "FFD54A", fmt("SCHOORSTEEN %d/3", (G.chimney or 0) % 3))
    end
end

-- ════════════════════════ DE KERSTDIEF (the Christmas thief) ════════════════════════
TH.kerstdief = {
    name = "flipper_kerstdief", title = "DE KERSTDIEF", subtitle = "hij steelt de cadeaus!",
    colours = { backdrop = "0A0A18", table = "1A1A3A", wall = "8FA8C8", sling = "6A4C9C", lit = "7CFF7C",
                unlit = "3A3A5A", target = "E04040", bumper = "6A4C9C", bumper_top = "8A6CBC", flipper = "8FA8C8",
                title = "7CFF7C" },
    words = { lanes_all = "STER!", multiball = "ACHTERVOLGING!", saved = "NOG EEN KANS!" },
    lane_labels = { "★", "★", "★" },
    help = { "De Kerstdief steelt cadeaus", "Raak hem: hij laat er een vallen", "Raak hem 5x: KERST GERED!",
             "Rode doelen: cadeaus terug" },
    movers = { { x = 320, y = 285, r = 26, vx = 110, alive = true } },
}
do
    local T = TH.kerstdief
    local thief = T.movers[1]
    function T.reset(G)
        G.presents, G.sack, G.hits, G.steal_t = 6, 0, 0, now() + 12
        thief.x, thief.vx, thief.alive = 320, 110, true
    end
    function T.tick(G, P, dt)
        local t = now()
        if thief.alive then
            thief.x = thief.x + thief.vx * dt
            if thief.x < 110 then thief.x, thief.vx = 110, math.abs(thief.vx) end
            if thief.x > 530 then thief.x, thief.vx = 530, -math.abs(thief.vx) end
            if t > G.steal_t and G.state == "play" then
                G.steal_t = t + 12
                if G.presents > 0 then
                    G.presents, G.sack = G.presents - 1, G.sack + 1
                    P.msg("HIJ STEELT EEN CADEAU!", 2)
                end
            end
        elseif t > (G.back_t or 0) then
            thief.alive, G.hits = true, 0
            P.msg("DE KERSTDIEF IS TERUG!", 2)
        end
    end
    T.on = {
        mover = function(G, P)
            if (G.hit_cool or 0) > now() then return end
            G.hit_cool = now() + 0.4
            G.hits = G.hits + 1
            P.add(500)
            if G.sack > 0 then G.sack, G.presents = G.sack - 1, G.presents + 1 end
            if G.hits >= 5 then
                P.add(5000 + 500 * G.presents)
                G.presents, G.sack = G.presents + G.sack, 0
                thief.alive, G.back_t = false, now() + 20
                P.msg("KERST GERED!", 3)
            else
                P.msg(fmt("BETRAPT! %d/5", G.hits), 1.5)
            end
        end,
        target = function(G, P) G.presents = G.presents + 1 end,
    }
    function T.draw_bg(out, G, P, put)
        -- a village at night: rooftops along the bottom of the arch, a moon
        put("F0E8C0", A.circle(520, 120, 34))
        put("1A1A3A", A.circle(508, 112, 30))
        local h = {}
        for i = 0, 5 do
            local x = 70 + i * 90
            h[#h + 1] = A.rect(x, 640, 60, 60) .. fmt("m %d %d l %d %d %d %d ", x - 6, 640, x + 30, 610, x + 66, 640)
        end
        put("24244A", table.concat(h))
        local w = {}
        for i = 0, 5 do w[#w + 1] = A.rect(92 + i * 90, 660, 16, 16) end
        put("C8A040", table.concat(w))
    end
    function T.draw_mid(out, G, P, put)
        if not thief.alive then return end
        local x, y = thief.x, thief.y
        local d = thief.vx < 0 and -1 or 1
        put("5A4030", A.circle(x - d * 26, y - 6, 22 + 3 * math.min(6, G.sack or 0)))        -- the sack
        out[#out + 1] = A.text(P.table().TX + x - d * 26, y - 6, 5, 18, "F0E0C0", "BUIT")
        put("2A2A2A", A.circle(x, y + 2, 24))                                          -- body (dark coat)
        put("C83A3A", A.rect(x - 22, y - 14, 44, 8))                                    -- striped scarf
        put("F0F0F0", A.rect(x - 10, y - 14, 8, 8))
        put("E8C8A0", A.circle(x, y - 30, 15))                                          -- head
        put("101010", A.rect(x - 15, y - 36, 30, 8))                                    -- mask
        put("FFFFFF", A.circle(x - 6 + d * 2, y - 32, 3) .. A.circle(x + 6 + d * 2, y - 32, 3))
        put("2A2A2A", A.rect(x - 14, y - 52, 28, 10))                                   -- woolly hat
    end
    function T.panel(out, G, P, x)
        local box, rib = {}, {}
        for i = 1, math.min(12, G.presents or 0) do
            local b, r = present(x - 150 + ((i - 1) % 6) * 60, 640 + math.floor((i - 1) / 6) * 50, 18)
            box[#box + 1], rib[#rib + 1] = b, r
        end
        out[#out + 1] = A.shape("E04040", table.concat(box))
        out[#out + 1] = A.shape("FFD54A", table.concat(rib))
        out[#out + 1] = A.text(x, 1000, 5, 34, "FFFFFF", fmt("cadeaus %d   in zijn zak %d   raak %d/5",
            G.presents or 0, G.sack or 0, G.hits or 0))
    end
end

return TH
