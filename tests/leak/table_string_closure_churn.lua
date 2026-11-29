-- Deterministic leak regression workload for tables, strings, and closures.
-- Plain Lua 5.1/5.4 compatible. No assets, extensions, or engine hooks.

local program_name = "table_string_closure_churn"

local function checkpoint(label)
  collectgarbage("collect")
  local used_kb = math.floor(collectgarbage("count"))
  print("CHECKPOINT " .. program_name .. " " .. label .. " kb=" .. used_kb)
end

local function make_adder(offset)
  local running = offset
  return function(amount)
    running = running + amount
    return running
  end
end

local function churn(round)
  local rows = {}
  for index = 1, 60000 do
    local text = string.format("r%d-i%d-%s", round, index, tostring(index))
    local small = { index, string.rep("z", index % 11 + 1) }
    rows[index] = { index, text, small }
  end

  local sum = 0
  for index = 1, #rows do
    local row = rows[index]
    local adder = make_adder(index)
    sum = sum + adder(row[1]) + #row[2] + row[3][1]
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
