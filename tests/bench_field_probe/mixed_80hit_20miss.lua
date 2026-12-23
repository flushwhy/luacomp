-- Mixed: ~80% hit, 20% miss (key absent) on same site.
local hit = {x = 3}
local miss = {y = 1}
local s = 0
for i = 1, 40000000 do
  local t = (i % 5 == 0) and miss or hit
  s = s + (t.x or 0)
end
print(string.format("mixed_80hit_20miss\t%d", s))
