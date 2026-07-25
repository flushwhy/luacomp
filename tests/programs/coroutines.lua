local co = coroutine.create(function(a, b)
  print("start", a, b)
  local c = coroutine.yield(a + b)
  print("got", c)
  local d, e = coroutine.yield(c * 2)
  print("got2", d, e)
  return "done", 99
end)
print(coroutine.status(co))
print(coroutine.resume(co, 1, 2))
print(coroutine.status(co))
print(coroutine.resume(co, 10))
print(coroutine.resume(co, "x", "y"))
print(coroutine.status(co))
print(coroutine.resume(co))

local function range(n)
  return coroutine.wrap(function() for i = 1, n do coroutine.yield(i) end end)
end
local sum = 0
for v in range(10) do sum = sum + v end
print(sum)

local function permgen(a, n)
  n = n or #a
  if n <= 1 then coroutine.yield(a)
  else
    for i = 1, n do
      a[n], a[i] = a[i], a[n]
      permgen(a, n - 1)
      a[n], a[i] = a[i], a[n]
    end
  end
end
local count = 0
for p in coroutine.wrap(function() permgen({1, 2, 3, 4}) end) do count = count + 1 end
print(count)

local producer = coroutine.create(function()
  for i = 1, 3 do coroutine.yield("item" .. i) end
  return "end"
end)
while true do
  local ok, v = coroutine.resume(producer)
  print(ok, v, coroutine.status(producer))
  if coroutine.status(producer) == "dead" then break end
end

local bad = coroutine.create(function() error("oops", 0) end)
print(coroutine.resume(bad))
print(coroutine.status(bad))
local bad2 = coroutine.create(function() error({code = 5}) end)
local ok, e = coroutine.resume(bad2)
print(ok, type(e), e.code)

local inner
local outer = coroutine.create(function()
  inner = coroutine.create(function()
    print("inner sees outer:", coroutine.status(outer))
    coroutine.yield(1)
  end)
  coroutine.resume(inner)
  print("outer sees inner:", coroutine.status(inner))
  coroutine.yield(2)
end)
print(coroutine.resume(outer))
print(coroutine.isyieldable(), select("#", coroutine.running()))

local safe = coroutine.create(function()
  local ok, err = pcall(function()
    coroutine.yield("in pcall")
    error("after yield", 0)
  end)
  coroutine.yield("pcall result: " .. tostring(ok) .. " " .. tostring(err))
  return "finished"
end)
print(coroutine.resume(safe))
print(coroutine.resume(safe))
print(coroutine.resume(safe))
print(coroutine.resume(safe))

local w = coroutine.wrap(function() error("wrapped fail", 0) end)
print(pcall(w))
print(pcall(coroutine.yield, 1))

local many = {}
for i = 1, 300 do
  many[i] = coroutine.wrap(function()
    local t = {}
    for k = 1, 50 do t[k] = {k, tostring(k)}; coroutine.yield(#t) end
    return -1
  end)
end
local total = 0
for round = 1, 50 do
  for i = 1, 300 do total = total + many[i]() end
end
print(total)
print(type(co), tostring(co):sub(1, 7))
