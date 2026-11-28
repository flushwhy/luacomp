-- Integer array and string field access in hot loops.
local values = {}
local i = 1
while i <= 16000 do
  values[i] = i
  i = i + 1
end

local point = { x = 1, y = 2, z = 3 }
local checksum = 0
for pass = 1, 20 do
  for j = 1, 16000 do
    checksum = checksum + values[j]
  end
  point.x = point.x + 1
  point.y = point.y + 2
  point.z = point.z + 3
  checksum = checksum + point.x + point.y + point.z
end
print(checksum)
