local values = { 1, 2, 2.5, "4" }
local sum = 0
for i = 1, #values do
  sum = sum + values[i]
end
print(sum)

local point = { x = 3 }
local s = 1
s = s + point.x
s = point.x + s
print(s)

local meta = setmetatable({ 5 }, {
  __index = function(_, k) if k == 2 then return 6 end end
})
s = 0
for i = 1, 2 do
  s = meta[i] + s
end
print(s)

local addable = setmetatable({}, { __add = function(_, _) return 40 end })
local holder = { addable }
s = 0
s = s + holder[1]
print(s)

local dynamic = { ["x"] = 8 }
local k = string.sub("xy", 1, 1)
s = 0
s = s + dynamic[k]
print(s)

local pair = { 1, 2 }
s = 0
s = s - pair[1]
s = s * pair[2]
print(s)

local calls = 0
local function value()
  calls = calls + 1
  return 10
end
s = 0
s = value() + pair[1]
print(s, calls)
