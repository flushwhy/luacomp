-- Numeric globals use the cached payload on the guarded arithmetic fast path;
-- assignment keeps the live node value current.
counter = 0
local total = 0
for pass = 1, 192 do
  for i = 1, 1024 do
    total = total + counter
    counter = counter + 1
  end
end
print(total, counter)
