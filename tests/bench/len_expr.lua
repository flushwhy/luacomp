-- Repeated #table expressions on a plain array.
local rows = {}
for i = 1, 2000 do rows[i] = i end

local total = 0
for pass = 1, 50 do
  for i = 1, 200 do
    total = total + #rows
  end
end
print(total)
