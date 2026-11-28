-- Isolates the hot `sum = sum + values[j]` pattern.
local values = {}
local i = 1
while i <= 2048 do
  values[i] = i
  i = i + 1
end

local sum = 0
for pass = 1, 512 do
  for j = 1, #values do
    sum = sum + values[j]
  end
end
print(sum)
