local a = 9223372036854775807
a = a + 1
print(a, a - 1, -a)
local b = 7
print(b // 2, -b // 2, b % 3, -b % 3, b % -3, b // -2)
local c = 7.5
print(c // 2, -c % 2, c / 2, b / 2, b ^ 2, 2 ^ 0.5)
local x, y = 3, 4.5
print(x + y, x * y, x - y, y // x, y % x, x / y)
local n = 0
for i = 1, 10 do n = n + i * i end
print(n)
for i = 10, 1, -3 do io.write(i, " ") end print()
for i = 1, 3 do local j = i * 2.5; io.write(j, " ") end print()
for i = 1.0, 2.0, 0.25 do io.write(i, " ") end print()
for i = 5, 1 do print("never") end
for i = 1, 3.9 do io.write(i, " ") end print()
for i = 3, 0.1, -1 do io.write(i, " ") end print()
local lim = 5
for i = 1, lim do io.write(i, ",") end print()
local step = 2
for i = 1, 9, step do io.write(i, ",") end print()
for i = math.maxinteger - 2, math.maxinteger do io.write(i, " ") end print()
for i = 1, 3 do i = i * 10; io.write(i, " ") end print()
local fns = {}
for i = 1, 3 do fns[i] = function() return i end end
print(fns[1](), fns[2](), fns[3]())
local k = 0
while k < 5 do k = k + 2 end
print(k, k == 6, k ~= 6, k >= 6, k < 6)
local f = 0.1
local cnt = 0
while f < 1 do f = f + 0.1; cnt = cnt + 1 end
print(cnt, f)
local nan = 0 / 0
print(nan == nan, nan ~= nan, nan < 1, 1 < 2, 2.5 >= 2.5)
local m = 5
local z = m
z = z + 1
m = m * 2
print(m, z, 1 == 1.0, 2^53 == 2^53 + 1)
print((pcall(function() local q = 0; return 5 // q end)))
print((pcall(function() local q = 0; return 5 % q end)))
print(5.0 // 0, -5.0 // 0, 5 % 0.0)
local mixed = 1
mixed = mixed + 0.5
print(mixed, math.type(mixed))
local big = 0
for i = 1, 100000 do big = big + (i % 7) * 3 - (i // 3) end
print(big)
local acc = 0.0
for i = 1, 1000 do acc = acc + 1 / i end
print(acc)
local t = {}
for i = 1, 5 do t[i] = i * i end
local s = 0
for i = 1, #t do s = s + t[i] end
print(s)
print(-(-3), - -3.5, 3 - -2, 2 ^ -1, 10 // 3 * 3 + 10 % 3)
