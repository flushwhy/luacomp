local util = require("mods.util")
local circle = require "mods.shapes.circle"
local shapes = require("mods.shapes")
print(util.add(2, 3), util.name, circle.area(2) > 12, shapes.kind)
print(require("mods.util") == util, package.loaded["mods.util"] == util)
print(util.calls())
print((pcall(require, "nope.missing")))
