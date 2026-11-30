-- A trailing static call with a proven single scalar result is placed directly
-- in the outer call's argument array. Varargs and unknown result counts still
-- use the canonical multi-value path.
local function twice(x) return x * 2 end
local function sink(a, b, c)
  print("sink", a, b, c)
end
local function outer(a, b)
  print("outer", a, b)
end

sink("static", 7, twice(3))
outer("direct", twice(4))

local dyn = sink
dyn("dynamic", 8, twice(5))

local t = { sink = sink }
t.sink("field", 9, twice(6))

local escaped = twice
print("escaped", escaped(7))

local function va(a, ...)
  print("varargs", a, select("#", ...), ...)
end
va("va", 1, 2, 3)
va("va2", twice(8), 9)

local function multi() return 1, 2, 3 end
sink("multi", 10, multi())

-- Wrong-arity numeric calls must not use the typed side entry's scalar ABI.
local function two(a, b) return a + b end
print("two", two(1, 2))
print("two_extra", two(1, 2, 3))
local ok, err = pcall(function() return two(4) end)
print("two_short", ok, type(err))
