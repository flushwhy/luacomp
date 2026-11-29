-- Infinite Barrage: an endless bullet hell built only from LÖVE primitives.
-- Every round is generated from its number, so the game never needs assets.

local W, H = 800, 600
local TAU = math.pi * 2
local g = love.graphics
local atan2 = math.atan2 or math.atan

local palette = {
  { 1.0, 0.35, 0.40 },
  { 1.0, 0.80, 0.30 },
  { 0.45, 1.0, 0.55 },
  { 0.55, 0.65, 1.0 },
  { 1.0, 0.45, 1.0 },
}

local player = {}
local bullets = { player = {}, enemy = {} }
local enemies, sparks, queue, stars = {}, {}, {}, {}
local fonts = {}
local seed = 7654321
local visual_t = 0
local round, score, best = 1, 0, 0
local phase, phase_clock, banner, shake = "spawn", 0, 0, 0
local paused, state = false, "play"

local function clamp(value, low, high)
  if value < low then return low end
  if value > high then return high end
  return value
end

local function dist2(ax, ay, bx, by)
  local dx, dy = bx - ax, by - ay
  return dx * dx + dy * dy
end

-- Small deterministic generator. Keeps patterns repeatable without math.random.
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

local function add_enemy_bullet(x, y, angle, speed, radius, hue, spin)
  bullets.enemy[#bullets.enemy + 1] = {
    x = x, y = y,
    angle = angle, speed = speed,
    r = radius, hue = hue, spin = spin or 0,
  }
end

local function add_player_bullet(x, y, vx, vy)
  bullets.player[#bullets.player + 1] = { x = x, y = y, vx = vx, vy = vy, r = 4 }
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

local function plan_round(number)
  queue = {}
  phase = "spawn"
  phase_clock = 0
  banner = 2.0

  if number % 5 == 0 then
    queue[1] = {
      t = 0.7, kind = "boss", x = W / 2,
      hp = 24 + number * 5, score = 1200 + number * 180,
    }
    return
  end

  -- Rounds come only from their number. Visual randomness uses the global
  -- seed, so drawing or particles can never shift an upcoming formation.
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
    local kind = "drone"
    if roll > 0.70 then kind = "spinner" end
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
  local phase = 0
  if item.kind == "boss" then phase = 0.5
  elseif item.kind == "spinner" then phase = 1.7
  elseif item.kind == "weaver" then phase = 2.9 end
  local e = {
    kind = item.kind, x = item.x, y = -30,
    hp = item.hp, max_hp = item.hp,
    score = item.score,
    t = 0, next = 0.6, phase_angle = (item.x * 0.017 + phase) % TAU,
    r = 14, hue = 1,
  }
  if e.kind == "boss" then
    e.y, e.r, e.hue = 90, 36, 5
  elseif e.kind == "spinner" then
    e.r, e.hue = 18, 4
  elseif e.kind == "weaver" then
    e.r, e.hue = 16, 3
  end
  enemies[#enemies + 1] = e
end

local function update_enemy(e, dt)
  e.t = e.t + dt
  local speed_step = math.min(round, 40) * 2

  if e.kind == "boss" then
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
      e.next = e.t + math.max(0.35, 0.9 - round * 0.012)
    end

  elseif e.kind == "spinner" then
    e.y = math.min(140, e.y + 45 * dt)
    e.x = e.x + math.sin(e.t * 1.6 + e.phase_angle) * 35 * dt
    if e.t >= e.next then
      ring(e, 10, 130 + speed_step, e.t * 0.9 + e.phase_angle, 4, 0.18)
      e.next = e.t + math.max(0.7, 1.6 - round * 0.02)
    end

  elseif e.kind == "weaver" then
    e.y = e.y + 70 * dt
    e.x = W / 2 + math.sin(e.t * 1.9 + e.phase_angle) * 260
    if e.t >= e.next then
      aimed(e, 180 + speed_step, 0.22, 3, 3)
      e.next = e.t + math.max(0.6, 1.35 - round * 0.018)
    end

  else
    e.y = e.y + (95 + math.min(round, 20) * 4) * dt
    e.x = e.x + math.sin(e.t * 2.2 + e.phase_angle) * 55 * dt
    if e.t >= e.next then
      aimed(e, 165 + speed_step, 0, 1, 1)
      e.next = e.t + math.max(0.5, 1.25 - round * 0.015)
    end
  end

  if e.kind ~= "boss" and e.y > H + 40 then e.hp = 0 end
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

  player.focus = keyboard.isDown("lshift", "rshift")
  local speed = player.focus and 135 or 310
  player.x = clamp(player.x + dx * speed * dt, 16, W - 16)
  player.y = clamp(player.y + dy * speed * dt, 24, H - 24)

  if keyboard.isDown("z", "space") and player.cooldown <= 0 then
    player.cooldown = 0.07
    local gap = player.focus and 5 or 12
    add_player_bullet(player.x - gap, player.y - 12, 0, -760)
    add_player_bullet(player.x + gap, player.y - 12, 0, -760)
    if not player.focus then
      add_player_bullet(player.x - 21, player.y, -120, -700)
      add_player_bullet(player.x + 21, player.y, 120, -700)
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
        e.hp = e.hp - 1
        add_sparks(b.x, b.y, 0.6, 0.9, 1.0, 3)
        hit = true
        if e.hp <= 0 then
          score = score + e.score
          if e.kind == "boss" then
            add_sparks(e.x, e.y, 1.0, 0.6, 0.3, 60)
            shake = 1.2
          else
            add_sparks(e.x, e.y, 1.0, 0.7, 0.3, 14)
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
      round = round + 1
      plan_round(round)
    end
  end
end

local function restart()
  seed = 7654321
  player.x, player.y = W / 2, 520
  player.lives, player.invuln, player.cooldown = 3, 0, 0
  player.focus, player.t = false, 0
  bullets.player, bullets.enemy = {}, {}
  enemies, sparks = {}, {}
  round, score = 1, 0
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
  plan_round(round)
end

-- Headless checks for the endless director. Run with BULLETHELL_SELFTEST=1 to
-- verify deterministic spawning, high-round bounds, and stable restarts.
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
      expect(false, "deterministic generator")
      break
    end
  end

  plan_round(1)
  expect(#queue >= 4, "round 1 schedules enemies")
  plan_round(5)
  expect(queue[1] ~= nil and queue[1].kind == "boss", "round 5 schedules a boss")
  plan_round(17)
  local first_x, last_kind = queue[1].x, queue[#queue].kind
  for _ = 1, 25 do rand() end
  plan_round(17)
  expect(queue[1].x == first_x and queue[#queue].kind == last_kind,
    "rounds come from their number")
  plan_round(100001)
  expect(#queue == 18, "queue size is capped at high rounds")
  expect(queue[1].t >= 0.5, "spawn spacing is capped at high rounds")

  round = 100001
  bullets.enemy, enemies, sparks = {}, {}, {}
  plan_round(round)
  phase_clock = 0
  while #queue > 0 do
    phase_clock = phase_clock + 0.1
    director(0.1)
  end
  expect(#enemies == 18, "high round enemies spawn")
  for _ = 1, 900 do
    update_enemies(1 / 60)
    update_bullets(1 / 60)
  end
  expect(#bullets.enemy > 0, "high round emits bullets")
  expect(#bullets.enemy < 600, "bullet list stays bounded")

  restart()
  collectgarbage()
  local baseline = collectgarbage("count")
  for i = 1, 120 do
    plan_round(i)
    while #queue > 0 do spawn_enemy(table.remove(queue, 1)) end
    for _ = 1, 45 do
      update_enemies(1 / 60)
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
  if os.getenv("BULLETHELL_SELFTEST") == "1" then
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

  if e.kind == "boss" then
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
    g.setColor(0.3, 0.8, 1.0, 0.35)
    g.rectangle("fill", b.x - 5, b.y - 12, 10, 24)
  end
  for _, b in ipairs(bullets.enemy) do
    local color = palette[b.hue]
    g.setColor(color[1], color[2], color[3], 0.28)
    g.circle("fill", b.x, b.y, b.r * 2.2)
  end
  g.setBlendMode("alpha")

  g.setColor(0.7, 0.95, 1.0)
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

local function draw_player()
  if player.invuln > 0 and math.floor(player.t * 20) % 2 == 0 then return end
  local x, y = player.x, player.y
  local flame = 9 + math.sin(player.t * 45) * 4

  g.setBlendMode("add")
  g.setColor(1, 0.55, 0.2, 0.9)
  g.polygon("fill", x - 5, y + 9, x + 5, y + 9, x, y + 9 + flame)
  g.setBlendMode("alpha")

  g.setColor(0.25, 0.8, 1.0)
  g.polygon("fill", x, y - 19, x + 15, y + 13, x, y + 6, x - 15, y + 13)
  g.setColor(0.9, 1, 1)
  g.polygon("line", x, y - 19, x + 15, y + 13, x, y + 6, x - 15, y + 13)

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
  g.print(string.format("ROUND %d", round), 700, 18)
  g.print("arrows move   Z shoot   shift focus   P pause   R restart", 16, 570)

  for i = 1, player.lives do
    local x = 700 + i * 22
    g.setColor(0.25, 0.8, 1.0)
    g.polygon("fill", x, 560, x + 8, 578, x, 574, x - 8, 578)
  end

  if banner > 0 then
    g.setFont(fonts.big)
    g.setColor(1, 1, 1, math.min(1, banner))
    local label = round % 5 == 0 and "BOSS ROUND " .. round or "ROUND " .. round
    g.printf(label, 0, 230, W, "center")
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
  g.push()
  g.translate(math.sin(visual_t * 91.7) * shake * 7,
    math.cos(visual_t * 73.3) * shake * 7)
  for _, e in ipairs(enemies) do draw_enemy(e) end
  draw_bullets()
  if state == "play" then draw_player() end
  draw_sparks()
  g.pop()
  draw_hud()

  if state == "gameover" then
    draw_overlay("GAME OVER", string.format("score %d   -   press R to restart", score))
  elseif paused then
    draw_overlay("PAUSED", "press P to resume")
  end
end

function love.keypressed(key)
  if key == "escape" then love.event.quit() end
  if key == "p" and state == "play" then paused = not paused end
  if key == "r" and state == "gameover" then restart() end
end
