-- Static mixed-argument call with a trailing typed scalar call.
local function double(x) return x * 2 end
local function choose(flag, a, b)
  if flag then return a + b end
  return 0
end

local sum = 0
for i = 1, 100000 do
  local flag = i ~= 0
  sum = sum + choose(flag, i, double(i))
end
print(sum)
