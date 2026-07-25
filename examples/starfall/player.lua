local util = require("util")
local sound = require("sound")
local player = {}

local SPEED, FOCUS_SPEED = 300, 130

function player.reset()
  player.x, player.y = 400, 520
  player.lives, player.invuln, player.cooldown, player.t = 3, 0, 0, 0
  player.focus = false
end

function player.update(dt, bullets)
  local kb = love.keyboard
  local dx, dy = 0, 0
  if kb.isDown("left", "a") then dx = dx - 1 end
  if kb.isDown("right", "d") then dx = dx + 1 end
  if kb.isDown("up", "w") then dy = dy - 1 end
  if kb.isDown("down", "s") then dy = dy + 1 end
  if dx ~= 0 and dy ~= 0 then dx, dy = dx * 0.7071, dy * 0.7071 end
  player.focus = kb.isDown("lshift", "rshift")
  local speed = player.focus and FOCUS_SPEED or SPEED
  player.x = util.clamp(player.x + dx * speed * dt, 16, 784)
  player.y = util.clamp(player.y + dy * speed * dt, 24, 584)
  player.t = player.t + dt
  player.invuln = math.max(0, player.invuln - dt)
  player.cooldown = player.cooldown - dt
  if kb.isDown("z", "space") and player.cooldown <= 0 then
    player.cooldown = 0.075
    sound.play("shoot")
    local gap = player.focus and 5 or 12
    bullets.shoot(player.x - gap, player.y - 10, 0, -720)
    bullets.shoot(player.x + gap, player.y - 10, 0, -720)
    if not player.focus then
      bullets.shoot(player.x - 22, player.y, -110, -680)
      bullets.shoot(player.x + 22, player.y, 110, -680)
    end
  end
end

function player.hit()
  if player.invuln > 0 then return false end
  player.lives = player.lives - 1
  player.invuln = 2.2
  return true
end

function player.draw()
  if player.invuln > 0 and math.floor(player.t * 20) % 2 == 0 then return end
  local g, x, y = love.graphics, player.x, player.y
  local flame = 9 + math.sin(player.t * 45) * 4
  g.setBlendMode("add")
  g.setColor(1, 0.55, 0.2, 0.9)
  g.polygon("fill", x - 5, y + 9, x + 5, y + 9, x, y + 9 + flame)
  g.setBlendMode("alpha")
  g.setColor(0.22, 0.75, 1)
  g.polygon("fill", x, y - 19, x + 15, y + 13, x, y + 6, x - 15, y + 13)
  g.setColor(0.9, 1, 1)
  g.polygon("line", x, y - 19, x + 15, y + 13, x, y + 6, x - 15, y + 13)
  if player.focus then
    g.setColor(1, 1, 1)
    g.circle("fill", x, y, 3)
    g.setColor(1, 0.3, 0.4)
    g.circle("line", x, y, 6)
  end
end

return player
