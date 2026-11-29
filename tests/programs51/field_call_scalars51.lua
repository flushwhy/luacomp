-- Guarded scalar-argument field calls must keep Lua 5.1 call semantics. Keep
-- the protected call first so an error case runs before any successful print.

local log = {}

local ok, err = pcall(function()
  local bad = {}
  bad.f = function(a, b) return a + b end
  return bad.f(nil, 1)
end)
print("error", ok, err ~= nil)

local api = {}

function api.add(a, b)
  log[#log + 1] = "add " .. tostring(a) .. "," .. tostring(b)
  return a + b, a * b
end

local limit = 2
print("basic", api.add(1, limit))

local function replace()
  api.add = function(a, b) return -a, -b end
  return 10
end
print("order", api.add(replace(), 7))
print("after", api.add(1, 2))

local calc = {}

function calc.add(a, b)
  return a + b
end

print("coerce", calc.add("2", 3))

local key = string.sub("xaddx", 2, 4)
print("dynkey", calc[key](4, 5))

local proxy = setmetatable({}, {
  __index = {
    add = function(a, b) return a - b end
  }
})
print("meta", proxy.add(9, 4))

local callable = setmetatable({}, {
  __call = function(self, x) return x + 100 end
})
proxy.call = callable
print("callmeta", proxy.call(7))

local poly = {}

function poly.draw(mode, ...)
  return mode, select("#", ...)
end

function poly.num(...)
  return select("#", ...)
end

local function triple()
  return 1, 2, 3
end

print("spread", poly.draw("fill", triple()))
print("spreadnum", poly.num(triple()))
print("va", poly.num(1, 2, 3))

local function wrap()
  return calc.add(6, 7)
end

print("wrap", wrap())
print("log", table.concat(log, "|"))
