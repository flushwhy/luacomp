local weights = { 2, 1 }
for index = 1, #weights do
  weights[index] = setmetatable({ value = weights[index] }, {
    __lt = function(left, right) return left.value < right.value end,
  })
end
table.sort(weights)
for _, item in ipairs(weights) do print(item.value) end
