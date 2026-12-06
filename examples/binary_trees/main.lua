local function bottomUp(depth)
  if depth == 0 then return {} end
  depth = depth - 1
  return { bottomUp(depth), bottomUp(depth) }
end

local function check(tree)
  if tree[1] then return 1 + check(tree[1]) + check(tree[2]) end
  return 1
end

local maxDepth, minDepth = 14, 4
print(string.format("stretch tree of depth %d\t check: %d", maxDepth + 1, check(bottomUp(maxDepth + 1))))
local long = bottomUp(maxDepth)
for depth = minDepth, maxDepth, 2 do
  local iterations = math.floor(2 ^ (maxDepth - depth + minDepth))
  local total = 0
  for _ = 1, iterations do total = total + check(bottomUp(depth)) end
  print(string.format("%d\t trees of depth %d\t check: %d", iterations, depth, total))
end
print(string.format("long lived tree of depth %d\t check: %d", maxDepth, check(long)))
