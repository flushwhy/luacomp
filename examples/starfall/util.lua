local util = {}
local atan2 = math.atan2 or math.atan

function util.clamp(v, lo, hi)
  if v < lo then return lo end
  if v > hi then return hi end
  return v
end

function util.angle(ax, ay, bx, by) return atan2(by - ay, bx - ax) end
function util.dist2(ax, ay, bx, by) return (bx - ax) * (bx - ax) + (by - ay) * (by - ay) end

function util.text(font, str, x, y, r, g, b, a)
  love.graphics.setFont(font)
  love.graphics.setColor(0, 0, 0, (a or 1) * 0.6)
  love.graphics.print(str, x + 1, y + 1)
  love.graphics.setColor(r or 1, g or 1, b or 1, a or 1)
  love.graphics.print(str, x, y)
end

return util
