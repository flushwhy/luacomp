-- Polymorphic: alternate between two shapes on the same read site.
local a = {x = 1, p = 10}
local b = {x = 2, q = 20}
local s = 0
for i = 1, 35000000 do
  local t = (i % 2 == 0) and a or b
  s = s + t.x
end
print(string.format("poly2_alternating\t%d", s))
