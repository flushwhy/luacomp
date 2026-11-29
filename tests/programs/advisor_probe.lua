-- Mixed string-key accesses that must stay correct whether the compiler keeps
-- the inline probe or routes every read through lr_index.
local baked = { value = 7, alpha = 1, beta = 2, gamma = 3 }
local runtime = {}
runtime.value = 11
local dynamic = { value = 13 }
local key = string.sub("value", 1, 5)

print(baked.value)
print(runtime.value)
dynamic[key] = dynamic[key] + 1
print(dynamic[key])

local meta = { value = 99 }
local withmeta = setmetatable({}, { __index = meta })
print(withmeta.value)

baked.value = baked.value + 1
print(baked.value)
