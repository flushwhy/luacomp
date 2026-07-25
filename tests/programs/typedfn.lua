local function fib(n) if n < 2 then return n end return fib(n - 1) + fib(n - 2) end
local function gcd(a, b) while b ~= 0 do a, b = b, a % b end return a end
local function collatz(n)
  local steps = 0
  while n ~= 1 do
    if n % 2 == 0 then n = n // 2 else n = 3 * n + 1 end
    steps = steps + 1
  end
  return steps
end
local function sq(x) return x * x end
local function dist(x1, y1, x2, y2) return (sq(x2 - x1) + sq(y2 - y1)) ^ 0.5 end
local function isEven(n) if n == 0 then return 1 end return 0 end
local function fact(n) if n <= 1 then return 1 end return n * fact(n - 1) end
local function first(limit)
  for i = 1, 100 do
    if i * i > limit then return i end
  end
  return -1
end
local function lerp(a, b, t) return a + (b - a) * t end
local function twice(f, v) return f(f(v)) end
local function mixed(x) return x + 1 end
print(fib(20), gcd(48, 18), collatz(27), dist(0, 0, 3, 4), fact(10), first(50), lerp(0, 10, 0.25))
print(twice(sq, 3), mixed(1), mixed(2.5))
local total = 0
for i = 1, 10 do total = total + gcd(i * 6, 12) end
print(total)
sq(4)
print(sq(1.5), sq(3) + sq(4), -sq(2))
local function cnt(n) if n == 0 then return 0 end return 1 + cnt(n - 1) end
print(cnt(1000))
local function maxof(a, b) if a > b then return a else return b end end
print(maxof(3, 9), maxof(2.5, 1.5))
local function noret(x) local y = x * 2 end
print(noret(3))
local function early(x)
  if x > 10 then return 1 end
  if x > 5 then return 2 end
  return 3
end
print(early(20), early(7), early(1))
print(pcall(function() local function dz(a, b) return a // b end return dz(1, 0) end))
local function pw(a, b) return a ^ b end
print(pw(2, 10), pw(2, 0.5))
print(select("#", sq(2)), (sq(5)))
local t = { sq(2), sq(3) }
print(#t, t[1], t[2])
local function idiv(a, b) return a // b, a % b end
print(idiv(7, 2))
