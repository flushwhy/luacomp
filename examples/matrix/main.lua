local N = 120
local function make(n, f) local m = {} for i = 1, n do m[i] = {} for j = 1, n do m[i][j] = f(i, j) end end return m end

local a = make(N, function(i, j) return (i + j) % 7 / 7 + 0.5 end)
local b = make(N, function(i, j) return (i * j) % 5 / 5 - 0.25 end)

local function mul(x, y)
  local n = #x
  local r = {}
  for i = 1, n do
    local xi, ri = x[i], {}
    for j = 1, n do
      local s = 0
      for k = 1, n do s = s + xi[k] * y[k][j] end
      ri[j] = s
    end
    r[i] = ri
  end
  return r
end

local c = mul(a, b)
for _ = 1, 3 do c = mul(c, b) end
local trace, total = 0, 0
for i = 1, N do
  trace = trace + c[i][i]
  for j = 1, N do total = total + c[i][j] end
end
print(string.format("trace %.6e", trace))
print(string.format("sum %.6e", total))
