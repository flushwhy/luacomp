-- Models the plain-Lua cost around Lumen's draw calls: field lookups, boxed
-- numeric arguments, string mode arguments, and a call that spreads eight
-- numbers into a vararg sink. There is no renderer here, so stock Lua and
-- LuaJIT can run the same source.

local calls = {}

-- Each draw function is a separate vararg closure, like a runtime-provided
-- graphics function. Varargs keep argument boxing in the measured path.
local function make_noop()
  return function(...)
  end
end

calls.setColor = make_noop()
calls.setBlendMode = make_noop()
calls.setLineWidth = make_noop()
calls.rectangle = make_noop()
calls.ellipse = make_noop()
calls.circle = make_noop()
calls.line = make_noop()
calls.polygon = make_noop()

-- Lumen returns eight numbers from its corner helper, not a table.
local function corners(x, y)
  return x - 16, y, x, y + 8, x + 16, y, x, y - 8
end

local total = 0

for pass = 1, 240 do
  calls.setColor(0.10, 0.20, 0.30, 1)
  calls.rectangle("fill", 0, pass, 960, 16)
  calls.ellipse("fill", 480, 320, 300, 200)
  calls.setBlendMode("add")

  for index = 1, 16 do
    local x = index * 3
    local y = pass * 2

    calls.circle("fill", x, y, 2.5)
    calls.line(x, y, x + 10, y + 6)
    calls.setLineWidth(1.5)
    calls.polygon("fill", corners(x, y))

    total = total + x + y
  end

  calls.setBlendMode("alpha")
end

print(total)
