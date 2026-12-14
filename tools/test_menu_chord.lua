-- A.menu_buttons (games/arcade.lua): single presses scroll, "both" selects, and both is forgiving
-- (CHORD_GRACE): the other button pressed just after the first was let go still counts.
--   mpv --no-config --idle=once --vo=null --ao=null --script=tools/test_menu_chord.lua
-- (run from the repo root; prints ok/FAIL lines and quits)
local mp = require "mp"
local here = debug.getinfo(1, "S").source:match("^@(.*/)") or "./"
package.path = here .. "../games/?.lua;" .. package.path
local A = require "arcade"

local log, fails = {}, 0
local press, release = A.menu_buttons(function(d) log[#log + 1] = "scroll" .. d end,
                                      function() log[#log + 1] = "select" end)
local function down(s) A.held[s] = true; press(s) end
local function up(s) A.held[s] = false; release(s, 0.1) end
local function check(what, want)
    local got = table.concat(log, ",")
    local ok = got == want
    if not ok then fails = fails + 1 end
    print((ok and "ok   " or "FAIL ") .. what .. (ok and "" or ("  got [" .. got .. "] want [" .. want .. "]")))
    log = {}
end

-- each step: { delay before it (s), function }
local steps = {
    { 0,    function() down("left"); up("left") end },
    { 0.35, function() check("one press: scroll after the grace", "scroll-1") end },
    { 0,    function() down("left"); down("right"); up("left"); up("right") end },
    { 0.35, function() check("overlapping: select", "select") end },
    { 0,    function() down("left"); up("left") end },
    { 0.08, function() down("right"); up("right") end },
    { 0.35, function() check("let go, the other 80 ms later: still select", "select") end },
    { 0,    function() down("right"); up("right") end },
    { 0.05, function() down("right"); up("right") end },
    { 0.35, function() check("the same side twice quickly: two scrolls", "scroll1,scroll1") end },
    { 0,    function() down("left"); up("left") end },
    { 0.30, function() down("right"); up("right") end },
    { 0.35, function() check("the other one 300 ms later: two scrolls", "scroll-1,scroll1") end },
}
local i = 0
local function nextstep()
    i = i + 1
    if i > #steps then
        print(fails == 0 and "ALL OK" or (fails .. " FAILED"))
        mp.commandv("quit", fails == 0 and 0 or 1)
        return
    end
    mp.add_timeout(steps[i][1], function() steps[i][2](); nextstep() end)
end
mp.add_timeout(0.1, nextstep)
