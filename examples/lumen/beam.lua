-- Beam tracing. The board is a grid of tiles; a beam is a ray that walks one
-- tile at a time. Mirrors turn it 90 degrees, prisms split it, receivers stop
-- and light it. Every visited (tile, direction) pair is remembered, so a closed
-- mirror loop ends instead of spinning forever.

local beam = {}

beam.dirs = {
  n = { x = 0, y = -1 },
  e = { x = 1, y = 0 },
  s = { x = 0, y = 1 },
  w = { x = -1, y = 0 },
}

local dir_index = { n = 0, e = 1, s = 2, w = 3 }
local right = { n = "e", e = "s", s = "w", w = "n" }

beam.reflect = {
  ["/"] = { e = "n", n = "e", w = "s", s = "w" },
  ["\\"] = { e = "s", s = "e", w = "n", n = "w" },
}

function beam.facing(dx, dy)
  if dx > 0 then return "e" end
  if dx < 0 then return "w" end
  if dy > 0 then return "s" end
  return "n"
end

local MAX_STEPS = 400

-- Returns { segments, lit, loops }. Segments are grid-space centre-to-centre
-- pieces; lit is a set keyed by y * cols + x.
function beam.trace(w)
  local segments, lit, seen = {}, {}, {}
  local loops = 0
  local rays = {}

  for _, src in ipairs(w.sources) do
    rays[#rays + 1] = { x = src.x, y = src.y, d = src.dir }
  end

  local head = 1
  while head <= #rays do
    local ray = rays[head]
    head = head + 1
    local x, y, d = ray.x, ray.y, ray.d
    local steps = 0

    while steps < MAX_STEPS do
      steps = steps + 1
      local key = (y * w.cols + x) * 4 + dir_index[d]
      if seen[key] then
        loops = loops + 1
        break
      end
      seen[key] = true

      local dir = beam.dirs[d]
      local nx, ny = x + dir.x, y + dir.y
      local t = w:get(nx, ny)

      if not t then
        segments[#segments + 1] = {
          x1 = x, y1 = y,
          x2 = x + dir.x * 0.5, y2 = y + dir.y * 0.5,
        }
        break
      end

      if t.k == "wall" or t.k == "pillar" or (t.k == "gate" and not t.open) then
        segments[#segments + 1] = {
          x1 = x, y1 = y,
          x2 = x + dir.x * 0.5, y2 = y + dir.y * 0.5,
        }
        break
      end

      segments[#segments + 1] = { x1 = x, y1 = y, x2 = nx, y2 = ny }
      x, y = nx, ny

      if t.k == "receiver" then
        lit[y * w.cols + x] = true
        break
      elseif t.k == "mirror" then
        d = beam.reflect[t.m][d]
      elseif t.k == "splitter" then
        rays[#rays + 1] = { x = x, y = y, d = right[d] }
      end
    end
  end

  return { segments = segments, lit = lit, loops = loops }
end

return beam
