local width, height, maxIter = 78, 32, 200
local chars = " .:-=+*#%@"
local rows, inside = {}, 0
for py = 0, height - 1 do
  local line = {}
  local ci = (py / height) * 2.4 - 1.2
  for px = 0, width - 1 do
    local cr = (px / width) * 3.5 - 2.5
    local zr, zi, n = 0, 0, 0
    while n < maxIter and zr * zr + zi * zi <= 4 do
      zr, zi = zr * zr - zi * zi + cr, 2 * zr * zi + ci
      n = n + 1
    end
    if n == maxIter then inside = inside + 1 end
    line[#line + 1] = chars:sub(n % #chars + 1, n % #chars + 1)
  end
  rows[#rows + 1] = table.concat(line)
end
print(table.concat(rows, "\n"))
print("inside:", inside)
local total = 0
for py = 0, 399 do
  for px = 0, 399 do
    local cr, ci = px / 400 * 3.5 - 2.5, py / 400 * 2.4 - 1.2
    local zr, zi, n = 0, 0, 0
    while n < 500 and zr * zr + zi * zi <= 4 do
      zr, zi = zr * zr - zi * zi + cr, 2 * zr * zi + ci
      n = n + 1
    end
    total = total + n
  end
end
print("iterations:", total)
