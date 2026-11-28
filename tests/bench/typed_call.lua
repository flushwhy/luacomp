-- Typed static call with an unused numeric result.
local function bump(x)
  return x + 1
end

local i = 1
while i <= 500000 do
  bump(i)
  i = i + 1
end
print(i)
