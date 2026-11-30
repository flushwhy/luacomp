-- Static calls with mixed Value arguments use the fixed-arity entry.
local function choose(a, b)
  if a then return a end
  return b
end

local sum = 0
for i = 1, 100000 do
  local a = i
  local b = "x"
  if i % 3 == 0 then
    a = nil
    b = 0
  end
  sum = sum + choose(a, b)
end
print(sum)
