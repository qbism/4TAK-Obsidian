--
-- 4TAK starter wall (edge placement)
--

PREFABS.TAK4_Wall_Edge =
{
  template = "TAK4_Wall",

  where  = "edge",
}

-- Preserve the seed variants for chunks. Straight perimeter walls use
-- their own placement bucket and share the renderer's mitered backing.
for _,suffix in ipairs({"Base","Tech","Hangar","Industrial","Pipe",
                         "Storage","City","Brick","Office"}) do
  local name = "TAK4_Wall_" .. suffix
  PREFABS[name .. "_Edge"] = {
    template = name, where = "edge", tak4_wall_panel = true,
  }
end
