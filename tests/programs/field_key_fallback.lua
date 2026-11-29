-- Dynamic string keys share the guarded field probe. Check that every
-- non-string key, metatable, missing node, and error still takes the canonical
-- runtime path with ordinary Lua semantics.

local function report(label, f)
  local ok = pcall(f)
  print(label, ok)
end

local empty = {}
report("nil read", function() return empty[nil] end)
report("nil write", function() empty[nil] = 1 end)
report("table key", function() empty[{}] = 1 end)
report("nan key", function() local nan = 0 / 0; return empty[nan] end)

-- Equal content with a fresh string object, including embedded zero bytes.
local baked = { alpha = 10 }
local key = string.sub("alpha", 1, 5)
print("equal read", baked[key], baked.alpha)
baked[key] = 11
print("equal write", baked.alpha)
local binary = string.char(0, 1)
baked[binary] = 7
print("binary key", baked[string.char(0, 1)])

-- Numeric keys keep Lua 5.4 integer/float coercion semantics.
local mixed = {}
mixed[1] = "int"
mixed[1.0] = "float"
mixed["1"] = "string"
print("numeric keys", mixed[1], mixed[1.0], mixed["1"])

-- Many hashed keys force bucket chains. Each read and write uses a freshly
-- built equal-content key, so a colliding initial node must fall back and
-- continue probing until the matching node is found.
local bucket = {}
for i = 1, 256 do bucket["slot" .. i] = i end
local bucketOk = true
for i = 1, 256 do
  local k = "slot" .. i
  if bucket[k] ~= i then bucketOk = false end
  bucket[k] = i + 1000
end
print("bucket collisions", bucketOk, bucket.slot1, bucket[("slot" .. 256)])

-- A metatable keeps __index and __newindex ahead of a raw table hit.
local meta = {
  __index = function(_, name) if name == "missing" then return 42 end end,
  __newindex = function(tbl, name, value) rawset(tbl, "stored", name .. ":" .. value) end,
}
local wrapped = setmetatable({ alpha = 1 }, meta)
print("meta read", wrapped.alpha, wrapped.missing)
wrapped.alpha = 5
wrapped.absent = 6
print("meta write", wrapped.alpha, wrapped.absent, wrapped.stored)

-- The table and key expressions are evaluated once each, in that order.
local order = {}
local function make_table()
  order[#order + 1] = "table"
  return { beta = 3 }
end
local function make_key()
  order[#order + 1] = "key"
  return string.sub("beta", 1, 4)
end
print("order", make_table()[make_key()], table.concat(order, ","))

local function two_keys() return "gamma", "ignored" end
local values = { gamma = 8 }
print("multi return", values[two_keys()])

local function pick(tbl, ...)
  local chosen = select(1, ...)
  return tbl[chosen]
end
print("varargs", pick(values, "gamma", "extra"))
