-- Spatial audio selftest: three phases in the dumped mix.
-- Phase 1 (frames 1-30): centered, full volume.
-- Phase 2 (frames 31-60): hard left -> left channel dominates.
-- Phase 3 (frames 61-90): 100 units away -> much quieter than phase 1.
local src
local frame = 0

function love.load()
  if not os.getenv("SPATIAL_SELFTEST") then return end
  local sd = love.sound.newSoundData(22050, 22050, 16, 1)
  for i = 0, 22049 do sd:setSample(i, 0.5) end
  src = love.audio.newSource(sd, "static")
  src:setLooping(true)
  love.audio.setPosition(0, 0, 0)
  local lx, ly, lz = love.audio.getPosition()
  assert(lx == 0 and ly == 0 and lz == 0, "listener position round-trip")
  src:setPosition(0, 0, 0)
  local sx, sy, sz = src:getPosition()
  assert(sx == 0 and sy == 0 and sz == 0, "source position round-trip")
  src:setRolloff(1)
  src:play()
end

function love.update(dt)
  if not src then return end
  frame = frame + 1
  if frame == 30 then src:setPosition(-10, 0, 0) end
  if frame == 60 then src:setPosition(0, 0, 100) end
  if frame == 90 then print("SPATIAL SELFTEST OK") end
end
