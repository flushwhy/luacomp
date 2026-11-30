-- Generic for loop over a plain array via ipairs.
local rows = {}
for i = 1, 4000 do rows[i] = i end

local sum = 0
for pass = 1, 40 do
  for i, v in ipairs(rows) do
    sum = sum + v
  end
end
print(sum)
