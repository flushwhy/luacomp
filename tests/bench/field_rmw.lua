-- Repeated field read-modify-write on a plain table.
local entity = { hp = 0 }
for i = 1, 60000 do
  entity.hp = entity.hp + 1
end
print(entity.hp)
