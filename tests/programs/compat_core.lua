-- tables
local t = {10, 20, 30, x = "hi"}
print(#t, t.x, t[1], t[3])
t[5] = 50
print(t[4] == nil, t[5])
local k = {}
t[k] = 99
print(t[k])
local sum = 0
for i, v in ipairs({3,4,5}) do sum = sum + i * v end
print(sum)
local keys = {}
for k2, v2 in pairs({b=2,a=1}) do keys[#keys+1] = k2 .. "=" .. v2 end
table.sort(keys)
print(table.concat(keys, ","))

-- metatables
local mt = {}
mt.__index = function(_, k) return "missing:" .. k end
mt.__add = function(a,b) return a.v + b.v end
mt.__eq = function(a,b) return a.v == b.v end
mt.__lt = function(a,b) return a.v < b.v end
mt.__le = function(a,b) return a.v <= b.v end
mt.__tostring = function(a) return "V" .. a.v end
mt.__len = function(a) return a.v end
mt.__call = function(a,x) return a.v + x end
mt.__unm = function(a) return -a.v end
mt.__concat = function(a,b) return a.v .. b.v end
local a = setmetatable({v=2}, mt)
local b = setmetatable({v=5}, mt)
print(a + b, a == b, a < b, a <= b, tostring(a), #a, a(10), -a, a .. b)
print(a.nope)
local idx = {z=7}
local t2 = setmetatable({}, {__index = idx})
print(t2.z)
local store = {}
local t3 = setmetatable({}, {__newindex = function(_,k,v) store[k]=v end})
t3.q = 3
print(t3.q == nil, store.q)

-- closures
local function make(n)
  local x = n
  return function(d) x = x + d; return x end
end
local c = make(10)
print(c(1), c(2))
local fs = {}
for i=1,3 do fs[i] = function() return i end end
print(fs[1](), fs[2](), fs[3]())

-- errors
local ok, err = pcall(function() error("boom", 0) end)
print(ok, err)
local ok2, v = pcall(function() return 4,5 end)
print(ok2, v)
local ok3, msg = xpcall(function() error("bad", 0) end, function(e) return "H:" .. tostring(e) end)
print(ok3, msg)

-- coroutines
local co = coroutine.create(function(n)
  local m = coroutine.yield(n+1)
  return m*2
end)
print(coroutine.status(co))
local okr, r1 = coroutine.resume(co, 10)
print(okr, r1, coroutine.status(co))
local okr2, r2 = coroutine.resume(co, 7)
print(okr2, r2, coroutine.status(co))

-- gc
collectgarbage("collect")
print(type(collectgarbage("count")))
