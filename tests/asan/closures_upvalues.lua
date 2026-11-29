-- Exercise shared boxes, mutable upvalues, and closures retained across GC.
local function counter(start)
  local n = start
  local function inc(step) n = n + step; return n end
  local function get() return n end
  return inc, get
end

local inc1, get1 = counter(10)
local inc2, get2 = counter(100)
print(inc1(3), inc1(4), get1(), inc2(1), get2())

local makers = {}
for i = 1, 30 do
  makers[i] = function()
    local x = i
    return function(step) x = x + step; return x end
  end
end
local total = 0
for i = 1, 30 do
  local f = makers[i]()
  total = total + f(i) + f(1)
end
local dropped = {}
for i = 1, 30 do dropped[i] = makers[i]() end
makers = nil
dropped = nil
collectgarbage("collect")
print(total, get1(), get2())
