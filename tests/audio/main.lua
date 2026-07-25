local wav, ogg, gen
function love.load()
  wav = love.audio.newSource("tone.wav", "static")
  ogg = love.audio.newSource("tone.ogg", "static")
  local sd = love.sound.newSoundData(22050, 22050)
  for i = 0, 22049 do sd:setSample(i, math.sin(2 * math.pi * 1320 * i / 22050) * 0.4) end
  gen = love.audio.newSource(sd)
  gen:setVolume(0.5)
  wav:play()
end
local frame = 0
function love.update(dt)
  frame = frame + 1
  if frame == 90 then ogg:play() end
  if frame == 180 then gen:play() end
  if frame == 240 then print(wav:isPlaying(), ogg:isPlaying(), gen:isPlaying(), wav:getDuration()) end
end
function love.draw() end
