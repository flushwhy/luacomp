local sound = {}
local RATE = 22050
local pools, music = {}, nil
local sin, pi, random = math.sin, math.pi, math.random

local function render(seconds, fn)
  local n = math.floor(seconds * RATE)
  local data = love.sound.newSoundData(n, RATE)
  for i = 0, n - 1 do data:setSample(i, fn(i / RATE)) end
  return data
end

local function pool(data, count, volume)
  local list = {}
  for i = 1, count do
    list[i] = love.audio.newSource(data)
    list[i]:setVolume(volume)
  end
  return { list = list, index = 1 }
end

local function shoot(t)
  local f = 900 - 500 * t / 0.08
  local env = math.exp(-t * 35)
  local wave = sin(2 * pi * f * t) > 0 and 1 or -1
  return wave * env * 0.5
end

local function pop(t)
  local env = math.exp(-t * 14)
  return (random() * 2 - 1) * env * 0.5 + sin(2 * pi * 140 * t) * env * 0.5
end

local function boom(t)
  local env = math.exp(-t * 3.5)
  return (random() * 2 - 1) * env * 0.6 + sin(2 * pi * 55 * t) * env * 0.6
end

local function hurt(t)
  local f = 420 * math.exp(-t * 4)
  local saw = ((f * t) % 1) * 2 - 1
  return saw * math.exp(-t * 3) * 0.6
end

local function chime(t)
  local env = math.exp(-t * 5)
  return (sin(2 * pi * 660 * t) + sin(2 * pi * 990 * t) * 0.5) * env * 0.35
end

local notes = { 220, 261.6, 329.6, 392, 329.6, 261.6, 220, 196 }
local function song(t)
  local step = math.floor(t / 0.15)
  local local_t = t - step * 0.15
  local freq = notes[step % #notes + 1] * (step % 16 >= 8 and 1.5 or 1)
  local env = math.exp(-local_t * 9)
  local tri = math.abs(((freq * t) % 1) * 4 - 2) - 1
  local bass = sin(2 * pi * (freq / 4) * t) * (step % 4 == 0 and math.exp(-local_t * 4) or 0.35)
  return tri * env * 0.22 + bass * 0.2
end

function sound.load()
  pools.shoot = pool(render(0.08, shoot), 4, 0.35)
  pools.pop = pool(render(0.25, pop), 4, 0.5)
  pools.boom = pool(render(1.2, boom), 1, 0.8)
  pools.hurt = pool(render(0.7, hurt), 1, 0.7)
  pools.chime = pool(render(0.6, chime), 1, 0.6)
  music = love.audio.newSource(render(0.15 * 16, song))
  music:setLooping(true)
  music:setVolume(0.5)
end

function sound.play(name)
  local p = pools[name]
  local source = p.list[p.index]
  p.index = p.index % #p.list + 1
  source:stop()
  source:play()
end

function sound.startMusic() music:play() end
function sound.stopMusic() music:stop() end

local muted = false
function sound.toggleMute()
  muted = not muted
  love.audio.setVolume(muted and 0 or 1)
end

return sound
