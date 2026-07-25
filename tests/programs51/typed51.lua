local n = 0
for i = 1, 10 do n = n + i * i end
print(n)
for i = 10, 1, -3 do io.write(i, " ") end print()
for i = 1, 2, 0.25 do io.write(i, " ") end print()
local x = 7
print(x % 3, -x % 3, x / 2, x ^ 2, x * 1.5)
local f, c = 0.1, 0
while f < 1 do f = f + 0.1; c = c + 1 end
print(c, f, 1 == 1.0, 2^53)
local t = {}
for i = 1, 5 do t[i] = i end
local s = 0
for i = 1, #t do s = s + t[i] end
print(s)
