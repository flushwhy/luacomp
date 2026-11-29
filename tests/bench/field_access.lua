-- String constant fields use the shared guarded probe; dynamic string keys
-- exercise the lr_index / lr_setindex fallback with content comparison.
local point = { x = 0, y = 2, z = 3 }
local total = 0
for pass = 1, 256 do
  for i = 1, 1024 do
    total = total + point.x + point.y + point.z
    point.x = point.x + 1
    point.y = point.y - 1
  end
end

local dynamic = { value = 0 }
local key = string.sub("value", 1, 5)
for i = 1, 65536 do
  dynamic[key] = dynamic[key] + 1
  total = total + dynamic[key]
end
print(total)
