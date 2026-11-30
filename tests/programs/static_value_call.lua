-- Fixed-arity static calls carry mixed Value arguments directly; canonical
-- paths still cover multi-return arguments, varargs, and field calls.
local captured = 5
local function choose(a, b)
  if a then return a end
  return b
end

local function with_up(a, b)
  return a + captured + #b
end

print(choose(1, "x"))
print(choose(nil, "x"))
print(with_up(1, "abcd"))

local function pair() return 7, 8 end
print(choose(pair()))

local function va(a, ...)
  return a, select("#", ...)
end
local x, n = va(1, "x", 2, 3)
print(x, n)

local t = { choose = choose }
print(t.choose(3, "y"))
