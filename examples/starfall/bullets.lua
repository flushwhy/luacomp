local bullets = { player = {}, enemy = {} }
local palette = {
  { 1.0, 0.35, 0.40 }, { 1.0, 0.80, 0.30 }, { 0.50, 1.0, 0.50 },
  { 0.60, 0.60, 1.0 }, { 1.0, 0.50, 1.0 },
}

function bullets.clear()
  bullets.player = {}
  bullets.enemy = {}
end

function bullets.shoot(x, y, vx, vy)
  local list = bullets.player
  list[#list + 1] = { x = x, y = y, vx = vx, vy = vy }
end

function bullets.fire(x, y, angle, speed, r, hue)
  local list = bullets.enemy
  list[#list + 1] = {
    x = x, y = y, vx = math.cos(angle) * speed, vy = math.sin(angle) * speed,
    r = r or 5, hue = hue or 1,
  }
end

local function step(list, dt, margin)
  local i = 1
  while i <= #list do
    local b = list[i]
    b.x = b.x + b.vx * dt
    b.y = b.y + b.vy * dt
    if b.x < -margin or b.x > 800 + margin or b.y < -margin or b.y > 600 + margin then
      list[i] = list[#list]
      list[#list] = nil
    else
      i = i + 1
    end
  end
end

function bullets.update(dt)
  step(bullets.player, dt, 20)
  step(bullets.enemy, dt, 30)
end

function bullets.draw()
  local g = love.graphics
  g.setBlendMode("add")
  g.setColor(0.3, 0.8, 1.0, 0.35)
  for _, b in ipairs(bullets.player) do g.rectangle("fill", b.x - 5, b.y - 12, 10, 24) end
  for _, b in ipairs(bullets.enemy) do
    local c = palette[b.hue]
    g.setColor(c[1], c[2], c[3], 0.28)
    g.circle("fill", b.x, b.y, b.r * 2.4)
  end
  g.setBlendMode("alpha")
  g.setColor(0.6, 0.95, 1.0)
  for _, b in ipairs(bullets.player) do g.rectangle("fill", b.x - 2, b.y - 9, 4, 16) end
  for _, b in ipairs(bullets.enemy) do
    local c = palette[b.hue]
    g.setColor(c[1], c[2], c[3])
    g.circle("fill", b.x, b.y, b.r)
    g.setColor(1, 1, 1)
    g.circle("fill", b.x, b.y, b.r * 0.55)
  end
end

return bullets
