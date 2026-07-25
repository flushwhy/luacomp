local V = {}
V.__index = V
V.__add = function(a, b) return setmetatable({x = a.x + b.x, y = a.y + b.y}, V) end
V.__eq = function(a, b) return a.x == b.x and a.y == b.y end
V.__tostring = function(v) return "(" .. v.x .. "," .. v.y .. ")" end
V.__len = function() return 2 end
V.__call = function(self, k) return self.x * k end
V.__lt = function(a, b) return a.x < b.x end
V.__le = function(a, b) return a.x <= b.x end
V.__concat = function(a, b) return tostring(a) .. tostring(b) end
V.__unm = function(a) return setmetatable({x = -a.x, y = -a.y}, V) end
function V.new(x, y) return setmetatable({x = x, y = y}, V) end
function V:len2() return self.x * self.x + self.y * self.y end
local a, b = V.new(1, 2), V.new(3, 4)
print(tostring(a + b), a == V.new(1, 2), #a, a(10), a < b, a <= b, a > b)
print(a:len2(), (a .. b), tostring(-a))
local Base = {}
Base.__index = Base
function Base.new(n) return setmetatable({name = n}, Base) end
function Base:hello() return "hi " .. self.name end
local Derived = setmetatable({}, {__index = Base})
Derived.__index = Derived
function Derived.new(n) local o = Base.new(n); return setmetatable(o, Derived) end
function Derived:bye() return "bye " .. self.name end
local d = Derived.new("zed")
print(d:hello(), d:bye())
local log = {}
local proxy = setmetatable({}, {
  __index = function(_, k) return k .. "?" end,
  __newindex = function(t, k, v) rawset(t, k, v * 2) end,
})
proxy.a = 5
print(proxy.a, proxy.zzz, getmetatable(proxy) ~= nil)
print((pcall(function() return nil + 1 end)))
print(select(2, pcall(error, {code = 7})).code)
print(select(2, pcall(error, "boom", 0)))
print((pcall(function() local t = nil; return t.x end)))
print(xpcall(function() error("bad", 0) end, function(m) return "handled: " .. m end))
local ok, err = pcall(function() assert(false, "assert msg") end)
print(ok, (err:gsub("^.-:%d+: ", "")))
print(rawget(proxy, "zzz"), type(print), type({}), type("s"), type(2))
