-- Changing shape: key missing, then present after mutation; probe misses often.
local s = 0
for i = 1, 2000000 do
  local t = {a = i}
  s = s + (t.x or 0)  -- miss: x not present
  t.x = i
  s = s + t.x          -- hit
  t.x = nil
  s = s + (t.x or 0)  -- miss again
end
print(string.format("mega_miss_changing_shape\t%d", s))
