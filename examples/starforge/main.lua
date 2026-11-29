-- Starforge: an endless space-wave game built only from LÖVE primitives.
-- A blocky spacewalker feeds a forge with scrap drops, then crafts weapons and
-- sentries there. Every wave comes from its number, so the game needs no assets.

local W, H = 800, 600
local TAU = math.pi * 2
local g = love.graphics
local atan2 = math.atan2 or math.atan

local FORGE_X, FORGE_Y = 58, 512
local FORGE_RANGE2 = 55 * 55
local FORGE_CAP = 300
local SENTRY_RANGE2 = 270 * 270
local MAX_SENTRIES = 4

local palette = {
  { 1.0, 0.38, 0.32 },
  { 1.0, 0.78, 0.30 },
  { 0.45, 1.0, 0.62 },
  { 0.52, 0.66, 1.0 },
  { 1.0, 0.46, 0.95 },
}

local player = {}
local bullets = { player = {}, enemy = {} }
local enemies, sparks, queue, stars, sentries = {}, {}, {}, {}, {}
local fonts = {}
local seed = 7654321
local visual_t = 0
local wave, score, best, forge = 1, 0, 0, 0
local phase, phase_clock, banner, shake = "spawn", 0, 0, 0
local paused, state = false, "play"

local recipes = {
  { name = "Plasma Coil", desc = "fire faster", base = 30, step = 20, max = 3 },
  { name = "Split Nozzle", desc = "wider spread", base = 45, step = 25, max = 2 },
  { name = "Core Plate", desc = "+1 damage", base = 70, step = 30, max = 3 },
  { name = "Sentry Core", desc = "craft a sentry", base = 50, step = 15, max = 9 },
}

local function clamp(value, low, high)
  if value < low then return low end
  if value > high then return high end
  return value
end

local function dist2(ax, ay, bx, by)
  local dx, dy = bx - ax, by - ay
  return dx * dx + dy * dy
end

local function near_forge()
  return dist2(player.x, player.y, FORGE_X, FORGE_Y) < FORGE_RANGE2
end

-- Visual randomness only. Wave layouts use their own number-derived stream.
local function rand()
  seed = (seed * 16807) % 2147483647
  if seed == 0 then seed = 1 end
  return seed / 2147483647
end

local function add_sparks(x, y, red, green, blue, count)
  for _ = 1, count do
    local angle = rand() * TAU
    local speed = 45 + rand() * 180
    local life = 0.3 + rand() * 0.5
    sparks[#sparks + 1] = {
      x = x, y = y,
      vx = math.cos(angle) * speed,
      vy = math.sin(angle) * speed,
      life = life, max_life = life,
      red = red, green = green, blue = blue,
    }
  end
end

local function recipe_level(index)
  if index == 1 then return player.coil end
  if index == 2 then return player.split end
  if index == 3 then return player.damage - 1 end
  return player.sentry_stock
end

local function craft_cost(index)
  local recipe = recipes[index]
  return recipe.base + recipe_level(index) * recipe.step
end

local function craft_item(index)
  local recipe = recipes[index]
  if not recipe then return false end
  if recipe_level(index) >= recipe.max then return false end
  local cost = craft_cost(index)
  if forge < cost then return false end

  forge = forge - cost
  if index == 1 then player.coil = player.coil + 1
  elseif index == 2 then player.split = player.split + 1
  elseif index == 3 then player.damage = player.damage + 1
  else player.sentry_stock = player.sentry_stock + 1 end
  add_sparks(FORGE_X, FORGE_Y, 1, 0.72, 0.22, 14)
  return true
end

local function place_sentry()
  if player.sentry_stock <= 0 or #sentries >= MAX_SENTRIES then return false end
  player.sentry_stock = player.sentry_stock - 1
  sentries[#sentries + 1] = {
    x = player.x, y = player.y + 12,
    angle = -math.pi / 2, cooldown = 0, life = 14,
  }
  add_sparks(player.x, player.y + 12, 0.4, 0.9, 1, 8)
  return true
end

local function add_player_bullet(x, y, vx, vy, damage)
  bullets.player[#bullets.player + 1] = {
    x = x, y = y, vx = vx, vy = vy, r = 4, dmg = damage or 1,
  }
end

local function add_enemy_bullet(x, y, angle, speed, radius, hue, spin)
  bullets.enemy[#bullets.enemy + 1] = {
    x = x, y = y,
    angle = angle, speed = speed,
    r = radius, hue = hue, spin = spin or 0,
  }
end

local function aimed(e, speed, spread, count, hue)
  local base = atan2(player.y - e.y, player.x - e.x)
  local start = base - (count - 1) * spread * 0.5
  for i = 1, count do
    add_enemy_bullet(e.x, e.y, start + (i - 1) * spread, speed, 5, hue, 0)
  end
end

local function ring(e, count, speed, offset, hue, spin)
  for i = 1, count do
    local angle = offset + (i - 1) * TAU / count
    add_enemy_bullet(e.x, e.y, angle, speed, 5, hue, spin)
  end
end

local function plan_wave(number)
  queue = {}
  phase = "spawn"
  phase_clock = 0
  banner = 2.0

  if number % 5 == 0 then
    queue[1] = {
      t = 0.7, kind = "core", x = W / 2,
      hp = 24 + number * 5, score = 1200 + number * 180,
    }
    return
  end

  -- A local stream keyed by wave number keeps formations reproducible even
  -- when drawing or particle effects advance the global visual seed.
  local rng_seed = (number * 7919 + 104729) % 2147483647
  if rng_seed == 0 then rng_seed = 1 end
  local function next_value()
    rng_seed = (rng_seed * 16807) % 2147483647
    if rng_seed == 0 then rng_seed = 1 end
    return rng_seed / 2147483647
  end

  local step = math.max(0.28, 0.85 - number * 0.03)
  local count = 4 + math.min(number, 14)
  for i = 1, count do
    local roll = next_value()
    local kind = "scrap"
    if roll > 0.70 then kind = "ringer" end
    if roll > 0.88 then kind = "weaver" end
    queue[#queue + 1] = {
      t = 0.3 + i * step,
      kind = kind,
      x = 70 + next_value() * (W - 140),
      hp = 2 + math.floor(number / 4),
      score = 80 + number * 12,
    }
  end
end

local function spawn_enemy(item)
  local offset = 0
  if item.kind == "core" then offset = 0.5
  elseif item.kind == "ringer" then offset = 1.7
  elseif item.kind == "weaver" then offset = 2.9 end
  local e = {
    kind = item.kind, x = item.x, y = -30,
    hp = item.hp, max_hp = item.hp,
    score = item.score,
    t = 0, next = 0.6, phase_angle = (item.x * 0.017 + offset) % TAU,
    r = 14, hue = 1,
  }
  if e.kind == "core" then
    e.y, e.r, e.hue = 90, 36, 5
  elseif e.kind == "ringer" then
    e.r, e.hue = 18, 4
  elseif e.kind == "weaver" then
    e.r, e.hue = 16, 3
  end
  enemies[#enemies + 1] = e
end

local function update_enemy(e, dt)
  e.t = e.t + dt
  local speed_step = math.min(wave, 40) * 2

  if e.kind == "core" then
    e.x = W / 2 + math.sin(e.t * 0.7) * 210
    e.y = 105 + math.sin(e.t * 1.4) * 22
    if e.t >= e.next then
      local mode = math.floor(e.t / 1.5) % 3
      if mode == 0 then
        ring(e, 18, 150 + speed_step, e.t * 1.3, 5, 0.25)
      elseif mode == 1 then
        aimed(e, 210 + speed_step, 0.16, 5, 1)
      else
        ring(e, 12, 190 + speed_step, -e.t * 1.8, 2, -0.4)
      end
      e.next = e.t + math.max(0.35, 0.9 - wave * 0.012)
    end

  elseif e.kind == "ringer" then
    e.y = math.min(140, e.y + 45 * dt)
    e.x = e.x + math.sin(e.t * 1.6 + e.phase_angle) * 35 * dt
    if e.t >= e.next then
      ring(e, 10, 130 + speed_step, e.t * 0.9 + e.phase_angle, 4, 0.18)
      e.next = e.t + math.max(0.7, 1.6 - wave * 0.02)
    end

  elseif e.kind == "weaver" then
    e.y = e.y + 70 * dt
    e.x = W / 2 + math.sin(e.t * 1.9 + e.phase_angle) * 260
    if e.t >= e.next then
      aimed(e, 180 + speed_step, 0.22, 3, 3)
      e.next = e.t + math.max(0.6, 1.35 - wave * 0.018)
    end

  else
    e.y = e.y + (95 + math.min(wave, 20) * 4) * dt
    e.x = e.x + math.sin(e.t * 2.2 + e.phase_angle) * 55 * dt
    if e.t >= e.next then
      aimed(e, 165 + speed_step, 0, 1, 1)
      e.next = e.t + math.max(0.5, 1.25 - wave * 0.015)
    end
  end

  if e.kind ~= "core" and e.y > H + 40 then e.hp = 0 end
end

local function update_enemies(dt)
  local i = 1
  while i <= #enemies do
    local e = enemies[i]
    update_enemy(e, dt)
    if e.hp <= 0 then
      enemies[i] = enemies[#enemies]
      enemies[#enemies] = nil
    else
      i = i + 1
    end
  end
end

local function update_player(dt)
  player.t = player.t + dt
  player.invuln = math.max(0, player.invuln - dt)
  player.cooldown = player.cooldown - dt

  local keyboard = love.keyboard
  local dx, dy = 0, 0
  if keyboard.isDown("left", "a") then dx = dx - 1 end
  if keyboard.isDown("right", "d") then dx = dx + 1 end
  if keyboard.isDown("up", "w") then dy = dy - 1 end
  if keyboard.isDown("down", "s") then dy = dy + 1 end
  if dx ~= 0 and dy ~= 0 then
    dx, dy = dx * 0.7071, dy * 0.7071
  end

  player.moving = dx ~= 0 or dy ~= 0
  if dx < 0 then player.face = -1 elseif dx > 0 then player.face = 1 end
  if player.moving then
    player.walk = player.walk + dt * 12
  else
    player.walk = 0
  end

  player.focus = keyboard.isDown("lshift", "rshift")
  local speed = player.focus and 135 or 310
  player.x = clamp(player.x + dx * speed * dt, 16, W - 16)
  player.y = clamp(player.y + dy * speed * dt, 24, H - 24)

  if keyboard.isDown("z", "space") and player.cooldown <= 0 then
    player.cooldown = math.max(0.025, 0.07 - player.coil * 0.012)
    local damage = player.damage
    local gap = player.focus and 5 or 12
    add_player_bullet(player.x - gap, player.y - 12, 0, -760, damage)
    add_player_bullet(player.x + gap, player.y - 12, 0, -760, damage)
    if not player.focus then
      add_player_bullet(player.x - 21, player.y, -120, -700, damage)
      add_player_bullet(player.x + 21, player.y, 120, -700, damage)
    end
    if player.split >= 1 then
      add_player_bullet(player.x - 30, player.y + 4, -180, -560, damage)
      add_player_bullet(player.x + 30, player.y + 4, 180, -560, damage)
    end
    if player.split >= 2 then
      add_player_bullet(player.x - 38, player.y + 10, -260, -430, damage)
      add_player_bullet(player.x + 38, player.y + 10, 260, -430, damage)
    end
  end
end

local function update_bullets(dt)
  local shots = bullets.player
  local i = 1
  while i <= #shots do
    local b = shots[i]
    b.x = b.x + b.vx * dt
    b.y = b.y + b.vy * dt
    if b.y < -20 or b.x < -20 or b.x > W + 20 then
      shots[i] = shots[#shots]
      shots[#shots] = nil
    else
      i = i + 1
    end
  end

  local enemy_shots = bullets.enemy
  i = 1
  while i <= #enemy_shots do
    local b = enemy_shots[i]
    b.angle = b.angle + b.spin * dt
    b.x = b.x + math.cos(b.angle) * b.speed * dt
    b.y = b.y + math.sin(b.angle) * b.speed * dt
    if b.x < -40 or b.x > W + 40 or b.y < -40 or b.y > H + 40 then
      enemy_shots[i] = enemy_shots[#enemy_shots]
      enemy_shots[#enemy_shots] = nil
    else
      i = i + 1
    end
  end
end

local function update_sentries(dt)
  local i = 1
  while i <= #sentries do
    local t = sentries[i]
    t.life = t.life - dt
    t.cooldown = t.cooldown - dt
    if t.life <= 0 then
      sentries[i] = sentries[#sentries]
      sentries[#sentries] = nil
    else
      local target, closest = nil, SENTRY_RANGE2
      for _, e in ipairs(enemies) do
        local d2 = dist2(t.x, t.y, e.x, e.y)
        if d2 < closest then
          target, closest = e, d2
        end
      end
      if target then
        t.angle = atan2(target.y - t.y, target.x - t.x)
        if t.cooldown <= 0 then
          t.cooldown = 0.32
          local vx = math.cos(t.angle) * 640
          local vy = math.sin(t.angle) * 640
          add_player_bullet(t.x + math.cos(t.angle) * 12,
            t.y + math.sin(t.angle) * 12, vx, vy, 1)
        end
      else
        t.angle = -math.pi / 2
      end
      i = i + 1
    end
  end
end

local function hit_enemies()
  local shots = bullets.player
  local i = 1
  while i <= #shots do
    local b = shots[i]
    local hit = false
    local j = 1
    while j <= #enemies do
      local e = enemies[j]
      local radius = e.r + b.r
      if dist2(b.x, b.y, e.x, e.y) < radius * radius then
        e.hp = e.hp - (b.dmg or 1)
        add_sparks(b.x, b.y, 0.6, 0.9, 1.0, 3)
        hit = true
        if e.hp <= 0 then
          score = score + e.score
          local scrap = e.kind == "core" and 90 or 7 + math.min(wave, 20)
          forge = math.min(FORGE_CAP, forge + scrap)
          if e.kind == "core" then
            add_sparks(e.x, e.y, 1.0, 0.62, 0.24, 60)
            shake = 1.2
          else
            add_sparks(e.x, e.y, 1.0, 0.72, 0.28, 14)
            shake = math.max(shake, 0.25)
          end
          enemies[j] = enemies[#enemies]
          enemies[#enemies] = nil
        end
        break
      end
      j = j + 1
    end
    if hit then
      shots[i] = shots[#shots]
      shots[#shots] = nil
    else
      i = i + 1
    end
  end
end

local function hurt_player()
  if player.invuln > 0 then return end
  player.lives = player.lives - 1
  player.invuln = 2.2
  shake = 1
  bullets.enemy = {}
  add_sparks(player.x, player.y, 0.3, 0.8, 1.0, 34)
  if player.lives <= 0 then
    state = "gameover"
    best = math.max(best, score)
  end
end

local function hit_player()
  if player.invuln > 0 then return end
  for _, b in ipairs(bullets.enemy) do
    local radius = b.r + 4
    if dist2(b.x, b.y, player.x, player.y) < radius * radius then
      hurt_player()
      return
    end
  end
  for _, e in ipairs(enemies) do
    local radius = e.r + 6
    if dist2(e.x, e.y, player.x, player.y) < radius * radius then
      hurt_player()
      return
    end
  end
end

local function update_sparks(dt)
  local i = 1
  while i <= #sparks do
    local s = sparks[i]
    s.life = s.life - dt
    s.x = s.x + s.vx * dt
    s.y = s.y + s.vy * dt
    if s.life <= 0 then
      sparks[i] = sparks[#sparks]
      sparks[#sparks] = nil
    else
      i = i + 1
    end
  end
end

local function update_stars(dt)
  for _, star in ipairs(stars) do
    star.y = star.y + star.speed * dt
    if star.y > H then
      star.y = 0
      star.x = rand() * W
    end
  end
end

local function director(dt)
  if phase == "spawn" then
    phase_clock = phase_clock + dt
    while queue[1] and queue[1].t <= phase_clock do
      spawn_enemy(table.remove(queue, 1))
    end
    if #queue == 0 then phase = "fight" end

  elseif phase == "fight" then
    if #enemies == 0 then
      phase = "clear"
      phase_clock = 2.0
    end

  else
    phase_clock = phase_clock - dt
    if phase_clock <= 0 then
      wave = wave + 1
      plan_wave(wave)
    end
  end
end

local function restart()
  seed = 7654321
  player.x, player.y = W / 2, 520
  player.lives, player.invuln, player.cooldown = 3, 0, 0
  player.focus, player.t = false, 0
  player.face, player.walk, player.moving = 1, 0, false
  player.coil, player.split, player.damage = 0, 0, 1
  player.sentry_stock = 0
  bullets.player, bullets.enemy = {}, {}
  enemies, sparks, sentries = {}, {}, {}
  wave, score, forge = 1, 0, 0
  phase, phase_clock, banner, shake = "spawn", 0, 0, 0
  paused, state = false, "play"

  stars = {}
  for _ = 1, 90 do
    stars[#stars + 1] = {
      x = rand() * W, y = rand() * H,
      speed = 24 + rand() * 80,
      size = 1 + rand() * 2,
      alpha = 0.2 + rand() * 0.5,
    }
  end
  plan_wave(wave)
end

-- Headless checks. Run with STARFORGE_SELFTEST=1 to verify wave layouts, forge
-- rewards, crafting, sentry firing, high-wave bounds, and restart memory.
local function run_selftest()
  local ok = true
  local function expect(condition, label)
    if not condition then
      print("FAIL  " .. label)
      ok = false
    end
  end

  restart()
  seed = 7654321
  local first = {}
  for i = 1, 24 do first[i] = rand() end
  seed = 7654321
  for i = 1, 24 do
    if first[i] ~= rand() then
      expect(false, "deterministic visual stream")
      break
    end
  end

  plan_wave(1)
  expect(#queue >= 4, "wave 1 schedules scrap")
  plan_wave(5)
  expect(queue[1] ~= nil and queue[1].kind == "core", "wave 5 schedules a core")
  plan_wave(17)
  local first_x, last_kind = queue[1].x, queue[#queue].kind
  for _ = 1, 25 do rand() end
  plan_wave(17)
  expect(queue[1].x == first_x and queue[#queue].kind == last_kind,
    "waves come from their number")
  plan_wave(100001)
  expect(#queue == 18, "queue size is capped at high waves")
  expect(queue[1].t >= 0.5, "spawn spacing is capped at high waves")

  wave = 100001
  bullets.enemy, enemies, sparks = {}, {}, {}
  plan_wave(wave)
  phase_clock = 0
  while #queue > 0 do
    phase_clock = phase_clock + 0.1
    director(0.1)
  end
  expect(#enemies == 18, "high wave scrap spawns")
  for _ = 1, 900 do
    update_enemies(1 / 60)
    update_sentries(1 / 60)
    update_bullets(1 / 60)
  end
  expect(#bullets.enemy > 0, "high wave emits shots")
  expect(#bullets.enemy < 600, "shot list stays bounded")

  restart()
  forge = 0
  enemies = { { x = 200, y = 100, hp = 1, score = 50, r = 14, kind = "scrap" } }
  bullets.player = { { x = 200, y = 100, vx = 0, vy = 0, r = 4, dmg = 1 } }
  hit_enemies()
  expect(forge > 0 and #enemies == 0, "scrap feeds the forge")

  forge = 500
  expect(craft_item(1) and player.coil == 1, "plasma coil craft")
  expect(craft_item(3) and player.damage == 2, "core plate craft")
  expect(craft_item(4) and player.sentry_stock == 1, "sentry craft")
  forge = 0
  expect(not craft_item(2), "forge rejects an empty meter")

  bullets.player = {}
  enemies = { { x = player.x + 80, y = player.y + 12, hp = 20, score = 10,
    r = 14, kind = "scrap" } }
  expect(place_sentry() and #sentries == 1, "sentry placement")
  update_sentries(1 / 60)
  expect(#bullets.player > 0, "sentry auto-fires")

  restart()
  collectgarbage()
  local baseline = collectgarbage("count")
  for i = 1, 120 do
    plan_wave(i)
    while #queue > 0 do spawn_enemy(table.remove(queue, 1)) end
    for _ = 1, 45 do
      update_enemies(1 / 60)
      update_sentries(1 / 60)
      update_bullets(1 / 60)
    end
    restart()
  end
  collectgarbage()
  local after = collectgarbage("count")
  expect(after <= baseline + 256, "restart heap stays flat")

  return ok
end

function love.load()
  if os.getenv("STARFORGE_SELFTEST") == "1" then
    local ok = run_selftest()
    print(ok and "SELFTEST OK" or "SELFTEST FAIL")
    love.event.quit()
    return
  end

  g.setBackgroundColor(0.02, 0.02, 0.06)
  fonts.small = g.newFont(14)
  fonts.mid = g.newFont(22)
  fonts.big = g.newFont(42)
  restart()
end

function love.update(dt)
  visual_t = visual_t + dt
  update_stars(dt)
  banner = math.max(0, banner - dt)
  shake = math.max(0, shake - dt * 2.5)

  if paused or state ~= "play" then
    update_sparks(dt)
    return
  end

  update_player(dt)
  director(dt)
  update_enemies(dt)
  update_sentries(dt)
  update_bullets(dt)
  hit_enemies()
  hit_player()
  update_sparks(dt)
end

local function draw_stars()
  for _, star in ipairs(stars) do
    g.setColor(0.65, 0.75, 1.0, star.alpha)
    g.rectangle("fill", star.x, star.y, star.size, star.size)
  end
end

local function draw_forge_station()
  local x, y = FORGE_X, FORGE_Y
  g.setColor(0.1, 0.15, 0.26)
  g.rectangle("fill", x - 30, y - 36, 60, 62)
  g.setColor(0.3, 0.46, 0.72)
  g.rectangle("fill", x - 24, y - 30, 48, 20)
  g.setColor(1, 0.42, 0.12)
  g.rectangle("fill", x - 18, y - 24, 36, 8)
  g.setColor(1, 0.86, 0.35)
  g.rectangle("fill", x - 20, y - 26, 40, 4)
  g.setColor(0.9, 0.95, 1)
  g.rectangle("fill", x - 14, y - 2, 28, 26)
  g.setColor(0.08, 0.12, 0.2)
  g.rectangle("fill", x + 7, y + 8, 3, 3)

  if state == "play" and near_forge() then
    g.setFont(fonts.small)
    g.setColor(1, 0.9, 0.4)
    g.printf("E - forge", x - 40, y + 16, 80, "center")
  end
end

local function draw_enemy(e)
  local color = palette[e.hue]
  g.setBlendMode("add")
  g.setColor(color[1], color[2], color[3], 0.22)
  g.circle("fill", e.x, e.y, e.r * 1.7)
  g.setBlendMode("alpha")

  g.setColor(color[1], color[2], color[3])
  g.circle("fill", e.x, e.y, e.r)
  g.setColor(1, 1, 1, 0.85)
  g.circle("line", e.x, e.y, e.r * 0.55)

  if e.kind == "core" then
    g.setColor(1, 0.9, 0.5)
    g.polygon("line", e.x - e.r, e.y, e.x, e.y - e.r,
      e.x + e.r, e.y, e.x, e.y + e.r)
    local width = 220
    local fill = width * math.max(0, e.hp / e.max_hp)
    g.setColor(1, 0.25, 0.3)
    g.rectangle("fill", e.x - width / 2, e.y - e.r - 16, width, 6)
    g.setColor(0.4, 1, 0.5)
    g.rectangle("fill", e.x - width / 2, e.y - e.r - 16, fill, 6)
  end
end

local function draw_bullets()
  g.setBlendMode("add")
  for _, b in ipairs(bullets.player) do
    g.setColor(0.35, 0.85, 1.0, 0.35)
    g.rectangle("fill", b.x - 5, b.y - 12, 10, 24)
  end
  for _, b in ipairs(bullets.enemy) do
    local color = palette[b.hue]
    g.setColor(color[1], color[2], color[3], 0.28)
    g.circle("fill", b.x, b.y, b.r * 2.2)
  end
  g.setBlendMode("alpha")

  g.setColor(0.75, 0.95, 1.0)
  for _, b in ipairs(bullets.player) do
    g.rectangle("fill", b.x - 2, b.y - 9, 4, 18)
  end
  for _, b in ipairs(bullets.enemy) do
    local color = palette[b.hue]
    g.setColor(color[1], color[2], color[3])
    g.circle("fill", b.x, b.y, b.r)
    g.setColor(1, 1, 1)
    g.circle("fill", b.x, b.y, b.r * 0.5)
  end
end

local function draw_sentries()
  for _, t in ipairs(sentries) do
    local alpha = math.min(1, t.life / 2)
    local dx, dy = math.cos(t.angle), math.sin(t.angle)
    local px, py = -dy, dx
    g.setColor(0, 0, 0, 0.3 * alpha)
    g.rectangle("fill", t.x - 9, t.y + 7, 18, 3)
    g.setColor(0.32, 0.78, 0.9, alpha)
    g.rectangle("fill", t.x - 8, t.y - 4, 16, 12)
    g.setColor(0.9, 0.96, 1, alpha)
    g.rectangle("fill", t.x - 5, t.y - 8, 10, 6)
    g.setColor(1, 0.72, 0.28, alpha)
    g.polygon("fill",
      t.x + dx * 5 + px * 3, t.y + dy * 5 + py * 3,
      t.x + dx * 17 + px * 3, t.y + dy * 17 + py * 3,
      t.x + dx * 17 - px * 3, t.y + dy * 17 - py * 3,
      t.x + dx * 5 - px * 3, t.y + dy * 5 - py * 3)
  end
end

local function draw_player()
  if player.invuln > 0 and math.floor(player.t * 20) % 2 == 0 then return end
  local x, y = player.x, player.y
  local face = player.face or 1
  local swing = player.moving and math.sin(player.walk) * 3 or 0
  local bob = player.moving and math.sin(player.walk * 2) * 1.5 or 0
  local base = y - bob
  local back = -face

  g.setColor(0, 0, 0, 0.35)
  g.rectangle("fill", x - 9, y + 11, 18, 3)

  g.setColor(0.18, 0.45, 0.85)
  g.rectangle("fill", x - 8, base + 4 + swing, 6, 9)
  g.rectangle("fill", x + 2, base + 4 - swing, 6, 9)

  g.setColor(0.34, 0.42, 0.6)
  g.rectangle("fill", x + back * 10 - 5, base - 9, 10, 16)
  g.setColor(1, 0.55, 0.2)
  g.rectangle("fill", x + back * 10 - 4, base + 6, 3, 5)
  g.rectangle("fill", x + back * 10 + 1, base + 6, 3, 5)

  g.setColor(0.25, 0.65, 0.95)
  g.rectangle("fill", x - 13, base - 7 - swing * 0.7, 5, 13)
  g.rectangle("fill", x + 8, base - 7 + swing * 0.7, 5, 13)

  g.setColor(0.2, 0.8, 1.0)
  g.rectangle("fill", x - 9, base - 10, 18, 15)
  g.setColor(0.1, 0.4, 0.7)
  g.rectangle("fill", x - 9, base + 2, 18, 3)

  g.setColor(0.95, 0.98, 1)
  g.rectangle("fill", x - 7, base - 22, 14, 12)
  g.setColor(0.08, 0.12, 0.2)
  g.rectangle("fill", x - 5 + face, base - 20, 10, 5)
  g.setColor(1, 0.85, 0.35)
  g.rectangle("fill", x - 8, base - 24, 16, 3)

  if player.focus then
    g.setColor(1, 1, 1)
    g.circle("fill", x, y, 3)
    g.setColor(1, 0.3, 0.4)
    g.circle("line", x, y, 7)
  end
end

local function draw_sparks()
  for _, s in ipairs(sparks) do
    local alpha = math.max(0, s.life / s.max_life)
    g.setColor(s.red, s.green, s.blue, alpha)
    g.rectangle("fill", s.x - 2, s.y - 2, 4, 4)
  end
end

local function draw_hud()
  g.setFont(fonts.mid)
  g.setColor(1, 1, 1)
  g.print(string.format("SCORE %07d", score), 16, 18)

  g.setFont(fonts.small)
  g.setColor(0.7, 0.8, 1)
  g.print(string.format("BEST %07d", best), 16, 48)
  g.print(string.format("WAVE %d", wave), 700, 18)
  g.setColor(1, 0.82, 0.35)
  g.print("FORGE " .. forge .. "/" .. FORGE_CAP, 16, 76)
  g.setColor(0.16, 0.2, 0.32)
  g.rectangle("fill", 16, 94, 160, 6)
  g.setColor(1, 0.55, 0.18)
  g.rectangle("fill", 16, 94, 160 * math.min(forge / FORGE_CAP, 1), 6)
  g.print("SENTRIES " .. player.sentry_stock .. "  ACTIVE "
    .. #sentries .. "/" .. MAX_SENTRIES, 700, 48)
  g.setColor(0.7, 0.8, 1)
  g.print("arrows move   Z fire   shift focus   T sentry", 16, 558)
  g.print("E forge   P pause   R restart", 16, 578)

  for i = 1, player.lives do
    local x = 700 + i * 22
    g.setColor(0.95, 0.98, 1)
    g.rectangle("fill", x - 6, 562, 12, 10)
    g.setColor(1, 0.55, 0.25)
    g.rectangle("fill", x - 7, 560, 14, 2)
    g.setColor(0.08, 0.12, 0.2)
    g.rectangle("fill", x - 3, 565, 2, 2)
    g.rectangle("fill", x + 1, 565, 2, 2)
  end

  if banner > 0 then
    g.setFont(fonts.big)
    g.setColor(1, 1, 1, math.min(1, banner))
    local label = wave % 5 == 0 and "CORE WAVE " .. wave or "WAVE " .. wave
    g.printf(label, 0, 230, W, "center")
  end
end

local function draw_forge_menu()
  g.setColor(0, 0, 0, 0.82)
  g.rectangle("fill", 0, 0, W, H)

  g.setFont(fonts.big)
  g.setColor(1, 0.82, 0.4)
  g.printf("STAR FORGE", 0, 76, W, "center")
  g.setFont(fonts.small)
  g.setColor(0.85, 0.9, 1)
  g.printf("forge " .. forge .. "/" .. FORGE_CAP
    .. "   press 1-4 to craft, E or Esc to leave", 0, 128, W, "center")

  for i = 1, #recipes do
    local recipe = recipes[i]
    local y = 176 + (i - 1) * 72
    local level = recipe_level(i)
    local progress = i == 4 and ("stock " .. level)
      or ("level " .. level .. "/" .. recipe.max)

    g.setColor(0.11, 0.16, 0.28)
    g.rectangle("fill", 150, y, 500, 60)
    g.setColor(1, 0.48, 0.16)
    g.rectangle("fill", 150, y, 6, 60)

    g.setFont(fonts.mid)
    g.setColor(1, 1, 1)
    g.print(i .. "  " .. recipe.name, 170, y + 6)
    g.setFont(fonts.small)
    g.setColor(0.76, 0.86, 1)
    g.print(recipe.desc .. "   " .. progress, 170, y + 34)
    g.setColor(1, 0.82, 0.35)
    g.printf(craft_cost(i) .. " forge", 500, y + 18, 130, "right")
  end
end

local function draw_overlay(title, hint)
  g.setColor(0, 0, 0, 0.55)
  g.rectangle("fill", 0, 0, W, H)
  g.setFont(fonts.big)
  g.setColor(1, 0.9, 0.9)
  g.printf(title, 0, 220, W, "center")
  g.setFont(fonts.mid)
  g.setColor(0.8, 0.9, 1)
  g.printf(hint, 0, 300, W, "center")
end

function love.draw()
  draw_stars()
  draw_forge_station()
  g.push()
  g.translate(math.sin(visual_t * 91.7) * shake * 7,
    math.cos(visual_t * 73.3) * shake * 7)
  draw_sentries()
  for _, e in ipairs(enemies) do draw_enemy(e) end
  draw_bullets()
  if state == "play" then draw_player() end
  draw_sparks()
  g.pop()
  draw_hud()

  if state == "forge" then
    draw_forge_menu()
  elseif state == "gameover" then
    draw_overlay("HULL LOST", string.format("score %d   -   press R to restart", score))
  elseif paused then
    draw_overlay("PAUSED", "press P to resume")
  end
end

function love.keypressed(key)
  if state == "forge" then
    if key == "e" or key == "escape" then state = "play"
    elseif key == "1" then craft_item(1)
    elseif key == "2" then craft_item(2)
    elseif key == "3" then craft_item(3)
    elseif key == "4" then craft_item(4) end
    return
  end

  if key == "escape" then love.event.quit() end
  if key == "p" and state == "play" then paused = not paused end
  if key == "r" and state == "gameover" then restart() end
  if key == "e" and state == "play" and near_forge() then
    paused = false
    state = "forge"
  end
  if key == "t" and state == "play" then place_sentry() end
end
