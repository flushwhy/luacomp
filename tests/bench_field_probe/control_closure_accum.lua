-- Control: closure calls / upvalue mutation, no string field probes.
local function make()
  local n = 0
  return function(x)
    n = n + x
    return n
  end
end
local f = make()
local s = 0
for i = 1, 15000000 do
  s = f(1)
end
print(string.format("control_closure_accum\t%d", s))
