-- Monomorphic string-field read: same shape, same key, always hits inline probe.
local t = {x = 1}
local s = 0
for i = 1, 120000000 do
  s = s + t.x
  if i % 10000000 == 0 then t.x = t.x + 1 end
end
print(string.format("mono_read_hot\t%d\t%d", s, t.x))
