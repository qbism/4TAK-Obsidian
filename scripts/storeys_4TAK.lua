-- A storey grid is local to a building: ground floors need not share
-- a global Z datum. Each cell owns a floor and a distinct clear volume.
TAK4_STOREYS = { pitch=192, slab=MEZZANINE.slab }

local V = TAK4_STOREYS

-- Move one required key. The baseline flood records the first locked-door
-- inventory at which each node becomes reachable. Equal tiers preserve the
-- order of unlocks, including maps with several independent locks.
function V.place_key(LEVEL,nodes,upper,tiers,keys,required,nearest)
  local options = {}
  local function clear(M,N)
    for _,P in ipairs(M.occupants or {}) do
      if (N.x-P.x)^2+(N.y-P.y)^2 < 64^2 then return false end
    end
    return V.clear(M,N.x,N.y,24)
  end
  local best
  for _,R in ipairs(LEVEL.rooms) do
    for _,G in ipairs(R.goals or {}) do
      if G.tak4_spawn then
        table.insert(options,G)
        local old = nearest(R,G.chunk.mx,G.chunk.my,
                            G.tak4_key_pos and G.tak4_key_pos.z-16)
        if old and tiers[old] and required[G.item] then
          for id,M in pairs(upper) do
            local N = nodes[id]
            if N.storey and tiers[id]==tiers[old] and not M.room.is_secret
               and clear(M,N) then
              local score = N.storey.level*1000 + (M.room.quest==R.quest and 500 or 0)
                            + (M.entry~=N.storey and 200 or 0)
                            + math.min(N.x-M.x1,M.x2-N.x,N.y-M.y1,M.y2-N.y)
              if not best or score>best.score or (score==best.score and id<best.id) then
                best = {goal=G,old=old,id=id,score=score}
              end
            end
          end
        end
      end
    end
  end
  for _,G in ipairs(options) do
    local spawn = G.tak4_spawn
    if best and best.goal==G then
      local N = nodes[best.id]
      for i,k in ipairs(keys[best.old]) do
        if k==G.item then table.remove(keys[best.old],i) ; break end
      end
      keys[best.id] = {G.item}
      spawn.x,spawn.y,spawn.z = N.x,N.y,N.z+16
      G.tak4_key_pos = {x=N.x,y=N.y,z=N.z+16}
      G.storey = N.storey
      gui.printf("4TAK upstairs key: %s %s xyz=%d,%d,%d tier=%d\n",
        spawn.id,N.storey.name,spawn.x,spawn.y,spawn.z,tiers[best.id])
    end
    raw_add_entity(spawn)
    G.tak4_spawn = nil
  end
end

function V.height(base)
  local count = math.max(2,math.floor(tonumber(ob_param_or("tak4_storeys",4)) or 4))
  local limit = (PARAM.map_limit or 32768)-base-128
  return math.min(count*V.pitch-V.slab,limit)
end

function SEED_CLASS.storey_at(S, z)
  local span = S:z_span_at(z)
  return span and span.cell or nil
end

-- Grow from a two-cell landing. In local coordinates u runs across
-- the stair and v runs out from the doorway towards its foot.
function V.find(SEEDS, A, usable, planned_top)
  local base, top = A.floor_h, planned_top or A.ceil_h
  if A.mode ~= "floor" or not base or not top or not A:is_closed_to_sky()
     or top-base < 2*V.pitch-V.slab or #A.seeds < 12 then return end

  local best
  for _,origin in ipairs(A.seeds) do
    for _,dir in ipairs({2,4,6,8}) do
      local dx,dy = geom.delta(dir)
      local function cell(u,v,overhead)
        local col = SEEDS[origin.sx+dx*v+dy*u]
        local S = col and col[origin.sy+dy*v-dx*u]
        if S and S.area == A and usable(S,overhead) and not S.tak4_route_open
           and (S.floor_h or base) == base and (S.ceil_h or top) == top
           and S:z_span_free(base,top) then return S end
      end
      local function room(u)
        return cell(u,0) and cell(u,-1) and cell(u+1,0) and cell(u+1,-1)
      end
      local function candidate()
        if not room(0) then return end
        local exits = {}
        -- 288 run + 224 clear apron. Reserve every cell, including
        -- intermediate rows which a sparse stair probe can miss.
        for v=1,4 do
          for u=0,1 do
            local S = cell(u,v)
            if not S then return end
            exits[S] = true
          end
        end
        local wing,turn
        for _,u in ipairs({2,-2}) do
          if room(u) then
            wing = wing or u
            if math.min(top-base,V.height(base)) >= 3*V.pitch-V.slab then
              local extra = {}
              for v=1,3 do
                for i=u,u+1 do
                  local S = cell(i,v,true)
                  if S then table.insert(extra,S) end
                end
              end
              if #extra == 6 then
                wing,turn = u,extra
                break
              end
            end
          end
        end
        local a,b = cell(math.min(0,wing or 0),-1),cell(math.max(0,wing or 0)+1,0)
        local p,q = cell(0,0),cell(1,0)
        return { A=A, base=base, top=top, rise=V.pitch, kind="storey",
          dir=dir, exits={[dir]=exits}, wing=wing, turn=turn,
          score=turn and 16 or wing and 8 or 4,
          rx1=math.min(a.sx,b.sx), rx2=math.max(a.sx,b.sx),
          ry1=math.min(a.sy,b.sy), ry2=math.max(a.sy,b.sy),
          center=dx==0 and (p.mid_x+q.mid_x)/2 or (p.mid_y+q.mid_y)/2 }
      end
      local plan = candidate()
      if plan and (not best or plan.score > best.score) then best=plan end
      if best and (best.turn or (best.wing and top-base < 3*V.pitch-V.slab)) then return best end
    end
  end
  return best
end

-- Both the prefab transforms and nav points use the same frame: d is
-- distance out from the landing, u runs along the room facade.
local function switchback(LEVEL,plate,stair)
  local dir = stair.dir
  local edge = ({[2]=plate.y1,[8]=plate.y2,[4]=plate.x1,[6]=plate.x2})[dir]
  local dx,dy = geom.delta(dir)
  local function point(u,d)
    if dx==0 then return u,edge+dy*d end
    return edge+dx*d,u
  end
  local function part(def,c,w,d1,d2,z,h,facing)
    local x,y = point(c-w/2,d1)
    local X,Y = point(c+w/2,d2)
    local T = Trans.box_transform(math.min(x,X),math.min(y,Y),math.max(x,X),math.max(y,Y),z,facing)
    T.fitted_z = h
    Fabricate(LEVEL,nil,def,T,{{}})
  end
  local a,b,z = stair.departure,stair.center,stair.base_h
  part(PREFABS.TAK4_Storey_Flight96,a,224,0,144,z-16,144,10-dir)
  -- The centre guard projects 16 back between the flights. The deck
  -- starts at d=144, leaving a full 192 before the outer guard.
  part(PREFABS.TAK4_Storey_Turn192,(a+b)/2,480,128,352,z+64,64,10-dir)
  part(PREFABS.TAK4_Storey_Flight96,b,224,0,144,z+80,144,dir)
  stair.path = {}
  local function node(u,d,h)
    local x,y = point(u,d)
    table.insert(stair.path,{x=x,y=y,z=z+h})
  end
  for i=1,6 do node(a,i*24-12,i*16) end
  for i=0,4 do node(a+(b-a)*i/4,240,96) end
  for i=1,6 do node(b,156-i*24,96+i*16) end
end

function V.build(LEVEL, SEEDS, plate, plan, material)
  local A = plan.A
  local lower, upper, roof = plan.base, plate.floor_h, plan.top
  local x,y,X,Y = plate.x1,plate.y1,plate.x2,plate.y2
  local across_x = plan.dir == 2 or plan.dir == 8
  local mid = across_x and (x+X)/2 or (y+Y)/2
  local function axis(px,py) return across_x and px or py end
  local graph = LEVEL.storeys or {rooms={}, links={}, towers={}}
  graph.towers = graph.towers or {}
  LEVEL.storeys = graph
  local level = plan.level
  local tower = plan.tower
  local function new_room()
    local id = #graph.rooms+1
    local room = {id=id, name="STOREY_ROOM_"..id, level=level, cells={},
                  floor_h=upper, ceil_h=roof, host=A.room, tower=tower}
    graph.rooms[id] = room
    if tower then table.insert(tower.rooms,room) end
    return room
  end
  local entry = new_room()
  local wing = plan.wing and new_room()
  plate.name,plate.entry = "STOREY_"..plate.id,entry
  local function register(S,sz,owner,ceiling)
    local floor = upper + (sz-level)*V.pitch
    local cell = {sx=S.sx, sy=S.sy, sz=sz, room=owner, floor_h=floor,
                  ceil_h=ceiling, area=A, seed=S}
    S:add_z_span({z1=floor,z2=ceiling, floor_h=floor, kind="room",
                  name=owner.name,owner=owner,cell=cell})
    assert(S:storey_at(floor)==cell)
    return cell
  end
  for sx=plan.rx1,plan.rx2 do
    for sy=plan.ry1,plan.ry2 do
      local S = SEEDS[sx][sy]
      local room = entry
      if wing and (axis(S.mid_x,S.mid_y)-mid)*(plan.center-mid)<0 then room=wing end
      if level == 1 then register(S,0,A.room,plate.slab_bottom) end
      S:add_z_span({z1=plate.slab_bottom,z2=upper,kind="slab",owner=room,name=room.name})
      table.insert(room.cells,register(S,level,room,roof))
      table.insert(plate.seeds,S)
      S.must_walk = true
    end
  end
  plate.room_at = function(px,py)
    local S = Seed_from_coord(px,py,SEEDS)
    return assert(S:storey_at(upper),"missing upper cell").room
  end
  local stair = {kind="stair",from=plan.previous or A.room,to=entry,width=plate.stair_width,
                 dir=plan.dir,center=plan.center,seeds=plan.exits[plan.dir],
                 base_h=lower,floor_h=upper,steps=plate.stair_steps}
  plate.connector = stair
  table.insert(graph.links,stair)
  if tower then table.insert(tower.links,stair) end
  if plan.previous then
    stair.departure = 2*mid-stair.center
    switchback(LEVEL,plate,stair)
    if level == 2 then
      for _,S in ipairs(plan.extra) do
        S.must_walk = true
        S:add_z_span({z1=lower-16,z2=plan.full_top,owner=stair,kind="stair",name=entry.name})
      end
    end
  else
    for S in pairs(stair.seeds) do
      S:add_z_span({z1=lower,z2=plan.full_top or roof,owner=stair,kind="stair",name=entry.name})
    end
  end

  -- Inset wall centrelines by half the backing depth. The common wall
  -- builder cuts complementary miters. The divider ends at the inside face.
  local walls = {}
  local openings = plan.openings and plan.openings[plan.level] or {}
  local function wall_run(dir,line,a,b,z1,z2)
    if b<=a or z2<=z1 then return end
    table.insert(walls,{dir=dir,outside=line,u1=a,u2=b,z1=z1,z2=z2,
      plain=true,material=material,key=table.concat({dir,line,z1,z2},":")})
  end
  local function wall(dir,line,a,b)
    local cuts = {}
    for _,op in ipairs(openings) do
      if op.dir==dir and math.abs(op.line-line)<1 and op.u2>a and op.u1<b then
        table.insert(cuts,{u1=math.max(a,op.u1),u2=math.min(b,op.u2)})
      end
    end
    if #cuts == 0 then
      wall_run(dir,line,a,b,upper,roof)
      return
    end
    table.sort(cuts,function(p,q) return p.u1<q.u1 end)
    local cursor = a
    for _,cut in ipairs(cuts) do
      if cursor < cut.u1 then wall_run(dir,line,cursor,cut.u1,upper,roof) end
      wall_run(dir,line,cut.u1,cut.u2,upper+144,roof)
      cursor = math.max(cursor,cut.u2)
    end
    if cursor < b then wall_run(dir,line,cursor,b,upper,roof) end
  end
  local function side(dir,line,a,b)
    if dir == stair.dir then
      if plan.turn then
        wall(dir,line,a,mid-224)
        wall(dir,line,mid-32,mid+32)
        wall(dir,line,mid+224,b)
      else
        wall(dir,line,a,stair.center-stair.width/2)
        wall(dir,line,stair.center+stair.width/2,b)
      end
    else
      wall(dir,line,a,b)
    end
  end
  side(2,y+8,x+8,X-8)
  side(8,Y-8,x+8,X-8)
  side(4,x+8,y+8,Y-8)
  side(6,X-8,y+8,Y-8)
  if wing then
    local dir = across_x and 4 or 2
    local a,b = across_x and y or x, across_x and Y or X
    local center = (a+b)/2
    wall(dir,mid,a+16,center-96)
    wall(dir,mid,center+96,b-16)
    plate.door = {kind="door",from=entry,to=wing,width=192,
                  center=center,line=mid,dir=dir,floor_h=upper}
    table.insert(graph.links,plate.door)
    if tower then table.insert(tower.links,plate.door) end
  end
  TAK4_GEOMETRY.build_walls(LEVEL,A,walls)
  gui.printf("4TAK storeys: %s -> %s%s grid=128x128x192 xy=%d,%d..%d,%d floors=%d/%d clear=%d/%d stair=%d tower=%d\n",
    stair.from.name,entry.name,wing and " -> "..wing.name or "",x,y,X,Y,
    lower,upper,plate.slab_bottom-lower,roof-upper,stair.dir,tower and tower.id or 0)
  plan.exit_room = wing
end

-- Plan aligned upper-floor bridges between selected towers. Endpoints are
-- reserved before either tower builds its walls. Same-level links only.
function V.plan_bridges(LEVEL,SEEDS,selected)
  local out = {}
  if #selected < 2 then return out end
  local comp = TAK4_FACILITY.unlocked_components(LEVEL)
  local function plate_bounds(plan)
    local S1,S2 = SEEDS[plan.rx1][plan.ry1],SEEDS[plan.rx2][plan.ry2]
    return S1.x1,S1.y1,S2.x2,S2.y2
  end
  local function floor_count(plan)
    local available = math.min(plan.top-plan.base,V.height(plan.base))
    return plan.turn and math.floor((available+V.slab)/V.pitch) or 2
  end
  local function try_pair(cA,cB)
    local function attempt(axis,A,B)
      local ax1,ay1,ax2,ay2 = plate_bounds(A.plan)
      local bx1,by1,bx2,by2 = plate_bounds(B.plan)
      local Ad1,Ad2,Au1,Au2 = axis=="x" and ax1 or ay1, axis=="x" and ax2 or ay2,
        axis=="x" and ay1 or ax1, axis=="x" and ay2 or ax2
      local Bd1,Bd2,Bu1,Bu2 = axis=="x" and bx1 or by1, axis=="x" and bx2 or by2,
        axis=="x" and by1 or bx1, axis=="x" and by2 or bx2
      -- A shared wall is not a bridge: require at least one deck cell.
      if Ad2 >= Bd1 then return nil end
      local lo,hi = math.max(Au1,Bu1),math.min(Au2,Bu2)
      if hi-lo < 256 then return nil end
      local Aexit,Bexit = axis=="x" and 6 or 8, axis=="x" and 4 or 2
      if Aexit == A.plan.dir or Bexit == B.plan.dir then return end
      local function seed_at(d,uu)
        local x,y = axis=="x" and d or uu, axis=="x" and uu or d
        return Seed_from_coord(x,y,SEEDS)
      end
      local floorsA,floorsB = floor_count(A.plan),floor_count(B.plan)
      local zA,la_chosen,lb_chosen
      for la=floorsA-1,1,-1 do
        local za = A.plan.base + la*V.pitch
        for lb=1,floorsB-1 do
          if B.plan.base + lb*V.pitch == za and
             za+144 <= A.plan.A.ceil_h and za+144 <= B.plan.A.ceil_h then
            zA,la_chosen,lb_chosen = za,la,lb
            break
          end
        end
        if zA then break end
      end
      if not zA then return nil end
      -- Both lanes must cross the same host boundary exactly once.
      -- Independent towers in one hall have no host wall to cut.
      local shared = A.plan.A == B.plan.A
      -- Include the arrival cells so an existing door cannot be erased.
      local function corridor(u)
        local boundary,cells = nil,{}
        for _,off in ipairs({-64,64}) do
          local previous,split
          for d=Ad2-64,Bd1+64,128 do
            local S = seed_at(d,u+off)
            if not S or S.diagonal or S.top or S.is_dead or S.must_walk or
               S.tak4_route_open or S:z_span_count()>0 then return end
            local area = S:area_at(zA)
            if not area or (S.ceil_h or area.ceil_h or 0)<zA+144 then return end
            if not shared and area==B.plan.A and not split then split=d-64 end
            if area~=(split and B.plan.A or A.plan.A) then return end
            if previous and (previous.edge[Aexit] or S.edge[Bexit]) then return end
            previous = S
            if d>Ad2 and d<Bd1 then
              local C = S.chunk
              if C and (C.kind~="floor" or C.is_bossy or
                 (C.content and C.content~="NOTHING") or
                 (C.ceil_above and C.ceil_above.content and C.ceil_above.content~="NOTHING")) then return end
              for _,E in pairs(S.edge) do if E.conn then return end end
              table.insert(cells,S)
            end
          end
          if not shared and (not split or split<Ad2 or split>Bd1 or (boundary and split~=boundary)) then return end
          boundary=split
        end
        return boundary,cells
      end
      local u,boundary,cells
      for center=lo+128,hi-128,128 do
        -- Avoid a room divider at the mouth of the bridge.
        if (Au2-Au1==256 or center~=(Au1+Au2)/2) and
           (Bu2-Bu1==256 or center~=(Bu1+Bu2)/2) then
          boundary,cells = corridor(center)
          if cells then u=center ; break end
        end
      end
      if not cells then return end
      local acell = seed_at(Ad2-32,u)
      local bcell = seed_at(Bd1+32,u)
      if not (acell and bcell) then return nil end
      local Aline = Aexit==6 and Ad2-8 or Aexit==4 and Ad1+8
        or Aexit==8 and Ad2-8 or Ad1+8
      local Bline = Bexit==6 and Bd2-8 or Bexit==4 and Bd1+8
        or Bexit==8 and Bd2-8 or Bd1+8
      A.plan.openings = A.plan.openings or {}
      A.plan.openings[la_chosen] = A.plan.openings[la_chosen] or {}
      table.insert(A.plan.openings[la_chosen],{dir=Aexit,line=Aline,u1=u-96,u2=u+96})
      B.plan.openings = B.plan.openings or {}
      B.plan.openings[lb_chosen] = B.plan.openings[lb_chosen] or {}
      table.insert(B.plan.openings[lb_chosen],{dir=Bexit,line=Bline,u1=u-96,u2=u+96})
      return {
        kind="bridge", axis=axis, d1=Ad2, d2=Bd1, boundary=boundary, u=u, cells=cells,
        z=zA, from_level=la_chosen, to_level=lb_chosen,
        from_plan=A.plan, to_plan=B.plan,
        from_host=A.plan.A.room, to_host=B.plan.A.room,
        from_exit=Aexit, to_exit=Bexit,
        from_cell={sx=acell.sx,sy=acell.sy},
        to_cell={sx=bcell.sx,sy=bcell.sy},
        areaA=A.plan.A, areaB=B.plan.A, width=192, clear=144,
      }
    end
    for _,axis in ipairs({"x","y"}) do
      for _,swap in ipairs({false,true}) do
        local A,B = swap and cB or cA, swap and cA or cB
        if comp[A.plan.A.room] and comp[A.plan.A.room] == comp[B.plan.A.room] then
          local b = attempt(axis,A,B)
          if b then return b end
        end
      end
    end
  end
  local used = {}
  for i=1,#selected-1 do
    local A = selected[i]
    if not used[A] then
      for j=i+1,#selected do
        local B = selected[j]
        if not used[B] then
          local b = try_pair(A,B)
          if b then
            table.insert(out,b)
            used[A],used[B] = true,true
            break
          end
        end
      end
    end
  end
  return out
end

function V.build_bridges(LEVEL,SEEDS,bridges)
  if not bridges or #bridges == 0 then return end
  local graph = assert(LEVEL.storeys)
  graph.bridges = graph.bridges or {}
  local function find_tower(plan)
    for _,tower in ipairs(graph.towers) do
      if tower.plan == plan then return tower end
    end
  end
  local function room_for(tower,z,cell)
    for _,room in ipairs(tower.rooms) do
      if math.abs(room.floor_h-z) < 1 then
        for _,c in ipairs(room.cells) do
          if c.sx==cell.sx and c.sy==cell.sy then return room end
        end
      end
    end
  end
  for _,b in ipairs(bridges) do
    local from_tower,to_tower = find_tower(b.from_plan),find_tower(b.to_plan)
    local from_room = from_tower and room_for(from_tower,b.z,b.from_cell)
    local to_room = to_tower and room_for(to_tower,b.z,b.to_cell)
    assert(from_room and to_room,"planned tower bridge missing its landing")
    do
      b.id = #graph.bridges+1
      b.from,b.to = from_room,to_room
      table.insert(graph.bridges,b)
      table.insert(graph.links,b)
      local axis,u,z,bd = b.axis,b.u,b.z,b.boundary
      for _,S in ipairs(b.cells) do
        S.must_walk=true
        S:add_z_span({kind="bridge",owner=b,z1=z-V.slab,z2=z+144,
                      floor_h=z,area=S:base_area(),name="tower bridge"})
      end
      local function seed_at(d,uu)
        local x,y = axis=="x" and d or uu, axis=="x" and uu or d
        return Seed_from_coord(x,y,SEEDS)
      end
      if bd then
        for _,off in ipairs({-64,64}) do
          local Sa,Sb = seed_at(bd-32,u+off),seed_at(bd+32,u+off)
          if Sa and Sb then
            Sa.tak4_crossing = Sa.tak4_crossing or {}
            Sb.tak4_crossing = Sb.tak4_crossing or {}
            Sa.tak4_crossing[b.from_exit] = true
            Sb.tak4_crossing[b.to_exit] = true
          end
        end
      end
      local A = b.areaA
      local wall = A.room.main_tex or A.room.theme.walls[1]
      local floor = A.floor_mat or wall
      local ceil = A.ceil_mat or wall
      local function box(d1,d2,u1,u2,z1,z2,w,f,c)
        if z2<=z1 then return end
        local x1,y1,x2,y2
        if axis=="x" then x1,x2,y1,y2 = d1,d2,u1,u2
        else y1,y2,x1,x2 = d1,d2,u1,u2 end
        local T = Trans.box_transform(x1,y1,x2,y2,z1,2)
        T.fitted_z = z2-z1
        TAK4_GEOMETRY.slab(LEVEL,T,w or wall,f or wall,c or wall)
      end
      box(b.d1,b.d2,u-112,u+112,z-48,z,wall,floor,ceil)
      box(b.d1,b.d2,u-112,u+112,z+144,z+160,wall,ceil,ceil)
      box(b.d1,b.d2,u-112,u-96,z,z+144,wall,wall,wall)
      box(b.d1,b.d2,u+96,u+112,z,z+144,wall,wall,wall)
      if bd then
        local base_lo = math.min(b.areaA.floor_h,b.areaB.floor_h)
        local roof_hi = math.max(b.areaA.ceil_h,b.areaB.ceil_h)
        box(bd-8,bd+8,u-128,u+128,base_lo,z-48,wall,ceil,wall)
        box(bd-8,bd+8,u-128,u+128,z+160,roof_hi,wall,ceil,wall)
        box(bd-8,bd+8,u-128,u-112,z-48,z+160,wall,wall,wall)
        box(bd-8,bd+8,u+112,u+128,z-48,z+160,wall,wall,wall)
      end
      b.path = {}
      -- Sample deck centres; a probe exactly on a slab seam can miss
      -- both solids. The nearest storey nodes provide the landing links.
      for d=b.d1+64,b.d2-64,128 do
        local x,y = axis=="x" and d or u, axis=="x" and u or d
        table.insert(b.path,{x=x,y=y,z=z})
      end
      local function endpoint(d,uu)
        if axis=="x" then return d,uu end
        return uu,d
      end
      local ax,ay = endpoint(b.d1-64,u)
      local bx,by = endpoint(b.d2+64,u)
      b.ax,b.ay,b.bx,b.by = ax,ay,bx,by
      gui.printf("4TAK bridge: bridge=%d kind=tower-tower from=%s to=%s z=%d width=%d clear=%d axis=%s x1=%d y1=%d x2=%d y2=%d\n",
        b.id,from_room.name,to_room.name,z,b.width,b.clear,axis,ax,ay,bx,by)
    end
  end
end

function V.construct(LEVEL,SEEDS,host,plan)
  local available = math.min(plan.top-plan.base,V.height(plan.base))
  plan.floors = plan.turn and math.floor((available+V.slab)/V.pitch) or 2
  local graph = LEVEL.storeys or {rooms={}, links={}, towers={}}
  graph.towers = graph.towers or {}
  LEVEL.storeys = graph
  local tower = {id=#graph.towers+1, host=host, host_name=host.name,
                 plan=plan, floors=plan.floors, base=plan.base, top=plan.top,
                 rooms={}, links={}}
  table.insert(graph.towers,tower)
  local previous
  for level=1,plan.floors-1 do
    local p = table.copy(plan)
    p.level,p.previous,p.extra,p.full_top,p.tower = level,previous,plan.turn,plan.top,tower
    p.base = plan.base+(level-1)*V.pitch
    if level < plan.floors-1 then
      p.top = p.base+2*V.pitch-V.slab
    else
      p.turn = nil
    end
    if not Mezzanine_build(LEVEL,SEEDS,host,p) then
      assert(level == 1,"reserved upper floor blocked")
      table.remove(graph.towers)
      return false
    end
    previous = p.exit_room
  end
  tower.exit_room = previous
  gui.printf("4TAK tower: tower=%d host=%s floors=%d base=%d roof=%d\n",
    tower.id,host.name,plan.floors,plan.base,plan.top)
  return true
end

-- Account for hull radius at the jambs, including diagonal links and
-- placements whose centres lie just outside the divider brush.
function V.clear(plate,x,y,radius)
  local door = plate.door
  if not door then return true end
  local u,v = x,y
  if door.dir == 2 then u,v = y,x end
  return math.abs(u-door.line) >= 8+radius or
         math.abs(v-door.center) <= door.width/2-radius
end

function V.link(plate,a,b)
  local door = plate.door
  if not door or a.storey == b.storey then return true end
  local dx,dy = b.x-a.x,b.y-a.y
  local u,d = a.x,dx
  if door.dir == 2 then u,d = a.y,dy end
  if d == 0 then return false end
  for _,offset in ipairs({-24,24}) do
    local t = math.clamp(0,(door.line+offset-u)/d,1)
    local v = door.dir == 2 and a.x+t*dx or a.y+t*dy
    if math.abs(v-door.center)>door.width/2-16 then return false end
  end
  return true
end

-- A raised crossing replaces exactly two ordinary wall segments. Keep
-- the original floor-to-floor partition below it and cap unequal roofs.
function V.cross(LEVEL,SEEDS)
  if not Mezzanine_is_enabled() then return end
  local comp = TAK4_FACILITY.unlocked_components(LEVEL)
  local function indoor(A)
    local R = A and A.room
    return R and A.mode=="floor" and A.floor_h and A.ceil_h and
      A:is_closed_to_sky() and not (R.is_dead or R.is_outdoor or R.is_secret or
      R.is_cave or R.is_hallway or R.is_park or R.is_start or R.is_exit)
  end
  local function candidate(S,dir)
    local dx,dy = geom.delta(dir)
    local function at(i,j)
      local col = SEEDS[S.sx+dx*i+dy*j]
      return col and col[S.sy+dy*i+dx*j]
    end
    local A,N = S.area,at(1,0)
    local B = N and N.area
    if not indoor(B) or A.room==B.room or not comp[A.room] or
       comp[A.room]~=comp[B.room] then return end
    local lo,hi = math.min(A.floor_h,B.floor_h),math.max(A.floor_h,B.floor_h)
    local roof = math.min(A.ceil_h,B.ceil_h)
    if (hi-lo)%16~=0 or hi-lo>192 then return end
    local function side(area,sign,top)
      local steps = (top-area.floor_h)/16
      local rows = math.ceil((96+steps*24+64)/128)
      local cells = {}
      for i=0,rows-1 do
        for j=0,1 do
          local P = at(sign==1 and i+1 or -i,j)
          if not P or P.area~=area or P.diagonal or P.top or P.is_dead or
             P.must_walk or P.tak4_route_open or P:z_span_count()>0 or
             (P.floor_h or area.floor_h)~=area.floor_h or
             (P.ceil_h or area.ceil_h)<top+144 then return end
          local C = P.chunk
          if C and (C.kind~="floor" or C.is_bossy or
             (C.content and C.content~="NOTHING") or
             (C.ceil_above and C.ceil_above.content and C.ceil_above.content~="NOTHING")) then return end
          for _,E in pairs(P.edge or {}) do if E.conn then return end end
          if i==0 and P.edge[sign==1 and 10-dir or dir] then return end
          table.insert(cells,P)
        end
      end
      return {area=area,sign=sign,steps=steps,cells=cells}
    end
    for rise=192,math.max(96,hi-lo),-16 do
      local top=lo+rise
      if roof>=top+144 then
        local a,b=side(A,-1,top),side(B,1,top)
        if a and b then
          return {kind="crossing",from=A.room,to=B.room,dir=dir,sides={a,b},
                  top=top,lo=lo,roof=roof,x=S.x2,y=S.y2,width=192}
        end
      end
    end
  end
  LEVEL.tak4_crossings = LEVEL.tak4_crossings or {}
  local limit = 2

  for pass=1,limit do
    local best
    for _,A in ipairs(LEVEL.areas) do
      if indoor(A) then
        for _,S in ipairs(A.seeds) do
          for _,dir in ipairs({6,8}) do
            local c = candidate(S,dir)
            if c and (not best or c.top-c.lo>best.top-best.lo) then best=c end
          end
        end
      end
    end
    if not best then break end

    local c = best
    c.id = #LEVEL.tak4_crossings + 1
    table.insert(LEVEL.tak4_crossings,c)
    if LEVEL.storeys then table.insert(LEVEL.storeys.links,c) end
    local dx,dy = geom.delta(c.dir)
    local function point(d,u) return c.x+dx*d+dy*u,c.y+dy*d+dx*u end
    local A,B = c.sides[1].area,c.sides[2].area
    local function box(d,D,u,U,b,t)
      if b>=t then return end
      local x,y=point(d,u)
      local X,Y=point(D,U)
      local T = Trans.box_transform(math.min(x,X),math.min(y,Y),math.max(x,X),math.max(y,Y),b,2)
      T.fitted_z=t-b
      TAK4_GEOMETRY.slab(LEVEL,T,A.room.main_tex,A.floor_mat,A.ceil_mat)
    end
    box(-8,8,-128,128,c.lo-16,c.top)
    box(-8,8,-128,128,c.roof,math.max(A.ceil_h,B.ceil_h)+16)
    for _,u in ipairs({-128,96}) do box(-8,8,u,u+32,c.top,c.roof) end
    for _,side in ipairs(c.sides) do
      local sign,base=side.sign,side.area.floor_h
      local dir=sign==1 and 10-c.dir or c.dir
      for i,S in ipairs(side.cells) do
        if i<=2 then
          S.tak4_crossing = S.tak4_crossing or {}
          S.tak4_crossing[dir]=true
        end
        S.must_walk=true
        S:add_z_span({z1=base,z2=c.top+144,owner=c,kind="crossing",name="upper crossing"})
      end
      side.path={}
      local function node(d,h)
        local x,y=point(sign*d,0)
        table.insert(side.path,{x=x,y=y,z=h})
      end
      box(sign*8,sign*96,-96,96,base,c.top)
      node(48,c.top)
      for i=1,side.steps do
        local d=96+(i-1)*24
        local z=c.top-(i-1)*16
        box(sign*d,sign*(d+24),-96,96,base,z)
        node(d+12,z)
      end
      node(96+side.steps*24+32,base)
    end
    gui.printf("4TAK crossing: %s -> %s xy=%d,%d dir=%d floors=%d/%d/%d id=%d\n",
      c.from.name,c.to.name,c.x,c.y,c.dir,A.floor_h,c.top,B.floor_h,c.id)
  end
  LEVEL.tak4_crossing = LEVEL.tak4_crossings[1]
end
