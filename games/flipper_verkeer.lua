-- Pinball, theme "verkeer" (pinball.lua, pinball_themes.lua). Two buttons: the flippers.
--   mpv --idle=yes --force-window=yes --no-osc --script=games/flipper_verkeer.lua
package.path = (debug.getinfo(1, "S").source:match("^@(.*/)") or "./") .. "?.lua;" .. package.path
require("pinball").run(require("pinball_themes").verkeer)
