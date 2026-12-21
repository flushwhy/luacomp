-- Powderline: a fixed-timestep route demo (hub -> strike -> affix offer -> boss)
-- built only from LÖVE primitives and static requires. It exercises hot loops,
-- closures, multiple returns, metatables, __gc churn, and coroutines.

local combat = require("combat")
local ecs = require("ecs")
local save = require("save")
local ui = require("ui")

local FIXED_DT = 1 / 60
local g = love.graphics

local cli_args = {}
local arg_index = 1
while arg and arg[arg_index] ~= nil do
  cli_args[arg_index] = arg[arg_index]
  arg_index = arg_index + 1
end

local function has_flag(flag)
  for index = 1, #cli_args do
    if cli_args[index] == flag then return true end
  end
  return false
end

local selftest_mode = has_flag("--selftest") or os.getenv("POWDERLINE_SELFTEST") == "1"
local headless = has_flag("--headless") or os.getenv("POWDERLINE_HEADLESS") == "1"
  or selftest_mode
local bot_mode = has_flag("--bot") or os.getenv("POWDERLINE_BOT") == "1" or headless
local replay_mode = has_flag("--replay") or os.getenv("POWDERLINE_REPLAY") == "1"

local save_path = os.getenv("POWDERLINE_SAVE_PATH") or "powderline.save"
local game
local fonts = {}
local accumulator = 0
local finished_written = false

local function reset()
  ecs.clear()
  local replay_frames
  if replay_mode then
    replay_frames = save.replay_read(save_path)
  end
  game = combat.new_run({
    bot = bot_mode,
    replay = replay_mode and replay_frames or nil,
  })
  accumulator = 0
  finished_written = false
end

local function run_selftest()
  local ok = true
  local function expect(condition, label)
    if not condition then
      print("FAIL  " .. label)
      ok = false
    end
  end

  local original_path = save.path()
  local test_path = os.getenv("POWDERLINE_TEST_SAVE_PATH") or "powderline-selftest.save"
  save.set_path(test_path)
  os.remove(test_path)

  -- Caltrop is the last pool entry and kills a lower-index mob. The
  -- swap-remove must move the trap, not evict a different entity.
  ecs.clear()
  local low_mob = ecs.new("mob", { x = 200, y = 200, hp = 1, r = 16, speed = 0 })
  local far_mob = ecs.new("mob", { x = 700, y = 200, hp = 3, r = 16, speed = 0 })
  local caltrop = ecs.new("caltrop", { x = 200, y = 200, life = 0.9, radius = 80, damage = 2 })
  ecs.add(low_mob)
  ecs.add(far_mob)
  ecs.add(caltrop)
  combat.update_traps(combat.new_run(), 0.25)
  expect(low_mob.alive == false, "caltrop kills the low-index mob")
  expect(far_mob.alive and caltrop.alive, "caltrop keeps unrelated entities alive")
  expect(ecs.count() == 2 and ecs.pool[1] == caltrop, "swap-remove moves the trap into the freed slot")

  -- Signed aim tokens survive the replay encode/decode round-trip.
  save.reset_counters()
  local frames = {
    { mask = 1, aim_x = -120, aim_y = -45, affix = 0 },
    { mask = 2, aim_x = 33, aim_y = -7, affix = 2 },
  }
  expect(save.replay_write(test_path, frames) == true, "replay write succeeds")
  local loaded, loaded_count = save.replay_read(test_path)
  expect(loaded_count == 2, "replay frame count survives")
  expect(loaded[1].aim_x == -120 and loaded[1].aim_y == -45, "negative aim coordinates survive")
  expect(loaded[2].affix == 2, "picked affix token survives")

  -- HUD reads are memoized; the run finish is exactly one write cycle.
  save.reset_counters()
  os.remove(test_path)
  save.invalidate()
  expect(save.best(test_path) == 0, "empty save has no best score")
  local reads_after_first = save.read_count
  expect(save.history_count(test_path) == 0 and save.read_count == reads_after_first,
    "memoized HUD reads do not reopen the file")
  local writes_before = save.write_count
  expect(save.finish_run(test_path, { score = 321, frames = frames }) == true,
    "finish_run writes the save")
  expect(save.write_count == writes_before + 1, "record and replay use one write")
  expect(save.best(test_path) == 321 and save.history_count(test_path) == 1,
    "finish_run updates best and history together")

  -- Full recorded route must pass the room 2 offer and reach the boss with
  -- the same state when replayed.
  ecs.clear()
  local source = combat.new_run({ bot = true })
  local source_done = combat.run_to_end(source, 2000)
  expect(source_done and source.finished and source.reached_boss, "bot route reaches the boss")
  expect(source.offer_taken >= 1 and source.final_hash ~= nil, "bot route takes an affix")

  ecs.clear()
  local replayed = combat.new_run({ replay = source.replay_out })
  local replay_done = combat.run_to_end(replayed, 2000)
  expect(replay_done and replayed.finished and replayed.reached_boss, "replay reaches the boss")
  expect(replayed.affix == source.affix and replayed.offer_taken == source.offer_taken,
    "recorded affix is auto-taken on replay")
  expect(replayed.final_hash == source.final_hash, "replay final state hash matches")
  expect(replayed.tick == source.tick and replayed.score == source.score,
    "replay tick and score match")

  local has_negative_aim = false
  for index = 1, #source.replay_out do
    local frame = source.replay_out[index]
    if frame.aim_x < 0 or frame.aim_y < 0 then has_negative_aim = true end
  end
  expect(has_negative_aim, "recorded route contains negative aims")

  ecs.clear()
  os.remove(test_path)
  save.set_path(original_path)
  return ok
end

function love.load()
  if selftest_mode then
    local ok = run_selftest()
    print(ok and "SELFTEST OK" or "SELFTEST FAIL")
    love.event.quit()
    return
  end

  g.setBackgroundColor(0.03, 0.04, 0.09)
  fonts.small = g.newFont(14)
  fonts.mid = g.newFont(24)
  reset()
end

function love.update(dt)
  if not game or game.finished then return end

  accumulator = accumulator + dt
  local steps = 0
  while accumulator >= FIXED_DT and steps < 8 and not game.finished do
    local input
    if not game.replaying and not game.bot then
      local mask = ui.mask()
      local aim_x, aim_y = ui.aim()
      input = { mask = mask, aim_x = aim_x, aim_y = aim_y }
    end
    combat.step(game, input)
    accumulator = accumulator - FIXED_DT
    steps = steps + 1
  end
  if accumulator > FIXED_DT then accumulator = 0 end

  if game.finished and not finished_written then
    save.finish_run(save_path, { score = game.score, frames = game.replay_out })
    finished_written = true
  end
end

function love.draw()
  ui.draw(game, fonts, save_path)
end

function love.keypressed(key)
  if game and game.phase == "offer" and game.offer_taken == 0 then
    local chosen = tonumber(key)
    if chosen and chosen >= 1 and chosen <= 3 then
      game.pending_affix = chosen
    end
  end
  if key == "r" then reset() end
  if key == "escape" then love.event.quit() end
end
