-- Compiler-specialized ipairs with canonical fallback retained.
local t = { 10, 20, 30 }
for i, v in ipairs(t) do
  print(i, v)
end

local hole = { 1, nil, 3 }
for i, v in ipairs(hole) do
  print("hole", i, v)
end

local meta = { 1 }
local seen = {}
setmetatable(meta, {
  __index = function(_, key)
    seen[#seen + 1] = key
    if key == 2 then return 22 end
    return nil
  end
})
for i, v in ipairs(meta) do
  print("meta", i, v)
end
print("indexed", table.concat(seen, ","))

local added = { 1 }
for i, v in ipairs(added) do
  print("added", i, v)
  if i == 1 then
    setmetatable(added, {
      __index = function(_, key) if key == 2 then return 99 end end
    })
  end
end

local alias = ipairs
for i, v in alias(t) do
  if i == 2 then break end
  print("alias", i, v)
end

local saved = ipairs
ipairs = function(tbl)
  return function(_, i)
    i = i + 1
    if i <= 2 then return i, tbl[i] + 100 end
  end, tbl, 0
end
for i, v in ipairs(t) do
  print("custom", i, v)
end
ipairs = saved
