-- Metatable __index table fallback.
local proto = {x = 9, y = 3}
local t = setmetatable({y = 5}, {__index = proto})
local s = 0
for i = 1, 6000000 do
  s = s + t.x + t.y  -- x misses on t, found in proto; y hits on t
end
print(string.format("meta_index_table\t%d", s))
