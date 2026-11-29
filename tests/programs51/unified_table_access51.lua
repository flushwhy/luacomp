-- Lua 5.1 subset: unified table access with canonical fallbacks.

local point = { x = 2, y = 3 }
print("read", point.x, point.y)
point.x = point.x + 4
point.y = point.y * 2
print("write", point.x, point.y)

local key = string.sub("xy", 1, 1)
local byname = { x = 11 }
print("dynamic read", byname[key])
byname[key] = 12
print("dynamic write", byname.x)

local grow = {}
for i = 1, 64 do grow["k" .. i] = i end
print("rehash", grow.k7, grow.k64)

local meta = {
  __index = { missing = 42, present = 7 },
  __newindex = function(t, k, v) rawset(t, "redirected", v) end,
}
local t = setmetatable({ present = 1 }, meta)
print("meta read", t.missing, t.present)
t.present = 9
t.absent = 5
print("meta write", t.present, t.absent, t.redirected)

local values = { a = 3, b = 4.5 }
local sum = 1
sum = sum + values.a
sum = sum + values.b
local dynkey = string.sub("ab", 2, 2)
sum = sum + values[dynkey]
print("accum", sum)

local rows = {
  { score = 3, label = "three" },
  { score = 1, label = "one" },
  { score = 2, label = "two" },
}
table.sort(rows, function(left, right) return left.score < right.score end)
for _, row in ipairs(rows) do print("sort", row.label) end
