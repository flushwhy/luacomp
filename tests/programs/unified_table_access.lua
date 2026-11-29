-- Unified table access: constant string fields use the guarded inline probe,
-- while equal-content keys, metatables, and rehashes fall back to lr_index /
-- lr_setindex. Every path must keep ordinary Lua semantics.

local point = { x = 2, y = 3 }
print("read", point.x, point.y)
point.x = point.x + 4
point.y = point.y * 2
print("write", point.x, point.y)

-- Equal content but a different string object: pointer identity misses the
-- inline probe, so the canonical content-comparing fallback must find it.
local key = string.sub("xy", 1, 1)
local byname = { x = 11 }
print("dynamic read", byname[key])
byname[key] = 12
print("dynamic write", byname.x)

-- A rehash moves nodes; an old key still resolves through the fallback.
local grow = {}
for i = 1, 64 do grow["k" .. i] = i end
print("rehash", grow.k7, grow.k64)

-- __index as a table, and an existing raw key that beats __newindex.
local meta = {
  __index = { missing = 42, present = 7 },
  __newindex = function(t, k, v) rawset(t, "redirected", v) end,
}
local t = setmetatable({ present = 1 }, meta)
print("meta read", t.missing, t.present)
t.present = 9
t.absent = 5
print("meta write", t.present, t.absent, t.redirected)

-- Accumulator string-key path.
local values = { a = 3, b = 4.5 }
local sum = 1
sum = sum + values.a
sum = sum + values.b
local dynkey = string.sub("ab", 2, 2)
sum = sum + values[dynkey]
print("accum", sum)

-- Comparator side entry with string fields.
local rows = {
  { score = 3, label = "three" },
  { score = 1, label = "one" },
  { score = 2, label = "two" },
}
table.sort(rows, function(left, right) return left.score < right.score end)
for _, row in ipairs(rows) do print("sort", row.label) end
