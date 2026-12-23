-- String ops control: concat/format/sub in a loop (no field-probe table string-key churn beyond locals).
local s = "hello"
local n = 0
for i = 1, 1500000 do
  s = "h" .. "ello" .. i % 10
  n = n + #s
  if i % 100000 == 0 then s = string.sub(s, 1, 3) end
end
print(string.format("control_string_ops\t%d\t%d", n, #s))
