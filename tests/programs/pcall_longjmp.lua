-- Keep the catches in one chain: the later error must still unwind to pcall
-- after earlier catches and successful output have run.
print((pcall(function() return nil + 1 end)))
print(select(2, pcall(error, {code = 7})).code)
print(select(2, pcall(error, "boom", 0)))
print((pcall(function() local t = nil; return t.x end)))
print(xpcall(function() error("bad", 0) end, function(m) return "handled: " .. m end))
local ok, err = pcall(function() assert(false, "assert msg") end)
print(ok, (err:gsub("^.-:%d+: ", "")))
