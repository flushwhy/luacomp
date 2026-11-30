-- Fused plain-field read-modify-write with canonical fallbacks.
local t = { n = 1 }
t.n = t.n + 3
t.n = 2 * t.n
t.n = 10 - t.n
print(t.n)

local c = { n = 3 }
c.n = c.n + "2"
print(c.n)

local s = { value = "4" }
s.value = s.value + 1
print(s.value)

local bad = { value = "x" }
local ok_bad = pcall(function() bad.value = bad.value + 1 end)
print(ok_bad)

local ok = pcall(function()
  local m = {}
  m.missing = m.missing + 1
end)
print(ok)

local meta = {}
local seen = {}
setmetatable(meta, {
  __index = function(tbl, key) seen[#seen + 1] = "get:" .. key; return 10 end,
  __newindex = function(tbl, key, value)
    seen[#seen + 1] = "set:" .. key .. ":" .. value
    rawset(tbl, key, value)
  end
})
meta.n = meta.n + 5
print(meta.n, table.concat(seen, ","))
