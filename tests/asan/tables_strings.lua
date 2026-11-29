-- Table nodes, array growth, metatables, and string library allocations.
local mt = { __index = function(t, k) return "missing:" .. k end }
local plain = { delta = 4 }
local delta = string.sub("delta", 1, 5)
plain[delta] = 9
local binary = string.char(0, 1)
plain[binary] = 5
collectgarbage("collect")
print(plain.delta, plain[binary])

local t = { alpha = 1, beta = 2, gamma = 3 }
setmetatable(t, mt)
local keys = {}
for k in pairs(t) do keys[#keys + 1] = k end
table.sort(keys)
print(table.concat(keys, ","))
print(t.alpha, t.z)

for i = 1, 500 do t[i] = i * 2 end
local parts = {}
for i = 500, 1, -5 do parts[#parts + 1] = string.format("%d", t[i]) end
local joined = table.concat(parts, "|")
print(#joined, string.sub(joined, 1, 7))
print(string.upper("asan"), string.rep("xy", 3))
collectgarbage("collect")
print(collectgarbage("count") < 200000)
