-- Test-only fixture: add a west ROOM_8 tower with a 640-unit gap and build
-- a generated stair bridge from its first upper floor (160) to the east
-- tower's second upper floor (352).
local build = Mezzanine_build_all
function Mezzanine_build_all(LEVEL,SEEDS)
  local growth = TAK4_STOREYS.plan_upper_growth
  local planbr = TAK4_STOREYS.plan_bridges
  local west_plan,east_plan
  TAK4_STOREYS.plan_upper_growth=function(L,S,selected,usable)
    for _,c in ipairs(selected) do
      if c.room.name=="ROOM_8" and not west_plan then
        east_plan=c.plan
        local second=assert(TAK4_STOREYS.find(SEEDS,c.plan.A,function(Q,overhead)
          return Q.sx>=28 and Q.sx<=33 and Q.sy>=55 and Q.sy<=56 and
                 mez_seed_usable(Q,overhead)
        end),"stair fixture: missing west tower footprint")
        assert(second.dir==4 and second.rx2==33,"stair fixture: wrong west landing")
        table.insert(selected,{room=c.room,plan=second})
        west_plan=second
      end
    end
    assert(east_plan and west_plan,"stair fixture: missing ROOM_8 tower")
    growth(L,S,selected,usable)
  end
  TAK4_STOREYS.plan_bridges=function(L,S,selected)
    local function bounds(plan)
      local S1,S2=S[plan.rx1][plan.ry1],S[plan.rx2][plan.ry2]
      return S1.x1,S1.y1,S2.x2,S2.y2
    end
    local ax1,ay1,ax2,ay2=bounds(west_plan)
    local bx1,by1,bx2,by2=bounds(east_plan)
    local d1,d2=ax2,bx1
    local lo,hi=math.max(ay1,by1),math.min(ay2,by2)
    local u=lo+128
    assert(d2-d1>=384,"stair fixture: short gap")
    local zA=west_plan.base+TAK4_STOREYS.pitch
    local zB=east_plan.base+2*TAK4_STOREYS.pitch
    assert(zB-zA==192 and TAK4_STOREYS.floor_count(west_plan)>=2 and
           TAK4_STOREYS.floor_count(east_plan)>=3,"stair fixture: missing floors")
    local function seed_at(d,uu) return Seed_from_coord(d,uu,S) end
    local cells={}
    for _,off in ipairs({-64,64}) do
      for d=d1-64,d2+64,128 do
        if d>d1 and d<d2 then table.insert(cells,seed_at(d,u+off)) end
      end
    end
    west_plan.openings=west_plan.openings or {}
    west_plan.openings[1]=west_plan.openings[1] or {}
    table.insert(west_plan.openings[1],{dir=6,line=d1-8,u1=u-96,u2=u+96})
    east_plan.openings=east_plan.openings or {}
    east_plan.openings[2]=east_plan.openings[2] or {}
    table.insert(east_plan.openings[2],{dir=4,line=d2+8,u1=u-96,u2=u+96})
    local from_cell=seed_at(d1-32,u)
    local to_cell=seed_at(d2+32,u)
    return {{
      kind="bridge", axis="x", d1=d1, d2=d2, boundary=nil, u=u, cells=cells,
      z=zA, z2=zB, stair=true, from_level=1, to_level=2,
      from_plan=west_plan, to_plan=east_plan,
      from_host=west_plan.A.room, to_host=east_plan.A.room,
      from_exit=6, to_exit=4,
      from_cell={sx=from_cell.sx,sy=from_cell.sy},
      to_cell={sx=to_cell.sx,sy=to_cell.sy},
      areaA=west_plan.A, areaB=east_plan.A, width=192, clear=144,
    }}
  end
  build(LEVEL,SEEDS)
  TAK4_STOREYS.plan_upper_growth=growth
  TAK4_STOREYS.plan_bridges=planbr
end
