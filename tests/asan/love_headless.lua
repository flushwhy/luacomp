-- Headless LÖVE runtime stress; no assets or window required.
local frames = 0
function love.load()
  local strings = {}
  for i = 1, 64 do strings[i] = string.rep("g", i % 8 + 1) end
  love.graphics.print("asan", 10, 10)
  print(#table.concat(strings, ""))
end
function love.update(dt)
  frames = frames + 1
  local junk = {}
  for i = 1, 64 do junk[i] = { frames, i } end
  if frames == 3 then print(frames, #junk) end
end
function love.draw()
  love.graphics.rectangle("fill", 1, 1, 4, 4)
end
