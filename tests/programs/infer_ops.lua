-- and/or and bitwise results are provably numeric, so these locals unbox.
local function max(a, b) return a > b and a or b end
local m = max(3, 7)
print(m, m + 1)

local n = 5 & 3
print(n, n + 1)

local x = ~0
print(x)

local y = 1 | 2
print(y + 1)

local z = 8 >> 1
print(z, z + 1)

local w = 1 << 4
print(w, w + 1)

local u = 6 ~ 3
print(u, u + 1)

-- and/or with a non-numeric operand must stay generic, not unboxed
local v = false and 1 or "str"
print(type(v), v)
