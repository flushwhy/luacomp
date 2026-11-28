local world = require("world")

local g = love.graphics
local rooms = world.rooms
local player = { room = 1, x = 400, y = 300, hp = 10, score = 0 }
local enemies = {}
local cleared = {}
local message, message_time = "Find the deep gate", 3

local function current()
  return rooms[player.room]
end

local function enter(id)
  if not rooms[id] then return end
  player.room, player.x, player.y = id, 400, 300
  enemies = {}
  local r = current()
  for i = 1, r.enemies do
    enemies[#enemies + 1] = { x = 140 + i * 95, y = 250 + (i % 3) * 55, hp = 2 + r.floor }
  end
  message = r.name .. "   floor " .. r.floor
  message_time = 2
end

local function attack()
  local target, best = nil, 130
  for _, e in ipairs(enemies) do
    local d = math.abs(e.x - player.x) + math.abs(e.y - player.y)
    if d < best then target, best = e, d end
  end
  if not target then return end
  target.hp = target.hp - 3
  if target.hp <= 0 then
    for i, e in ipairs(enemies) do
      if e == target then table.remove(enemies, i) break end
    end
    player.score = player.score + 5
  end
  for i = #enemies, 1, -1 do
    if enemies[i].hp <= 0 then table.remove(enemies, i) end
  end
end

function love.load()
  g.setFont(g.newFont(16))
  enter(1)
end

function love.keypressed(key)
  local r = current()
  if key == "up" or key == "w" then enter(r.north) end
  if key == "down" or key == "s" then enter(r.south) end
  if key == "right" or key == "d" then enter(r.east) end
  if key == "left" or key == "a" then enter(r.west) end
  if key == "space" then attack() end
  if key == "return" and #enemies == 0 and not cleared[player.room] then
    cleared[player.room] = true
    player.score = player.score + r.loot * 10
    message = "Room cleared. +" .. (r.loot * 10) .. " ore"
    message_time = 2
  end
  if key == "g" and #enemies == 0 and cleared[player.room] and r.gate then
    enter(r.gate)
  end
end

function love.update(dt)
  if message_time > 0 then message_time = message_time - dt end
end

function love.draw()
  local r = current()
  if r.kind == "ruin" then g.setBackgroundColor(0.10, 0.12, 0.17)
  elseif r.kind == "moss" then g.setBackgroundColor(0.08, 0.16, 0.14)
  elseif r.kind == "forge" then g.setBackgroundColor(0.18, 0.10, 0.08)
  else g.setBackgroundColor(0.07, 0.09, 0.15) end

  g.setColor(0.30, 0.36, 0.42)
  g.rectangle("line", 60, 90, 680, 450)
  for _, e in ipairs(enemies) do
    g.setColor(0.85, 0.30, 0.25)
    g.circle("fill", e.x, e.y, 16)
  end
  g.setColor(0.95, 0.75, 0.35)
  g.circle("fill", player.x, player.y, 14)

  g.setColor(1, 1, 1)
  g.print("ROOM " .. player.room .. "   FLOOR " .. r.floor .. "   HP " .. player.hp ..
    "   ORE " .. player.score, 20, 18)
  g.print("move WASD/arrows   space attack   enter clear   G gate", 20, 42)
  if message_time > 0 then g.print(message, 20, 560) end
end
