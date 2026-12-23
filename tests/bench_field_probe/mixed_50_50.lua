-- Mixed: 50% hit, 50% miss.
local hit = {x = 4}
local miss = {y = 1}
local s = 0
for i = 1, 40000000 do
  local t = (i % 2 == 0) and hit or miss
  s = s + (t.x or 0)
end
print(string.format("mixed_50_50\t%d", s))
