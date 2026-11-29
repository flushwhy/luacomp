-- Isolates arithmetic through a captured numeric local on every iteration.
local total = 0
local function add_range()
  for i = 1, 1024 do total = total + i end
end
for pass = 1, 192 do add_range() end
print(total)
