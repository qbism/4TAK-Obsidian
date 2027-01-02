-- Run with Lua 5.4 from the repository root.
dofile("scripts/seed.lua")
dofile("scripts/vertical_4TAK.lua")
MEZZANINE = {slab=48}
PARAM = {}
function ob_param_or(_,default) return default end
function math.clamp(a,x,b) return math.max(a,math.min(x,b)) end
dofile("scripts/facility_4TAK.lua")
dofile("scripts/storeys_4TAK.lua")

SEED_SIZE = 128
local function fixture(vertical,change,expected)
  local left,right = {name="A"},{name="B"}
  local conn = {other_room=function(_,r) return r==left and right or left end}
  left.conns,right.conns = {conn},{conn}
  local level = {rooms={left,right}}
  local a = {room=left,floor_h=0,ceil_h=384}
  local b = {room=right,floor_h=0,ceil_h=384}
  local function xy(d,u) if vertical then return u,d end return d,u end
  SEED_W,SEED_H = xy(8,2)
  local seeds = {}
  local function at(d,u)
    local x,y=xy(d,u)
    return seeds[x][y]
  end
  for d=1,8 do
    for u=1,2 do
      local x,y=xy(d,u)
      seeds[x]=seeds[x] or {}
      local s=setmetatable({sx=x,sy=y,x1=(x-1)*128,x2=x*128,y1=(y-1)*128,y2=y*128,
                            edge={}}, {__index=SEED_CLASS})
      s:set_base_area(d<=4 and a or b)
      seeds[x][y]=s
    end
  end
  local function candidate(area,d)
    local x,y=xy(d,1)
    return {plan={A=area,base=0,top=384,dir=vertical and 4 or 2,
                  rx1=x,rx2=x+1,ry1=y,ry2=y+1}}
  end
  local first,last=candidate(a,1),candidate(b,7)
  if change then change(first.plan,last.plan,at,conn) end
  local bridges=TAK4_STOREYS.plan_bridges(level,seeds,{last,first})
  if change and not expected then
    assert(#bridges==0 and not first.plan.openings and not last.plan.openings,
           "rejected bridge left an opening")
    return
  end
  local bridge=assert(bridges[1])
  assert(#bridges==1 and bridge.axis==(vertical and "y" or "x"))
  assert(bridge.boundary==512 and #bridge.cells==8)
  assert(first.plan.openings[1][1].dir==(vertical and 8 or 6))
  assert(last.plan.openings[1][1].dir==(vertical and 2 or 4))
  if expected then expected(bridge,first,last) else
    assert(bridge.z==192 and not bridge.stair)
  end
end

local function annex_edge_fixture(vertical,with_annex)
  local left,right={name="A"},{name="B"}
  local conn={other_room=function(_,r) return r==left and right or left end}
  left.conns,right.conns={conn},{conn}
  local level={rooms={left,right}}
  local a={room=left,floor_h=0,ceil_h=384}
  local b={room=right,floor_h=0,ceil_h=384}
  local function xy(d,u) if vertical then return u,d end return d,u end
  SEED_W,SEED_H=xy(8,4)
  local seeds={}
  for d=1,8 do for u=1,4 do
    local x,y=xy(d,u)
    seeds[x]=seeds[x] or {}
    local s=setmetatable({sx=x,sy=y,x1=(x-1)*128,x2=x*128,y1=(y-1)*128,y2=y*128,
                          edge={}},{__index=SEED_CLASS})
    s:set_base_area(d<=4 and a or b)
    seeds[x][y]=s
  end end
  local function plan(area,d,u,annex)
    local x,y=xy(d,u)
    return {A=area,base=0,top=384,dir=vertical and 4 or 2,wing=true,
            annex_levels=annex and {[1]=true} or {},
            rx1=x,rx2=x+1,ry1=y,ry2=y+1}
  end
  local pa,pb=plan(a,1,1,with_annex),plan(b,7,3,false)
  local bridges=TAK4_STOREYS.plan_bridges(level,seeds,{{plan=pa},{plan=pb}})
  if not with_annex then
    assert(#bridges==0,"bridge should not fit without the gallery edge")
    return
  end
  local bridge=assert(bridges[1],"expanded gallery edge did not expose bridge")
  assert(bridge.axis==(vertical and "y" or "x") and not bridge.stair)
  assert(bridge.u==384 and bridge.z==192)
end

for _,vertical in ipairs({false,true}) do
  annex_edge_fixture(vertical,false)
  annex_edge_fixture(vertical,true)
  fixture(vertical)
  fixture(vertical,function(_,b) b.base=8 end)
  -- A one-step stair bridge; 16 is a valid riser, 8 is not.
  fixture(vertical,function(_,b) b.base=16 end,function(bridge)
    assert(bridge.stair and bridge.z==192 and bridge.z2==208)
  end)
  fixture(vertical,function(a,b)
    a.A.ceil_h,b.A.ceil_h = 640,640
    b.base=128
  end,function(bridge)
    assert(bridge.stair and bridge.z==192 and bridge.z2==320)
  end)
  -- A full-storey rise fits a 512-unit gap with compact 48-unit landings.
  fixture(vertical,function(a,b)
    a.A.ceil_h,b.A.ceil_h = 640,640
    b.base=192
  end,function(bridge)
    assert(bridge.stair and bridge.z==192 and bridge.z2==384)
  end)
  fixture(vertical,function(_,_,_,c) c.lock={} end)
  fixture(vertical,function(_,_,at) at(3,1).must_walk=true end)
  fixture(vertical,function(_,_,at) at(4,2).ceil_h=320 end)
  fixture(vertical,function(_,b,at) at(4,1):set_base_area(b.A) end)
  fixture(vertical,function(_,_,at)
    at(5,2):add_z_span({owner={},kind="machinery",z1=160,z2=256})
  end)
end
print("Tower bridge planning passed on both axes")
