-- Measures numeric loop setup with a #table limit.
local values = {}
local i = 1
while i <= 10000 do
  values[i] = true
  i = i + 1
end

local last = 0
for pass = 1, 2000 do
  for j = 1, #values do
    last = j
  end
end
print(last)
