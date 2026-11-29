-- Headless no-op LÖVE stub for stability comparisons. It keeps the game's Lua
-- work intact but removes the renderer and audio device from the measurement.
-- A fixed Lehmer generator replaces math.random so every engine sees the same
-- random stream on Lua 5.1 and Lua 5.4 dialects.

local stub = {}

local width, height = 800, 600
local random_state = 7
local random_modulus = 2147483647

local function next_random()
  random_state = (random_state * 48271) % random_modulus
  return random_state / random_modulus
end

function math.randomseed(seed)
  random_state = seed % random_modulus
  if random_state <= 0 then
    random_state = random_state + random_modulus - 1
  end
end

function math.random(low, high)
  local unit = next_random()
  if low == nil then return unit end
  if high == nil then return math.floor(unit * low) + 1 end
  return math.floor(unit * (high - low + 1)) + low
end

local function noop()
end

stub.draw_calls = 0

local function count_draw()
  stub.draw_calls = stub.draw_calls + 1
end

local graphics = {}

function graphics.setColor()
end

function graphics.getColor()
  return 1, 1, 1, 1
end

function graphics.setBackgroundColor()
end

function graphics.getBackgroundColor()
  return 0, 0, 0, 1
end

function graphics.clear()
end

function graphics.rectangle()
  count_draw()
end

function graphics.circle()
  count_draw()
end

function graphics.ellipse()
  count_draw()
end

function graphics.line()
  count_draw()
end

function graphics.polygon()
  count_draw()
end

function graphics.points()
  count_draw()
end

function graphics.print()
  count_draw()
end

function graphics.printf()
  count_draw()
end

function graphics.setLineWidth()
end

function graphics.getLineWidth()
  return 1
end

function graphics.setLineStyle()
end

function graphics.getLineStyle()
  return "smooth"
end

function graphics.setLineJoin()
end

function graphics.getLineJoin()
  return "miter"
end

function graphics.setPointSize()
end

function graphics.getPointSize()
  return 1
end

function graphics.setBlendMode()
end

function graphics.getBlendMode()
  return "alpha"
end

function graphics.push()
end

function graphics.pop()
end

function graphics.origin()
end

function graphics.translate()
end

function graphics.scale()
end

function graphics.rotate()
end

function graphics.getWidth()
  return width
end

function graphics.getHeight()
  return height
end

function graphics.getDimensions()
  return width, height
end

function graphics.getDPIScale()
  return 1
end

function graphics.setDefaultFilter()
end

function graphics.newFont(size)
  return { size = size }
end

function graphics.setFont()
end

love = {
  graphics = graphics,
  keyboard = {},
  mouse = {},
  timer = {},
  window = {},
  event = {},
  sound = {},
  audio = {},
  system = {},
  filesystem = {},
}

local mouse_x, mouse_y = 0, 0
local current_time = 0

function love.keyboard.isDown()
  return false
end

function love.keyboard.isScancodeDown()
  return false
end

function love.keyboard.setKeyRepeat()
end

function love.mouse.getPosition()
  return mouse_x, mouse_y
end

function love.mouse.getX()
  return mouse_x
end

function love.mouse.getY()
  return mouse_y
end

function love.mouse.isDown()
  return false
end

function love.mouse.setVisible()
end

function love.timer.getTime()
  return current_time
end

function love.timer.getDelta()
  return 1 / 60
end

function love.timer.getFPS()
  return 60
end

function love.timer.sleep()
end

function love.window.setTitle()
end

function love.window.getTitle()
  return ""
end

function love.window.setMode()
  return true
end

function love.window.getMode()
  return width, height, {}
end

function love.window.getDPIScale()
  return 1
end

function love.window.setFullscreen()
end

function love.window.getWidth()
  return width
end

function love.window.getHeight()
  return height
end

function love.window.getDimensions()
  return width, height
end

function love.event.quit()
  stub.quit_requested = true
end

function love.quit()
end

function love.sound.newSoundData()
  return { setSample = noop }
end

function love.audio.newSource()
  return { setVolume = noop, stop = noop, play = noop }
end

function love.system.getOS()
  return "Windows"
end

function love.filesystem.read()
  return nil, "no files in the stability stub"
end

function love.filesystem.exists()
  return false
end

-- Trace mode is opt-in. The wrappers below are installed only when the
-- environment asks for them, so normal runs keep the plain no-op functions.
if os.getenv("LUMEN_STUB_TRACE") == "1" then
  local entry_by_key = {}
  local ordered_entries = {}

  local traced_names = {
    "setColor", "getColor", "setBackgroundColor", "getBackgroundColor",
    "clear", "rectangle", "circle", "ellipse", "line", "polygon", "points",
    "print", "printf", "setLineWidth", "getLineWidth", "setLineStyle",
    "getLineStyle", "setLineJoin", "getLineJoin", "setPointSize",
    "getPointSize", "setBlendMode", "getBlendMode", "push", "pop", "origin",
    "translate", "scale", "rotate", "getWidth", "getHeight", "getDimensions",
    "getDPIScale", "setDefaultFilter", "newFont", "setFont",
  }

  local function record_call(name, ...)
    local argument_count = select("#", ...)
    local parts = {}

    for index = 1, argument_count do
      parts[index] = type(select(index, ...))
    end

    local shape = "none"
    if argument_count > 0 then
      shape = table.concat(parts, ",")
    end

    local key = name .. "|" .. shape
    local entry = entry_by_key[key]
    if entry then
      entry.count = entry.count + 1
    else
      entry = { name = name, shape = shape, count = 1 }
      entry_by_key[key] = entry
      ordered_entries[#ordered_entries + 1] = entry
    end
  end

  for _, name in ipairs(traced_names) do
    local original = graphics[name]
    graphics[name] = function(...)
      record_call(name, ...)
      return original(...)
    end
  end

  function stub.print_trace()
    table.sort(ordered_entries, function(left, right)
      if left.name == right.name then
        return left.shape < right.shape
      end
      return left.name < right.name
    end)

    local traced_calls = 0
    for _, entry in ipairs(ordered_entries) do
      print("DRAWCALL " .. entry.name .. " count=" .. entry.count ..
            " args=" .. entry.shape)
      traced_calls = traced_calls + entry.count
    end

    print("SUMMARY traced_calls=" .. traced_calls ..
          " shapes=" .. #ordered_entries ..
          " draw_calls=" .. stub.draw_calls)
  end
else
  function stub.print_trace()
  end
end

function stub.set_dimensions(new_width, new_height)
  width = new_width
  height = new_height
end

return stub
