-- MP3 decode selftest. Run with MP3_SELFTEST=1 LOVE_FRAMES=60.
local ok = true
local function check(cond, msg)
  if not cond then ok = false; print("FAIL", msg) end
end

function love.load()
  if not os.getenv("MP3_SELFTEST") then return end
  local src = love.audio.newSource("beep.mp3", "static")
  check(src ~= nil, "mp3 loads")
  check(src._frames > 5000 and src._frames < 6000, "decoded frame count: " .. tostring(src._frames))
  check(src._rate == 22050, "sample rate: " .. tostring(src._rate))
  src:play()
  if ok then print("MP3 SELFTEST OK") else os.exit(1) end
end
