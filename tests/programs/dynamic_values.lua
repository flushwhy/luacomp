-- Exercises arithmetic that reaches the generic boxed-value path.
-- Error cases run before the first print because this toolchain has a known
-- longjmp issue when an arithmetic error follows successful output.
local function attempt(operation)
  local ok = pcall(operation)
  return ok and "ok" or "error"
end

local bad_string = "8"
local nil_value = nil
local bad_global = "5"
local bad_string_result = attempt(function() return bad_string + "x" end)
local nil_result = attempt(function() return nil_value + 1 end)
local global_result = attempt(function() return bad_global + "x" end)
local divide_result = attempt(function() return 5 // 0 end)

local value = 3
print("local-int", value + 4)
value = 2.5
print("local-float", value + 4)
value = "8"
print("coerce", value + 1)
value = setmetatable({}, { __add = function() return 41 end })
print("meta-add", value + 1)

local captured = 1
local function bump(amount)
  captured = captured + amount
  return captured
end
print("upvalue", bump(2), bump(0.5))

global_dynamic = 6
print("global", global_dynamic * 2)
global_dynamic = "5"
print("global-coerce", global_dynamic + 1)

local point = { x = 7, [3] = 11 }
print("field", point.x + 1, point[3] + 1)
local key = string.sub("xy", 1, 1)
print("dynamic-key", point[key] + 1)
local meta = setmetatable({}, {
  __index = function() return 9 end,
  __add = function() return 37 end,
})
print("meta-field", meta.missing + 1)
print("meta-call", meta + 3)
print("mixed", 1 + 2.5, 2 ^ 3, 7 // 2, 7 % 3, -7 % 3)
print("string-left", "4" - 1)

print("bad-string", bad_string_result)
print("nil", nil_result)
print("global-bad", global_result)
print("divide-zero", divide_result)
