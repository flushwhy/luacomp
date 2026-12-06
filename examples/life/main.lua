local W, H = 96, 64
local seed = 12345
local function rnd()
  seed = (seed * 16807) % 2147483647
  return seed
end

local function newGrid() local g = {} for y = 1, H do g[y] = {} for x = 1, W do g[y][x] = 0 end end return g end

local grid = newGrid()
for y = 1, H do for x = 1, W do grid[y][x] = rnd() % 4 == 0 and 1 or 0 end end

local function step(src, dst)
  for y = 1, H do
    local up, down = src[(y - 2) % H + 1], src[y % H + 1]
    local row = src[y]
    for x = 1, W do
      local l, r = (x - 2) % W + 1, x % W + 1
      local n = up[l] + up[x] + up[r] + row[l] + row[r] + down[l] + down[x] + down[r]
      dst[y][x] = (n == 3 or (n == 2 and row[x] == 1)) and 1 or 0
    end
  end
end

local function population(g)
  local c = 0
  for y = 1, H do for x = 1, W do c = c + g[y][x] end end
  return c
end

local other = newGrid()
for gen = 1, 300 do
  step(grid, other)
  grid, other = other, grid
  if gen % 50 == 0 then print(gen, population(grid)) end
end
local hash = 0
for y = 1, H do for x = 1, W do hash = (hash * 31 + grid[y][x] + y + x) % 1000003 end end
print("hash", hash)
