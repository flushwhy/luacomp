-- Pool and lifecycle helpers for Powderline entities. The swap-remove kill is
-- shared so callers can guard identity when a kill happens during iteration.

local ecs = {}

ecs.pool = {}
ecs.finalized = 0
ecs.next_id = 1

local Entity = {}
Entity.__index = Entity

function Entity.__gc()
  ecs.finalized = ecs.finalized + 1
end

function ecs.new(kind, fields)
  local entity = {
    id = ecs.next_id,
    kind = kind,
    alive = true,
    x = 0,
    y = 0,
    hp = 0,
  }
  ecs.next_id = ecs.next_id + 1
  for key, value in pairs(fields or {}) do
    entity[key] = value
  end
  return setmetatable(entity, Entity)
end

function ecs.add(entity)
  ecs.pool[#ecs.pool + 1] = entity
  return entity
end

function ecs.kill_ent(index)
  local entity = ecs.pool[index]
  if not entity or not entity.alive then return false end

  entity.alive = false
  local last = #ecs.pool
  ecs.pool[index] = ecs.pool[last]
  ecs.pool[last] = nil
  return true
end

function ecs.index_of(entity)
  for index = 1, #ecs.pool do
    if ecs.pool[index] == entity then return index end
  end
  return nil
end

function ecs.count(kind)
  local count = 0
  for index = 1, #ecs.pool do
    local entity = ecs.pool[index]
    if not kind or entity.kind == kind then count = count + 1 end
  end
  return count
end

function ecs.clear()
  ecs.next_id = 1
  for index = #ecs.pool, 1, -1 do
    local entity = ecs.pool[index]
    if entity then entity.alive = false end
    ecs.pool[index] = nil
  end
end

return ecs
