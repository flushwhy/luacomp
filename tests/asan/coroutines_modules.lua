-- Coroutine stacks and require/package.loaded lifetime churn.
local worker = require("mods.worker")
local cos = {}
for i = 1, 12 do cos[i] = coroutine.create(worker.make(i)) end
local yielded = 0
local returned = 0
for round = 1, 6 do
  for i = 1, 12 do
    local ok, value = coroutine.resume(cos[i])
    if not ok then print("resume failed", value); return end
    if round <= 5 then yielded = yielded + value else returned = returned + value end
  end
  if round % 2 == 0 then collectgarbage() end
end
print(yielded, returned)
print(coroutine.status(cos[1]))
print(require("mods.worker") == worker)
