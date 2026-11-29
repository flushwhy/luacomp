-- Error paths allocate messages and unwind through pcall repeatedly.
local function attempt(label, f)
  local ok, err = pcall(f)
  print(label, ok, err)
end

attempt("nil-arith", function() local n; return n + 1 end)
attempt("index", function() local t = {}; return t.a.b end)
attempt("custom", function() error("boom") end)
attempt("assert", function() assert(false, "nope") end)
for i = 1, 50 do
  local ok, err = pcall(error, "iteration " .. i)
  if not ok and err == nil then print("unexpected") end
end
local ok, a, b = pcall(function() return 1, 2 end)
print(ok, a, b)
