-- Canvas selftest: offscreen RGBA rendering, alpha retention, drawable source,
-- and release guards. Run with CANVAS_SELFTEST=1 LOVE_FRAMES=1.
local ok = true
local function check(cond, msg)
  if not cond then ok = false; print("FAIL", msg) end
end

function love.load()
  if not os.getenv("CANVAS_SELFTEST") then return end

  local c = love.graphics.newCanvas(4, 4)
  love.graphics.setCanvas(c)
  love.graphics.clear(0, 0, 0, 0)

  -- 50% red over transparent black: both color and alpha are retained.
  love.graphics.setColor(1, 0, 0, 0.5)
  love.graphics.rectangle("fill", 0, 0, 2, 2)
  local r, g, b, a = c:getPixel(0, 0)
  check(r > 0.49 and r < 0.51 and g == 0 and b == 0, "blended red channel: " .. r)
  check(a > 0.49 and a < 0.51, "alpha retained: " .. a)

  -- Opaque writes keep alpha 1.
  love.graphics.setColor(0, 1, 0, 1)
  love.graphics.rectangle("fill", 2, 2, 2, 2)
  local r2, g2, b2, a2 = c:getPixel(2, 2)
  check(g2 == 1 and a2 == 1, "opaque write")

  -- Canvas is a drawable source; also exercise setCanvas() back to screen.
  love.graphics.setCanvas()
  love.graphics.setColor(1, 1, 1, 1)
  love.graphics.clear(0, 0, 0, 1)
  love.graphics.draw(c, 0, 0)

  -- Release guards.
  local c2 = love.graphics.newCanvas(1, 1)
  c2:release()
  local released_ok = pcall(function() c2:getPixel(0, 0) end)
  check(not released_ok, "released canvas must reject use")

  if ok then print("CANVAS SELFTEST OK") else os.exit(1) end
end
