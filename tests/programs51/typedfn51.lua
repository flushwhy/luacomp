local function fib(n) if n < 2 then return n end return fib(n - 1) + fib(n - 2) end
local function gcd(a, b) while b ~= 0 do a, b = b, a % b end return a end
local function sq(x) return x * x end
local function dist(x1, y1, x2, y2) return math.sqrt(sq(x2 - x1) + sq(y2 - y1)) end
print(fib(20), gcd(48, 18), sq(3), sq(1.5), dist(0, 0, 3, 4))
local s = 0
for i = 1, 10 do s = s + sq(i) end
print(s, 7 % 3, fib(10) / 2)
