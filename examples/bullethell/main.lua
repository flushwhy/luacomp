-- Last Block: a top-down survival game built only from LÖVE primitives.
-- The town is generated from a seed, zombies arrive in endless waves, and the
-- blocky walker collects ammo, health, and weapon upgrades instead of coins.

local W, H = 800, 600
local TILE = 32
local MAP = 60
local WORLD = MAP * TILE
local TAU = math.pi * 2
local MAX_ZOMBIES = 90
local MAX_BULLETS = 400
local MAX_ENEMY_SHOTS = 160
local MAX_PICKUPS = 80
local g = love.graphics
local atan2 = math.atan2 or math.atan

local palette = {
  { 1.0, 0.35, 0.40 },
  { 1.0, 0.78, 0.30 },
  { 0.45, 1.0, 0.62 },
  { 0.52, 0.66, 1.0 },
  { 1.0, 0.46, 0.95 },
}

local pickup_colors = {
  ammo = { 1.0, 0.82, 0.25 },
  health = { 0.35, 1.0, 0.55 },
  rapid = { 0.35, 0.85, 1.0 },
  spread = { 0.85, 0.55, 1.0 },
  damage = { 1.0, 0.45, 0.35 },
  pierce = { 0.95, 0.78, 1.0 },
}

local player = {}
local bullets, enemy_shots, zombies, pickups, sparks = {}, {}, {}, {}, {}
local buildings, solid = {}, {}
local next_zombie_id = 1
local fonts = {}
local seed = 7654321
local run_seed = 20261129
local visual_t = 0
local wave, score, best = 1, 0, 0
local wave_clock, spawn_clock, banner, shake = 0, 0, 0, 0
local paused, state = false, "play"
local cam_x, cam_y = 0, 0
local spawn_rng

local function clamp(value, low, high)
  if value < low then return low end
  if value > high then return high end
  return value
end

local function dist2(ax, ay, bx, by)
  local dx, dy = bx - ax, by - ay
  return dx * dx + dy * dy
end

-- Visual randomness only. The town and waves use their own seeded streams.
local function rand()
  seed = (seed * 16807) % 2147483647
  if seed == 0 then seed = 1 end
  return seed / 2147483647
end

local function make_rng(start)
  local value = start % 2147483647
  if value == 0 then value = 1 end
  return function()
    value = (value * 16807) % 2147483647
    if value == 0 then value = 1 end
    return value / 2147483647
  end
end

local function is_road(tx, ty)
  return tx % 6 <= 1 or ty % 6 <= 1
end

local function random_road_point(rng)
  for _ = 1, 80 do
    local tx = math.floor(rng() * MAP)
    local ty = math.floor(rng() * MAP)
    if is_road(tx, ty) then
      return (tx + 0.5) * TILE, (ty + 0.5) * TILE
    end
  end
  return WORLD / 2, WORLD / 2
end

local function is_solid_tile(tx, ty)
  if tx < 0 or ty < 0 or tx >= MAP or ty >= MAP then return true end
  return solid[ty * MAP + tx + 1] == true
end

local function blocked(x, y)
  return is_solid_tile(math.floor(x / TILE), math.floor(y / TILE))
end

local function can_move(x, y, r)
  return not blocked(x - r, y - r) and not blocked(x + r, y - r)
    and not blocked(x - r, y + r) and not blocked(x + r, y + r)
end

local function add_building(tx, ty, tw, th, rng)
  for y = ty, ty + th - 1 do
    for x = tx, tx + tw - 1 do
      solid[y * MAP + x + 1] = true
    end
  end
  buildings[#buildings + 1] = {
    x = tx * TILE, y = ty * TILE,
    w = tw * TILE, h = th * TILE,
    hue = 1 + math.floor(rng() * #palette),
  }
end

local function add_supply(x, y, kind)
  if #pickups >= MAX_PICKUPS then return end
  pickups[#pickups + 1] = {
    x = x, y = y, kind = kind,
    life = 55, phase = rand() * TAU,
  }
end

local function generate_world(world_seed)
  buildings, solid = {}, {}
  local rng = make_rng(world_seed)

  for by = 0, MAP / 6 - 1 do
    for bx = 0, MAP / 6 - 1 do
      local x0, y0 = bx * 6 + 2, by * 6 + 2
      local roll = rng()
      if roll < 0.10 then
        -- Empty lot: a break in the skyline.
      elseif roll < 0.70 then
        local tw = rng() < 0.5 and 3 or 4
        local th = rng() < 0.5 and 3 or 4
        add_building(x0, y0, tw, th, rng)
      elseif rng() < 0.5 then
        add_building(x0, y0, 2, 4, rng)
        add_building(x0 + 2, y0 + 1, 2, 3, rng)
      else
        add_building(x0, y0, 4, 2, rng)
        add_building(x0 + 1, y0 + 2, 3, 2, rng)
      end
    end
  end

  for _ = 1, 26 do
    local x, y = random_road_point(rng)
    local roll = rng()
    local kind = "ammo"
    if roll > 0.86 then kind = "health"
    elseif roll > 0.72 then kind = "rapid"
    elseif roll > 0.58 then kind = "spread"
    elseif roll > 0.44 then kind = "damage"
    elseif roll > 0.30 then kind = "pierce" end
    add_supply(x, y, kind)
  end
end

local function add_sparks(x, y, red, green, blue, count)
  for _ = 1, count do
    local angle = rand() * TAU
    local speed = 40 + rand() * 150
    local life = 0.2 + rand() * 0.4
    sparks[#sparks + 1] = {
      x = x, y = y,
      vx = math.cos(angle) * speed,
      vy = math.sin(angle) * speed,
      life = life, max_life = life,
      red = red, green = green, blue = blue,
    }
  end
end

local function start_wave(number)
  wave = number
  wave_clock = 0
  spawn_clock = 0.4
  banner = 2.0
  spawn_rng = make_rng(run_seed + number * 7919)
end

local function spawn_zombie()
  if #zombies >= MAX_ZOMBIES then return nil end

  local roll = spawn_rng()
  local tier = math.min(wave, 40)
  local kind, hp, speed, damage, radius, hue = "walker",
    2 + math.floor(tier / 4), 46 + tier * 0.8, 8 + math.floor(tier / 5), 11, 2
  if wave >= 6 and roll > 0.92 then
    kind, hp, speed, damage, radius, hue = "spitter",
      3 + math.floor(tier / 5), 52 + tier * 0.6,
      8 + math.floor(tier / 6), 12, 5
  elseif wave >= 5 and roll > 0.84 then
    kind, hp, speed, damage, radius, hue = "brute",
      8 + tier, 32 + tier * 0.5, 18 + math.floor(tier / 4), 16, 4
  elseif wave >= 3 and roll > 0.68 then
    kind, hp, speed, damage, radius, hue = "runner",
      2 + math.floor(tier / 6), 78 + tier * 1.1, 7 + math.floor(tier / 6), 9, 1
  elseif wave >= 2 and roll > 0.56 then
    kind, hp, speed, damage, radius, hue = "crawler",
      1 + math.floor(tier / 8), 105 + tier * 1.4,
      6 + math.floor(tier / 8), 8, 3
  end

  local x, y = WORLD / 2, WORLD / 2
  for _ = 1, 30 do
    local cx, cy = random_road_point(spawn_rng)
    x, y = cx, cy
    if dist2(x, y, player.x, player.y) > 280 * 280 then break end
  end

  local zombie = {
    id = next_zombie_id,
    x = x, y = y, kind = kind,
    hp = hp, max_hp = hp,
    speed = speed, damage = damage,
    r = radius, hue = hue,
    score = 40 + tier * 8,
    attack = 0, shoot = 1, angle = 0,
  }
  next_zombie_id = next_zombie_id + 1
  zombies[#zombies + 1] = zombie
  return zombie
end

local function update_wave(dt)
  wave_clock = wave_clock + dt
  spawn_clock = spawn_clock - dt
  if spawn_clock <= 0 then
    local count = 1 + math.floor(wave / 4)
    if count > 4 then count = 4 end
    for _ = 1, count do spawn_zombie() end
    spawn_clock = math.max(0.45, 1.7 - wave * 0.06)
  end
  if wave_clock >= 24 then start_wave(wave + 1) end
end

local function add_bullet(x, y, angle, speed, damage)
  if #bullets >= MAX_BULLETS then return end
  bullets[#bullets + 1] = {
    x = x, y = y,
    vx = math.cos(angle) * speed,
    vy = math.sin(angle) * speed,
    life = 1.3, dmg = damage, r = 3,
    pierce = player.pierce or 0, last_id = 0,
  }
end

local function add_enemy_shot(x, y, angle, speed)
  if #enemy_shots >= MAX_ENEMY_SHOTS then return end
  enemy_shots[#enemy_shots + 1] = {
    x = x, y = y,
    vx = math.cos(angle) * speed,
    vy = math.sin(angle) * speed,
    life = 2.4, r = 4, dmg = 8 + math.min(wave, 40),
  }
end

local function fire()
  player.cooldown = math.max(0.055, 0.18 - player.rapid * 0.03)
  player.ammo = player.ammo - 1
  local damage = 1 + player.damage
  local angle = player.angle
  local x = player.x + math.cos(angle) * 13
  local y = player.y + math.sin(angle) * 13

  add_bullet(x, y, angle, 720, damage)
  if player.spread >= 1 then
    add_bullet(x, y, angle - 0.16, 700, damage)
    add_bullet(x, y, angle + 0.16, 700, damage)
  end
  if player.spread >= 2 then
    add_bullet(x, y, angle - 0.32, 680, damage)
    add_bullet(x, y, angle + 0.32, 680, damage)
  end
  add_sparks(x, y, 1, 0.9, 0.5, 2)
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
  if player.moving then player.walk = player.walk + dt * 11
  else player.walk = 0 end

  local speed = keyboard.isDown("lshift", "rshift") and 130 or 215
  local nx = player.x + dx * speed * dt
  local ny = player.y + dy * speed * dt
  if can_move(nx, player.y, player.r) then player.x = nx end
  if can_move(player.x, ny, player.r) then player.y = ny end

  local mouse_down = love.mouse.isDown(1)
  local mx, my = love.mouse.getPosition()
  if mouse_down and (mx ~= 0 or my ~= 0) then
    player.angle = atan2(my + cam_y - player.y, mx + cam_x - player.x)
  elseif player.moving then
    player.angle = atan2(dy, dx)
  end

  if (keyboard.isDown("z", "space") or mouse_down)
      and player.cooldown <= 0 and player.ammo > 0 then
    fire()
  end
end

local function hurt_player(amount)
  if player.invuln > 0 or state ~= "play" then return end
  player.hp = player.hp - amount
  player.invuln = 0.35
  shake = 0.7
  add_sparks(player.x, player.y, 1, 0.3, 0.3, 8)
  if player.hp <= 0 then
    player.hp = 0
    state = "gameover"
    best = math.max(best, score)
  end
end

local function update_zombies(dt)
  for i = #zombies, 1, -1 do
    local z = zombies[i]
    z.attack = math.max(0, z.attack - dt)
    z.shoot = math.max(0, (z.shoot or 0) - dt)
    if z.hp <= 0 then
      zombies[i] = zombies[#zombies]
      zombies[#zombies] = nil
    else
      local dx, dy = player.x - z.x, player.y - z.y
      local d2 = dx * dx + dy * dy
      if d2 > 1 then
        local d = math.sqrt(d2)
        dx, dy = dx / d, dy / d
      else
        dx, dy = 0, 0
      end
      z.angle = atan2(dy, dx)

      local moved = false
      local nx = z.x + dx * z.speed * dt
      if can_move(nx, z.y, z.r) then z.x, moved = nx, true end
      local ny = z.y + dy * z.speed * dt
      if can_move(z.x, ny, z.r) then z.y, moved = ny, true end
      if not moved and (dx ~= 0 or dy ~= 0) then
        local sx, sy = -dy, dx
        local ax = z.x + sx * z.speed * dt
        local ay = z.y + sy * z.speed * dt
        if can_move(ax, z.y, z.r) then z.x = ax end
        if can_move(z.x, ay, z.r) then z.y = ay end
      end

      local reach = z.r + player.r + 4
      if d2 < reach * reach and z.attack <= 0 then
        hurt_player(z.damage)
        z.attack = 0.8
      end
      if z.kind == "spitter" and z.shoot <= 0 and d2 < 420 * 420 then
        add_enemy_shot(z.x, z.y, z.angle, 190 + math.min(wave, 40) * 2)
        z.shoot = math.max(1.2, 2.4 - wave * 0.04)
      end
    end
  end
end

local function drop_pickup(x, y)
  local roll = rand()
  local kind
  if roll < 0.64 then kind = "ammo"
  elseif roll < 0.90 then kind = "health"
  else
    local upgrades = { "rapid", "spread", "damage", "pierce" }
    kind = upgrades[math.floor(rand() * 4) + 1]
  end
  if #pickups >= MAX_PICKUPS then return end
  pickups[#pickups + 1] = {
    x = x, y = y, kind = kind,
    life = 22, phase = rand() * TAU,
  }
end

local function kill_zombie(index)
  local z = zombies[index]
  score = score + z.score
  add_sparks(z.x, z.y, 0.4, 1, 0.5, 10)
  drop_pickup(z.x, z.y)
  zombies[index] = zombies[#zombies]
  zombies[#zombies] = nil
end

local function update_bullets(dt)
  for i = #bullets, 1, -1 do
    local b = bullets[i]
    b.x = b.x + b.vx * dt
    b.y = b.y + b.vy * dt
    b.life = b.life - dt

    local dead = b.life <= 0 or blocked(b.x, b.y)
    if b.x < 0 or b.y < 0 or b.x > WORLD or b.y > WORLD then dead = true end

    if not dead then
      for j = #zombies, 1, -1 do
        local z = zombies[j]
        local radius = z.r + b.r
        if z.id ~= b.last_id
            and dist2(b.x, b.y, z.x, z.y) < radius * radius then
          z.hp = z.hp - b.dmg
          add_sparks(b.x, b.y, 1, 0.85, 0.4, 3)
          b.last_id = z.id
          if z.hp <= 0 then kill_zombie(j) end
          if b.pierce > 0 then
            b.pierce = b.pierce - 1
          else
            dead = true
            break
          end
        end
      end
    end

    if dead then
      bullets[i] = bullets[#bullets]
      bullets[#bullets] = nil
    end
  end
end

local function update_enemy_shots(dt)
  for i = #enemy_shots, 1, -1 do
    local shot = enemy_shots[i]
    shot.x = shot.x + shot.vx * dt
    shot.y = shot.y + shot.vy * dt
    shot.life = shot.life - dt

    local dead = shot.life <= 0 or blocked(shot.x, shot.y)
    if shot.x < 0 or shot.y < 0 or shot.x > WORLD or shot.y > WORLD then
      dead = true
    end
    if not dead and dist2(shot.x, shot.y, player.x, player.y)
        < (shot.r + player.r) * (shot.r + player.r) then
      hurt_player(shot.dmg)
      dead = true
    end

    if dead then
      enemy_shots[i] = enemy_shots[#enemy_shots]
      enemy_shots[#enemy_shots] = nil
    end
  end
end

local function apply_pickup(pickup)
  local kind = pickup.kind
  if kind == "ammo" then
    player.ammo = math.min(999, player.ammo + 35)
  elseif kind == "health" then
    player.hp = math.min(100, player.hp + 30)
  elseif kind == "rapid" then
    player.rapid = math.min(3, player.rapid + 1)
  elseif kind == "spread" then
    player.spread = math.min(2, player.spread + 1)
  elseif kind == "damage" then
    player.damage = math.min(3, player.damage + 1)
  elseif kind == "pierce" then
    player.pierce = math.min(3, (player.pierce or 0) + 1)
  end
  add_sparks(pickup.x, pickup.y, 1, 0.9, 0.4, 5)
end

local function update_pickups(dt)
  local reach = player.r + 12
  for i = #pickups, 1, -1 do
    local pickup = pickups[i]
    pickup.life = pickup.life - dt
    if pickup.life <= 0
        or dist2(pickup.x, pickup.y, player.x, player.y) < reach * reach then
      if pickup.life > 0 then apply_pickup(pickup) end
      pickups[i] = pickups[#pickups]
      pickups[#pickups] = nil
    end
  end
end

local function update_sparks(dt)
  for i = #sparks, 1, -1 do
    local s = sparks[i]
    s.life = s.life - dt
    s.x = s.x + s.vx * dt
    s.y = s.y + s.vy * dt
    if s.life <= 0 then
      sparks[i] = sparks[#sparks]
      sparks[#sparks] = nil
    end
  end
end

local function update_camera()
  cam_x = clamp(player.x - W / 2, 0, WORLD - W)
  cam_y = clamp(player.y - H / 2, 0, WORLD - H)
end

local function restart(seed_override)
  run_seed = seed_override or tonumber(os.getenv("BULLETHELL_SEED")) or 20261129
  seed = 7654321
  player.x, player.y = 30.5 * TILE, 30.5 * TILE
  player.r = 12
  player.angle = -math.pi / 2
  player.hp, player.ammo = 100, 150
  player.rapid, player.spread, player.damage, player.pierce = 0, 0, 0, 0
  player.cooldown, player.invuln, player.t = 0, 1, 0
  player.walk, player.moving = 0, false
  next_zombie_id = 1

  bullets, enemy_shots, zombies, pickups, sparks = {}, {}, {}, {}, {}
  score, banner, shake = 0, 0, 0
  paused, state = false, "play"

  generate_world(run_seed)
  start_wave(1)
  update_camera()
end

-- Headless checks. Run with BULLETHELL_SELFTEST=1 to verify the seeded town,
-- wave spawns, pickups, collision bounds, and restart heap stability.
local function run_selftest()
  local ok = true
  local function expect(condition, label)
    if not condition then
      print("FAIL  " .. label)
      ok = false
    end
  end

  restart(20261129)
  local count, signature = #buildings, 0
  local first_x, first_y = buildings[1].x, buildings[1].y
  for _, b in ipairs(buildings) do
    signature = signature + b.x + b.y * 3 + b.w
  end
  local second_signature = 0
  generate_world(20261129)
  for _, b in ipairs(buildings) do
    second_signature = second_signature + b.x + b.y * 3 + b.w
  end
  expect(#buildings == count and buildings[1].x == first_x
    and buildings[1].y == first_y and second_signature == signature,
    "town comes from its seed")
  expect(not blocked(30.5 * TILE, 30.5 * TILE), "player starts on a road")
  expect(blocked(first_x + TILE / 2, first_y + TILE / 2),
    "buildings block movement")

  restart(20261129)
  start_wave(7)
  local first_zombie = spawn_zombie()
  local spawn_x, spawn_kind = first_zombie.x, first_zombie.kind
  restart(20261129)
  start_wave(7)
  local second_zombie = spawn_zombie()
  expect(second_zombie.x == spawn_x and second_zombie.kind == spawn_kind,
    "wave spawns come from the seed")

  restart(20261129)
  start_wave(100)
  for _ = 1, 200 do spawn_zombie() end
  expect(#zombies <= MAX_ZOMBIES, "zombie list stays capped")
  for _ = 1, 600 do
    update_wave(1 / 60)
    update_zombies(1 / 60)
    update_bullets(1 / 60)
    update_enemy_shots(1 / 60)
    update_pickups(1 / 60)
  end
  expect(#zombies <= MAX_ZOMBIES, "late waves stay bounded")
  expect(#bullets < MAX_BULLETS and #enemy_shots <= MAX_ENEMY_SHOTS
    and #pickups < MAX_PICKUPS, "bullets, enemy shots, and pickups stay bounded")

  restart(20261129)
  player.ammo = 10
  pickups = { { x = player.x, y = player.y, kind = "ammo", life = 20, phase = 0 } }
  update_pickups(1 / 60)
  expect(player.ammo > 10 and #pickups == 0, "ammo pickup refills")

  player.hp = 50
  pickups = { { x = player.x, y = player.y, kind = "health", life = 20, phase = 0 } }
  update_pickups(1 / 60)
  expect(player.hp > 50 and #pickups == 0, "health pickup heals")

  player.pierce = 0
  pickups = { { x = player.x, y = player.y, kind = "pierce", life = 20, phase = 0 } }
  update_pickups(1 / 60)
  expect((player.pierce or 0) == 1 and #pickups == 0, "pierce pickup upgrades bullets")

  restart(20261129)
  player.invuln = 100
  zombies = { {
    id = 999, x = player.x, y = player.y, kind = "spitter", hp = 10,
    speed = 0, damage = 5, r = 12, hue = 5, score = 0,
    attack = 0, shoot = 0, angle = 0,
  } }
  update_zombies(1 / 60)
  expect(#enemy_shots == 1, "spitters fire ranged shots")
  for _ = 1, 200 do add_enemy_shot(player.x, player.y, 0, 100) end
  expect(#enemy_shots <= MAX_ENEMY_SHOTS, "enemy shots stay capped")

  restart(20261129)
  collectgarbage()
  local baseline = collectgarbage("count")
  for i = 1, 80 do
    restart(20261129 + i)
    start_wave(i)
    for _ = 1, 30 do spawn_zombie() end
    for _ = 1, 30 do
      update_zombies(1 / 60)
      update_bullets(1 / 60)
      update_enemy_shots(1 / 60)
    end
  end
  restart(20261129)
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

  g.setBackgroundColor(0.03, 0.03, 0.05)
  fonts.small = g.newFont(14)
  fonts.mid = g.newFont(22)
  fonts.big = g.newFont(42)
  restart()
end

function love.update(dt)
  visual_t = visual_t + dt
  banner = math.max(0, banner - dt)
  shake = math.max(0, shake - dt * 2.5)
  update_sparks(dt)

  if paused or state ~= "play" then return end

  update_player(dt)
  update_wave(dt)
  update_zombies(dt)
  update_bullets(dt)
  update_enemy_shots(dt)
  update_pickups(dt)
  update_camera()
end

local function draw_world()
  local tx0 = math.max(0, math.floor(cam_x / TILE) - 1)
  local ty0 = math.max(0, math.floor(cam_y / TILE) - 1)
  local tx1 = math.min(MAP - 1, math.floor((cam_x + W) / TILE) + 1)
  local ty1 = math.min(MAP - 1, math.floor((cam_y + H) / TILE) + 1)

  for ty = ty0, ty1 do
    for tx = tx0, tx1 do
      if is_road(tx, ty) then
        g.setColor(0.10, 0.11, 0.14)
      else
        g.setColor(0.05, 0.08, 0.07)
      end
      g.rectangle("fill", tx * TILE, ty * TILE, TILE, TILE)

      if is_road(tx, ty) and (tx % 6 == 0 or ty % 6 == 0) then
        g.setColor(0.52, 0.52, 0.42, 0.55)
        if tx % 6 == 0 then
          g.rectangle("fill", tx * TILE + 15, ty * TILE + 6, 2, 11)
        else
          g.rectangle("fill", tx * TILE + 6, ty * TILE + 15, 11, 2)
        end
      end
    end
  end

  for _, b in ipairs(buildings) do
    if b.x + b.w >= cam_x - TILE and b.y + b.h >= cam_y - TILE
        and b.x <= cam_x + W + TILE and b.y <= cam_y + H + TILE then
      local color = palette[b.hue]
      g.setColor(0.06, 0.07, 0.10, 0.6)
      g.rectangle("fill", b.x + 3, b.y + 4, b.w, b.h)
      g.setColor(color[1] * 0.30, color[2] * 0.30, color[3] * 0.30)
      g.rectangle("fill", b.x, b.y, b.w, b.h)
      g.setColor(color[1], color[2], color[3], 0.75)
      g.rectangle("line", b.x, b.y, b.w, b.h)
      g.setColor(0.95, 0.85, 0.5, 0.25)
      g.rectangle("fill", b.x + 5, b.y + 5, b.w - 10, 3)
    end
  end
end

local function draw_pickups()
  for _, pickup in ipairs(pickups) do
    local color = pickup_colors[pickup.kind]
    local alpha = math.min(1, pickup.life / 3)
    local bob = math.sin(visual_t * 4 + pickup.phase) * 2
    local x, y = pickup.x, pickup.y + bob
    g.setColor(0, 0, 0, 0.3 * alpha)
    g.circle("fill", x, y + 5, 9)
    g.setColor(color[1], color[2], color[3], alpha)
    g.rectangle("fill", x - 7, y - 7, 14, 14)
    g.setColor(1, 1, 1, alpha)
    g.rectangle("fill", x - 4, y - 4, 8, 2)
  end
end

local function draw_bullets()
  g.setBlendMode("add")
  for _, b in ipairs(bullets) do
    g.setColor(1, 0.85, 0.45, 0.35)
    g.circle("fill", b.x, b.y, b.r * 2.5)
  end
  g.setBlendMode("alpha")
  g.setColor(1, 0.95, 0.7)
  for _, b in ipairs(bullets) do
    g.circle("fill", b.x, b.y, b.r)
  end
end

local function draw_enemy_shots()
  g.setBlendMode("add")
  for _, shot in ipairs(enemy_shots) do
    g.setColor(1, 0.20, 0.45, 0.30)
    g.circle("fill", shot.x, shot.y, shot.r * 2.2)
  end
  g.setBlendMode("alpha")
  g.setColor(1, 0.35, 0.55)
  for _, shot in ipairs(enemy_shots) do
    g.circle("fill", shot.x, shot.y, shot.r)
  end
end

local function draw_zombie(z)
  local color = palette[z.hue]
  g.setColor(0, 0, 0, 0.3)
  g.circle("fill", z.x, z.y + 5, z.r)
  g.setColor(color[1] * 0.75, color[2] * 0.75, color[3] * 0.75)
  g.rectangle("fill", z.x - z.r, z.y - z.r, z.r * 2, z.r * 2)
  g.setColor(0.78, 0.88, 0.65)
  g.circle("fill", z.x, z.y - 2, z.r * 0.55)
  g.setColor(0.9, 0.15, 0.2)
  g.circle("fill", z.x + math.cos(z.angle) * z.r * 0.6,
    z.y + math.sin(z.angle) * z.r * 0.6, 2)
  if z.kind == "brute" then
    g.setColor(1, 0.75, 0.4)
    g.rectangle("line", z.x - z.r - 2, z.y - z.r - 2,
      z.r * 2 + 4, z.r * 2 + 4)
  elseif z.kind == "spitter" then
    g.setColor(1, 0.25, 0.55)
    g.circle("line", z.x, z.y, z.r + 3)
  elseif z.kind == "crawler" then
    g.setColor(0.45, 1, 0.65)
    g.rectangle("line", z.x - z.r - 1, z.y - 2, z.r * 2 + 2, 4)
  end
end

local function draw_player()
  if player.invuln > 0 and math.floor(player.t * 18) % 2 == 0 then return end
  local x, y = player.x, player.y
  local c, s = math.cos(player.angle), math.sin(player.angle)
  local px, py = -s, c
  local swing = player.moving and math.sin(player.walk) * 3 or 0

  g.setColor(0, 0, 0, 0.35)
  g.circle("fill", x, y + 5, 13)

  g.setColor(0.13, 0.32, 0.55)
  g.rectangle("fill", x - 8, y + 2 + swing, 5, 8)
  g.rectangle("fill", x + 3, y + 2 - swing, 5, 8)

  g.setColor(0.32, 0.42, 0.60)
  g.rectangle("fill", x - c * 10 - 6, y - s * 10 - 6, 12, 12)

  g.setColor(0.20, 0.70, 0.95)
  g.rectangle("fill", x - 9, y - 10, 18, 18)
  g.setColor(0.10, 0.38, 0.62)
  g.rectangle("fill", x - 9 + px * 7, y - 10 + py * 7, 18, 18)

  g.setColor(0.95, 0.98, 1)
  g.circle("fill", x, y - 2, 8)
  g.setColor(0.08, 0.12, 0.2)
  g.rectangle("fill", x - 5 + c * 3, y - 5 + s * 3, 10, 5)

  g.setColor(0.86, 0.90, 0.96)
  g.polygon("fill",
    x + c * 6 + px * 3, y + s * 6 + py * 3,
    x + c * 22 + px * 2, y + s * 22 + py * 2,
    x + c * 22 - px * 2, y + s * 22 - py * 2,
    x + c * 6 - px * 3, y + s * 6 - py * 3)

  if player.invuln > 0 then
    g.setColor(1, 1, 1, 0.35)
    g.circle("line", x, y, 16)
  end
end

local function draw_sparks()
  for _, spark in ipairs(sparks) do
    local alpha = math.max(0, spark.life / spark.max_life)
    g.setColor(spark.red, spark.green, spark.blue, alpha)
    g.rectangle("fill", spark.x - 2, spark.y - 2, 4, 4)
  end
end

local function draw_minimap()
  local size = 112
  local ox, oy = W - size - 16, H - size - 16
  local scale = size / WORLD

  g.setColor(0.01, 0.02, 0.04, 0.82)
  g.rectangle("fill", ox - 2, oy - 2, size + 4, size + 4)
  for _, b in ipairs(buildings) do
    local color = palette[b.hue]
    g.setColor(color[1] * 0.55, color[2] * 0.55, color[3] * 0.55, 0.8)
    g.rectangle("fill", ox + b.x * scale, oy + b.y * scale,
      b.w * scale, b.h * scale)
  end
  for _, pickup in ipairs(pickups) do
    local color = pickup_colors[pickup.kind]
    g.setColor(color[1], color[2], color[3])
    g.rectangle("fill", ox + pickup.x * scale - 1, oy + pickup.y * scale - 1, 2, 2)
  end
  for _, z in ipairs(zombies) do
    local color = palette[z.hue]
    g.setColor(color[1], color[2], color[3])
    g.rectangle("fill", ox + z.x * scale - 1, oy + z.y * scale - 1, 2, 2)
  end
  g.setColor(0.55, 0.75, 1, 0.75)
  g.rectangle("line", ox + cam_x * scale, oy + cam_y * scale, W * scale, H * scale)
  g.setColor(0.25, 0.85, 1)
  g.circle("fill", ox + player.x * scale, oy + player.y * scale, 2.5)
end

local function draw_hud()
  g.setFont(fonts.mid)
  g.setColor(1, 1, 1)
  g.print(string.format("SCORE %07d", score), 16, 16)

  g.setFont(fonts.small)
  g.setColor(0.72, 0.82, 1)
  g.print(string.format("BEST %07d", best), 16, 46)
  g.print(string.format("WAVE %d", wave), 710, 16)
  g.print(string.format("AMMO %d", player.ammo), 16, 70)

  g.setColor(0.16, 0.18, 0.24)
  g.rectangle("fill", 16, 92, 180, 8)
  g.setColor(1 - player.hp / 100, player.hp / 100, 0.35)
  g.rectangle("fill", 16, 92, 180 * player.hp / 100, 8)
  g.setColor(0.8, 0.9, 1)
  g.print(string.format("HP %d", player.hp), 204, 90)

  g.print("RAPID " .. player.rapid .. "/3   SPREAD " .. player.spread
    .. "/2   DMG " .. player.damage .. "/3   PIERCE " .. (player.pierce or 0) .. "/3",
    16, 110)
  g.print("arrows move   Z fire   shift steady   P pause   R restart", 16, 570)

  if banner > 0 then
    g.setFont(fonts.big)
    g.setColor(1, 0.85, 0.45, math.min(1, banner))
    g.printf("WAVE " .. wave, 0, 220, W, "center")
  end
end

local function draw_overlay(title, hint)
  g.setColor(0, 0, 0, 0.6)
  g.rectangle("fill", 0, 0, W, H)
  g.setFont(fonts.big)
  g.setColor(1, 0.9, 0.9)
  g.printf(title, 0, 220, W, "center")
  g.setFont(fonts.mid)
  g.setColor(0.8, 0.9, 1)
  g.printf(hint, 0, 300, W, "center")
end

function love.draw()
  g.push()
  g.translate(-cam_x + math.sin(visual_t * 91) * shake * 6,
    -cam_y + math.cos(visual_t * 73) * shake * 6)
  draw_world()
  draw_pickups()
  draw_bullets()
  draw_enemy_shots()
  for _, z in ipairs(zombies) do draw_zombie(z) end
  if state == "play" then draw_player() end
  draw_sparks()
  g.pop()

  draw_hud()
  draw_minimap()
  if state == "gameover" then
    draw_overlay("LAST BLOCK LOST", "score " .. score .. "   -   press R to restart")
  elseif paused then
    draw_overlay("PAUSED", "press P to resume")
  end
end

function love.keypressed(key)
  if key == "escape" then love.event.quit() end
  if key == "p" and state == "play" then paused = not paused end
  if key == "r" and state == "gameover" then restart() end
end
