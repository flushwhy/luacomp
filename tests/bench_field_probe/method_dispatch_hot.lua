-- Hot method dispatch via string field (obj:inc()).
local obj = {v = 0, step = 1}
function obj:inc()
  self.v = self.v + self.step
end
local s = 0
for i = 1, 10000000 do
  obj:inc()
  s = s + obj.v
end
print(string.format("method_dispatch_hot\t%d\t%d", obj.v, s))
