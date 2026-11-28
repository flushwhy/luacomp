local t = { x = 1, y = 2 }
local k = string.sub("xy", 1, 1)
print(t[k])

local meta = {
  __index = function(_, key) if key == "missing" then return 42 end end,
  __newindex = function(tbl, _, value) rawset(tbl, "recorded", value) end
}
local u = setmetatable({}, meta)
u[1] = 7
print(u[1], u.missing, u.recorded)

local v = setmetatable({ 10 }, { __index = function() return 99 end })
print(v[1], v[2])
