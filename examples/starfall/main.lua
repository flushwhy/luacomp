local util = require("util")
local player = require("player")
local bullets = require("bullets")
local enemies = require("enemies")
local particles = require("particles")
local sound = require("sound")

local fonts = {}
local stars = {}
local state, paused = "play", false
local score, hiscore, wave = 0, 0, 0
local queue, clock, wait = {}, 0, 1
local shake, banner = 0, 0

local function planWave(n)
  queue, clock = {}, 0
  if n % 5 == 0 then
    queue[1] = { t = 0.5, kind = "boss", x = 400 }
  else
    for i = 1, 4 + n * 2 do
      local roll, kind = math.random(), "drone"
      if n >= 2 and roll > 0.75 then kind = "ringer" end
      if n >= 3 and roll > 0.90 then kind = "spinner" end
      queue[#queue + 1] = { t = i * (1.1 - math.min(n, 8) * 0.07), kind = kind, x = 80 + math.random() * 640 }
    end
  end
  banner = 2.2
end

local function restart()
  player.reset()
  bullets.clear()
  particles.clear()
  enemies.list = {}
  score, wave, queue, wait, shake = 0, 0, {}, 1, 0
  state, paused = "play", false
  sound.startMusic()
end

function love.load()
  love.graphics.setBackgroundColor(0.02, 0.02, 0.07)
  fonts.small = love.graphics.newFont(14)
  fonts.mid = love.graphics.newFont(22)
  fonts.big = love.graphics.newFont(54)
  math.randomseed(os.time())
  sound.load()
  for i = 1, 110 do
    local layer = math.random(1, 3)
    stars[i] = { x = math.random() * 800, y = math.random() * 600, speed = 20 * layer, size = layer, glow = 0.3 + layer * 0.2 }
  end
  restart()
end

local function explode(x, y, color, count)
  particles.burst(x, y, color[1], color[2], color[3], count, 200)
  particles.burst(x, y, 1, 1, 1, count / 3, 120)
end

local function hurtPlayer()
  if not player.hit() then return end
  shake = 1
  sound.play("hurt")
  explode(player.x, player.y, { 0.3, 0.8, 1 }, 40)
  bullets.enemy = {}
  if player.lives <= 0 then
    state = "gameover"
    sound.stopMusic()
    hiscore = math.max(hiscore, score)
  end
end

local function hitEnemies()
  local shots = bullets.player
  local i = 1
  while i <= #shots do
    local b, hit = shots[i], false
    for _, e in ipairs(enemies.list) do
      local r = e.def.r + 3
      if util.dist2(b.x, b.y, e.x, e.y) < r * r then
        e.hp, e.flash, hit = e.hp - 1, 1, true
        particles.burst(b.x, b.y, 0.6, 0.9, 1, 2, 90)
        if e.hp <= 0 then
          score = score + e.def.score
          explode(e.x, e.y, e.def.color, e.kind == "boss" and 160 or 26)
          sound.play(e.kind == "boss" and "boom" or "pop")
          if e.kind == "boss" then shake = 1.5 end
          enemies.remove(e)
        end
        break
      end
    end
    if hit then
      shots[i] = shots[#shots]
      shots[#shots] = nil
    else
      i = i + 1
    end
  end
end

local function hitPlayer()
  if player.invuln > 0 then return end
  for _, b in ipairs(bullets.enemy) do
    local r = b.r + 3
    if util.dist2(b.x, b.y, player.x, player.y) < r * r then return hurtPlayer() end
  end
  for _, e in ipairs(enemies.list) do
    local r = e.def.r + 7
    if util.dist2(e.x, e.y, player.x, player.y) < r * r then return hurtPlayer() end
  end
end

local function director(dt)
  clock = clock + dt
  while queue[1] and queue[1].t <= clock do
    local q = table.remove(queue, 1)
    enemies.spawn(q.kind, q.x, -30)
  end
  if #queue == 0 and #enemies.list == 0 then
    wait = wait - dt
    if wait <= 0 then
      wave, wait = wave + 1, 2.5
      sound.play("chime")
      planWave(wave)
    end
  end
end

function love.update(dt)
  for _, s in ipairs(stars) do
    s.y = s.y + s.speed * dt
    if s.y > 600 then s.y, s.x = 0, math.random() * 800 end
  end
  if paused or state ~= "play" then
    particles.update(dt)
    return
  end
  shake = math.max(0, shake - dt * 2.5)
  banner = math.max(0, banner - dt)
  player.update(dt, bullets)
  director(dt)
  enemies.update(dt, player)
  bullets.update(dt)
  hitEnemies()
  hitPlayer()
  particles.update(dt)
end

local function drawStars()
  for _, s in ipairs(stars) do
    love.graphics.setColor(0.7, 0.8, 1, s.glow)
    love.graphics.rectangle("fill", s.x, s.y, s.size, s.size)
  end
end

local function drawHud()
  util.text(fonts.mid, string.format("SCORE %07d", score), 16, 28)
  util.text(fonts.small, string.format("BEST %07d", hiscore), 16, 56, 0.7, 0.8, 1)
  util.text(fonts.small, "WAVE " .. wave, 700, 28, 0.7, 0.8, 1)
  for i = 1, player.lives do
    love.graphics.setColor(0.22, 0.75, 1)
    local x = 700 + i * 22
    love.graphics.polygon("fill", x, 560, x + 8, 578, x, 574, x - 8, 578)
  end
  util.text(fonts.small, love.timer.getFPS() .. " fps   M: mute", 16, 578, 0.5, 0.5, 0.6)
  if banner > 0 then
    local label = wave % 5 == 0 and "BOSS" or "WAVE " .. wave
    love.graphics.setFont(fonts.big)
    love.graphics.setColor(1, 1, 1, math.min(1, banner))
    love.graphics.printf(label, 0, 240, 800, "center")
  end
end

local function drawOverlay(title, hint)
  love.graphics.setColor(0, 0, 0, 0.55)
  love.graphics.rectangle("fill", 0, 0, 800, 600)
  love.graphics.setFont(fonts.big)
  love.graphics.setColor(1, 0.9, 0.9)
  love.graphics.printf(title, 0, 220, 800, "center")
  love.graphics.setFont(fonts.mid)
  love.graphics.setColor(0.8, 0.9, 1)
  love.graphics.printf(hint, 0, 300, 800, "center")
end

function love.draw()
  drawStars()
  love.graphics.push()
  love.graphics.translate((math.random() - 0.5) * shake * 14, (math.random() - 0.5) * shake * 14)
  enemies.draw()
  bullets.draw()
  if state == "play" then player.draw() end
  particles.draw()
  love.graphics.pop()
  drawHud()
  if state == "gameover" then
    drawOverlay("GAME OVER", string.format("score %d   -   press R to restart", score))
  elseif paused then
    drawOverlay("PAUSED", "press P to resume")
  end
end

function love.keypressed(key)
  if key == "escape" then love.event.quit() end
  if key == "p" and state == "play" then paused = not paused end
  if key == "m" then sound.toggleMute() end
  if key == "r" and state == "gameover" then restart() end
end
