local drone = {}

local x, y, cooldown = 0, 0, 0
local spark = { 1, 0.66, 0.3 }
local hit_color = { 1, 0.4, 0.3 }

function drone.reset(px, py)
  x, y = px - 54, py - 40
  cooldown = 0.5
  drone.bolts = {}
  drone.particles = {}
end

function drone.burst(px, py, color, count)
  for i = 1, count do
    local angle = i / count * math.pi * 2
    local speed = 40 + math.random() * 110
    drone.particles[#drone.particles + 1] = {
      x = px, y = py,
      vx = math.cos(angle) * speed,
      vy = math.sin(angle) * speed - 30,
      life = 0.35 + math.random() * 0.35,
      color = color
    }
  end
end

function drone.update(dt, player, enemies, anim, ground_y, world_w)
  local target_x = player.x - 54
  local target_y = player.y - 44 + math.sin(anim * 3) * 6
  local follow = math.min(1, dt * 5)
  x = x + (target_x - x) * follow
  y = y + (target_y - y) * follow

  local kills = 0
  cooldown = cooldown - dt
  if cooldown <= 0 then
    local target, best = nil, 440
    for _, e in ipairs(enemies) do
      local dx = e.x - x
      if dx > 0 and dx < best then target, best = e, dx end
    end
    if target then
      local aim_y = ground_y - 15
      drone.bolts[#drone.bolts + 1] = {
        x = x + 20, y = y + 8,
        vx = 340, vy = (aim_y - (y + 8)) * 0.9,
        life = 1.4
      }
      cooldown = 0.42
    end
  end

  for i = #drone.bolts, 1, -1 do
    local b = drone.bolts[i]
    b.x = b.x + b.vx * dt
    b.y = b.y + b.vy * dt
    b.life = b.life - dt
    local done = b.life <= 0 or b.x > world_w
    for j = #enemies, 1, -1 do
      local e = enemies[j]
      if b.x >= e.x and b.x <= e.x + 44 and b.y >= ground_y - 30 and b.y <= ground_y then
        drone.burst(e.x + 22, ground_y - 15, spark, 14)
        table.remove(enemies, j)
        kills = kills + 1
        done = true
        break
      end
    end
    if done then table.remove(drone.bolts, i) end
  end

  for i = #drone.particles, 1, -1 do
    local p = drone.particles[i]
    p.life = p.life - dt
    p.x = p.x + p.vx * dt
    p.y = p.y + p.vy * dt
    p.vy = p.vy + 240 * dt
    if p.life <= 0 then table.remove(drone.particles, i) end
  end

  return kills
end

function drone.draw()
  local g = love.graphics
  g.setColor(0.52, 0.88, 0.86)
  g.rectangle("fill", x, y, 24, 14)
  g.setColor(0.12, 0.24, 0.24)
  g.rectangle("fill", x + 17, y + 4, 4, 4)
  g.setColor(0.8, 0.96, 0.94, 0.6)
  g.rectangle("fill", x - 4, y + 1, 32, 2)

  for _, b in ipairs(drone.bolts) do
    g.setColor(1, 0.85, 0.4)
    g.rectangle("fill", b.x, b.y, 7, 3)
  end
  for _, p in ipairs(drone.particles) do
    local c = p.color
    g.setColor(c[1], c[2], c[3], math.min(1, p.life * 2))
    g.rectangle("fill", p.x, p.y, 3, 3)
  end
  g.setColor(1, 1, 1)
end

drone.hit_color = hit_color
return drone
