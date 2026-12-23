-- Mixed: 20% hit, 80% miss.
local hit = {x = 5}
local miss = {y = 1}
local s = 0
for i = 1, 8000000 do
  local t = (i % 5 == 0) and hit or miss
  s = s + (t.x or 0)
end
print(string.format("mixed_20hit_80miss\t%d", s))
