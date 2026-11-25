local sprites = {}

function sprites.load()
  local g = love.graphics

  sprites.backdrop = g.newImage("assets/backdrop.png")
  sprites.hero_sheet = g.newImage("assets/explorer.png")
  sprites.tile_sheet = g.newImage("assets/terrain.png")
  sprites.enemy_sheet = g.newImage("assets/creature.png")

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
