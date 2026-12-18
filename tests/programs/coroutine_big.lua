-- Large multi-value transfers across coroutine boundaries.
local function roundtrip(n)
  local t = {}
  for i = 1, n do t[i] = i end
  local co = coroutine.create(function(...)
    local count = select("#", ...)
    coroutine.yield(count, (...), select(count, ...))
  end)
  local ok, cnt, first, last = coroutine.resume(co, table.unpack(t))
  print(ok, cnt, first, last)
end

local function yield_many(n)
  local co = coroutine.create(function()
    local t = {}
    for i = 1, n do t[i] = i * 2 end
    coroutine.yield(table.unpack(t))
  end)
  local results = { coroutine.resume(co) }
  print(#results - 1, results[2], results[#results])
end

roundtrip(5000)
yield_many(5000)
roundtrip(100000)
yield_many(100000)
