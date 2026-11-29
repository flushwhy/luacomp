-- Lua 5.1 counterpart: static local functions declared inside a #table loop
-- are queued by both the fast and slow loop bodies, but must be emitted once.

local weights = { 2, 1 }
for index = 1, #weights do
  local function wrap(value)
    return setmetatable({ value = value }, {
      __lt = function(left, right) return left.value < right.value end,
    })
  end
  weights[index] = wrap(weights[index])
end
table.sort(weights, function(left, right) return left.value < right.value end)
for _, item in ipairs(weights) do print(item.value) end
