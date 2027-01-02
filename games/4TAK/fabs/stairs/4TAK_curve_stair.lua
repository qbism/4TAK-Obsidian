--
-- 4TAK curved stair, 128 unit rise
--

PREFABS.TAK4_Curve_Stair =
{
  file   = "stairs/4TAK_curve_stair.map",

  prob   = 400,

  where  = "seeds",
  shape  = "U",

  seed_w = 2,
  seed_h = 2,

  x_fit  = "stretch",
  y_fit  = "stretch",

  bound_z1 = 0,
  bound_z2 = 256,

  delta_h = 128,
  needs_floor = true,
}
