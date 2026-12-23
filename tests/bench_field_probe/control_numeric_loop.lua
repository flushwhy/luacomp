-- Control: pure numeric loop, no table field probes.
local s = 0
for i = 1, 400000000 do
  s = s + i
  if s > 1000000000000 then s = s - 1000000000000 end
end
print(string.format("control_numeric_loop\t%.0f", s))
