local counter = 0
local function bump(by)
  counter = counter + (by or 1)
  return counter
end
function greet(name) return "hello " .. name end
local sq = function(x) return x * x end
local function apply(f, v) return f(v) end
print(greet("lua"), bump(), bump(5), counter)
print(apply(sq, 7), apply(greet, "native"))
local a, b = 1, 2
a, b = b, a
print(a, b)
local function isEven(n)
  if n == 0 then return true end
  return not isEven(n - 1)
end
print(isEven(10), isEven(7))
print(type(1), type("x"), type(nil), type(print), tostring(12) .. "!")
local function noret() end
print(noret() == nil)
