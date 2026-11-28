-- Lumen Vault: a turn-based isometric light-routing puzzle.
--
-- Click a mirror to turn it. Light every sunstone to open the gate, then walk
-- to the exit. The board logic lives in world.lua and beam.lua; this file is
-- only input, the turn flow, and the HUD.

local levels = require("levels")
local worldmod = require("world")
local render = require("render")
local iso = require("iso")
local beam = require("beam")
local sound = require("sound")
local solver = require("solver")

local g = love.graphics
local W, H = render.W, render.H

local world
local level_index = 1
local font_small, font_body, font_big

local state = {
  time = 0,
  hover = nil,
  flash = {},
  anim = nil,
  show_win = false,
}

local cutscene = nil
local cutscene_wait = 0
local frames = 0
local env_frames = os.getenv("LUMEN_FRAMES")
local frame_limit = env_frames and tonumber(env_frames) or 0
local env_level = os.getenv("LUMEN_LEVEL")
local env_demo = os.getenv("LUMEN_DEMO") == "1"
local demo = nil

local function load_level(i)
  level_index = i
  world = worldmod.new(levels[i])
  render.layout(world)
  state.hover = nil
  state.flash = {}
  state.anim = nil
  state.show_win = false
  cutscene = nil
  cutscene_wait = 0
  demo = nil
  if env_demo then
    local path = solver.solve(levels[i], 200000)
    if path then demo = { path = path, index = 1, wait = 0.5 } end
  end
end

local function begin_win()
  if cutscene then return end
  sound.play("chime")
  cutscene = coroutine.create(function()
    for i = 1, #world.receivers do
      local r = world.receivers[i]
      state.flash[#state.flash + 1] = { x = r.x, y = r.y, t = 1 }
      coroutine.yield(0.10)
    end
    coroutine.yield(0.35)
    state.show_win = true
  end)
  cutscene_wait = 0
end

local function gate_changed(was_open)
  if world.gate and world.gate.open and not was_open then
    sound.play("open")
  end
end

local function move(dx, dy)
  if state.show_win or cutscene then return end
  local fx, fy = world.player.x, world.player.y
  local was_open = world.gate and world.gate.open
  if world:move(dx, dy) then
    state.anim = { fx = fx, fy = fy, tx = world.player.x, ty = world.player.y, t = 0 }
    sound.play("step")
    gate_changed(was_open)
  end
end

local function rotate_at(x, y)
  if state.show_win or cutscene then return end
  local was_open = world.gate and world.gate.open
  if world:rotate(x, y) then
    sound.play("turn")
    gate_changed(was_open)
  end
end

local function lit_count()
  local n = 0
  for _, r in ipairs(world.receivers) do
    if world.lit[r.y * world.cols + r.x] then n = n + 1 end
  end
  return n
end

local function draw_win()
  g.setColor(0, 0, 0, 0.64)
  g.rectangle("fill", 0, 0, W, H)

  g.setFont(font_big)
  g.setColor(1, 0.90, 0.62)
  if level_index < #levels then
    g.printf("VAULT LIT", 0, 232, W, "center")
  else
    g.printf("THE VAULT IS OPEN", 0, 232, W, "center")
  end

  g.setFont(font_body)
  g.setColor(0.80, 0.90, 1)
  if level_index < #levels then
    g.printf("Press N for the next chamber", 0, 282, W, "center")
  else
    g.printf("Every chamber is lit. Press R to walk it again.", 0, 282, W, "center")
  end

  g.setFont(font_small)
  g.setColor(0.58, 0.68, 0.84)
  g.printf(string.format("%d moves   %d beam segments", world.moves, #world.segments),
    0, 316, W, "center")
end

local function draw_hud()
  g.setFont(font_big)
  g.setColor(0.90, 0.95, 1.00)
  g.print(world.name, 26, 12)

  g.setFont(font_small)
  g.setColor(0.55, 0.66, 0.82)
  g.print(world.hint, 26, 46)

  g.setFont(font_body)
  g.setColor(1.00, 0.85, 0.45)
  g.print(string.format("SUNSTONES  %d / %d", lit_count(), #world.receivers), 26, 68)

  g.setFont(font_small)
  g.setColor(0.50, 0.60, 0.76)
  g.print(string.format("MOVES  %d", world.moves), 26, 90)

  if demo then
    g.setColor(0.48, 0.76, 1.00)
    g.print("AUTO SOLVE", W - 116, 16)
  end

  g.setColor(0.42, 0.52, 0.68)
  g.print("WASD / arrows  move      click a mirror  turn it      SPACE  turn the one ahead", 26, H - 42)
  g.print("Z  undo      R  restart      N  next chamber", 26, H - 24)

  for i = 1, #levels do
    local x = W - 26 - (#levels - i) * 18
    if i == level_index then
      g.setColor(1.00, 0.85, 0.45)
    else
      g.setColor(0.32, 0.38, 0.50)
    end
    g.circle("fill", x, H - 22, 4)
  end

  if state.show_win then draw_win() end
end

function love.load()
  if os.getenv("LUMEN_SELFTEST") == "1" then
    local selftest = require("selftest")
    local ok = selftest.run()
    print(ok and "SELFTEST OK" or "SELFTEST FAIL")
    love.event.quit()
    return
  end

  font_small = g.newFont(12)
  font_body = g.newFont(15)
  font_big = g.newFont(26)
  g.setFont(font_body)
  love.window.setTitle("Lumen Vault")
  sound.load()
  render.init()
  local start = env_level and tonumber(env_level) or 1
  if start < 1 or start > #levels then start = 1 end
  load_level(start)
end

function love.update(dt)
  if not world then return end

  state.time = state.time + dt
  render.update(dt)

  frames = frames + 1
  if frame_limit > 0 and frames >= frame_limit then
    love.event.quit()
    return
  end

  if state.anim then
    state.anim.t = state.anim.t + dt / 0.12
    if state.anim.t >= 1 then state.anim = nil end
  end

  for i = #state.flash, 1, -1 do
    local f = state.flash[i]
    f.t = f.t - dt * 1.7
    if f.t <= 0 then table.remove(state.flash, i) end
  end

  if demo and not cutscene and not state.show_win then
    demo.wait = demo.wait - dt
    if demo.wait <= 0 then
      local step = demo.path[demo.index]
      if not step then
        demo = nil
      else
        demo.index = demo.index + 1
        demo.wait = 0.22
        if step:sub(1, 4) == "move" then
          local d = beam.dirs[step:sub(6)]
          move(d.x, d.y)
        else
          local x, y = step:match("flip (%d+),(%d+)")
          rotate_at(tonumber(x), tonumber(y))
        end
      end
    end
  end

  if cutscene then
    cutscene_wait = cutscene_wait - dt
    if cutscene_wait <= 0 then
      local ok, wait = coroutine.resume(cutscene)
      if not ok then
        print("cutscene error: " .. tostring(wait))
        cutscene = nil
      elseif coroutine.status(cutscene) == "dead" then
        cutscene = nil
      else
        cutscene_wait = wait or 0
      end
    end
  end

  if world.won and not state.show_win and not cutscene then
    begin_win()
  end

  local mx, my = love.mouse.getX(), love.mouse.getY()
  local hx, hy = iso.pick(mx, my, world.ox, world.oy, world.cols, world.rows)
  if hx then
    state.hover = { x = hx, y = hy }
  else
    state.hover = nil
  end
end

function love.draw()
  if not world then return end
  render.draw(world, state)
  draw_hud()
end

function love.keypressed(key)
  if not world then return end
  if demo then demo = nil end
  if key == "escape" then
    love.event.quit()
    return
  end
  if key == "r" then
    load_level(level_index)
    return
  end
  if key == "n" and state.show_win then
    if level_index < #levels then
      load_level(level_index + 1)
    else
      load_level(1)
    end
    return
  end
  if state.show_win or cutscene then return end

  if key == "z" then
    world:undo()
    state.anim = nil
    sound.play("turn")
  elseif key == "w" or key == "up" then
    move(0, -1)
  elseif key == "s" or key == "down" then
    move(0, 1)
  elseif key == "a" or key == "left" then
    move(-1, 0)
  elseif key == "d" or key == "right" then
    move(1, 0)
  elseif key == "space" then
    local d = beam.dirs[world.player.facing]
    rotate_at(world.player.x + d.x, world.player.y + d.y)
  end
end

function love.mousepressed(x, y, button)
  if not world or state.show_win or cutscene then return end
  if demo then demo = nil end
  local gx, gy = iso.pick(x, y, world.ox, world.oy, world.cols, world.rows)
  if not gx then return end

  local t = world:get(gx, gy)
  if t and t.k == "mirror" then
    rotate_at(gx, gy)
    return
  end

  local dx, dy = gx - world.player.x, gy - world.player.y
  if math.abs(dx) + math.abs(dy) == 1 then
    move(dx, dy)
  end
end
