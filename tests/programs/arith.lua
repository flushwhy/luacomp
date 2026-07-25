print(1 + 2, 7 // 2, -7 // 2, 7 % 3, -7 % 3, 7 % -3, 2 ^ 10, 10 / 4)
print(7.5 // 2, -7.5 % 2, 1e15, 2^53, 10 / 2, 3 - -2)
print(9223372036854775807 + 1, -(-3), 0x10, 5 // 0.0, -5 // 0.0)
print(1 == 1.0, 1 < 1.5, 2 <= 2.0, "a" < "b", "abc" == "abc", nil == false, 1 ~= 2)
print(1 and 2, nil and 1, false or "x", nil or false, not nil, not 0)
print("n=" .. 5 .. " f=" .. 1.5 .. " " .. 2^63, #"hello")
for i = 10, 1, -3 do print(i) end
for i = 1, 3 do
  for j = 1, 3 do
    if j == 2 then break end
    print(i, j)
  end
end
local n = 0
while n < 3 do n = n + 1 end
print(n)
repeat n = n - 1 until n <= 0
print(n)
for x = 1.0, 2 do print(x) end
for i = 1, 0 do print("never") end
for i = 1, 2.5 do print(i) end
if n == 0 then print("zero") elseif n == 1 then print("one") else print("other") end
print(0.1 + 0.2, 100 // 1e0, 2^-1, -2^2)
