--
-- 4TAK starter wall (diagonal placement)
--

PREFABS.TAK4_Wall_Diagonal =
{
  template = "TAK4_Wall",

  where  = "diagonal",
}

-- Keep the diagonal hull. Straight relief cannot be stretched across
-- a corner; use the room skin on the matching diagonal faces instead.
PREFABS.TAK4_Wall_Themed_Diagonal =
{
  template = "TAK4_Wall",
  where = "diagonal",
  group = { BASE=1, BASE_TECH=1, BASE_HANGAR=1,
            INDUSTRIAL=1, IND_PIPE=1, IND_STORAGE=1,
            CITY=1, CITY_BRICK=1, CITY_OFFICE=1 },
  ["tex_e1u1/metal1_1"] = "?wall",
  ["flat_e1u1/metal1_1"] = "?wall",
}
