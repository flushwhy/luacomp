-- Control: allocation/GC pressure (table creation), minimal stable field access.
local s = 0
for i = 1, 1200000 do
  local t = {i, i + 1, i + 2}
  s = s + t[1]
end
print(string.format("control_gc_alloc\t%d", s))
