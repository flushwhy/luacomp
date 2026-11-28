-- Isometric renderer. Everything is drawn with polygons, circles and lines,
-- so the game needs no image files. Tiles, beams and the player share one
-- depth-sorted list: a wall in front of a beam covers it, a floor in front of
-- a wall covers the wall's base, and so on.

local iso = require("iso")
local beam = require("beam")

local g = love.graphics

local render = {}
render.W, render.H = 960, 640

local W, H = render.W, render.H

local pal = {
  floor_a   = { 0.150, 0.180, 0.240 },
  floor_b   = { 0.128, 0.155, 0.210 },
  floor_line = { 0.220, 0.260, 0.340 },
  chasm     = { 0.028, 0.045, 0.095 },
  chasm_lip = { 0.120, 0.240, 0.320 },
  wall_r    = { 0.245, 0.265, 0.345 },
  wall_l    = { 0.180, 0.200, 0.275 },
  wall_top  = { 0.390, 0.415, 0.510 },
  wall_line = { 0.095, 0.110, 0.160 },
  pillar    = { 0.300, 0.320, 0.400 },
  mirror    = { 0.560, 0.720, 0.860 },
  mirror_hi = { 0.880, 0.960, 1.000 },
  gold      = { 1.000, 0.820, 0.380 },
  gold_dim  = { 0.560, 0.420, 0.180 },
  crystal   = { 0.430, 0.290, 0.720 },
  crystal_lit = { 0.520, 0.940, 1.000 },
  gate_shut = { 0.380, 0.230, 0.190 },
  gate_open = { 0.230, 0.560, 0.440 },
  exit_glow = { 0.350, 0.900, 0.750 },
  player    = { 0.860, 0.760, 0.960 },
  player_dk = { 0.330, 0.260, 0.540 },
  beam      = { 0.520, 0.840, 1.000 },
  white     = { 1.000, 1.000, 1.000 },
}

local function col(c, a)
  g.setColor(c[1], c[2], c[3], a or 1)
end

local function fill_diamond(x, y, z, ox, oy, c, a)
  col(c, a)
  g.polygon("fill", iso.corners(x, y, z, ox, oy))
end

local function line_diamond(x, y, z, ox, oy, c, a)
  col(c, a)
  g.polygon("line", iso.corners(x, y, z, ox, oy))
end

-- ---------------------------------------------------------------- background

local bands = 24
local dust = {}

function render.init()
  math.randomseed(7)
  for i = 1, 56 do
    dust[i] = {
      x = math.random() * W,
      y = math.random() * H,
      v = 4 + math.random() * 12,
      r = 0.4 + math.random() * 1.6,
      a = 0.08 + math.random() * 0.22,
      p = math.random() * 6.283,
    }
  end
end

function render.update(dt)
  for _, d in ipairs(dust) do
    d.y = d.y - d.v * dt
    d.p = d.p + dt
    if d.y < -6 then
      d.y = H + 6
      d.x = math.random() * W
    end
  end
end

local function draw_background()
  for i = 0, bands - 1 do
    local t = i / (bands - 1)
    g.setColor(0.040 + 0.020 * (1 - t), 0.050 + 0.024 * (1 - t), 0.095 + 0.040 * (1 - t))
    g.rectangle("fill", 0, i * (H / bands), W, H / bands + 1)
  end
  g.setBlendMode("add")
  g.setColor(0.10, 0.16, 0.30, 0.13)
  g.ellipse("fill", W / 2, H / 2 + 40, W * 0.38, H * 0.30)
  g.setBlendMode("alpha")
end

local function draw_dust()
  g.setBlendMode("add")
  for _, d in ipairs(dust) do
    g.setColor(0.60, 0.76, 1.00, d.a * (0.55 + 0.45 * math.sin(d.p)))
    g.circle("fill", d.x, d.y, d.r)
  end
  g.setBlendMode("alpha")
end

-- -------------------------------------------------------------------- tiles

local function draw_chasm(x, y, ox, oy, time)
  fill_diamond(x, y, -11, ox, oy, pal.chasm)
  local cx, cy = iso.center(x, y, -11, ox, oy)
  local hw, hh = iso.half_w * 0.68, iso.half_h * 0.68
  col(pal.chasm_lip, 0.16 + 0.06 * math.sin(time * 1.7 + x * 0.8 + y))
  g.polygon("fill", cx, cy - hh, cx + hw, cy, cx, cy + hh, cx - hw, cy)
  line_diamond(x, y, -11, ox, oy, pal.chasm_lip, 0.25)
end

local function draw_wall(x, y, ox, oy, h)
  local cx, cy = iso.center(x, y, 0, ox, oy)
  local hw, hh = iso.half_w, iso.half_h

  fill_diamond(x, y, 0, ox, oy, pal.wall_line)

  -- left face, from the west corner to the south corner
  col(pal.wall_l)
  g.polygon("fill",
    cx - hw, cy - h,
    cx, cy + hh - h,
    cx, cy + hh,
    cx - hw, cy)

  -- right face, from the south corner to the east corner
  col(pal.wall_r)
  g.polygon("fill",
    cx, cy + hh - h,
    cx + hw, cy - h,
    cx + hw, cy,
    cx, cy + hh)

  -- top face
  col(pal.wall_top)
  g.polygon("fill",
    cx, cy - hh - h,
    cx + hw, cy - h,
    cx, cy + hh - h,
    cx - hw, cy - h)

  col(pal.wall_line, 0.7)
  g.polygon("line",
    cx, cy - hh - h,
    cx + hw, cy - h,
    cx, cy + hh - h,
    cx - hw, cy - h)
end

local function draw_pillar(x, y, ox, oy, time)
  local cx, cy = iso.center(x, y, 0, ox, oy)
  local rw, rh = 11, 6
  local h = 34

  col(pal.wall_l)
  g.ellipse("fill", cx, cy, rw, rh)
  col(pal.pillar)
  g.rectangle("fill", cx - rw, cy - h, rw * 2, h)
  col(pal.wall_top)
  g.ellipse("fill", cx, cy - h, rw, rh)
  col(pal.wall_line, 0.6)
  g.ellipse("line", cx, cy - h, rw, rh)
  col(pal.gold, 0.55 + 0.15 * math.sin(time * 2 + x))
  g.circle("fill", cx, cy - h + 10, 2.5)
end

local function draw_mirror(x, y, m, ox, oy, hover, time)
  local cx, cy = iso.center(x, y, 0, ox, oy)
  local hw, hh = iso.half_w, iso.half_h
  local h = 20

  col(pal.mirror, 0.08 + (hover and 0.12 or 0))
  g.polygon("fill", iso.corners(x, y, 0, ox, oy))

  if m == "/" then
    local x1, y1 = cx - hw * 0.62, cy
    local x2, y2 = cx + hw * 0.62, cy
    col(pal.mirror, 0.88)
    g.polygon("fill", x1, y1 - h, x2, y2 - h, x2, y2, x1, y1)
    col(pal.mirror_hi)
    g.setLineWidth(1.5)
    g.line(x1, y1 - h, x2, y2 - h)
    g.setLineWidth(1)
  else
    local x1, y1 = cx, cy - hh * 0.62
    local x2, y2 = cx, cy + hh * 0.62
    col(pal.mirror, 0.88)
    g.polygon("fill", x1 - 3, y1 - h, x2 + 3, y2 - h, x2 + 3, y2, x1 - 3, y1)
    col(pal.mirror_hi)
    g.setLineWidth(1.5)
    g.line(x1 - 3, y1 - h, x2 + 3, y2 - h)
    g.setLineWidth(1)
  end

  g.setBlendMode("add")
  col(pal.beam, 0.10 + 0.04 * math.sin(time * 3 + x + y))
  g.circle("fill", cx, cy - h * 0.6, 13)
  g.setBlendMode("alpha")

  col(pal.gold, 0.85)
  g.circle("fill", cx, cy, 2)
end

local function draw_receiver(x, y, lit, ox, oy, time)
  local cx, cy = iso.center(x, y, 0, ox, oy)
  local h = 26
  if lit then h = h + math.sin(time * 5 + x) * 2 end

  col(pal.wall_l)
  g.ellipse("fill", cx, cy, 11, 5)

  local c = lit and pal.crystal_lit or pal.crystal
  col(c, lit and 0.96 or 0.62)
  g.polygon("fill", cx, cy - h, cx + 7, cy - 10, cx, cy - 2, cx - 7, cy - 10)

  if lit then
    g.setBlendMode("add")
    col(pal.crystal_lit, 0.22 + 0.06 * math.sin(time * 4))
    g.circle("fill", cx, cy - 13, 15)
    g.setBlendMode("alpha")
  end
end

local function draw_source(x, y, dir, ox, oy, time)
  local cx, cy = iso.center(x, y, 0, ox, oy)
  local pulse = 0.5 + 0.5 * math.sin(time * 3)

  col(pal.wall_l)
  g.ellipse("fill", cx, cy, 12, 6)

  g.setBlendMode("add")
  col(pal.gold, 0.18 + 0.10 * pulse)
  g.circle("fill", cx, cy - 18, 17)
  g.setBlendMode("alpha")

  col(pal.gold)
  g.circle("fill", cx, cy - 18, 7)
  col(pal.white)
  g.circle("fill", cx, cy - 18, 3)

  local d = beam.dirs[dir]
  local ax = cx + (d.x - d.y) * 13
  local ay = cy + (d.x + d.y) * 7
  col(pal.gold, 0.85)
  g.setLineWidth(2)
  g.line(cx, cy, ax, ay)
  g.setLineWidth(1)
  g.circle("fill", ax, ay, 2.5)
end

local function draw_splitter(x, y, ox, oy, time)
  local cx, cy = iso.center(x, y, 0, ox, oy)
  col(pal.wall_l)
  g.ellipse("fill", cx, cy, 11, 5)
  col(pal.crystal)
  g.polygon("fill", cx, cy - 22, cx + 10, cy - 6, cx - 10, cy - 6)
  col(pal.crystal_lit, 0.9)
  g.line(cx, cy - 22, cx, cy - 6)
  g.setBlendMode("add")
  col(pal.crystal_lit, 0.13 + 0.05 * math.sin(time * 2.5))
  g.circle("fill", cx, cy - 12, 14)
  g.setBlendMode("alpha")
end

local function draw_gate(x, y, open, ox, oy, time)
  local cx, cy = iso.center(x, y, 0, ox, oy)
  local h = open and 5 or 23

  fill_diamond(x, y, 0, ox, oy, open and pal.gate_open or pal.gate_shut, 0.9)
  col(pal.wall_line)
  for i = -2, 2 do
    g.rectangle("fill", cx + i * 9 - 1, cy - h, 2, h)
  end
  if open then
    g.setBlendMode("add")
    col(pal.exit_glow, 0.16 + 0.06 * math.sin(time * 3))
    g.circle("fill", cx, cy - 4, 18)
    g.setBlendMode("alpha")
  end
end

local function draw_exit(x, y, ox, oy, time)
  local cx, cy = iso.center(x, y, 0, ox, oy)
  local pulse = 0.5 + 0.5 * math.sin(time * 2.5)

  g.setBlendMode("add")
  col(pal.exit_glow, 0.10 + 0.10 * pulse)
  g.circle("fill", cx, cy - 6, 26)
  g.setBlendMode("alpha")

  col(pal.exit_glow, 0.85)
  g.polygon("line", iso.corners(x, y, 0, ox, oy))
  local hw, hh = iso.half_w * 0.5, iso.half_h * 0.5
  col(pal.exit_glow, 0.45 + 0.15 * pulse)
  g.polygon("fill", cx, cy - hh, cx + hw, cy, cx, cy + hh, cx - hw, cy)
end

-- ------------------------------------------------------------------- beams

local function draw_beam(seg, ox, oy, time)
  local x1, y1 = iso.center(seg.x1, seg.y1, iso.beam_z, ox, oy)
  local x2, y2 = iso.center(seg.x2, seg.y2, iso.beam_z, ox, oy)
  local a = 0.82 + 0.18 * math.sin(time * 8)

  g.setBlendMode("add")
  col(pal.beam, 0.09 * a)
  g.setLineWidth(10)
  g.line(x1, y1, x2, y2)
  col(pal.beam, 0.20 * a)
  g.setLineWidth(4)
  g.line(x1, y1, x2, y2)
  col(pal.white, 0.80 * a)
  g.setLineWidth(1.5)
  g.line(x1, y1, x2, y2)
  g.setLineWidth(1)
  col(pal.beam, 0.45 * a)
  g.circle("fill", x2, y2, 2.5)
  g.setBlendMode("alpha")
end

-- ------------------------------------------------------------------ player

local function draw_player(px, py, facing, ox, oy, st)
  local cx, cy = iso.center(px, py, 0, ox, oy)
  local moving = st.anim ~= nil
  local bob = moving and math.sin(st.time * 18) * 2 or 0
  local y = cy - 18 + bob

  col({ 0, 0, 0 }, 0.32)
  g.ellipse("fill", cx, cy + 2, 12, 6)

  col(pal.player_dk)
  g.polygon("fill", cx, y - 14, cx + 10, y + 8, cx, y + 4, cx - 10, y + 8)

  col(pal.player)
  g.circle("fill", cx, y - 16, 5)

  local d = beam.dirs[facing]
  local sx = cx + (d.x - d.y) * 7 + 6
  local sy = cy + (d.x + d.y) * 4 - 20
  col(pal.gold_dim)
  g.setLineWidth(2)
  g.line(cx + 5, y - 2, sx, sy)
  g.setLineWidth(1)

  g.setBlendMode("add")
  col(pal.gold, 0.25)
  g.circle("fill", sx, sy, 6)
  g.setBlendMode("alpha")
  col(pal.gold)
  g.circle("fill", sx, sy, 2.5)
end

-- ------------------------------------------------------------- world drawing

local function draw_tile(w, x, y, st)
  local t = w:get(x, y)
  local ox, oy = w.ox, w.oy

  if t.k == "chasm" then
    draw_chasm(x, y, ox, oy, st.time)
    return
  end

  local c = ((x + y) % 2 == 0) and pal.floor_a or pal.floor_b
  fill_diamond(x, y, 0, ox, oy, c)
  line_diamond(x, y, 0, ox, oy, pal.floor_line, 0.30)

  if t.k == "wall" then
    local h = iso.wall_h
    if y == w.rows - 1 or x == w.cols - 1 then h = 7 end
    draw_wall(x, y, ox, oy, h)
  elseif t.k == "pillar" then
    draw_pillar(x, y, ox, oy, st.time)
  elseif t.k == "mirror" then
    local hover = st.hover and st.hover.x == x and st.hover.y == y
    draw_mirror(x, y, t.m, ox, oy, hover, st.time)
  elseif t.k == "receiver" then
    draw_receiver(x, y, w.lit[y * w.cols + x], ox, oy, st.time)
  elseif t.k == "source" then
    draw_source(x, y, t.dir, ox, oy, st.time)
  elseif t.k == "splitter" then
    draw_splitter(x, y, ox, oy, st.time)
  elseif t.k == "gate" then
    draw_gate(x, y, t.open, ox, oy, st.time)
  elseif t.k == "exit" then
    draw_exit(x, y, ox, oy, st.time)
  end
end

local function draw_flashes(w, st)
  g.setBlendMode("add")
  for _, f in ipairs(st.flash) do
    local cx, cy = iso.center(f.x, f.y, 12, w.ox, w.oy)
    local r = 6 + (1 - f.t) * 32
    col(pal.crystal_lit, f.t * 0.45)
    g.circle("fill", cx, cy, r)
  end
  g.setBlendMode("alpha")
end

local function draw_hover(w, st)
  if not st.hover then return end
  local x, y = st.hover.x, st.hover.y
  local t = w:get(x, y)
  if not t then return end
  local c = pal.mirror_hi
  if t.k == "mirror" then c = pal.gold end
  col(c, 0.12)
  g.polygon("fill", iso.corners(x, y, 0, w.ox, w.oy))
  col(c, 0.55)
  g.polygon("line", iso.corners(x, y, 0, w.ox, w.oy))
end

function render.draw(w, st)
  draw_background()
  draw_dust()

  local list = {}
  for y = 0, w.rows - 1 do
    for x = 0, w.cols - 1 do
      list[#list + 1] = { depth = x + y, kind = "tile", x = x, y = y }
    end
  end

  for _, s in ipairs(w.segments) do
    local d = math.max(s.x1 + s.y1, s.x2 + s.y2) + 0.02
    list[#list + 1] = { depth = d, kind = "beam", seg = s }
  end

  local ax, ay = w.player.x, w.player.y
  if st.anim then
    local t = st.anim.t
    if t > 1 then t = 1 end
    ax = st.anim.fx + (st.anim.tx - st.anim.fx) * t
    ay = st.anim.fy + (st.anim.ty - st.anim.fy) * t
  end
  list[#list + 1] = { depth = ax + ay + 0.2, kind = "player" }

  table.sort(list, function(a, b) return a.depth < b.depth end)

  for _, item in ipairs(list) do
    if item.kind == "tile" then
      draw_tile(w, item.x, item.y, st)
    elseif item.kind == "beam" then
      draw_beam(item.seg, w.ox, w.oy, st.time)
    else
      draw_player(ax, ay, w.player.facing, w.ox, w.oy, st)
    end
  end

  draw_flashes(w, st)
  draw_hover(w, st)
end

function render.layout(w)
  local cols, rows = w.cols, w.rows
  local bh = (cols + rows) * iso.half_h + iso.wall_h
  local top = 112
  local avail = H - top - 42
  w.ox = W / 2 - ((cols - 1) - (rows - 1)) * iso.half_w / 2
  w.oy = top + math.max(0, (avail - bh) / 2) + iso.half_h
end

return render
