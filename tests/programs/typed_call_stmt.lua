calls = 0
local function note(x)
  calls = calls + x
  return x + 1
end
for i = 1, 5 do note(i) end
print(calls)
