-- Metatable __index function fallback (inline probe misses, fallback path).
local mt = { __index = function(_, k)
  if k == "x" then return 7 end
  return nil
end }
local t = setmetatable({}, mt)
local s = 0
for i = 1, 5000000 do
  s = s + t.x
end
print(string.format("meta_index_function\t%d", s))
