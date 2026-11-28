local t = {
  10, 20, "three", true,
  id = 7, name = "vault", active = false,
  [7] = "seven", [2.5] = "half", [true] = "yes",
  nested = { x = 1, y = { z = 3 } },
  [1] = "one"
}

print(t[1], t[2], t[3], t[4])
print(t.id, t.name, t.active)
print(t[7], t[2.5], t[true])
print(t.nested.x, t.nested.y.z)

t.id = 9
t.nested.y.z = 4
print(t.id, t.nested.y.z)

local u = { 1, 2, 3, 4, 5 }
print(#u, u[5])

local v = { a = nil, b = 2 }
print(v.a == nil, v.b)
