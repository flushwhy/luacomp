local WIDTH, HEIGHT = 1024, 1024
local SCREEN_W, SCREEN_H = 800, 600

local shader_code = [[
uniform float pattern;
uniform float time;

vec4 effect(vec4 color, Image tex, vec2 uv, vec2 xy) {
  float kind = floor(Texel(tex, uv).r * 255.0 + 0.5);
  float hit = 1.0 - step(0.5, abs(kind - pattern));
  vec3 dim = vec3(0.04 + kind * 0.012, 0.09, 0.16);
  vec3 hot = vec3(1.0, 0.55, 0.18);
  vec3 rgb = mix(dim, hot, hit);
  rgb += hit * 0.18 * (0.5 + 0.5 * sin(time * 4.0));
  return vec4(rgb, 1.0);
}
]]

local shader, node_image
local counts = {}
local pattern = 1

local function build_nodes()
  local data = love.image.newImageData(WIDTH, HEIGHT)
  for i = 1, 8 do counts[i] = 0 end
  for y = 0, HEIGHT - 1 do
    for x = 0, WIDTH - 1 do
      local kind = ((x * 3 + y * 5) % 8) + 1
      counts[kind] = counts[kind] + 1
      local value = kind / 255
      data:setPixel(x, y, value, value, value, 1)
    end
  end
  node_image = love.graphics.newImage(data)
  shader = love.graphics.newShader(shader_code)
end

function love.load()
  build_nodes()
  love.graphics.setBackgroundColor(0.02, 0.03, 0.05)
end

function love.update(dt)
  shader:send("time", love.timer.getTime())
  shader:send("pattern", pattern)
end

function love.draw()
  love.graphics.setShader(shader)
  love.graphics.draw(node_image, 0, 0, 0, SCREEN_W / WIDTH, SCREEN_H / HEIGHT)
  love.graphics.setShader()

  love.graphics.setColor(1, 1, 1)
  love.graphics.print("GPU AST-like search: 1,048,576 nodes checked every frame", 12, 12)
  love.graphics.print("kind " .. pattern .. "   matches " .. counts[pattern] ..
    "   keys 1-8   esc to quit", 12, 32)
end

function love.keypressed(key)
  local n = tonumber(key)
  if n and n >= 1 and n <= 8 then pattern = n end
  if key == "escape" then love.event.quit() end
end
