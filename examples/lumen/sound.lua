-- Tiny synthesised sound bank. No audio files, no DLLs.

local sound = {}
local RATE = 22050
local sin, pi, exp = math.sin, math.pi, math.exp
local pools = {}

local function render(seconds, fn)
  local n = math.floor(seconds * RATE)
  local data = love.sound.newSoundData(n, RATE)
  for i = 0, n - 1 do
    data:setSample(i, fn(i / RATE))
  end
  return data
end

local function pool(data, count, volume)
  local list = {}
  for i = 1, count do
    local src = love.audio.newSource(data)
    src:setVolume(volume)
    list[i] = src
  end
  return { list = list, index = 1 }
end

local function turn(t)
  local f = 520 + 260 * t / 0.09
  return sin(2 * pi * f * t) * exp(-t * 38) * 0.42
end

local function step(t)
  local f = 170
  return (sin(2 * pi * f * t) + 0.5 * sin(2 * pi * f * 2 * t)) * exp(-t * 34) * 0.22
end

local function chime(t)
  return (sin(2 * pi * 660 * t) + 0.55 * sin(2 * pi * 990 * t)) * exp(-t * 6) * 0.34
end

local function open(t)
  local f = 220 + 440 * t / 0.7
  return sin(2 * pi * f * t) * exp(-t * 4) * 0.38
end

function sound.load()
  pools.turn = pool(render(0.10, turn), 4, 0.34)
  pools.step = pool(render(0.09, step), 4, 0.18)
  pools.chime = pool(render(0.65, chime), 1, 0.50)
  pools.open = pool(render(0.75, open), 1, 0.48)
end

function sound.play(name)
  local p = pools[name]
  if not p then return end
  local src = p.list[p.index]
  p.index = p.index % #p.list + 1
  src:stop()
  src:play()
end

return sound
