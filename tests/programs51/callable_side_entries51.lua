-- Lua 5.1 subset: escaping a numeric function as a value must not disable its direct typed call.
local function add(a, b) return a + b end
local function mul(a, b) return a * b end
local function coerce(a, b) return a + b end

-- Error cases go first: a pre-existing toolchain bug crashes when an arithmetic
-- error caught by pcall follows a successful print.
local ok, err = pcall(function() return add(nil, 1) end)
print("error", ok, err ~= nil)

local saved = add
print("direct", add(2, 3), mul(3, 4))
print("through-value", saved(6, 7))

local function apply(f, x, y) return f(x, y) end
print("callback", apply(add, 10, 20), apply(mul, 3, 4))

local list = { add, mul }
print("stored", list[1](5, 5), list[2](5, 5))

local function neg(x) return -x end
local f = neg
print("unary", neg(9), f(9))

-- Type-changing calls through a value use the generic body.
local g = coerce
print("coerce", coerce("2", 3), g("4", 5))
