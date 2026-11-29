-- Benchmark guarded numeric comparisons inside sort predicates.

local array = {}
for index = 1, 96 do
  array[index] = (index * 37) % 101
end

local rows = {}
for index = 1, 96 do
  rows[index] = { score = (index * 29) % 97, label = index }
end

local checksum = 0
for pass = 1, 1200 do
  table.sort(array, function(left, right) return left < right end)
  table.sort(rows, function(left, right) return left.score < right.score end)
  checksum = checksum + array[96] + rows[96].score
end

print(string.format("%.0f", checksum))
