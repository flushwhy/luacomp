-- Lua 5.1 subset: typed global cache with generic fallbacks.

-- Error cases first: this toolchain crashes when a pcall arithmetic error
-- follows a successful print.
g = 1
rawset(_G, "g", nil)
local ok, err = pcall(function() return g + 1 end)
print("error", ok, err ~= nil)

counter = 0
local total = 0
for i = 1, 100 do
  total = total + counter
  counter = counter + 2
end
print("accum", total, counter)

rawset(_G, "counter", 7)
print("rawset", counter)

_G.counter = 9
print("Gfield", counter)

mixed = 2
print("int", mixed + 1)
mixed = "3.5"
print("coerce", mixed + 1)
mixed = 4.25
print("float", mixed + 1)

local mt = {
  __index = function(t, k) return 99 end,
  __newindex = function(t, k, v) rawset(t, k, v + 100) end,
}
setmetatable(_G, mt)
print("meta", outside_global, generated_global)
generated_global = 5
print("metaset", generated_global)
setmetatable(_G, nil)

a = 10
b = 20
print("both", a + b, a * b, a - b)
