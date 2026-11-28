-- Measures array get/set without much surrounding arithmetic.
local box = { 0 }
local seen = 0
local i = 1
while i <= 1000000 do
  box[1] = i
  seen = box[1]
  i = i + 1
end
print(seen)
