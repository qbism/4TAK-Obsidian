-- Append to scripts/mezzanine.lua in a scratch Deanship runner only.
-- Select a second, west-facing two-floor tower in ROOM_8's high bay.
-- Leave the other organic towers, locks, bridge planner and NAV intact.
local function add_west_tower(seeds,selected)
  for _,candidate in ipairs(selected) do
    if candidate.room.name=="ROOM_8" then
      local A=candidate.plan.A
      local second=assert(TAK4_STOREYS.find(seeds,A,function(S,overhead)
        return S.sx>=28 and S.sx<=33 and S.sy>=55 and S.sy<=56 and
               mez_seed_usable(S,overhead)
      end),"Deanship: missing west tower footprint")
      assert(second.dir==4 and second.rx2==33,"Deanship: wrong west landing")
      table.insert(selected,{room=candidate.room,plan=second})
      break
    end
  end
end

local build = Mezzanine_build_all
function Mezzanine_build_all(level,seeds)
  local plan = TAK4_STOREYS.plan_bridges
  TAK4_STOREYS.plan_bridges = function(L,grid,selected)
    add_west_tower(grid,selected)
    local bridges=plan(L,grid,selected)
    assert(#bridges>0,"Deanship: no aligned bridge")
    return bridges
  end
  build(level,seeds)
  TAK4_STOREYS.plan_bridges = plan
end
