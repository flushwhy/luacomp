-- HUD and input translation for Powderline. Rendering is LÖVE-primitive only.

local combat = require("combat")
local ecs = require("ecs")
local save = require("save")

local ui = {}
local g = love.graphics

local MASK = combat.MASK

function ui.mask()
  local keyboard = love.keyboard
  local mask = 0
  if keyboard.isDown("z", "space") then mask = mask + MASK.FIRE end
  if keyboard.isDown("x") then mask = mask + MASK.CALTROP end
  if keyboard.isDown("lshift", "rshift") then mask = mask + MASK.FOCUS end
  if keyboard.isDown("left", "a") then mask = mask + MASK.LEFT end
  if keyboard.isDown("right", "d") then mask = mask + MASK.RIGHT end
  if keyboard.isDown("up", "w") then mask = mask + MASK.UP end
  if keyboard.isDown("down", "s") then mask = mask + MASK.DOWN end
  return mask
end

function ui.aim()
  local keyboard = love.keyboard
  local dx, dy = 0, -100
  if keyboard.isDown("left", "a") then dx = dx - 100 end
  if keyboard.isDown("right", "d") then dx = dx + 100 end
  if keyboard.isDown("up", "w") then dy = dy - 100 end
  if keyboard.isDown("down", "s") then dy = dy + 100 end
  return dx, dy
end

local function draw_entities(entities)
  for index = 1, #entities do
    local entity = entities[index]
    local color = entity.kind == "boss" and { 1.0, 0.32, 0.45 }
      or entity.kind == "caltrop" and { 0.45, 1.0, 0.72 }
      or { 0.55, 0.72, 1.0 }
    g.setColor(color[1], color[2], color[3], 0.85)
    g.circle("fill", entity.x, entity.y, entity.r or 8)
    g.setColor(1, 1, 1, 0.7)
    g.circle("line", entity.x, entity.y, (entity.r or 8) * 0.55)
  end
end

local function draw_particles(particles)
  for index = 1, #particles do
    local particle = particles[index]
    g.setColor(1, 0.82, 0.35, math.max(0, particle.life * 4))
    g.rectangle("fill", particle.x - 2, particle.y - 2, 4, 4)
  end
end

local function draw_offer(state, fonts)
  g.setColor(0, 0, 0, 0.78)
  g.rectangle("fill", 0, 0, 800, 600)

  g.setFont(fonts.mid)
  g.setColor(1, 0.85, 0.42)
  g.printf("ROOM 2: PICK AN AFFIX", 0, 150, 800, "center")

  for index = 1, #combat.AFFIXES do
    local x = 130 + (index - 1) * 200
    g.setColor(0.12, 0.16, 0.28)
    g.rectangle("fill", x, 230, 170, 120)
    g.setColor(1, 0.55, 0.25)
    g.rectangle("fill", x, 230, 170, 6)
    g.setFont(fonts.mid)
    g.setColor(1, 1, 1)
    g.print(index .. "  " .. combat.AFFIXES[index], x + 16, 270)
  end

  g.setFont(fonts.small)
  g.setColor(0.72, 0.82, 1)
  g.printf("press 1, 2 or 3", 0, 390, 800, "center")
end

function ui.draw(state, fonts, save_path)
  if not state or not fonts then return end

  g.setBackgroundColor(0.03, 0.04, 0.09)
  g.setColor(0.10, 0.14, 0.24)
  g.rectangle("fill", 0, 0, 800, 600)

  draw_particles(state.particles)
  draw_entities(ecs.pool)

  local player = state.player
  g.setColor(0.35, 0.88, 1)
  g.circle("fill", player.x, player.y, 12)
  g.setColor(1, 1, 1, 0.8)
  g.circle("line", player.x, player.y, 18)

  g.setFont(fonts.small)
  g.setColor(0.78, 0.88, 1)
  g.print("POWDERLINE  " .. state.phase .. "  tick " .. state.tick, 16, 14)
  g.print("score " .. state.score .. "   hp " .. player.hp .. "/" .. player.max_hp, 16, 36)
  g.print("affix " .. state.affix_name .. "   best " .. save.best(save_path)
    .. "   runs " .. save.history_count(save_path), 16, 58)

  g.setColor(0.62, 0.72, 0.9)
  g.print("Z fire   X caltrop   arrows move   R restart", 16, 568)
  if state.banner ~= "" then
    g.setFont(fonts.mid)
    g.setColor(1, 0.86, 0.4)
    g.printf(state.banner, 0, 92, 800, "center")
  end

  if state.phase == "offer" and state.offer_taken == 0 then
    draw_offer(state, fonts)
  elseif state.finished then
    g.setFont(fonts.mid)
    g.setColor(0.8, 1, 0.85)
    g.printf("ROUTE CLEAR  score " .. state.score, 0, 250, 800, "center")
  end
end

return ui
