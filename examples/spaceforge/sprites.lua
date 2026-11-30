local sprites = {}

local function load_image(name)
  local g = love.graphics
  local paths = {
    "assets/" .. name,
    "spaceforge/assets/" .. name,
    "assets/spaceforge/" .. name,
    "examples/spaceforge/assets/" .. name,
    "examples/bin/assets/spaceforge/" .. name
  }
  for _, path in ipairs(paths) do
    if love.filesystem.exists(path) then return g.newImage(path) end
  end
  print("Could not find " .. name .. ". Start the game from examples/spaceforge or the repo root.")
  os.exit(1)
end

function sprites.load()
  local g = love.graphics

  sprites.backdrop = load_image("backdrop.png")
  sprites.hero_sheet = load_image("explorer.png")
  sprites.tile_sheet = load_image("terrain.png")
  sprites.enemy_sheet = load_image("creature.png")

  sprites.hero_w = sprites.hero_sheet:getWidth() / 6
  sprites.hero_h = sprites.hero_sheet:getHeight()
  sprites.hero = {}
  for i = 1, 6 do
    sprites.hero[i] = g.newQuad((i - 1) * sprites.hero_w, 0,
      sprites.hero_w, sprites.hero_h, sprites.hero_sheet:getDimensions())
  end

  sprites.enemy_w = sprites.enemy_sheet:getWidth() / 4
  sprites.enemy_h = sprites.enemy_sheet:getHeight()
  sprites.enemy = {}
  for i = 1, 4 do
    sprites.enemy[i] = g.newQuad((i - 1) * sprites.enemy_w, 0,
      sprites.enemy_w, sprites.enemy_h, sprites.enemy_sheet:getDimensions())
  end

  sprites.tile_w = sprites.tile_sheet:getWidth() / 4
  sprites.tile_h = sprites.tile_sheet:getHeight() / 2
  sprites.tile = {}
  for i = 1, 8 do
    local row = math.floor((i - 1) / 4)
    local col = (i - 1) % 4
    sprites.tile[i] = g.newQuad(col * sprites.tile_w, row * sprites.tile_h,
      sprites.tile_w, sprites.tile_h, sprites.tile_sheet:getDimensions())
  end
end

return sprites
