local cos = {}
for i = 1, 100 do
  cos[i] = coroutine.create(function()
    local mine = {id = i, data = {}}
    for k = 1, 20 do mine.data[k] = {k, "s" .. k .. "x" .. i} end
    local check = 0
    for round = 1, 30 do
      coroutine.yield(round)
      for k = 1, 20 do check = check + mine.data[k][1] + #mine.data[k][2] end
      local junk = {}
      for k = 1, 200 do junk[k] = {k} end
    end
    return check + mine.id
  end)
end
local total = 0
for round = 1, 31 do
  for i = 1, 100 do
    local ok, v = coroutine.resume(cos[i])
    if round == 31 then total = total + v end
  end
  if round % 5 == 0 then collectgarbage() end
end
print(total)
print(coroutine.status(cos[1]))
