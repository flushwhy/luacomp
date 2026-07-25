local particles = { list = {} }

function particles.clear() particles.list = {} end

function particles.burst(x, y, r, g, b, count, speed)
  for _ = 1, count do
    local a = math.random() * 6.2832
    local s = speed * (0.3 + math.random() * 0.7)
    local life = 0.4 + math.random() * 0.5
    particles.list[#particles.list + 1] = {
      x = x, y = y, vx = math.cos(a) * s, vy = math.sin(a) * s,
      life = life, max = life, r = r, g = g, b = b, size = 2 + math.random() * 3,
    }
  end
end

function particles.update(dt)
  local list, i = particles.list, 1
  while i <= #list do
    local p = list[i]
    p.life = p.life - dt
    p.x = p.x + p.vx * dt
    p.y = p.y + p.vy * dt
    p.vx = p.vx * 0.97
    p.vy = p.vy * 0.97
    if p.life <= 0 then
      list[i] = list[#list]
      list[#list] = nil
    else
      i = i + 1
    end
  end
end

function particles.draw()
  love.graphics.setBlendMode("add")
  for _, p in ipairs(particles.list) do
    local k = p.life / p.max
    love.graphics.setColor(p.r, p.g, p.b, k)
    love.graphics.circle("fill", p.x, p.y, p.size * (0.4 + k))
  end
  love.graphics.setBlendMode("alpha")
end

return particles
