function love.conf(t)
  t.identity = "kiosk-lovetest"
  t.window.title = "kiosk lovetest"
  t.window.fullscreen = true
  t.window.fullscreentype = "desktop"
  t.window.vsync = 1
  t.modules.joystick = false      -- the player owns the input; buttons come over the socket
  t.modules.physics = false
end
