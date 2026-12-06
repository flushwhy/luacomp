-- 5.1 basics
print(1+2*3, 10/4, 5%2, 2^3)
print(type(nil), type(true), type(1), type("s"), type({}), type(print))
local t = {10,20,30, x=1}
print(#t, t.x)
local mt = {__index=function(_,k) return k end, __add=function(a,b) return a.v+b.v end}
local a = setmetatable({v=1}, mt)
local b = setmetatable({v=2}, mt)
print(a+b, a.missing)
local ok, err = pcall(error, "e")
print(ok, type(err))
local co = coroutine.create(function(n) return coroutine.yield(n+1) end)
print(coroutine.resume(co, 4))
print(coroutine.resume(co, 9))
collectgarbage("collect")
print(type(collectgarbage("count")))
