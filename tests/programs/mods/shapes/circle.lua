local util = require("mods.util")
local C = {}
function C.area(r) return util.add(0, 3.14159 * r * r) end
return C
