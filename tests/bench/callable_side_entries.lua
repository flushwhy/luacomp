-- Escaped numeric functions: direct calls use the typed side entry, value calls
-- keep the generic closure path. Loop variables are inferred numeric, so the
-- direct calls take the scalar path.
local function mul(a, b) return a * b end
local keep = mul
local total = 0
for pass = 1, 192 do
  for i = 1, 1024 do
    total = total + mul(i, pass)
  end
end
print(total, keep(0, 1))
