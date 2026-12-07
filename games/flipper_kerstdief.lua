-- Pinball, theme "kerstdief" (pinball.lua, pinball_themes.lua). Two buttons: the flippers.
--   mpv --idle=yes --force-window=yes --no-osc --script=games/flipper_kerstdief.lua
package.path = (debug.getinfo(1, "S").source:match("^@(.*/)") or "./") .. "?.lua;" .. package.path
require("pinball").run(require("pinball_themes").kerstdief)
