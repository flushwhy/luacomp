-- Struct-like table: several fixed string fields read/written (hit-heavy).
local p = {x = 0, y = 0, vx = 1, vy = 2, hp = 100}
local sum = 0
for i = 1, 8000000 do
  p.x = p.x + p.vx
  p.y = p.y + p.vy
  if p.x > 1000 then p.x = 0 end
  if p.y > 1000 then p.y = 0 end
  sum = sum + p.x + p.y + p.hp
end
print(string.format("mono_struct_readwrite\t%d\t%d\t%d\t%d", p.x, p.y, p.hp, sum))
