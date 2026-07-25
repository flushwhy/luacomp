print(1 / 2, 10 / 2, 2 ^ 53, 7 % 3, #"abc", math.floor(3.5), unpack({1, 2, 3}))
for i = 1, 3 do io.write(i, " ") end
print()
local t = {}
for i = 1, 5 do t[i] = i * i end
print(#t, table.getn(t), select("#", unpack(t)))
print(tostring(1e15), 3 == 3.0, math.pow(2, 3), string.format("%d", 3.5))
print(type(nil), 0.1 + 0.2, 100000000000000, 2 ^ 31, -7 % 3)
for i, v in ipairs({"a", "b"}) do print(i, v) end
local function counter() local n = 0 return function() n = n + 1 return n end end
local c = counter()
c() print(c(), _VERSION)
print(("x"):rep(3), ("abc"):upper(), math.max(1, 2.5), 10 / 4)
print(tonumber("10"), tonumber("0x1F"))
