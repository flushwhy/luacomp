local values = { 1, 2, 3 }
setmetatable(values, { __len = function() return 5 end })
local sum = 0
for i = 1, #values do
  sum = sum + i
end
print(sum)
