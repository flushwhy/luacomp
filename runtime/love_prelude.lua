local g = love.graphics

local Font = {}
Font.__index = Font
function Font:getWidth(text) return g._fontwidth(self._h, tostring(text)) end
function Font:getHeight() return g._fontheight(self._h) end
function Font:getLineHeight() return g._fontlineheight(self._h) end
function Font:getAscent() return g._fontascent(self._h) end
function Font:setFilter() end

local current
function g.newFont(a, b)
  local path, size = nil, 12
  if type(a) == "number" then size = a elseif type(a) == "string" then path = a; size = b or 12 end
  local h = g._fontnew(path, size)
  if not h then error("Could not open font file " .. tostring(path), 2) end
  return setmetatable({ _h = h, size = size }, Font)
end
function g.setFont(f) current = f; g._setfont(f._h) end
function g.getFont() return current end
current = g.newFont(12)
g._setfont(current._h)

local Image = {}
Image.__index = Image
function Image:getWidth() return self._w end
function Image:getHeight() return self._hh end
function Image:getDimensions() return self._w, self._hh end
function Image:setFilter() end

function g.newImage(path)
  local h, w, hh = g._imgnew(path)
  if not h then error("Could not open image " .. tostring(path), 2) end
  return setmetatable({ _h = h, _w = w, _hh = hh }, Image)
end

local Quad = {}
Quad.__index = Quad
function g.newQuad(x, y, w, h, sw, sh)
  return setmetatable({ x = x, y = y, w = w, h = h, sw = sw or w, sh = sh or h }, Quad)
end
function Quad:getViewport() return self.x, self.y, self.w, self.h end
function Quad:setViewport(x, y, w, h) self.x, self.y, self.w, self.h = x, y, w, h end
function Quad:getTextureDimensions() return self.sw, self.sh end

function g.draw(drawable, ...)
  local args = { ... }
  local quad, x, y, r, sx, sy, ox, oy
  if type(args[1]) == "table" then
    quad = args[1]
    x, y, r, sx, sy, ox, oy = args[2], args[3], args[4], args[5], args[6], args[7], args[8]
  else
    x, y, r, sx, sy, ox, oy = args[1], args[2], args[3], args[4], args[5], args[6], args[7]
  end
  x = x or 0; y = y or 0; r = r or 0; sx = sx or 1; sy = sy or sx; ox = ox or 0; oy = oy or 0
  local qx, qy, qw, qh = 0, 0, drawable._w, drawable._hh
  if quad then qx, qy, qw, qh = quad.x, quad.y, quad.w, quad.h end
  if drawable._iscanvas then
    g._drawcanvas(drawable._h, qx, qy, qw, qh, x, y, r, sx, sy, ox, oy)
  else
    g._drawimg(drawable._h, qx, qy, qw, qh, x, y, r, sx, sy, ox, oy)
  end
end

local Canvas = {}
Canvas.__index = Canvas
local activeCanvas
function Canvas:release()
  local released = g._canvasrelease(self)
  if activeCanvas == self then activeCanvas = nil end
  return released
end
Canvas.__gc = function(self) g._canvasgc(self) end

function g.newCanvas(w, h)
  return setmetatable(g._canvasnew(w, h), Canvas)
end
function g.setCanvas(c)
  g._setcanvas(c)
  activeCanvas = c
end
function g.getCanvas() return activeCanvas end
function g.setScissor() end
function g.setShader() end

local au = love.audio

local Source = {}
Source.__index = Source
local function makeSource(sound, frames, rate)
  return setmetatable({ _h = au._srcnew(sound), _snd = sound, _frames = frames, _rate = rate, _vol = 1, _pitch = 1, _loop = false }, Source)
end
function Source:play() au._play(self._h); return true end
function Source:resume() au._play(self._h) end
function Source:pause() au._pause(self._h) end
function Source:stop() au._stop(self._h) end
function Source:rewind() au._seek(self._h, 0) end
function Source:seek(t) au._seek(self._h, t) end
function Source:tell() return au._tell(self._h) end
function Source:setVolume(v) au._setvol(self._h, v); self._vol = v end
function Source:getVolume() return self._vol end
function Source:setPitch(p) au._setpitch(self._h, p); self._pitch = p end
function Source:getPitch() return self._pitch end
function Source:setLooping(b) au._setloop(self._h, b); self._loop = b end
function Source:setPosition(x, y, z) au._setpos(self._h, x, y or 0, z or 0) end
function Source:getPosition() return au._getpos(self._h) end
function Source:setRolloff(r) au._setrolloff(self._h, r) end
function Source:isLooping() return self._loop end
function Source:isPlaying() return au._state(self._h) == 1 end
function Source:isPaused() return au._state(self._h) == 2 end
function Source:isStopped() return au._state(self._h) == 0 end
function Source:getDuration() return self._frames / self._rate end
function Source:clone()
  local c = makeSource(self._snd, self._frames, self._rate)
  c:setVolume(self._vol); c:setPitch(self._pitch); c:setLooping(self._loop)
  return c
end
for _, name in ipairs({ "setRelative", "setAttenuationDistances", "setVelocity", "setDirection" }) do
  Source[name] = function() end
end

local SoundData = {}
SoundData.__index = SoundData
function SoundData:setSample(i, v) au._sdset(self._h, i, v) end
function SoundData:getSampleCount() return self._frames end
function SoundData:getSampleRate() return self._rate end
function SoundData:getDuration() return self._frames / self._rate end

love.sound = love.sound or {}
function love.sound.newSoundData(a, rate)
  if type(a) == "number" then
    rate = rate or 44100
    return setmetatable({ _h = au._sdnew(a, rate), _frames = a, _rate = rate }, SoundData)
  end
  local h = au._load(a)
  if not h then error("Could not open sound file " .. tostring(a) .. " (supported: .wav, .ogg, .mp3)", 2) end
  local frames, r = au._sdinfo(h)
  return setmetatable({ _h = h, _frames = frames, _rate = r }, SoundData)
end

function au.newSource(a, kind)
  if type(a) == "string" then a = love.sound.newSoundData(a) end
  return makeSource(a._h, a._frames, a._rate)
end
function au.setPosition(x, y, z) au._setlistener(x, y or 0, z or 0) end
function au.getPosition() return au._getlistener() end
au.setListenerPosition = au.setPosition
au.getListenerPosition = au.getPosition
function au.play(src) src:play() end
function au.pause(src) if src then src:pause() end end
function au.stop(src) if src then src:stop() else au._stopall() end end

love.joystick = { getJoysticks = function() return {} end }
love.touch = { getTouches = function() return {} end }

function love.filesystem.getInfo(path)
  if not love.filesystem.exists(path) then return nil end
  return { type = "file" }
end
function love.filesystem.load(path)
  error("love.filesystem.load is not supported in compiled games", 2)
end

local Rng = {}
Rng.__index = Rng
function Rng:random(a, b) return math.random(a, b) end
function Rng:setSeed(s) math.randomseed(s) end

love.math = {
  random = math.random,
  setRandomSeed = function(s) math.randomseed(s) end,
  newRandomGenerator = function() return setmetatable({}, Rng) end,
}

