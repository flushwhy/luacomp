-- Mutable board state. Everything a turn can change lives here, and every
-- derived value (lit sunstones, gate, win) is recomputed by retrace().

local beam = require("beam")

local world = {}
world.__index = world

local tile_char = {
  ["."] = "floor",
  ["#"] = "wall",
  ["o"] = "pillar",
  ["~"] = "chasm",
  ["/"] = "mirror",
  ["\\"] = "mirror",
  ["*"] = "splitter",
  ["="] = "receiver",
  [">"] = "source",
  ["<"] = "source",
  ["^"] = "source",
  ["v"] = "source",
  ["G"] = "gate",
  ["X"] = "exit",
  ["@"] = "floor",
}

local source_dir = { [">"] = "e", ["<"] = "w", ["^"] = "n", ["v"] = "s" }

local walkable = {
  floor = true,
  mirror = true,
  splitter = true,
  receiver = true,
  source = true,
  exit = true,
}

function world.new(def)
  local w = setmetatable({}, world)
  w.def = def
  w.name = def.name
  w.hint = def.hint
  w.rows = #def.map
  w.cols = #def.map[1]
  w.tiles = {}
  w.mirrors = {}
  w.receivers = {}
  w.sources = {}
  w.player = { x = 1, y = 1, facing = "s" }
  w.history = {}
  w.moves = 0
  w.loops = 0
  w.won = false

  for y = 0, w.rows - 1 do
    local row = def.map[y + 1]
    assert(#row == w.cols, "level row " .. (y + 1) .. " has the wrong width")
    for x = 0, w.cols - 1 do
      local ch = row:sub(x + 1, x + 1)
      local t = { x = x, y = y, k = tile_char[ch] or "floor" }
      if ch == "/" or ch == "\\" then t.m = ch end
      if ch == ">" or ch == "<" or ch == "^" or ch == "v" then t.dir = source_dir[ch] end
      if ch == "@" then
        w.player.x, w.player.y = x, y
      end
      w.tiles[y * w.cols + x + 1] = t
      if t.k == "mirror" then w.mirrors[#w.mirrors + 1] = t end
      if t.k == "receiver" then w.receivers[#w.receivers + 1] = t end
      if t.k == "source" then w.sources[#w.sources + 1] = t end
      if t.k == "gate" then w.gate = t end
      if t.k == "exit" then w.exit = t end
    end
  end

  w:retrace()
  return w
end

function world:get(x, y)
  if x < 0 or y < 0 or x >= self.cols or y >= self.rows then
    return nil
  end
  return self.tiles[y * self.cols + x + 1]
end

function world:walkable(t)
  if not t then return false end
  if t.k == "gate" then return t.open end
  return walkable[t.k] == true
end

function world:retrace()
  local result = beam.trace(self)
  self.segments = result.segments
  self.lit = result.lit
  self.loops = result.loops

  local all = true
  for _, r in ipairs(self.receivers) do
    if not self.lit[r.y * self.cols + r.x] then
      all = false
      break
    end
  end
  self.all_lit = all
  if self.gate then self.gate.open = all end
  self.won = all and self.exit ~= nil
    and self.player.x == self.exit.x
    and self.player.y == self.exit.y
end

function world:move(dx, dy)
  local nx, ny = self.player.x + dx, self.player.y + dy
  if not self:walkable(self:get(nx, ny)) then return false end
  if self.history then
    self.history[#self.history + 1] = {
      kind = "move",
      x = self.player.x,
      y = self.player.y,
      facing = self.player.facing,
    }
  end
  self.player.x, self.player.y = nx, ny
  self.player.facing = beam.facing(dx, dy)
  self.moves = self.moves + 1
  self:retrace()
  return true
end

function world:rotate(x, y)
  local t = self:get(x, y)
  if not t or t.k ~= "mirror" then return false end
  if self.history then
    self.history[#self.history + 1] = {
      kind = "rotate",
      x = x,
      y = y,
      m = t.m,
    }
  end
  if t.m == "/" then t.m = "\\" else t.m = "/" end
  self.moves = self.moves + 1
  self:retrace()
  return true
end

function world:undo()
  if not self.history or #self.history == 0 then return false end
  local a = table.remove(self.history)
  if a.kind == "move" then
    self.player.x, self.player.y = a.x, a.y
    self.player.facing = a.facing
  else
    local t = self:get(a.x, a.y)
    if t then t.m = a.m end
  end
  if self.moves > 0 then self.moves = self.moves - 1 end
  self:retrace()
  return true
end

-- Used by the solver. Copies the board and the already-computed beam state;
-- the caller's next move() or rotate() will retrace it.
function world:clone()
  local w = setmetatable({}, world)
  w.def = self.def
  w.name = self.name
  w.hint = self.hint
  w.cols, w.rows = self.cols, self.rows
  w.tiles = {}
  for i = 1, self.cols * self.rows do
    local t = self.tiles[i]
    w.tiles[i] = {
      x = t.x, y = t.y, k = t.k, m = t.m, dir = t.dir,
      open = t.open, lit = t.lit,
    }
  end
  w.mirrors, w.receivers, w.sources = {}, {}, {}
  for i, t in ipairs(self.mirrors) do
    w.mirrors[i] = w.tiles[t.y * w.cols + t.x + 1]
  end
  for i, t in ipairs(self.receivers) do
    w.receivers[i] = w.tiles[t.y * w.cols + t.x + 1]
  end
  for i, t in ipairs(self.sources) do
    w.sources[i] = w.tiles[t.y * w.cols + t.x + 1]
  end
  if self.gate then w.gate = w.tiles[self.gate.y * w.cols + self.gate.x + 1] end
  if self.exit then w.exit = w.tiles[self.exit.y * w.cols + self.exit.x + 1] end
  w.player = { x = self.player.x, y = self.player.y, facing = self.player.facing }
  w.history = nil
  w.moves = self.moves
  w.lit = {}
  for k, v in pairs(self.lit) do w.lit[k] = v end
  w.segments = self.segments
  w.loops = self.loops
  w.all_lit = self.all_lit
  w.won = self.won
  return w
end

return world
