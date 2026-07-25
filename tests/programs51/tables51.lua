local t = {10, 20, 30, n = 3}
t[#t + 1] = 40
print(#t, t.n, t[4])
local sum = 0
for _, v in ipairs(t) do sum = sum + v end
print(sum)
for k, v in pairs({a = 1}) do print(k, v) end
print(string.format("%5.2f %s %d", 3.14159, "x", 42), ("a b"):find(" "))
print(select("#", ("x y z"):gsub(" ", "_")), (("x y z"):gsub(" ", "_")))
local ok, e = pcall(error, "x", 0)
print(ok, e, math.floor(-0.5), math.ceil(-0.5))
