-- Monomorphic string-field write: same shape, same key.
local t = {x = 0}
for i = 1, 140000000 do
  t.x = i
end
print(string.format("mono_write_hot\t%d", t.x))
