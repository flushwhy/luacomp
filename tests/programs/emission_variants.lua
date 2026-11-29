-- Function emission stress test: the same source functions are reached through
-- static typed calls, generic value calls, callbacks, captured boxes, nested
-- declarations inside guarded loops, and recursion. Variants must stay
-- distinct, and duplicate definitions must not reach LLVM.

local function add(a, b) return a + b end
local function mul(a, b) return a * b end
local function id(x) return x end

print("direct", add(2, 3), mul(3, 4), id(5))

local saved = add
print("value", saved("6", 2))

local function apply(f, x, y) return f(x, y) end
print("callback", apply(add, 10, 20), apply(mul, 3, 4))

local function accumulator(start)
  local total = start
  local function step(amount)
    total = total + amount
    return total
  end
  return step
end
local step = accumulator(1)
print("closed", step(2), step(0.5))

local function guarded_sum(values)
  local sum = 0
  for i = 1, #values do
    local function tap() return i end
    sum = sum + tap()
  end
  return sum
end
print("loop", guarded_sum({ 1, 2, 3, 4 }))

local function factorial(n)
  if n <= 1 then return 1 end
  return n * factorial(n - 1)
end
print("recursive", factorial(6))

local list = { add, mul, id }
for index = 1, #list do
  local f = list[index]
  if index < 3 then print("stored", f(5, 5)) else print("stored", f(7)) end
end
