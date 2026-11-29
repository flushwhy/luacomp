-- Drives the Lumen Vault sources with the no-op LÖVE stub so the same plain
-- Lua game logic can run under luacomp, stock Lua, and LuaJIT.

local source_directory = os.getenv("LUMEN_DIR")
if source_directory then
  local current_path = package.path or ""
  package.path = source_directory .. "/?.lua;" .. current_path
end

local stub = require("love_stub")

require("conf")

local config = { window = { title = "", width = 800, height = 600 } }
love.conf(config)
stub.set_dimensions(config.window.width, config.window.height)

require("main")

local frames = tonumber(os.getenv("LUMEN_FRAMES") or "300")

love.load()

for frame = 1, frames do
  if stub.quit_requested then
    break
  end

  love.update(1 / 60)
  love.draw()
end

love.quit()

stub.print_trace()

print("DRAWS", stub.draw_calls)
