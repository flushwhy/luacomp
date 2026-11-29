-- Deterministic leak regression workload for pcall and error paths.
-- Plain Lua 5.1/5.4 compatible. No assets, extensions, or engine hooks.

local program_name = "pcall_error_churn"

local function checkpoint(label)
  collectgarbage("collect")
  local used_kb = math.floor(collectgarbage("count"))
  print("CHECKPOINT " .. program_name .. " " .. label .. " kb=" .. used_kb)
end

local function throw_message(round, index)
  error("leak-check-" .. round .. "-" .. index)
end

local function add_one(value)
  return value + 1
end

local function churn(round)
  local caught = 0
  local sum = 0
  for index = 1, 80000 do
    local ok, message = pcall(throw_message, round, index)
    if not ok and type(message) == "string" then
      caught = caught + 1
    end
    local worked, value = pcall(add_one, index)
    if worked then sum = sum + value end
  end
  return caught, sum
end

-- Two warm-up rounds prime the allocator before the baseline checkpoint.
local error_count = 0
local total = 0
local warm_errors, warm_sum = churn(0)
error_count = error_count + warm_errors
total = total + warm_sum
warm_errors, warm_sum = churn(-1)
error_count = error_count + warm_errors
total = total + warm_sum
checkpoint("warmup")

for round = 1, 5 do
  local round_errors, round_sum = churn(round)
  error_count = error_count + round_errors
  total = total + round_sum
  checkpoint("seg" .. round)
end

checkpoint("final")
print("ERRORS " .. error_count)
print("SUM " .. total)
