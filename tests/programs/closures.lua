local function counter()
  local n = 0
  return function() n = n + 1; return n end
end
local a, b = counter(), counter()
print(a(), a(), a(), b())
local fns = {}
for i = 1, 3 do fns[i] = function() return i * 10 end end
print(fns[1](), fns[2](), fns[3]())
local function adder(x) return function(y) return x + y end end
print(adder(5)(6))
local x = 1
local function setx(v) x = v end
setx(42)
print(x)
local function compose(f, g) return function(...) return f(g(...)) end end
local inc = function(v) return v + 1 end
local dbl = function(v) return v * 2 end
print(compose(inc, dbl)(5), compose(dbl, inc)(5))
local function memo(f)
  local cache = {}
  return function(n)
    if cache[n] == nil then cache[n] = f(n) end
    return cache[n]
  end
end
local fib
fib = memo(function(n) if n < 2 then return n end return fib(n - 1) + fib(n - 2) end)
print(fib(50))
local acc = {}
local k = 0
while k < 3 do
  k = k + 1
  local captured = k
  acc[#acc + 1] = function() captured = captured + 1; return captured end
end
print(acc[1](), acc[1](), acc[2](), acc[3]())
