-- Powderline combat core. All simulation state is driven by integer masks and
-- aim tokens, which makes a recorded run replayable without wall-clock input.

local ecs = require("ecs")

local combat = {}

combat.MASK = {
  FIRE = 1,
  CALTROP = 2,
  FOCUS = 4,
  LEFT = 8,
  RIGHT = 16,
  UP = 32,
  DOWN = 64,
}

combat.AFFIXES = { "Ember", "Volt", "Bastion" }

local MASK = combat.MASK
local FIXED_DT = 1 / 60
local W, H = 800, 600
local State = {}
local states_finalized = 0

State.__index = State

function State.__gc()
  states_finalized = states_finalized + 1
end

function combat.states_finalized()
  return states_finalized
end

local function has_mask(mask, bit_value)
  return math.floor(mask / bit_value) % 2 == 1
end

local function clamp(value, low, high)
  if value < low then return low end
  if value > high then return high end
  return value
end

local function dist2(ax, ay, bx, by)
  local dx, dy = bx - ax, by - ay
  return dx * dx + dy * dy
end

local function hash_step(state, amount)
  state.hash = (state.hash * 31 + amount) % 2147483647
end

local function first_target(state)
  for index = 1, #ecs.pool do
    local entity = ecs.pool[index]
    if entity.alive and (entity.kind == "mob" or entity.kind == "boss") then
      return entity
    end
  end
  return nil
end

local function make_bot(state)
  return coroutine.create(function()
    local frame = 0
    while true do
      frame = frame + 1
      local mask = MASK.FIRE
      if frame % 23 == 0 then mask = mask + MASK.CALTROP end
      if state.phase == "offer" and frame % 2 == 0 then mask = mask + MASK.FOCUS end

      local target = first_target(state)
      local aim_x, aim_y = -80, -120
      if target then
        aim_x = target.x - state.player.x
        aim_y = target.y - state.player.y
      end

      coroutine.yield(mask, aim_x, aim_y)
    end
  end)
end

local function enter_phase(state, phase)
  state.phase = phase
  state.phase_tick = state.tick

  if phase == "strike" then
    local positions = { { 180, 240 }, { 400, 200 }, { 620, 250 } }
    for index = 1, #positions do
      ecs.add(ecs.new("mob", {
        x = positions[index][1],
        y = positions[index][2],
        hp = 3,
        r = 16,
        speed = 18,
      }))
    end
    state.banner = "STRIKE"
  elseif phase == "offer" then
    state.banner = "AFFIX OFFER"
  elseif phase == "boss" then
    ecs.clear()
    state.reached_boss = true
    ecs.add(ecs.new("boss", {
      x = W / 2,
      y = 140,
      hp = 12,
      r = 34,
      speed = 26,
    }))
    state.banner = "BOSS"
  elseif phase == "done" then
    state.banner = "ROUTE CLEAR"
    state.final_hash = state.hash
  end
end

local function take_affix(state, index)
  if state.offer_taken > 0 then return false end
  if index < 1 or index > #combat.AFFIXES then return false end

  state.affix = index
  state.affix_name = combat.AFFIXES[index]
  state.offer_taken = index
  local player = state.player
  if index == 1 then
    player.damage = player.damage + 1
  elseif index == 2 then
    player.fire_delay = 0.07
  else
    player.hp = player.hp + 2
    player.max_hp = player.max_hp + 2
  end
  hash_step(state, index * 101)
  state.banner = "AFFIX " .. index
  return true
end

combat.take_affix = take_affix

local function add_particles(state, x, y)
  for index = 1, 3 do
    state.particles[#state.particles + 1] = {
      x = x,
      y = y,
      vx = (index - 2) * 30,
      vy = -40 - index * 5,
      life = 0.25,
    }
  end
end

local function fire(state, aim_x, aim_y)
  local player = state.player
  local dx, dy = aim_x, aim_y
  local length = math.sqrt(dx * dx + dy * dy)
  if length < 0.001 then
    dx, dy = 0, -1
  else
    dx, dy = dx / length, dy / length
  end

  local target, best = nil, -1000000000
  for index = 1, #ecs.pool do
    local entity = ecs.pool[index]
    if entity.alive and (entity.kind == "mob" or entity.kind == "boss") then
      local projection = (entity.x - player.x) * dx + (entity.y - player.y) * dy
      if projection > best then
        target, best = entity, projection
      end
    end
  end

  if target and best > -250 then
    target.hp = target.hp - player.damage
    add_particles(state, target.x, target.y)
  end
end

local function kill_dead(state)
  local index = 1
  while index <= #ecs.pool do
    local entity = ecs.pool[index]
    if entity.alive and entity.hp <= 0 and entity.kind ~= "caltrop" then
      state.score = state.score + (entity.kind == "boss" and 500 or 50)
      hash_step(state, entity.id * 13)
      ecs.kill_ent(index)
    else
      index = index + 1
    end
  end
end

-- A caltrop can kill a lower-index mob, which swap-removes itself into that
-- slot. Re-check identity before self-removal so the wrong entity is never
-- evicted when the trap's own index comes around.
function combat.update_traps(state, dt)
  local index = 1
  while index <= #ecs.pool do
    local entity = ecs.pool[index]
    if entity.kind ~= "caltrop" then
      index = index + 1
    else
      entity.life = entity.life - dt
      if entity.life <= 0 then
        if ecs.pool[index] == entity then ecs.kill_ent(index) end
      else
        local target_index = 1
        while target_index <= #ecs.pool do
          local target = ecs.pool[target_index]
          if target.alive and (target.kind == "mob" or target.kind == "boss") then
            local radius = entity.radius
            if dist2(entity.x, entity.y, target.x, target.y) <= radius * radius then
              target.hp = target.hp - entity.damage
              if target.hp <= 0 then
                ecs.kill_ent(target_index)
              else
                target_index = target_index + 1
              end
              if not entity.alive then break end
            else
              target_index = target_index + 1
            end
          else
            target_index = target_index + 1
          end
        end
        local current = ecs.index_of(entity)
        if current then
          index = current + 1
        else
          index = #ecs.pool + 1
        end
      end
    end
  end
end

local function update_mobs(state, dt)
  local player = state.player
  for index = 1, #ecs.pool do
    local entity = ecs.pool[index]
    if entity.alive and (entity.kind == "mob" or entity.kind == "boss") then
      local dx, dy = player.x - entity.x, player.y - entity.y
      local length = math.sqrt(dx * dx + dy * dy)
      if length > 0.001 then
        entity.x = entity.x + dx / length * entity.speed * dt
        entity.y = entity.y + dy / length * entity.speed * dt
      end
      local reach = entity.r + 10
      if dist2(entity.x, entity.y, player.x, player.y) < reach * reach then
        player.hp = player.hp - 1
        hash_step(state, 997)
        entity.hp = 0
      end
    end
  end
end

local function update_particles(state, dt)
  local index = 1
  while index <= #state.particles do
    local particle = state.particles[index]
    particle.life = particle.life - dt
    particle.x = particle.x + particle.vx * dt
    particle.y = particle.y + particle.vy * dt
    if particle.life <= 0 then
      state.particles[index] = state.particles[#state.particles]
      state.particles[#state.particles] = nil
    else
      index = index + 1
    end
  end
end

function combat.new_run(options)
  options = options or {}
  local replay = options.replay or nil
  local state = {
    phase = "hub",
    phase_tick = 0,
    tick = 0,
    score = 0,
    hash = 7,
    banner = "HUB",
    affix = 0,
    affix_name = "none",
    offer_taken = 0,
    pending_affix = 0,
    reached_boss = false,
    finished = false,
    final_hash = nil,
    replay_in = replay,
    replaying = replay ~= nil,
    replay_out = {},
    particles = {},
    player = {
      x = W / 2,
      y = H - 90,
      hp = 5,
      max_hp = 5,
      cooldown = 0,
      caltrop_cooldown = 0,
      damage = 1,
      fire_delay = 0.10,
    },
  }
  setmetatable(state, State)
  if options.bot and not state.replaying then state.bot = make_bot(state) end
  return state
end

function combat.step(state, explicit)
  if state.finished then return state end
  state.tick = state.tick + 1

  local mask, aim_x, aim_y, frame_affix = 0, 0, -100, 0
  if explicit then
    mask = explicit.mask or 0
    aim_x = explicit.aim_x or 0
    aim_y = explicit.aim_y or -100
  elseif state.replaying then
    local frame = state.replay_in[state.tick]
    if frame then
      mask = frame.mask or 0
      aim_x = frame.aim_x or 0
      aim_y = frame.aim_y or -100
      frame_affix = frame.affix or 0
    end
  elseif state.bot then
    local ok, bot_mask, bot_x, bot_y = coroutine.resume(state.bot)
    if ok then
      mask, aim_x, aim_y = bot_mask or 0, bot_x or 0, bot_y or -100
    end
  end

  if state.pending_affix > 0 then
    frame_affix = state.pending_affix
    state.pending_affix = 0
  elseif state.phase == "offer" and state.bot and state.offer_taken == 0 then
    frame_affix = 2
  end

  local player = state.player
  player.cooldown = math.max(0, player.cooldown - FIXED_DT)
  player.caltrop_cooldown = math.max(0, player.caltrop_cooldown - FIXED_DT)

  if has_mask(mask, MASK.LEFT) then
    player.x = clamp(player.x - 120 * FIXED_DT, 20, W - 20)
  end
  if has_mask(mask, MASK.RIGHT) then
    player.x = clamp(player.x + 120 * FIXED_DT, 20, W - 20)
  end
  if has_mask(mask, MASK.UP) then
    player.y = clamp(player.y - 120 * FIXED_DT, 20, H - 20)
  end
  if has_mask(mask, MASK.DOWN) then
    player.y = clamp(player.y + 120 * FIXED_DT, 20, H - 20)
  end

  if has_mask(mask, MASK.FIRE) and player.cooldown <= 0 then
    player.cooldown = player.fire_delay
    fire(state, aim_x, aim_y)
  end
  if has_mask(mask, MASK.CALTROP) and player.caltrop_cooldown <= 0 then
    player.caltrop_cooldown = 1.2
    ecs.add(ecs.new("caltrop", {
      x = player.x,
      y = player.y,
      life = 0.9,
      radius = 95,
      damage = 2,
    }))
  end

  combat.update_traps(state, FIXED_DT)
  update_mobs(state, FIXED_DT)
  update_particles(state, FIXED_DT)
  kill_dead(state)

  if state.phase == "offer" and state.offer_taken == 0 and frame_affix > 0 then
    take_affix(state, frame_affix)
  end

  if state.phase == "hub" and state.tick - state.phase_tick >= 40 then
    enter_phase(state, "strike")
  elseif state.phase == "strike" and ecs.count("mob") == 0 then
    enter_phase(state, "offer")
  elseif state.phase == "offer" and state.offer_taken > 0 then
    enter_phase(state, "boss")
  elseif state.phase == "boss" and ecs.count("boss") == 0 then
    enter_phase(state, "done")
    state.finished = true
  end

  state.replay_out[#state.replay_out + 1] = {
    mask = math.floor(mask),
    aim_x = math.floor(aim_x),
    aim_y = math.floor(aim_y),
    affix = frame_affix,
  }
  hash_step(state, math.floor(mask) + math.floor(aim_x) + math.floor(aim_y) + frame_affix)
  return state
end

function combat.run_to_end(state, limit)
  local steps = 0
  local max_steps = limit or 1200
  while not state.finished and steps < max_steps do
    combat.step(state)
    steps = steps + 1
  end
  return state.finished, state
end

return combat
