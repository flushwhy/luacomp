-- Headless checks. Run with LUMEN_SELFTEST=1 to solve every level and print
-- a report. The game quits as soon as the report is written.

local levels = require("levels")
local world = require("world")
local beam = require("beam")
local solver = require("solver")
local iso = require("iso")
local render = require("render")

local selftest = {}

local reflect_cases = {
  { "/", "e", "n" }, { "/", "n", "e" }, { "/", "w", "s" }, { "/", "s", "w" },
  { "\\", "e", "s" }, { "\\", "s", "e" }, { "\\", "w", "n" }, { "\\", "n", "w" },
}

local function check_reflect()
  local ok = true
  for _, c in ipairs(reflect_cases) do
    local got = beam.reflect[c[1]][c[2]]
    if got ~= c[3] then
      print(string.format("FAIL  reflect %s from %s: got %s", c[1], c[2], tostring(got)))
      ok = false
    end
  end
  return ok
end

local function replay(def, path)
  local w = world.new(def)
  for _, step in ipairs(path) do
    if step:sub(1, 4) == "move" then
      local d = step:sub(6)
      local dir = beam.dirs[d]
      w:move(dir.x, dir.y)
    else
      local x, y = step:match("flip (%d+),(%d+)")
      w:rotate(tonumber(x), tonumber(y))
    end
  end
  return w
end

local function check_picking()
  local w = world.new(levels[1])
  render.layout(w)
  for y = 0, w.rows - 1 do
    for x = 0, w.cols - 1 do
      local px, py = iso.center(x, y, 0, w.ox, w.oy)
      local gx, gy = iso.pick(px, py, w.ox, w.oy, w.cols, w.rows)
      if gx ~= x or gy ~= y then
        print(string.format("FAIL  picking %d,%d -> %s,%s",
          x, y, tostring(gx), tostring(gy)))
        return false
      end
    end
  end
  return true
end

local function check_undo()
  local w = world.new(levels[1])
  local mirror = w:get(4, 3)
  local before = mirror.m
  w:rotate(4, 3)
  if mirror.m == before then
    print("FAIL  rotate did not change the mirror")
    return false
  end
  w:undo()
  if mirror.m ~= before then
    print("FAIL  undo did not restore the mirror")
    return false
  end
  if w.moves ~= 0 then
    print("FAIL  undo left the move counter at " .. w.moves)
    return false
  end
  return true
end

function selftest.run()
  local ok = true

  if not check_reflect() then ok = false end
  if not check_picking() then
    ok = false
  else
    print("ok    picking              every tile round-trips")
  end
  if not check_undo() then
    ok = false
  else
    print("ok    undo                 mirror and counter restored")
  end

  local looped = world.new(levels[4])
  if looped.loops < 1 then
    print("FAIL  loop detection: level 4 did not loop")
    ok = false
  else
    print(string.format("ok    loop detection       %d loop stopped", looped.loops))
  end

  for i, def in ipairs(levels) do
    local path, states = solver.solve(def, 200000)
    if path then
      local w = replay(def, path)
      if not w.won then
        print(string.format("FAIL  level %d %-12s replay did not win", i, def.name))
        ok = false
      else
        print(string.format("ok    level %d %-12s %3d actions  %5d states",
          i, def.name, #path, states))
      end
    else
      print(string.format("FAIL  level %d %-12s unsolvable  %5d states",
        i, def.name, states))
      ok = false
    end
  end

  return ok
end

return selftest
