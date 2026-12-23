-- field_call_scalars style: read numeric fields, compute in loop.
local t = {a = 1.5, b = 2.5, c = 3.0}
local sum = 0.0
for i = 1, 12000000 do
  local x = t.a * t.b + t.c
  sum = sum + x + t.a
  t.a = t.a + 0.000001
  if t.a > 2.0 then t.a = 1.5 end
end
print(string.format("field_call_scalars_loop\t%.6f\t%.6f", t.a, sum))
