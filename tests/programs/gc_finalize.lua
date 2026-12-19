-- __gc finalizers on tables, without weak tables.
-- Objects are created inside a coroutine that finishes: a dead coroutine's
-- C stack is not scanned, so its tables become reliably collectible.
local function finalize_case(fn)
  local co = coroutine.create(fn)
  coroutine.resume(co)
end

finalize_case(function()
  local t = setmetatable({}, {__gc = function(obj) print("finalized", type(obj)) end})
  t = nil
end)
collectgarbage()
collectgarbage()
print("after simple")

finalize_case(function()
  local u = setmetatable({}, {__gc = function() print("once") end})
  u = nil
end)
collectgarbage()
collectgarbage()
collectgarbage()
print("after once")

local keep
finalize_case(function()
  local v = setmetatable({}, {__gc = function(obj)
    keep = obj
    print("resurrected")
  end})
  v = nil
end)
collectgarbage()
print("kept", keep ~= nil)
keep = nil
collectgarbage()
collectgarbage()
print("after resurrection")

finalize_case(function()
  local w = setmetatable({}, {__gc = function() error("gc boom") end})
  w = nil
end)
collectgarbage()
