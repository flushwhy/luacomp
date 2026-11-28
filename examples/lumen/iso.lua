-- Isometric projection and picking.
-- Grid space: x grows toward the screen's lower right, y toward the lower left.
-- Screen space: a tile is a 64x32 diamond.

local iso = {}

iso.tile_w = 64
iso.tile_h = 32
iso.half_w = 32
iso.half_h = 16
iso.wall_h = 26
iso.beam_z = 13

function iso.project(gx, gy, z, ox, oy)
  return ox + (gx - gy) * iso.half_w,
         oy + (gx + gy) * iso.half_h - (z or 0)
end

function iso.unproject(px, py, ox, oy)
  local x = (px - ox) / iso.half_w
  local y = (py - oy) / iso.half_h
  return (y + x) * 0.5, (y - x) * 0.5
end

-- The inverse projection is exact for floor diamonds: rounding the
-- fractional grid coordinate lands on the tile under the cursor.
function iso.pick(px, py, ox, oy, cols, rows)
  local fx, fy = iso.unproject(px, py, ox, oy)
  local gx = math.floor(fx + 0.5)
  local gy = math.floor(fy + 0.5)
  if gx < 0 or gy < 0 or gx >= cols or gy >= rows then
    return nil
  end
  return gx, gy
end

-- Top face corners, clockwise from north: n, e, s, w.
-- Returned as eight numbers so a call can feed love.graphics.polygon directly.
function iso.corners(gx, gy, z, ox, oy)
  local cx, cy = iso.project(gx, gy, z, ox, oy)
  return cx, cy - iso.half_h,
         cx + iso.half_w, cy,
         cx, cy + iso.half_h,
         cx - iso.half_w, cy
end

function iso.center(gx, gy, z, ox, oy)
  return iso.project(gx, gy, z, ox, oy)
end

return iso
