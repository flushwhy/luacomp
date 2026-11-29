-- Isolates boxed arithmetic through dynamic locals, upvalues, globals, and fields.
local values = {}
for i = 1, 1024 do
  values[i] = i
end

local total = 0
local function touch(amount)
  total = total + amount
  return total
end

global_total = 0
local point = { x = 1 }
local key = "x"

for pass = 1, 192 do
  for i = 1, #values do
    local dynamic = values[i]
    local scratch = dynamic + i
    scratch = scratch * 2 - 1
    total = scratch + 1
    touch(1)
    global_total = global_total + dynamic
    point[key] = point[key] + 1
    total = total + point.x
  end
end
print(total, global_total, point.x)
