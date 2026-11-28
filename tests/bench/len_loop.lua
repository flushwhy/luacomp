-- Numeric loop whose limit is #table.
local values = {}
local i = 1
while i <= 6000 do
  values[i] = i
  i = i + 1
end

local sum = 0
for pass = 1, 24 do
  for j = 1, #values do
    sum = sum + values[j]
  end
end
print(sum)
