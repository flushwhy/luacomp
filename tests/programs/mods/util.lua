local M = {}
M.name = "util"
local calls = 0
function M.add(a, b) calls = calls + 1; return a + b end
function M.calls() return calls end
print("loading", (...))
return M
