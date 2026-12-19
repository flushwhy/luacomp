-- File IO: open/read/write/seek/flush/lines/close
local f = assert(io.open("fileio.tmp", "w"))
print(io.type(f))
f:write("line1\n", "line2\n", 42, "\n")
print(f:flush() == f, f:seek())
f:close()
print(io.type(f))

local g = assert(io.open("fileio.tmp", "r"))
print(g:read("l"))
print(g:read("l"))
print(g:read("n"))
print(g:read("a") == "\n")
print(g:read("l"))
g:close()

local h = assert(io.open("fileio.tmp", "a"))
h:write("appended\n")
h:flush()
print(h:seek("end"))
h:close()

print(io.open("no-such-file-here-1234", "r"))

local ok, err = pcall(function() g:close() end)
print(ok, err)

print(io.type(5), io.type({}), io.type(io.stdout), io.type(io.stderr))

local m = assert(io.open("fileio.tmp"))
for line in m:lines() do print("L:" .. line) end
m:close()

local c = assert(io.open("fileio.tmp"))
print(c:read(4) == "line", #c:read(4), #c:read(2))
c:close()

local s = assert(io.open("fileio.tmp"))
print(s:seek("set", 6))
print(s:read("l"))
s:close()
os.remove("fileio.tmp")
