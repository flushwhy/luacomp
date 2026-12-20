-- __gc finalizer order: objects dying in the same collection cycle run
-- newest first (reverse of creation), matching PUC Lua's tobefnz LIFO.
-- Objects are created inside a coroutine that finishes so their tables are
-- reliably collectible (same trick as gc_finalize.lua).
local function finalize_case(fn)
  local co = coroutine.create(fn)
  coroutine.resume(co)
end

finalize_case(function()
  local a = setmetatable({}, {__gc = function() print("fin a") end})
  local b = setmetatable({}, {__gc = function() print("fin b") end})
  local c = setmetatable({}, {__gc = function() print("fin c") end})
  a, b, c = nil
end)
collectgarbage()
collectgarbage()
print("order done")

-- __gc must be on the object's own metatable: an inherited __gc (reachable
-- only through __index) does not fire for the object, same as Lua 5.4.
-- The parent stays alive here, so its own finalizer never runs either.
local keep_parent
finalize_case(function()
  keep_parent = setmetatable({}, {__gc = function() print("should not run") end})
  local meta = {__index = keep_parent}
  local t = setmetatable({}, meta)
  t = nil
end)
collectgarbage()
collectgarbage()
print("inherited skipped")

-- a finalizer error is reported and does not break later collections. The
-- erroring case must come last with no stdout after it: when stderr and
-- stdout merge into one stream, shells reorder them unpredictably, so the
-- error report has to be the final output line.
finalize_case(function()
  local good = setmetatable({}, {__gc = function() print("still runs") end})
  good = nil
end)
collectgarbage()
print("good cycle")

finalize_case(function()
  local bad = setmetatable({}, {__gc = function() error("boom") end})
  bad = nil
end)
collectgarbage()
collectgarbage()
