-- Canvas selftest: offscreen RGBA rendering, alpha retention, drawable source,
-- and release guards. Run with CANVAS_SELFTEST=1 LOVE_FRAMES=1.
local ok = true
local function mark(stage) io.stderr:write("canvas stage: " .. stage .. "\n"); io.stderr:flush() end
local function check(cond, msg)
  if not cond then ok = false; print("FAIL", msg) end
end

function love.load()
  if not os.getenv("CANVAS_SELFTEST") then return end

  mark("create primary canvas")
  local c = love.graphics.newCanvas(4, 4)
  local cw, ch = c:getDimensions()
  check(cw == 4 and ch == 4 and c:getWidth() == 4 and c:getHeight() == 4,
    "canvas dimensions")
  love.graphics.setCanvas(c)
  check(love.graphics.getCanvas() == c, "getCanvas returns active target")
  love.graphics.clear(0, 0, 0, 0)

  -- 50% red over transparent black: both color and alpha are retained.
  love.graphics.setColor(1, 0, 0, 0.5)
  love.graphics.rectangle("fill", 0, 0, 2, 2)
  local r, g, b, a = c:getPixel(0, 0)
  check(r > 0.99 and g == 0 and b == 0, "straight red channel: " .. r)
  check(a > 0.49 and a < 0.51, "alpha retained: " .. a)

  mark("read translucent pixels")
  -- Opaque writes keep alpha 1.
  love.graphics.setColor(0, 1, 0, 1)
  love.graphics.rectangle("fill", 2, 2, 2, 2)
  local r2, g2, b2, a2 = c:getPixel(2, 2)
  check(g2 == 1 and a2 == 1, "opaque write")

  mark("read opaque pixels")
  -- A canvas can be blitted into another canvas without losing straight RGBA.
  local c2 = love.graphics.newCanvas(4, 4)
  love.graphics.setCanvas(c2)
  love.graphics.clear(0, 0, 0, 0)
  love.graphics.setColor(1, 1, 1, 1)
  love.graphics.draw(c, 0, 0)
  local br, bg, bb, ba = c2:getPixel(0, 0)
  check(br > 0.99 and bg == 0 and bb == 0, "canvas-to-canvas blit keeps RGB")
  check(ba > 0.49 and ba < 0.51, "canvas-to-canvas blit keeps alpha")

  mark("canvas-to-canvas blit")
  -- Canvas is a drawable source; also exercise setCanvas() back to screen.
  love.graphics.setCanvas()
  check(love.graphics.getCanvas() == nil, "setCanvas() resets to screen")
  love.graphics.clear(0, 0, 0, 1)
  love.graphics.draw(c2, 0, 0)

  mark("screen blit")
  -- Images can be drawn into an active canvas as well as primitives.
  local image = love.graphics.newImage("../../examples/spaceforge/assets/explorer.png")
  local iw, ih = image:getDimensions()
  check(iw > 0 and ih > 0, "image dimensions")
  local c3 = love.graphics.newCanvas(48, 48)
  love.graphics.setCanvas(c3)
  love.graphics.clear(0, 0, 0, 0)
  love.graphics.draw(image, 0, 0)
  local image_drawn = false
  for y = 0, 47 do
    for x = 0, 47 do
      local _, _, _, alpha = c3:getPixel(x, y)
      if alpha > 0 then image_drawn = true; break end
    end
    if image_drawn then break end
  end
  check(image_drawn, "image pixels are drawn into active canvas")
  love.graphics.setCanvas()
  c3:release()

  mark("image-to-canvas draw")
  -- Release guards and GC finalizer handle reuse.
  c2:release()
  local released_ok = pcall(function() c2:getPixel(0, 0) end)
  check(not released_ok, "released canvas must reject use")
  local function release_and_drop()
    local old = love.graphics.newCanvas(1, 1)
    old:release()
  end
  release_and_drop()
  local replacement = love.graphics.newCanvas(1, 1)
  collectgarbage("collect")
  check(replacement:getWidth() == 1, "released canvas finalizer cannot free a reused handle")
  replacement:release()

  mark("manual release and single finalizer")
  local function abandon_canvases()
    for _ = 1, 255 do
      local abandoned = love.graphics.newCanvas(1, 1)
    end
  end
  abandon_canvases()
  mark("before mass finalization")
  collectgarbage("collect")
  mark("after mass finalization")
  local after_gc = love.graphics.newCanvas(1, 1)
  check(after_gc:getWidth() == 1, "canvas finalizer releases native storage")
  after_gc:release()

  mark("finished assertions")
  if ok then print("CANVAS SELFTEST OK") else os.exit(1) end
end
