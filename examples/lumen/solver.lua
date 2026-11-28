-- Breadth-first solver used by the self-test. A state is the player position
-- plus one bit per mirror, so a level with six mirrors has at most 64 board
-- configurations to search. Moves and flips are both one action.

local world = require("world")

local solver = {}

local moves = {
  { dx = 0, dy = -1, name = "n" },
  { dx = 1, dy = 0, name = "e" },
  { dx = 0, dy = 1, name = "s" },
  { dx = -1, dy = 0, name = "w" },
}

local pow2 = { 1, 2, 4, 8, 16, 32, 64, 128 }

local function bits_of(w)
  local bits = 0
  for i, m in ipairs(w.mirrors) do
    if m.m == "\\" then bits = bits + pow2[i] end
  end
  return bits
end

local function key_of(bits, w, x, y)
  return (bits * w.rows + y) * w.cols + x
end

local function flip_bit(bits, i)
  local p = pow2[i]
  if math.floor(bits / p) % 2 == 1 then
    return bits - p
  end
  return bits + p
end

-- Returns the action list, the number of states visited, or nil and the
-- number of states if the search hit the limit.
function solver.solve(def, limit)
  limit = limit or 200000
  local start = world.new(def)
  local start_bits = bits_of(start)

  local queue = { start }
  local parent = {}
  local action = {}
  local seen = {}
  seen[key_of(start_bits, start, start.player.x, start.player.y)] = true

  local head = 1
  while head <= #queue do
    local w = queue[head]

    if w.won then
      local reversed = {}
      local i = head
      while parent[i] do
        reversed[#reversed + 1] = action[i]
        i = parent[i]
      end
      local path = {}
      for j = #reversed, 1, -1 do
        path[#path + 1] = reversed[j]
      end
      return path, head
    end

    if #queue >= limit then
      return nil, #queue
    end

    local bits = bits_of(w)

    for _, mv in ipairs(moves) do
      local nx, ny = w.player.x + mv.dx, w.player.y + mv.dy
      if w:walkable(w:get(nx, ny)) then
        local k = key_of(bits, w, nx, ny)
        if not seen[k] then
          seen[k] = true
          local nw = w:clone()
          nw:move(mv.dx, mv.dy)
          queue[#queue + 1] = nw
          parent[#queue] = head
          action[#queue] = "move " .. mv.name
        end
      end
    end

    for i in ipairs(w.mirrors) do
      local nb = flip_bit(bits, i)
      local k = key_of(nb, w, w.player.x, w.player.y)
      if not seen[k] then
        seen[k] = true
        local m = w.mirrors[i]
        local nw = w:clone()
        nw:rotate(m.x, m.y)
        queue[#queue + 1] = nw
        parent[#queue] = head
        action[#queue] = "flip " .. m.x .. "," .. m.y
      end
    end

    head = head + 1
  end

  return nil, head - 1
end

return solver
