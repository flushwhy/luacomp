-- MP3 decode selftest. Run with MP3_SELFTEST=1 LOVE_FRAMES=60.
local ok = true
local function check(cond, msg)
  if not cond then ok = false; print("FAIL", msg) end
end

function love.load()
  if not os.getenv("MP3_SELFTEST") then return end
  local src = love.audio.newSource("beep.mp3", "static")
  check(src ~= nil, "mp3 loads")
  check(src._frames > 7000 and src._frames < 8000, "decoded frame count: " .. tostring(src._frames))
  check(src._rate == 22050, "sample rate: " .. tostring(src._rate))

  local missing_ok, missing_err = pcall(function()
    love.audio.newSource("does-not-exist.mp3", "static")
  end)
  check(not missing_ok and tostring(missing_err):find("Could not open sound file", 1, true),
    "missing MP3 returns a clean loader error")

  local corrupt = assert(io.open("corrupt.mp3", "wb"))
  corrupt:write("ID3\4\0\0\0\0\0\0not an MP3 stream")
  corrupt:close()
  local corrupt_ok, corrupt_err = pcall(function()
    love.audio.newSource("corrupt.mp3", "static")
  end)
  os.remove("corrupt.mp3")
  check(not corrupt_ok and tostring(corrupt_err):find("Could not open sound file", 1, true),
    "corrupt MP3 returns a clean loader error")

  src:play()
  if ok then print("MP3 SELFTEST OK") else os.exit(1) end
end
