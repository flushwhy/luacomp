-- Deterministic allocation churn: tables, strings, and periodic full collections.
local kept = {}
for round = 1, 40 do
  local row = {}
  for i = 1, 120 do
    row[i] = { id = round * 1000 + i, name = string.format("r%d-i%d", round, i) }
  end
  kept[round % 4] = row
  local scratch = {}
  for i = 1, 200 do scratch[i] = string.rep("x", i % 17 + 1) end
  if round % 8 == 0 then collectgarbage("collect") end
end
local sum = 0
for k = 0, 3 do
  local row = kept[k]
  if row then sum = sum + #row + #row[1].name end
end
print(sum)
print(collectgarbage("count") < 200000)
