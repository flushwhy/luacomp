-- Dynamic aliases and table-stored callbacks exercise fixed-arity call adapters.
local function mul(a, b) return a * b end
local function apply(f, a, b) return f(a, b) end

local saved = mul
local t = { f = mul }
local total = 0
for pass = 1, 192 do
  for i = 1, 1024 do
    total = total + apply(saved, i, pass)
    total = total + t.f(i, pass)
  end
end
print(total, apply(saved, 0, 1))
