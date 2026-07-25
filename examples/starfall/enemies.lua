local util = require("util")
local bullets = require("bullets")
local enemies = { list = {} }
local TAU = 6.2832

local types = {}

types.drone = {
  hp = 3, r = 14, score = 100, color = { 1, 0.45, 0.35 },
  update = function(e, dt, player)
    e.y = e.y + 70 * dt
    e.x = e.x0 + math.sin(e.t * 2 + e.phase) * 90
    e.shoot = e.shoot - dt
    if e.shoot <= 0 and e.y > 20 and e.y < 420 then
      e.shoot = 1.5
      bullets.fire(e.x, e.y, util.angle(e.x, e.y, player.x, player.y), 190, 5, 1)
    end
  end,
}

types.ringer = {
  hp = 9, r = 16, score = 250, color = { 0.4, 1, 0.6 },
  update = function(e, dt)
    e.y = e.y + (e.y < 140 and 60 or 12) * dt
    e.shoot = e.shoot - dt
    if e.shoot <= 0 then
      e.shoot = 1.8
      e.rot = e.rot + 0.21
      for i = 0, 13 do bullets.fire(e.x, e.y, e.rot + i * TAU / 14, 130, 5, 3) end
    end
  end,
}

types.spinner = {
  hp = 14, r = 18, score = 400, color = { 0.6, 0.5, 1 },
  update = function(e, dt)
    if e.y < 110 then
      e.y = e.y + 80 * dt
      return
    end
    e.hold = e.hold - dt
    if e.hold <= 0 then e.y = e.y - 120 * dt end
    e.shoot = e.shoot - dt
    if e.shoot <= 0 then
      e.shoot = 0.09
      e.spin = e.spin + 0.45
      for arm = 0, 2 do bullets.fire(e.x, e.y, e.spin + arm * TAU / 3, 150, 4, 4) end
    end
  end,
}

types.boss = {
  hp = 240, r = 34, score = 5000, color = { 1, 0.5, 0.9 },
  update = function(e, dt, player)
    if e.y < 100 then
      e.y = e.y + 60 * dt
      return
    end
    e.x = 400 + math.sin(e.t * 0.7) * 250
    local frac = e.hp / e.maxhp
    e.shoot = e.shoot - dt
    if e.shoot > 0 then return end
    e.rot = e.rot + 0.37
    if frac > 0.6 then
      e.shoot = 0.7
      local aim = util.angle(e.x, e.y, player.x, player.y)
      for i = -2, 2 do bullets.fire(e.x, e.y, aim + i * 0.18, 220, 6, 2) end
      for i = 0, 15 do bullets.fire(e.x, e.y, e.rot + i * TAU / 16, 120, 5, 1) end
    elseif frac > 0.3 then
      e.shoot = 0.12
      for arm = 0, 3 do bullets.fire(e.x, e.y, e.rot * 2 + arm * TAU / 4, 170, 4, 4) end
    else
      e.shoot = 0.08
      bullets.fire(e.x, e.y, e.rot * 3, 190, 4, 5)
      bullets.fire(e.x, e.y, -e.rot * 3, 190, 4, 3)
      bullets.fire(e.x, e.y, util.angle(e.x, e.y, player.x, player.y), 240, 5, 2)
    end
  end,
}

function enemies.spawn(kind, x, y)
  local def = types[kind]
  enemies.list[#enemies.list + 1] = {
    kind = kind, def = def, x = x, y = y, x0 = x, hp = def.hp, maxhp = def.hp,
    t = 0, phase = math.random() * TAU, shoot = 0.8, hold = 6, spin = 0, rot = 0, flash = 0,
  }
end

function enemies.update(dt, player)
  local list, i = enemies.list, 1
  while i <= #list do
    local e = list[i]
    e.t = e.t + dt
    e.flash = math.max(0, e.flash - dt * 6)
    e.def.update(e, dt, player)
    if e.y > 660 or e.y < -80 then
      list[i] = list[#list]
      list[#list] = nil
    else
      i = i + 1
    end
  end
end

function enemies.remove(e)
  for i, other in ipairs(enemies.list) do
    if other == e then
      table.remove(enemies.list, i)
      return
    end
  end
end

local function body(e)
  local g, c = love.graphics, e.def.color
  local k = e.flash
  g.setColor(c[1] + (1 - c[1]) * k, c[2] + (1 - c[2]) * k, c[3] + (1 - c[3]) * k)
  if e.kind == "drone" then
    g.polygon("fill", e.x, e.y + 16, e.x + 15, e.y - 12, e.x, e.y - 5, e.x - 15, e.y - 12)
  elseif e.kind == "ringer" then
    g.circle("fill", e.x, e.y, e.def.r)
    g.setColor(0.05, 0.2, 0.1)
    g.circle("fill", e.x, e.y, e.def.r * 0.5)
  else
    local sides = e.kind == "boss" and 8 or 6
    local pts = {}
    for i = 0, sides - 1 do
      local a = e.t * 0.8 + i * TAU / sides
      pts[#pts + 1] = e.x + math.cos(a) * e.def.r
      pts[#pts + 1] = e.y + math.sin(a) * e.def.r
    end
    g.polygon("fill", pts)
    g.setColor(0.1, 0.05, 0.2)
    g.circle("fill", e.x, e.y, e.def.r * 0.45)
  end
  g.setColor(1, 1, 1, 0.8)
  g.circle("line", e.x, e.y, e.def.r)
end

function enemies.draw()
  for _, e in ipairs(enemies.list) do
    body(e)
    if e.kind == "boss" then
      love.graphics.setColor(0.2, 0.05, 0.1)
      love.graphics.rectangle("fill", 100, 16, 600, 8)
      love.graphics.setColor(1, 0.35, 0.5)
      love.graphics.rectangle("fill", 100, 16, 600 * e.hp / e.maxhp, 8)
    end
  end
end

return enemies
