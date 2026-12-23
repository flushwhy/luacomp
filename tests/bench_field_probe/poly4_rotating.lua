-- Polymorphic: rotate 4 shapes.
local a = {x = 1}
local b = {x = 2, y = 1}
local c = {x = 3, z = 1}
local d = {x = 4, w = 1}
local s = 0
for i = 1, 50000000 do
  local m = i % 4
  local t
  if m == 0 then t = a
  elseif m == 1 then t = b
  elseif m == 2 then t = c
  else t = d end
  s = s + t.x
end
print(string.format("poly4_rotating\t%d", s))
