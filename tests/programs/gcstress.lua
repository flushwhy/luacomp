local live = {}
for round = 1, 200 do
  local t = {}
  for i = 1, 2000 do t[i] = {i, tostring(i) .. "x", {i}} end
  live[round % 5] = t
end
local count = 0
for k, t in pairs(live) do count = count + #t end
print(count)
local s = ""
for i = 1, 3000 do s = s .. "ab" end
print(#s)
local parts = {}
for i = 1, 20000 do parts[#parts + 1] = "n" .. i end
print(#table.concat(parts))
print(collectgarbage("count") < 200000)
