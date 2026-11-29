-- Captured numeric locals stay typed inside their shared box. Assignments that
-- can change the type widen the local and use the generic value path instead.
local counter = 0
local function tick()
  counter = counter + 1
  return counter
end
print("tick", tick(), tick(), counter)

local total = 0
local function add_range()
  for i = 1, 8 do total = total + i end
end
add_range()
add_range()
print("range", total)

local shared = 10
local function bump(amount) shared = shared + amount end
local function get() return shared end
bump(5)
bump(0.5)
print("shared", get(), shared)

local nested = 1
local function outer()
  local function inner()
    nested = nested * 2
    return nested
  end
  return inner
end
local inner = outer()
print("nested", inner(), inner(), nested)

local function boxed_param(x)
  local function read_x() return x end
  return x + read_x()
end
print("boxed-param", boxed_param(3))

local function boxed_return(x)
  local function keep_x() return x end
  local kept = keep_x
  return 3
end
print("boxed-return", boxed_return(2))

local from_call = 1
local function three() return 3 end
local function set_from_call() from_call = three() end
set_from_call()
print("call", from_call + 1)

local promoted = 2
local function promote(value) promoted = value end
promote("6")
print("promoted", promoted + 1)

local loop_total = 0
for i = 1, 5 do loop_total = loop_total + i end
print("loop", loop_total)
