-- Deterministic leak regression workload for metatables and coroutines.
-- Plain Lua 5.1/5.4 compatible. No assets, extensions, or engine hooks.

local program_name = "meta_coroutine_churn"

local function checkpoint(label)
  collectgarbage("collect")
  local used_kb = math.floor(collectgarbage("count"))
  print("CHECKPOINT " .. program_name .. " " .. label .. " kb=" .. used_kb)
end

local function make_meta(round)
  return {
    __index = function(_, key)
      return round * 1000 + key
    end,
    __tostring = function(_)
      return "wrapped-" .. round
    end
  }
end

local function make_worker()
  local running = 0
  while true do
    local step = coroutine.yield(running)
    running = running + step
  end
end

local function churn(round)
  local worker = coroutine.create(make_worker)
  local sum = 0
  for index = 1, 100000 do
    local meta = make_meta(round)
    local object = setmetatable({ base = index }, meta)
    sum = sum + object.base + object[index]
    if index % 1000 == 0 then
      local ok, value = coroutine.resume(worker, index)
      if ok then sum = sum + value end
    end
  end
  return sum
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
