local t = {10, 20, 30, name = "box", [100] = "far"}
print(#t, t.name, t[100], t[4])
t[#t + 1] = 40
t.name = nil
print(#t, t.name)
for i, v in ipairs(t) do io.write(i, "=", v, " ") end
print()
local keys = {}
for k in pairs({a = 1, b = 2, c = 3}) do keys[#keys + 1] = k end
table.sort(keys)
print(table.concat(keys, ","))
local grid = {}
for y = 1, 3 do
  grid[y] = {}
  for x = 1, 3 do grid[y][x] = x * y end
end
print(grid[2][3], grid[3][3], #grid)
table.insert(t, 1, 5)
table.insert(t, 99)
print(table.concat(t, " "), table.remove(t), table.remove(t, 1), #t)
local s = {5, 2, 8, 1, 9, 3}
table.sort(s)
print(table.concat(s, " "))
table.sort(s, function(a, b) return a > b end)
print(table.concat(s, " "))
local words = {"pear", "apple", "fig"}
table.sort(words)
print(table.concat(words, ","), select("#", table.unpack({1, 2, 3})))
local big = {}
for i = 1, 1000 do big[i] = i * 2 end
local sum = 0
for _, v in ipairs(big) do sum = sum + v end
print(sum, #big)
local holes = {}
holes[3] = "c"; holes[1] = "a"; holes[2] = "b"
print(#holes, holes[1], holes[2], holes[3])
print(next({}), type(next), rawlen({1, 2}), rawequal(t, t))
