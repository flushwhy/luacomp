local M = {}
function M.make(id)
  return function()
    for round = 1, 5 do
      local data = {}
      for i = 1, 20 do data[i] = id .. ":" .. round .. ":" .. i end
      coroutine.yield(#table.concat(data, ""))
    end
    return id + 5
  end
end
return M
