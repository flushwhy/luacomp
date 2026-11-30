-- Dynamic calls to constant no-upvalue functions use fixed-arity adapters.
-- Missing arguments, varargs, upvalues, __call, and bad callees keep the
-- canonical path and must retain normal Lua behavior.
local function add(a, b) return a + b end
local function zero() return 42 end
local function multi() return 1, 2, 3 end
local function vararg(a, ...)
  return a, select("#", ...)
end

local captured = 10
local function with_up(a) return a + captured end

local function call2(f, a, b) return f(a, b) end
local function call0(f, ...) return f(...) end

print("alias", add(1, 2), call2(add, 3, 4))
print("extra", call2(add, 5, 6, 7))
local ok, err = pcall(call2, add, 8)
print("short", ok, type(err))
print("zero", call0(zero), call0(zero, 9, 10))
print("multi", call2(add, multi()))
print("vararg", call2(vararg, 1, 2, 3))
print("closure", call2(with_up, 4))

local callable = setmetatable({}, { __call = function(_, a, b) return a * b end })
print("callable", call2(callable, 6, 7))

local t = { add = add }
print("field", t.add(9, 10))
t.add = function(a, b) return a - b end
print("replaced", t.add(9, 10))

-- An adapted call can yield: the coroutine longjmp must not depend on the
-- adapter frame or on lr_call restoring its site.
local function step(x)
  coroutine.yield(x)
  return x + 1
end
local co = coroutine.create(function()
  local f = step
  print("yield", f(5))
end)
print("resume1", coroutine.resume(co))
print("resume2", coroutine.resume(co))

ok, err = pcall(call2, "nope", 1, 2)
print("badcallee", ok, type(err))
