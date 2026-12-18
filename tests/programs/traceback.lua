local function inner(x)
  error("boom " .. x)
end
local function outer(x)
  inner(x)
end
local ok, msg = pcall(outer, "now")
print(ok, msg)

local function level1()
  return debug.traceback("tb")
end
print(level1())

-- pcall must restore the shadow depth after a caught error
local function boom() error("x") end
pcall(boom)
print(debug.traceback("after-pcall"))

-- coroutine frames stay in the coroutine's own shadow stack
local co = coroutine.create(function()
  local function deep() error("inside-co") end
  deep()
end)
print(coroutine.resume(co))
print(debug.traceback("after-co"))
