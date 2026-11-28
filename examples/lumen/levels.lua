-- Level data. One character per tile:
--   .  floor          #  wall           o  pillar        ~  chasm
--   /  mirror /       \  mirror \       *  prism
--   =  sunstone       >  source east    <  west   ^  north   v  south
--   G  gate           X  exit           @  player start

local levels = {
  {
    name = "First Light",
    hint = "Click a mirror to turn the beam. Light the sunstone, then reach the gate.",
    map = {
      "#########",
      "#...=...#",
      "#.......#",
      "#.>.\\...#",
      "#...@.GX#",
      "#########",
    },
  },
  {
    name = "Double Bend",
    hint = "One mirror turns the light. Two mirrors aim it.",
    map = {
      "###########",
      "#.........#",
      "#....\\=...#",
      "#.........#",
      "#.>..\\....#",
      "#.........#",
      "#....@..GX#",
      "###########",
    },
  },
  {
    name = "Prism",
    hint = "A prism splits the light. Feed both sunstones.",
    map = {
      "###########",
      "#.........#",
      "#.........#",
      "#.>.../...#",
      "#.........#",
      "#..=..*...#",
      "#.........#",
      "#.....=...#",
      "#....@..GX#",
      "###########",
    },
  },
  {
    name = "The Loop",
    hint = "The beam is chasing its tail. Break the circuit.",
    map = {
      "#############",
      "#.=..../....#",
      "#.../>.\\....#",
      "#...........#",
      "#....@......#",
      "#...\\../....#",
      "#...........#",
      "#..........##",
      "#.........GX#",
      "#############",
    },
  },
  {
    name = "Chasm",
    hint = "Light crosses the chasm. You have to walk around.",
    map = {
      "#############",
      "#...........#",
      "#.\\..~..=...#",
      "#....~......#",
      "#....~......#",
      "#.^..~......#",
      "#....~......#",
      "#..@.~.....##",
      "#.........GX#",
      "#############",
    },
  },
  {
    name = "The Vault",
    hint = "Three sunstones. Two prisms. One way out.",
    map = {
      "#############",
      "#...........#",
      "#.>~/.......#",
      "#=..........#",
      "#.=~*.......#",
      "#...........#",
      "#\\~~*.......#",
      "#.....@....##",
      "#...=.....GX#",
      "#############",
    },
  },
}

return levels
