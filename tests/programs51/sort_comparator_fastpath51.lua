-- Guarded numeric comparisons in sort predicates and returned booleans.
-- Every case must keep Lua's fallback behavior for strings, metatables,
-- mixed number kinds, and unusual comparator results.

local function dump(values)
  local parts = {}
  for index = 1, #values do
    parts[index] = tostring(values[index])
  end
  print(table.concat(parts, ","))
end

local numbers = { 5, 1, 4, 2, 3 }
table.sort(numbers, function(left, right) return left < right end)
dump(numbers)
table.sort(numbers, function(left, right) return left > right end)
dump(numbers)
table.sort(numbers, function(left, right) return left <= right end)
dump(numbers)
table.sort(numbers, function(left, right) return left >= right end)
dump(numbers)

local rows = {
  { score = 3, label = "three" },
  { score = 1.5, label = "one-half" },
  { score = 2, label = "two" },
  { score = 1, label = "one" },
}
table.sort(rows, function(left, right) return left.score < right.score end)
for _, row in ipairs(rows) do print(row.label) end

-- Equal scores exercise the <= path; <= is not a strict order, so ties swap.
local tied = {
  { score = 2, order = "first" },
  { score = 1, order = "second" },
  { score = 2, order = "third" },
}
table.sort(tied, function(left, right) return left.score <= right.score end)
for _, row in ipairs(tied) do print(row.order) end

-- String fields must stay lexicographic and use the generic comparison.
local labels = { { value = "10" }, { value = "2" }, { value = "1" } }
table.sort(labels, function(left, right) return left.value < right.value end)
for _, row in ipairs(labels) do print(row.value) end

-- __index on each row forces the guarded field lookup to fall back.
local hidden = {}
for index = 1, 3 do
  hidden[index] = setmetatable({}, { __index = { score = 4 - index } })
end
table.sort(hidden, function(left, right) return left.score > right.score end)
for _, row in ipairs(hidden) do print(row.score) end

-- nil, false, extra returns, and truthy non-booleans use the normal rules.
-- Comparators stay strict so the final order is portable across sort engines.
local flat = { "gamma", "alpha", "beta" }
table.sort(flat, function() return nil end)
dump(flat)
table.sort(flat, function() return false, true end)
dump(flat)
table.sort(flat, function(left, right) return left < right, false end)
dump(flat)
table.sort(flat, function(left, right) return left < right and "yes" or nil end)
dump(flat)

-- Default sort still honors __lt on elements.
local function less_by_value(left, right)
  return left.value < right.value
end
local weights = { 2, 1 }
for index = 1, #weights do
  weights[index] = setmetatable({ value = weights[index] }, { __lt = less_by_value })
end
table.sort(weights)
for _, item in ipairs(weights) do print(item.value) end
