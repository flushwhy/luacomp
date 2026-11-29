-- Deterministic leak regression workload shaped like no-op draw calls.
-- Plain Lua 5.1/5.4 compatible. There is no renderer or external asset.

local program_name = "draw_call_churn"

local function checkpoint(label)
  collectgarbage("collect")
  local used_kb = math.floor(collectgarbage("count"))
  print("CHECKPOINT " .. program_name .. " " .. label .. " kb=" .. used_kb)
end

local calls = {}
local function make_noop()
  return function(...)
  end
end

calls.setColor = make_noop()
calls.setBlendMode = make_noop()
calls.setLineWidth = make_noop()
calls.rectangle = make_noop()
calls.ellipse = make_noop()
calls.circle = make_noop()
calls.line = make_noop()
calls.polygon = make_noop()

local function corners(point_x, point_y)
  return {
    point_x - 16, point_y,
    point_x, point_y + 8,
    point_x + 16, point_y,
    point_x, point_y - 8
  }
end

local function churn(round)
  local total = 0
  for pass = 1, 24000 do
    calls.setColor(0.10, 0.20, 0.30, 1)
    calls.rectangle("fill", 0, pass, 960, 16)
    calls.ellipse("fill", 480, 320, 300, 200)
    calls.setBlendMode("add")

    for index = 1, 8 do
      local point_x = index * 3 + round
      local point_y = pass * 2

      calls.circle("fill", point_x, point_y, 2.5)
      calls.line(point_x, point_y, point_x + 10, point_y + 6)
      calls.setLineWidth(1.5)
      calls.polygon("fill", corners(point_x, point_y))

      total = total + point_x + point_y
    end

    calls.setBlendMode("alpha")
  end
  return total
end

-- Two warm-up rounds prime the allocator before the baseline checkpoint.
local total = 0
total = total + churn(0)
total = total + churn(-1)
checkpoint("warmup")

for round = 1, 5 do
  total = total + churn(round)
  checkpoint("seg" .. round)
end

checkpoint("final")
print("SUM " .. total)
