local sprites = require("sprites")
local levels = require("levels")
local drone = require("drone")

local GROUND = 470
local PLAYER_W, PLAYER_H = 40, 46
local GRAVITY = 1100
local RUN_SPEED = 190
local JUMP_SPEED = 430

local g = love.graphics
local player, enemies, ore, popups, hazards = {}, {}, {}, {}, {}
local state, health, ore_count, anim, want_jump = "play", 3, 0, 0, false
local current_level, level_cfg, world_w, banner = 1, nil, 0, 0
local small, big

local function overlaps(ax, ay, aw, ah, bx, by, bw, bh)
  return ax < bx + bw and ax + aw > bx and ay < by + bh and ay + ah > by
end

local function load_level(n)
  current_level = n
  level_cfg = levels[n]
  world_w = level_cfg.world_w
  banner = 1.8

  player.x, player.y = 70, GROUND - PLAYER_H
  player.vx, player.vy = 0, 0
  player.on_ground, player.facing, player.inv = true, 1, 0

  enemies, ore, popups = {}, {}, {}
  for _, e in ipairs(level_cfg.enemies) do
    enemies[#enemies + 1] = { x = e[1], min = e[2], max = e[3], dir = e[4], speed = e[5] }
  end
  for _, x in ipairs(level_cfg.ore) do
    ore[#ore + 1] = { x = x, y = GROUND - 34, got = false }
  end
  hazards = level_cfg.hazards
  drone.reset(player.x, player.y)
end

local function restart()
  health, ore_count, state, anim = 3, 0, "play", 0
  load_level(1)
end

function love.load()
  sprites.load()
  small = g.newFont(14)
  big = g.newFont(36)
  g.setFont(small)
  restart()
end

function love.keypressed(key)
  if key == "space" or key == "up" then want_jump = true end
  if key == "r" then restart() end
end

local function hurt()
  health = health - 1
  player.inv = 1.2
  player.vy = -260
  drone.burst(player.x + 20, player.y + 20, drone.hit_color, 18)
  if health <= 0 then state = "dead" end
end

local function move_player(dt)
  local left = love.keyboard.isDown("left") or love.keyboard.isDown("a")
  local right = love.keyboard.isDown("right") or love.keyboard.isDown("d")
  player.vx = 0
  if left then player.vx, player.facing = -RUN_SPEED, -1 end
  if right then player.vx, player.facing = RUN_SPEED, 1 end

  if want_jump and player.on_ground then
    player.vy = -JUMP_SPEED
    player.on_ground = false
  end
  want_jump = false

  player.vy = player.vy + GRAVITY * dt
  player.x = player.x + player.vx * dt
  player.y = player.y + player.vy * dt
  player.x = math.max(0, math.min(player.x, world_w - PLAYER_W))

  if player.y > GROUND - PLAYER_H then
    player.y, player.vy, player.on_ground = GROUND - PLAYER_H, 0, true
  end

  if player.inv > 0 then player.inv = player.inv - dt end
end

local function move_enemies(dt)
  for _, e in ipairs(enemies) do
    e.x = e.x + e.dir * e.speed * dt
    if e.x < e.min or e.x > e.max then
      e.dir = -e.dir
      e.x = math.max(e.min, math.min(e.max, e.x))
    end
  end
end

local function collect_ore(dt)
  for _, o in ipairs(ore) do
    if not o.got and overlaps(player.x, player.y, PLAYER_W, PLAYER_H, o.x, o.y, 24, 30) then
      o.got = true
      ore_count = ore_count + 10
      drone.burst(o.x + 12, o.y + 15, { 1, 0.7, 0.3 }, 12)
      popups[#popups + 1] = { x = o.x, y = o.y - 10, t = 0.8 }
    end
  end
  for i = #popups, 1, -1 do
    popups[i].t = popups[i].t - dt
    popups[i].y = popups[i].y - 22 * dt
    if popups[i].t <= 0 then table.remove(popups, i) end
  end
end

local function check_damage()
  if state ~= "play" or player.inv > 0 then return end
  for _, e in ipairs(enemies) do
    if overlaps(player.x, player.y, PLAYER_W, PLAYER_H, e.x, GROUND - 30, 44, 30) then
      hurt()
      return
    end
  end
  for _, h in ipairs(hazards) do
    if overlaps(player.x, player.y, PLAYER_W, PLAYER_H, h[1], GROUND - 8, h[2], 10) then
      hurt()
      return
    end
  end
end

local function reach_gate()
  if current_level < #levels then
    health = math.min(3, health + 1)
    load_level(current_level + 1)
  else
    state = "won"
  end
end

function love.update(dt)
  anim = anim + dt
  if banner > 0 then banner = banner - dt end
  if state ~= "play" then return end

  move_player(dt)
  move_enemies(dt)
  local kills = drone.update(dt, player, enemies, anim, GROUND, world_w)
  ore_count = ore_count + kills * 5
  collect_ore(dt)
  check_damage()

  if player.x + PLAYER_W > world_w - 130 then reach_gate() end
end

local function draw_backdrop(cam)
  local bw, bh = sprites.backdrop:getDimensions()
  local sx, sy = 800 / bw, 600 / bh
  local shift = cam * 0.75
  local tint = level_cfg.tint
  g.setColor(tint[1], tint[2], tint[3])
  g.draw(sprites.backdrop, shift, 0, 0, sx, sy)
  g.draw(sprites.backdrop, shift + 800, 0, 0, sx, sy)
  g.setColor(1, 1, 1)
end

local function draw_ground()
  local tile_w, tile_h = 64, 96
  local sx, sy = tile_w / sprites.tile_w, tile_h / sprites.tile_h
  local count = math.floor(world_w / tile_w) + 1
  for i = 0, count do
    local frame = level_cfg.ground[1 + (i % 2)]
    g.draw(sprites.tile_sheet, sprites.tile[frame], i * tile_w, GROUND - 8, 0, sx, sy)
  end
  g.draw(sprites.tile_sheet, sprites.tile[8], world_w - 150, GROUND - 120,
    0, 84 / sprites.tile_w, 120 / sprites.tile_h)
end

local function draw_hazards()
  for _, h in ipairs(hazards) do
    local pulse = 0.5 + 0.5 * math.sin(anim * 4 + h[1])
    g.setColor(0.34, 0.82, 0.44, 0.5 + 0.2 * pulse)
    g.rectangle("fill", h[1], GROUND - 6, h[2], 8)
    g.setColor(0.8, 1, 0.6, 0.8)
    g.rectangle("fill", h[1] + 4, GROUND - 8, h[2] - 8, 2)
  end
  g.setColor(1, 1, 1)
end

local function draw_ore()
  local sx, sy = 24 / sprites.tile_w, 30 / sprites.tile_h
  for _, o in ipairs(ore) do
    if not o.got then
      g.draw(sprites.tile_sheet, sprites.tile[7], o.x, o.y, 0, sx, sy)
    end
  end
  for _, p in ipairs(popups) do
    g.print("+10 ore", p.x, p.y)
  end
end

local function draw_enemies()
  local sx, sy = 44 / sprites.enemy_w, 30 / sprites.enemy_h
  for _, e in ipairs(enemies) do
    local frame = 1 + (math.floor(anim * 8 + e.x * 0.01) % 4)
    if e.dir < 0 then
      g.draw(sprites.enemy_sheet, sprites.enemy[frame], e.x + 44, GROUND - 30, 0, -sx, sy)
    else
      g.draw(sprites.enemy_sheet, sprites.enemy[frame], e.x, GROUND - 30, 0, sx, sy)
    end
  end
end

local function draw_player()
  if player.inv > 0 and math.floor(anim * 12) % 2 == 0 then return end
  local frame = 1
  if not player.on_ground then
    frame = 6
  elseif player.vx ~= 0 then
    frame = 2 + (math.floor(anim * 10) % 4)
  end
  local sx, sy = PLAYER_W / sprites.hero_w, PLAYER_H / sprites.hero_h
  if player.facing < 0 then
    g.draw(sprites.hero_sheet, sprites.hero[frame], player.x + PLAYER_W, player.y, 0, -sx, sy)
  else
    g.draw(sprites.hero_sheet, sprites.hero[frame], player.x, player.y, 0, sx, sy)
  end
end

local function draw_banner()
  if banner <= 0 then return end
  local alpha = math.min(1, banner * 2)
  g.setColor(0, 0, 0, 0.45 * alpha)
  g.rectangle("fill", 0, 110, 800, 72)
  g.setColor(1, 1, 1, alpha)
  g.setFont(big)
  g.printf("ZONE " .. current_level .. " / " .. level_cfg.name, 0, 126, 800, "center")
  g.setFont(small)
end

function love.draw()
  local cam = math.max(0, player.x - 250)

  g.push()
  g.translate(-cam, 0)
  draw_backdrop(cam)
  draw_ground()
  draw_hazards()
  draw_ore()
  draw_enemies()
  draw_player()
  drone.draw()
  g.pop()

  g.setColor(1, 1, 1)
  g.setFont(small)
  g.print("ZONE " .. current_level .. "/3  " .. level_cfg.name ..
    "   ORE " .. ore_count .. "   HEALTH " .. health ..
    "   DISTANCE " .. math.floor(player.x), 18, 14)
  g.print("left/right or A/D to move   space/up to jump   drone fires on its own   R to restart", 18, 34)
  draw_banner()

  if state == "dead" or state == "won" then
    g.setColor(0, 0, 0, 0.65)
    g.rectangle("fill", 0, 0, 800, 600)
    g.setColor(1, 1, 1)
    g.setFont(big)
    if state == "won" then
      g.printf("Forge cleared.", 0, 250, 800, "center")
      g.printf("You hauled " .. ore_count .. " ore off the planet.", 0, 300, 800, "center")
    else
      g.printf("The planet got you.", 0, 250, 800, "center")
    end
    g.setFont(small)
    g.printf("Press R to try again", 0, 350, 800, "center")
  end
end
