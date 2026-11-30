-- Guarded #table fast path with canonical fallbacks. Plain Lua only.
local calls = 0
local function tracked(t)
  calls = calls + 1
  return t
end

local plain = { 10, 20, 30 }
print(#plain)

local s = "hello"
print(#s)

local meta = { 1, 2 }
setmetatable(meta, { __len = function() return 9 end })
print(#meta)

local late = { 1, 2, 3 }
local before = #late
setmetatable(late, { __len = function() return 7 end })
print(before, #late)

local size = #tracked(plain)
print(size, calls)

local ok = pcall(function() return #42 end)
print(ok)
local ok_nil = pcall(function() return #nil end)
print(ok_nil)
