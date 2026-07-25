local function mr() return 1, 2, 3 end
local a, b, c, d = mr()
print(a, b, c, d)
print(mr())
print((mr()))
print(mr(), 10)
print(10, mr())
local t = {mr(), mr()}
print(#t)
local function va(...)
  local n = select("#", ...)
  return n, ...
end
print(va())
print(va(nil, nil))
print(va(1, 2, 3))
local function sum(...)
  local s = 0
  for _, v in ipairs({...}) do s = s + v end
  return s
end
print(sum(1, 2, 3, 4), sum())
print(select(2, "a", "b", "c"))
print(select(-1, "a", "b", "c"))
local function swap(x, y) return y, x end
local p, q = swap(1, 2)
print(p, q)
print(pcall(function() return 1, 2 end))
print(table.unpack({1, 2, 3}, 2))
local packed = table.pack(mr())
print(packed.n, packed[3])
