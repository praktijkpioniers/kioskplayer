-- The handover test app (appmode.py "kiosk" protocol). Two squares light with the buttons;
-- hold the right button 2 s = done (back to the film). Quits by itself if the player goes away.
local socket = require("socket")
local conn, buf, beat = nil, "", 0
local down = {left = false, right = false}
local right_since, presses, t0 = nil, 0, 0

local function send(s) if conn then conn:send(s .. "\n") end end

function love.load()
  local port, token = tonumber(os.getenv("KIOSK_APP_PORT") or ""), os.getenv("KIOSK_APP_TOKEN") or ""
  if port then
    conn = socket.tcp(); conn:settimeout(2)
    if conn:connect("127.0.0.1", port) then
      conn:settimeout(0)
      send('{"type":"hello","token":"' .. token .. '"}')
    else conn = nil end
  end
  love.mouse.setVisible(false)
  t0 = love.timer.getTime()
end

local function handle(line)
  local kind = line:match('"type"%s*:%s*"(%w+)"')
  if kind == "stop" then love.event.quit() end
  if kind == "button" then
    local side, isdown = line:match('"side"%s*:%s*"(%w+)"'), line:match('"down"%s*:%s*true') ~= nil
    if down[side] ~= nil then down[side] = isdown end
    if side == "right" then right_since = isdown and love.timer.getTime() or nil end
    if isdown then presses = presses + 1; send('{"type":"active"}') end
  end
end

function love.update(dt)
  if not conn then return end
  beat = beat + dt
  if beat > 0.5 then beat = 0; send('{"type":"alive"}') end
  while true do
    local line, err, part = conn:receive("*l", buf)
    if line then buf = ""; handle(line)
    elseif err == "timeout" then buf = part or ""; break
    else love.event.quit(); return end       -- closed: the player is gone
  end
  if right_since and love.timer.getTime() - right_since > 2 then
    send('{"type":"result","presses":' .. presses .. '}'); send('{"type":"done"}')
    right_since = nil
  end
end

function love.draw()
  local w, h = love.graphics.getDimensions()
  local t = love.timer.getTime() - t0
  love.graphics.clear(0.05, 0.07, 0.12)
  for i = 0, 40 do                                  -- something moving: a dead frame is visible
    local a = t * 0.6 + i * 0.157
    love.graphics.setColor(0.2 + 0.3 * math.sin(a), 0.4, 0.8, 0.5)
    love.graphics.push(); love.graphics.translate(w / 2, h / 2); love.graphics.rotate(a)
    love.graphics.rectangle("fill", 120 + i * 9, -6, 60, 12); love.graphics.pop()
  end
  for i, side in ipairs({"left", "right"}) do
    love.graphics.setColor(down[side] and {1, 0.8, 0.2} or {0.25, 0.25, 0.3})
    love.graphics.rectangle("fill", w / 2 + (i == 1 and -260 or 60), h - 300, 200, 200, 24)
  end
  love.graphics.setColor(1, 1, 1)
  love.graphics.printf(("LÖVE TEST  -  %s  -  %d presses  -  fps %d\nrechts 2 s vasthouden = terug naar de film")
    :format(conn and "verbonden" or "zonder speler", presses, love.timer.getFPS()), 0, 80, w, "center")
end
