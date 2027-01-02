-- 4TAK storey towers, galleries, stairs, bridges and elevated crossings.
-- A storey grid is local to a building: ground floors need not share
-- a global Z datum. Each cell owns a floor and a distinct clear volume.
--
-- Public namespace: TAK4_STOREYS (plus SEED_CLASS.storey_at below).
-- File-local helpers (annex_cell_ok, switchback) stay local to this file.
--
-- Section order:
--   1. State and key relocation: place_key, height
--   2. Storey cell lookup: SEED_CLASS.storey_at
--   3. Planning: floor_count, annex_rect, expanded_bounds, plan_upper_growth, find
--   4. Construction: build, plan_bridges, build_bridges, construct
--   5. Clearance and link helpers: clear, link
--   6. Raised crossings: cross
--
-- See docs/4TAK-data-contracts.md for record schemas and lifecycle.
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
               and not M.room.annex and clear(M,N) then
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

function V.floor_count(plan)
  local available = math.min(plan.top-plan.base,V.height(plan.base))
  return plan.turn and math.floor((available+V.slab)/V.pitch) or 2
end

-- An upper gallery can grow behind a two-room core. It spans the full
-- core width so doors from both core rooms open into it and form a loop.
function V.annex_rect(plan)
  if not plan.wing then return nil end
  local r={core_rx1=plan.rx1,core_ry1=plan.ry1,
           core_rx2=plan.rx2,core_ry2=plan.ry2,
           rx1=plan.rx1,ry1=plan.ry1,rx2=plan.rx2,ry2=plan.ry2}
  if plan.dir==2 then r.ry2=r.ry2+2
  elseif plan.dir==8 then r.ry1=r.ry1-2
  elseif plan.dir==4 then r.rx2=r.rx2+2
  elseif plan.dir==6 then r.rx1=r.rx1-2
  else return nil end
  if plan.dir==2 then
    r.ax1,r.ay1,r.ax2,r.ay2 = r.core_rx1,r.core_ry2+1,r.core_rx2,r.ry2
  elseif plan.dir==8 then
    r.ax1,r.ay1,r.ax2,r.ay2 = r.core_rx1,r.ry1,r.core_rx2,r.core_ry1-1
  elseif plan.dir==4 then
    r.ax1,r.ay1,r.ax2,r.ay2 = r.core_rx2+1,r.core_ry1,r.rx2,r.core_ry2
  else
    r.ax1,r.ay1,r.ax2,r.ay2 = r.rx1,r.core_ry1,r.core_rx1-1,r.core_ry2
  end
  return r
end

function V.expanded_bounds(plan,level)
  local r=V.annex_rect(plan)
  if r and plan.annex_levels and plan.annex_levels[level] then
    return r.rx1,r.ry1,r.rx2,r.ry2
  end
  return plan.rx1,plan.ry1,plan.rx2,plan.ry2
end

local function annex_cell_ok(S,plan,upper,hosts,comp)
  if not S or S.is_dead or S.diagonal or S.top then return false end
  local A=S.area
  if not A then return false end
  local CK=S.chunk
  if CK then
    if CK.kind~="floor" or CK.is_bossy then return false end
    if CK.content and CK.content~="NOTHING" then return false end
    local CEIL=CK.ceil_above
    if CEIL and CEIL.content and CEIL.content~="NOTHING" then return false end
  end
  if A==plan.A then return true end
  -- Growth beyond the host is allowed only above an adjacent roof in the
  -- same unlocked component: the gallery slab must clear its ceiling shell.
  local R=A.room
  if not R or hosts[R] then return false end
  if not comp or not comp[plan.A.room] or comp[R]~=comp[plan.A.room] then
    return false
  end
  if A.mode~="floor" or not A.floor_h or not A.ceil_h or
     not A:is_closed_to_sky() then return false end
  if R.is_dead or R.is_outdoor or R.is_cave or R.is_park or R.is_secret or
     R.is_start or R.is_exit or R.is_hallway then return false end
  local top=math.max(A.ceil_h,A.ceil_group and A.ceil_group.h or A.ceil_h)
  return upper - V.slab >= top + 32
end

function V.plan_upper_growth(LEVEL,SEEDS,selected,usable)
  local claims={}
  local hosts={}
  local comp=TAK4_FACILITY.unlocked_components(LEVEL)
  for _,c in ipairs(selected) do hosts[c.room]=true end
  for _,c in ipairs(selected) do
    local plan=c.plan
    plan.floors=V.floor_count(plan)
    plan.annex_levels={}
    local r=V.annex_rect(plan)
    local reason="no-wing"
    if r then
      local cell_bad=0
      for level=1,plan.floors-1 do
        local upper=plan.base+level*V.pitch
        local roof=(level<plan.floors-1) and (upper+V.pitch-V.slab) or plan.top
        local z2=roof+((level<plan.floors-1) and V.slab or 0)
        local z1=(level==1) and plan.base or (upper-V.slab)
        local ok=true
        for sx=r.ax1,r.ax2 do
          for sy=r.ay1,r.ay2 do
            local S=SEEDS[sx] and SEEDS[sx][sy]
            if not annex_cell_ok(S,plan,upper,hosts,comp) or not S:z_span_free(z1,z2) then
              ok=false; cell_bad=cell_bad+1
            end
          end
        end
        if ok then plan.annex_levels[level]=true end
      end
      reason = cell_bad>0 and ("cells-busy:"..cell_bad) or "ok"
    end
    plan.annex_reason=reason
    local got={}
    for level=1,plan.floors-1 do
      if plan.annex_levels[level] then table.insert(got,tostring(level)) end
    end
    gui.printf("4TAK upper growth: host=%s seeds=%d core=%d,%d..%d,%d back=%d %s levels=%s\n",
      plan.A.room and plan.A.room.name or "?", #(plan.A.seeds or {}),
      plan.rx1,plan.ry1,plan.rx2,plan.ry2,10-plan.dir,reason,table.concat(got,","))
    for level=1,plan.floors-1 do
      local upper=plan.base+level*V.pitch
      local roof=(level<plan.floors-1) and (upper+V.pitch-V.slab) or plan.top
      local rx1,ry1,rx2,ry2=V.expanded_bounds(plan,level)
      for sx=rx1,rx2 do
        for sy=ry1,ry2 do
          local S=SEEDS[sx][sy]
          claims[S]=claims[S] or {}
          table.insert(claims[S],{z1=upper-V.slab,z2=roof})
        end
      end
    end
  end
  LEVEL.tak4_tower_claims=claims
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
        local item = { A=A, base=base, top=top, rise=V.pitch, kind="storey",
          dir=dir, exits={[dir]=exits}, wing=wing, turn=turn,
          score=turn and 16 or wing and 8 or 4,
          rx1=math.min(a.sx,b.sx), rx2=math.max(a.sx,b.sx),
          ry1=math.min(a.sy,b.sy), ry2=math.max(a.sy,b.sy),
          center=dx==0 and (p.mid_x+q.mid_x)/2 or (p.mid_y+q.mid_y)/2 }
        if item.wing then
          local r=V.annex_rect(item)
          local ok=true
          for sx=r.ax1,r.ax2 do
            for sy=r.ay1,r.ay2 do
              local S=SEEDS[sx] and SEEDS[sx][sy]
              if not annex_cell_ok(S,item,base+V.pitch,{},nil) then ok=false end
            end
          end
          if ok then item.score=item.score+4; item.annex_site=true end
        end
        return item
      end
      local plan = candidate()
      if plan and (not best or plan.score > best.score) then best=plan end
      if best and best.annex_site and
         (best.turn or (best.wing and top-base < 3*V.pitch-V.slab)) then return best end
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

local function fallback_story_record(id, name)
  -- Used only by standalone harnesses that load storeys_4TAK.lua without
  -- room.lua; production uses ROOM_CLASS.new_story_record.
  return {
    id=id, name=name, svolume=0, total_inner_points=0, num_windows=0,
    need_teleports=0, used_chunks=0, hazard_health=0,
    areas={}, seeds={}, conns={}, internal_conns={}, temp_areas={},
    goals={}, teleporters={}, weapons={}, items={}, closet_items={},
    mon_spots={}, item_spots={}, big_spots={}, entry_spots={}, important_spots={},
    floor_chunks={}, ceil_chunks={}, liquid_chunks={},
    closets={}, stairs={}, joiners={}, pieces={}, cages={}, traps={}, triggers={},
    aversions={}, floor_mats={}, ceil_mats={}, floor_groups={}, ceil_groups={},
    solid_ents={}, exclusions={}, avoid_mons={}, locked_fences={},
    scenic_fences={},
  }
end

-- Create an ordinary ROOM_CLASS-compatible story/gallery room record and
-- register it in the canonical LEVEL.story_rooms collection. The deprecated
-- LEVEL.storeys.rooms array receives the same object reference only.
function V.new_story_room(LEVEL, graph, tower, opts)
  opts = opts or {}
  local level = opts.level or 1
  local id = opts.id or (#graph.rooms + 1)
  local name = opts.name or ("STOREY_ROOM_" .. id)
  if TAK4_ROOMS and TAK4_ROOMS.sync_story_collection then
    TAK4_ROOMS.sync_story_collection(LEVEL)
  end
  if type(LEVEL.story_rooms) ~= "table" then LEVEL.story_rooms = {} end
  local room
  if ROOM_CLASS and ROOM_CLASS.new_story_record then
    room = ROOM_CLASS.new_story_record(LEVEL, {id=id, name=name})
  else
    room = fallback_story_record(id, name)
  end
  local ground_datum = opts.ground_datum
  if ground_datum == nil and tower then ground_datum = tower.base end
  local story_index = opts.story_index
  if story_index == nil then story_index = level end
  local host = opts.host
  if TAK4_ROOMS and TAK4_ROOMS.set_story_fields then
    TAK4_ROOMS.set_story_fields(room, {
      story_index = story_index,
      floor_h = opts.floor_h,
      ceil_h = opts.ceil_h,
      ground_datum = ground_datum,
      slab_owner = room,
      roof_owner = host or room,
    })
  else
    room.story_index = story_index
    room.floor_h = opts.floor_h
    room.ceil_h = opts.ceil_h
    room.ground_datum = ground_datum
    room.slab_owner = room
    room.roof_owner = host or room
    room.story_chunks = room.story_chunks or { floor={}, ceil={}, liquid={} }
    room.story_edges = room.story_edges or { floor={}, ceil={} }
  end
  room.level = level
  room.cells = {}
  room.host = host
  room.tower = tower
  room.is_story_room = true
  local role = opts.role
  if not role then
    if opts.annex then role = "annex" else role = "entry" end
  end
  if role == "annex" or role == "gallery" or opts.annex then
    room.annex = true
    room.is_annex = true
    room.is_gallery = true
  elseif role == "wing" then
    room.is_wing = true
  else
    role = role or "entry"
    room.is_entry = true
  end
  room.story_role = role
  room.room_role = role
  if TAK4_ROOMS and TAK4_ROOMS.prepare_story_room then
    TAK4_ROOMS.prepare_story_room(LEVEL, room, { role = role })
  end
  table.insert(LEVEL.story_rooms, room)
  graph.rooms[id] = room
  if tower then table.insert(tower.rooms, room) end
  return room
end

local function refresh_room_story_ownership(room)
  if type(room) ~= "table" then return end
  if room.slab_owner == nil then room.slab_owner = room end
  local roof_owner
  for _,cell in ipairs(room.cells or {}) do
    if cell.slab_owner == nil then cell.slab_owner = room end
    local owner = cell.roof_owner
    if owner == nil then owner = room.host or room end
    cell.roof_owner = owner
    if roof_owner == nil then roof_owner = owner end
  end
  if roof_owner ~= nil then room.roof_owner = roof_owner end
end

-- Summary room-level roof_owner uses the first cell owner if a room ever
-- spans mixed ceilings; cells carry the exact per-cell ownership.
function V.refresh_story_ownership(tower)
  if type(tower) == "table" and type(tower.rooms) == "table" then
    for _,room in ipairs(tower.rooms) do refresh_room_story_ownership(room) end
  end
end

function V.build(LEVEL, SEEDS, plate, plan, material)
  local A = plan.A
  local lower, upper, roof = plan.base, plate.floor_h, plan.top
  local core_rx1 = plan.core_rx1 or plan.rx1
  local core_ry1 = plan.core_ry1 or plan.ry1
  local core_rx2 = plan.core_rx2 or plan.rx2
  local core_ry2 = plan.core_ry2 or plan.ry2
  local C1,C2 = SEEDS[core_rx1][core_ry1],SEEDS[core_rx2][core_ry2]
  local cx,cy,cX,cY = C1.x1,C1.y1,C2.x2,C2.y2
  local x,y,X,Y = plate.x1,plate.y1,plate.x2,plate.y2
  local across_x = plan.dir == 2 or plan.dir == 8
  local mid = across_x and (x+X)/2 or (y+Y)/2
  local function axis(px,py) return across_x and px or py end
  local graph = LEVEL.storeys or {rooms={}, links={}, towers={}}
  graph.rooms = graph.rooms or {}
  graph.towers = graph.towers or {}
  LEVEL.storeys = graph
  if TAK4_ROOMS and TAK4_ROOMS.sync_story_collection then
    TAK4_ROOMS.sync_story_collection(LEVEL)
  end
  local level = plan.level
  local tower = plan.tower
  local ground_datum = (tower and tower.base) or plan.ground_datum or plan.base
  local function new_room(opts)
    return V.new_story_room(LEVEL, graph, tower, {
      level = level,
      floor_h = upper,
      ceil_h = roof,
      ground_datum = ground_datum,
      host = A.room,
      annex = opts and opts.annex,
      role = opts and opts.role,
    })
  end
  local entry = new_room({role="entry"})
  local wing = plan.wing and new_room({role="wing"})
  local annex_room = plan.annex and new_room({annex=true, role="annex"})
  plate.name,plate.entry = "STOREY_"..plate.id,entry
  local cell_room = {}
  local shell_cells = {}
  local function register(S,sz,owner,ceiling,slab_owner,roof_owner)
    local floor = upper + (sz-level)*V.pitch
    local cell = {sx=S.sx, sy=S.sy, sz=sz, room=owner, floor_h=floor,
                  ceil_h=ceiling, area=A, seed=S,
                  slab_owner=slab_owner or owner,
                  roof_owner=roof_owner}
    S:add_z_span({z1=floor,z2=ceiling, floor_h=floor, kind="room",
                  name=owner.name,owner=owner,cell=cell})
    assert(S:storey_at(floor)==cell)
    return cell
  end
  for sx=plan.rx1,plan.rx2 do
    for sy=plan.ry1,plan.ry2 do
      local S = SEEDS[sx][sy]
      local in_core = sx>=core_rx1 and sx<=core_rx2 and sy>=core_ry1 and sy<=core_ry2
      local room = entry
      if not in_core and annex_room then
        room = annex_room
      elseif wing and (axis(S.mid_x,S.mid_y)-mid)*(plan.center-mid)<0 then
        room = wing
      end
      cell_room[S] = room
      if level == 1 and S.area == A then
        register(S,0,A.room,plate.slab_bottom,A.room,room)
      end
      S:add_z_span({z1=plate.slab_bottom,z2=upper,kind="slab",owner=room,name=room.name})
      -- This story's floor slab is the ceiling/roof of the cell below it.
      for _,sp in ipairs(S.z_spans or {}) do
        if sp.kind == "room" and sp.cell and sp.cell.room ~= room and
           math.abs((sp.cell.ceil_h or sp.z2) - plate.slab_bottom) < 0.5 then
          sp.cell.roof_owner = room
        end
      end
      local cell = register(S,level,room,roof,room,A.room)
      table.insert(room.cells,cell)
      table.insert(shell_cells,cell)
      table.insert(plate.seeds,S)
      S.must_walk = true
    end
  end
  local mats = plan.shell_materials or
    { wall = material, floor = A.floor_mat or material, ceil = A.ceil_mat or material }
  if entry then entry.story_materials = mats end
  if wing then wing.story_materials = mats end
  if annex_room then annex_room.story_materials = mats end

  local slab_slot = {
    x1 = x, y1 = y, x2 = X, y2 = Y,
    z1 = plate.slab_bottom, z2 = upper,
    wall = mats.wall, floor = mats.floor, ceil = mats.ceil,
  }
  local roof_slot
  local ax1,ay1,ax2,ay2
  if annex_room then
    if plan.dir==2 then ax1,ay1,ax2,ay2 = cx,cY,cX,Y
    elseif plan.dir==8 then ax1,ay1,ax2,ay2 = cx,y,cX,cy
    elseif plan.dir==4 then ax1,ay1,ax2,ay2 = cX,cy,X,cY
    else ax1,ay1,ax2,ay2 = x,cy,cx,cY end
    if not plan.is_top and not plan.annex_above then
      for _,cell in ipairs(annex_room.cells) do
        local S = cell.seed
        S:add_z_span({z1=roof,z2=roof+V.slab,kind="slab",
                      owner=annex_room,name=annex_room.name.." roof"})
        cell.roof_owner = annex_room
      end
      -- Structural roof/cap slot: emitted by the shared story renderer
      -- (Render_chunk -> story context) with the same materials/transform.
      roof_slot = {
        x1 = ax1, y1 = ay1, x2 = ax2, y2 = ay2,
        z1 = roof, z2 = roof + V.slab,
        wall = mats.wall, floor = mats.floor, ceil = mats.ceil,
      }
    end
  end
  refresh_room_story_ownership(entry)
  if wing then refresh_room_story_ownership(wing) end
  if annex_room then refresh_room_story_ownership(annex_room) end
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
  if TAK4_ROOMS and TAK4_ROOMS.register_link then
    TAK4_ROOMS.register_link(LEVEL, stair)
  end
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
  local openings = {}
  for _,op in ipairs(plan.openings and plan.openings[plan.level] or {}) do
    table.insert(openings,op)
  end
  local door_ops = {}
  local function wall_run(dir,line,a,b,z1,z2,plain)
    if b<=a or z2<=z1 then return end
    -- Full-height runs keep the shared prefab/material/bay path enabled;
    -- lintels above openings stay plain so trim never crowds a doorway.
    table.insert(walls,{dir=dir,outside=line,u1=a,u2=b,z1=z1,z2=z2,
      plain=plain == true,material=material,key=table.concat({dir,line,z1,z2},":")})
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
      wall_run(dir,line,cut.u1,cut.u2,upper+144,roof,true)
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
  plate.doors = {}
  local function add_door(from,to,dir,line,center)
    local door = {kind="door",from=from,to=to,width=192,
                  center=center,line=line,dir=dir,floor_h=upper}
    table.insert(plate.doors,door)
    table.insert(graph.links,door)
    if tower then table.insert(tower.links,door) end
    if TAK4_ROOMS and TAK4_ROOMS.register_link then
      TAK4_ROOMS.register_link(LEVEL, door)
    end
    return door
  end
  if wing then
    local dir = across_x and 4 or 2
    local a,b = across_x and cy or cx, across_x and cY or cX
    local center = (a+b)/2
    wall(dir,mid,a+16,center-96)
    wall(dir,mid,center+96,b-16)
    plate.door = add_door(entry,wing,dir,mid,center)
  end
  if annex_room then
    local back = 10-plan.dir
    local line, u1,u2 = 0,0,0
    if back==2 then line,u1,u2 = cy+8,cx+8,cX-8
    elseif back==8 then line,u1,u2 = cY-8,cx+8,cX-8
    elseif back==4 then line,u1,u2 = cx+8,cy+8,cY-8
    else line,u1,u2 = cX-8,cy+8,cY-8 end
    local baseU = (back==2 or back==8) and cx or cy
    local centers = {baseU+128,baseU+384}
    for _,center in ipairs(centers) do
      table.insert(openings,{dir=back,line=line,u1=center-96,u2=center+96})
      door_ops[#door_ops+1] = {center=center}
    end
    wall(back,line,u1,u2)
    for _,c in ipairs(centers) do
      local px,py,qx,qy
      if back==2 then px,py,qx,qy = c,cy+64,c,cy-64
      elseif back==8 then px,py,qx,qy = c,cY-64,c,cY+64
      elseif back==4 then px,py,qx,qy = cx+64,c,cx-64,c
      else px,py,qx,qy = cX-64,c,cX+64,c end
      local S1 = Seed_from_coord(px,py,SEEDS)
      local S2 = Seed_from_coord(qx,qy,SEEDS)
      local from = cell_room[S1] or S1:storey_at(upper).room
      local to = cell_room[S2] or S2:storey_at(upper).room
      add_door(from,to,back,line,c)
    end
    gui.printf("4TAK annex: tower=%d level=%d room=%s xy=%d,%d..%d,%d core=%d,%d..%d,%d floor=%d roof=%d doors=%d\n",
      tower and tower.id or 0,level,annex_room.name,ax1,ay1,ax2,ay2,
      cx,cy,cX,cY,upper,roof,#centers)
  end

  -- Structural shell slots: V.build now owns only vertical infrastructure
  -- (slabs/roof slots, openings, stair cuts, dividers, links). The shared
  -- story renderer consumes these slots through story_chunks/story_edges and
  -- Render_chunk using the room's story context. Assign each wall run to the
  -- story room it encloses so story_edges are room-local.
  local function wall_room(w)
    local horizontal = w.dir == 2 or w.dir == 8
    local mid = (w.u1 + w.u2) / 2
    local px, py
    if horizontal then
      px = mid
      py = w.outside + (w.dir == 2 and 32 or -32)
    else
      px = w.outside + (w.dir == 4 and 32 or -32)
      py = mid
    end
    local S = Seed_from_coord(px, py, SEEDS)
    return S and cell_room[S] or entry
  end
  for _, w in ipairs(walls) do
    w.room = wall_room(w)
  end
  -- Explicit stair-cut intervals on the stair-facing outer wall. Story edge
  -- dressing uses these (with openings/doors) to keep 192-wide passages clear.
  local function outer_wall_line(dir)
    if dir == 2 then return y + 8 end
    if dir == 8 then return Y - 8 end
    if dir == 4 then return x + 8 end
    return X - 8
  end
  local stair_cuts = {}
  do
    local dir = stair.dir
    local line = outer_wall_line(dir)
    if plan.turn then
      table.insert(stair_cuts,{dir=dir,line=line,u1=mid-224,u2=mid-32})
      table.insert(stair_cuts,{dir=dir,line=line,u1=mid+32,u2=mid+224})
    elseif stair.center and stair.width then
      table.insert(stair_cuts,{dir=dir,line=line,
        u1=stair.center-stair.width/2,u2=stair.center+stair.width/2})
    end
  end
  local shell = {
    walls = walls,
    slab = slab_slot,
    materials = mats,
    openings = openings,
    doors = plate.doors,
    stair_cuts = stair_cuts,
    cells = shell_cells,
  }
  plate.story_shell = shell
  plate.slab_slot = slab_slot

  if TAK4_STORY_CONTEXT and TAK4_STORY_CONTEXT.populate then
    local common = {
      grid = SEEDS, materials = mats, host_area = A,
      walls = walls, openings = openings, doors = plate.doors,
      stair_cuts = stair_cuts,
    }
    local function publish(R, extra)
      local data = {}
      for k, v in pairs(common) do data[k] = v end
      for k, v in pairs(extra or {}) do data[k] = v end
      TAK4_STORY_CONTEXT.populate(LEVEL, R, data)
      local ctx = TAK4_STORY_CONTEXT.for_room(LEVEL, R, {
        grid = SEEDS, materials = mats, host_area = A,
      })
      TAK4_STORY_CONTEXT.refresh_exposure(LEVEL, R, ctx)
    end
    publish(entry, { slab_slot = slab_slot, shell = shell, primary = true })
    if wing then publish(wing, nil) end
    if annex_room then publish(annex_room, { roof_slot = roof_slot }) end
  end
  if TAK4_ROOMS and TAK4_ROOMS.prepare_story_room then
    TAK4_ROOMS.prepare_story_room(LEVEL, entry, { role = "entry" })
    if wing then TAK4_ROOMS.prepare_story_room(LEVEL, wing, { role = "wing" }) end
    if annex_room then
      TAK4_ROOMS.prepare_story_room(LEVEL, annex_room, { role = "annex" })
    end
  end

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
      local function seed_at(d,uu)
        local x,y = axis=="x" and d or uu, axis=="x" and uu or d
        return Seed_from_coord(x,y,SEEDS)
      end
      local Aexit,Bexit = axis=="x" and 6 or 8, axis=="x" and 4 or 2
      if Aexit == A.plan.dir or Bexit == B.plan.dir then return end
      local function level_bounds(plan,level)
        local rx1,ry1,rx2,ry2 = V.expanded_bounds(plan,level)
        local S1,S2 = SEEDS[rx1][ry1],SEEDS[rx2][ry2]
        return S1.x1,S1.y1,S2.x2,S2.y2
      end
      local function axis_bounds(x1,y1,x2,y2)
        if axis=="x" then return x1,x2,y1,y2 end
        return y1,y2,x1,x2
      end
      local floorsA,floorsB = floor_count(A.plan),floor_count(B.plan)
      local stories = {}
      for la=1,floorsA-1 do
        local za = A.plan.base + la*V.pitch
        if za+144 <= A.plan.A.ceil_h then
          local ax1,ay1,ax2,ay2 = level_bounds(A.plan,la)
          local Ad1,Ad2,Au1,Au2 = axis_bounds(ax1,ay1,ax2,ay2)
          for lb=1,floorsB-1 do
            local zb = B.plan.base + lb*V.pitch
            local dz = math.abs(za-zb)
            if zb+144 <= B.plan.A.ceil_h then
              local bx1,by1,bx2,by2 = level_bounds(B.plan,lb)
              local Bd1,Bd2,Bu1,Bu2 = axis_bounds(bx1,by1,bx2,by2)
              local lo,hi = math.max(Au1,Bu1),math.min(Au2,Bu2)
              local spanLen = Bd1-Ad2
              if Ad2 < Bd1 and hi-lo >= 256 and
                 (dz == 0 or (dz % 16 == 0 and dz <= V.pitch and
                  spanLen >= dz/16*24 + 96)) then
                table.insert(stories,{za=za,zb=zb,la=la,lb=lb,dz=dz,flat=dz==0,
                  Ad1=Ad1,Ad2=Ad2,Au1=Au1,Au2=Au2,
                  Bd1=Bd1,Bd2=Bd2,Bu1=Bu1,Bu2=Bu2,lo=lo,hi=hi})
              end
            end
          end
        end
      end
      table.sort(stories,function(p,q)
        if p.flat ~= q.flat then return p.flat end
        if p.dz ~= q.dz then return p.dz < q.dz end
        if p.za ~= q.za then return p.za > q.za end
        return p.lb < q.lb
      end)
      -- Both lanes must cross the same host boundary exactly once.
      -- Independent towers in one hall have no host wall to cut.
      local shared = A.plan.A == B.plan.A
      local function corridor(p,u,zLo,zHi)
        local boundary,cells = nil,{}
        for _,off in ipairs({-64,64}) do
          local previous,split
          for d=p.Ad2-64,p.Bd1+64,128 do
            local S = seed_at(d,u+off)
            if not S or S.diagonal or S.top or S.is_dead or S.must_walk or
               S.tak4_route_open or S:z_span_count()>0 then return end
            local area = S:area_at(zLo)
            if not area or (S.ceil_h or area.ceil_h or 0)<zHi+144 then return end
            if not shared and area==B.plan.A and not split then split=d-64 end
            if area~=(split and B.plan.A or A.plan.A) then return end
            if previous and (previous.edge[Aexit] or S.edge[Bexit]) then return end
            previous = S
            if d>p.Ad2 and d<p.Bd1 then
              local cl = LEVEL.tak4_tower_claims and LEVEL.tak4_tower_claims[S]
              if cl then
                for _,v in ipairs(cl) do
                  if v.z1 < zHi+160 and zLo-V.slab < v.z2 then return end
                end
              end
              local C = S.chunk
              if C and (C.kind~="floor" or C.is_bossy or
                 (C.content and C.content~="NOTHING") or
                 (C.ceil_above and C.ceil_above.content and C.ceil_above.content~="NOTHING")) then return end
              for _,E in pairs(S.edge) do if E.conn then return end end
              table.insert(cells,S)
            end
          end
          if not shared and (not split or split<p.Ad2 or split>p.Bd1 or (boundary and split~=boundary)) then return end
          boundary=split
        end
        return boundary,cells
      end
      local chosen,u,boundary,cells
      for _,st in ipairs(stories) do
        local zLo,zHi = math.min(st.za,st.zb),math.max(st.za,st.zb)
        for center=st.lo+128,st.hi-128,128 do
          -- Avoid a room divider at the mouth of the bridge.
          if (st.Au2-st.Au1==256 or center~=(st.Au1+st.Au2)/2) and
             (st.Bu2-st.Bu1==256 or center~=(st.Bu1+st.Bu2)/2) then
            local bd,cs = corridor(st,center,zLo,zHi)
            if cs then chosen,u,boundary,cells = st,center,bd,cs ; break end
          end
        end
        if cells then break end
      end
      if not cells then return end
      local p = chosen
      local zA,la_chosen,lb_chosen = chosen.za,chosen.la,chosen.lb
      local acell = seed_at(p.Ad2-32,u)
      local bcell = seed_at(p.Bd1+32,u)
      if not (acell and bcell) then return nil end
      local Aline = Aexit==6 and p.Ad2-8 or Aexit==4 and p.Ad1+8
        or Aexit==8 and p.Ad2-8 or p.Ad1+8
      local Bline = Bexit==6 and p.Bd2-8 or Bexit==4 and p.Bd1+8
        or Bexit==8 and p.Bd2-8 or p.Bd1+8
      A.plan.openings = A.plan.openings or {}
      A.plan.openings[la_chosen] = A.plan.openings[la_chosen] or {}
      table.insert(A.plan.openings[la_chosen],{dir=Aexit,line=Aline,u1=u-96,u2=u+96})
      B.plan.openings = B.plan.openings or {}
      B.plan.openings[lb_chosen] = B.plan.openings[lb_chosen] or {}
      table.insert(B.plan.openings[lb_chosen],{dir=Bexit,line=Bline,u1=u-96,u2=u+96})
      return {
        kind="bridge", axis=axis, d1=p.Ad2, d2=p.Bd1, boundary=boundary, u=u, cells=cells,
        z=zA, z2=chosen.zb, stair=not chosen.flat,
        from_level=la_chosen, to_level=lb_chosen,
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
    local to_room = to_tower and room_for(to_tower,b.z2 or b.z,b.to_cell)
    assert(from_room and to_room,"planned tower bridge missing its landing")
    do
      b.id = #graph.bridges+1
      b.from,b.to = from_room,to_room
      b.slab_owner,b.roof_owner = b,b
      table.insert(graph.bridges,b)
      table.insert(graph.links,b)
      if TAK4_ROOMS and TAK4_ROOMS.register_link then
        TAK4_ROOMS.register_link(LEVEL, b)
      end
      local axis,u,z,bd = b.axis,b.u,b.z,b.boundary
      local zLo,zHi = math.min(b.z,b.z2 or b.z),math.max(b.z,b.z2 or b.z)
      for _,S in ipairs(b.cells) do
        S.must_walk=true
        S:add_z_span({kind="bridge",owner=b,z1=zLo-V.slab,z2=zHi+144,
                      floor_h=zLo,area=S:base_area(),name="tower bridge"})
      end
      local z=z -- keep local for flat geometry compatibility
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
      local z2 = b.z2 or z
      local zLo,zHi = math.min(z,z2),math.max(z,z2)
      local bottom = zLo-48
      local function point_xy(d,uu)
        if axis=="x" then return d,uu end
        return uu,d
      end
      b.path = {}
      if not b.stair then
        box(b.d1,b.d2,u-112,u+112,z-48,z,wall,floor,ceil)
        box(b.d1,b.d2,u-112,u+112,z+144,z+160,wall,ceil,ceil)
        box(b.d1,b.d2,u-112,u-96,z,z+144,wall,wall,wall)
        box(b.d1,b.d2,u+96,u+112,z,z+144,wall,wall,wall)
        -- Sample deck centres; a probe exactly on a slab seam can miss
        -- both solids. The nearest storey nodes provide the landing links.
        for d=b.d1+64,b.d2-64,128 do
          local x,y = point_xy(d,u)
          table.insert(b.path,{x=x,y=y,z=z})
        end
      else
        local steps=math.floor((zHi-zLo)/16)
        local run=steps*24
        local slack=(b.d2-b.d1)-run
        local landA=math.floor(slack/2)
        local landB=slack-landA
        local up=(z2>z) and 1 or -1
        local dLow=(up==1) and b.d1 or b.d2
        local function D(t) return dLow+up*t end
        local function seg(t1,t2)
          local p,q=D(t1),D(t2)
          return math.min(p,q),math.max(p,q)
        end
        local a0,a1=seg(0,landA)
        box(a0,a1,u-112,u+112,bottom,zLo,wall,floor,ceil)
        for i=1,steps do
          local s0,s1=seg(landA+(i-1)*24,landA+i*24)
          box(s0,s1,u-112,u+112,bottom,zLo+i*16,wall,floor,ceil)
        end
        local b0,b1=seg(landA+run,b.d2-b.d1)
        box(b0,b1,u-112,u+112,bottom,zHi,wall,floor,ceil)
        box(b.d1,b.d2,u-112,u-96,bottom,zHi+144,wall,wall,wall)
        box(b.d1,b.d2,u+96,u+112,bottom,zHi+144,wall,wall,wall)
        box(b.d1,b.d2,u-112,u+112,zHi+144,zHi+160,wall,ceil,ceil)
        local asc={}
        local L=b.d2-b.d1
        local x,y=point_xy(D(24),u)
        table.insert(asc,{x=x,y=y,z=zLo})
        for i=1,steps do
          x,y=point_xy(D(landA+(i-0.5)*24),u)
          table.insert(asc,{x=x,y=y,z=zLo+i*16})
        end
        x,y=point_xy(D(L-24),u)
        table.insert(asc,{x=x,y=y,z=zHi})
        if up>0 then
          b.path=asc
        else
          for i=#asc,1,-1 do table.insert(b.path,asc[i]) end
        end
      end
      if bd then
        local base_lo = math.min(b.areaA.floor_h,b.areaB.floor_h)
        local roof_hi = math.max(b.areaA.ceil_h,b.areaB.ceil_h)
        local top=zHi+160
        box(bd-8,bd+8,u-128,u+128,base_lo,bottom,wall,ceil,wall)
        box(bd-8,bd+8,u-128,u+128,top,roof_hi,wall,ceil,wall)
        box(bd-8,bd+8,u-128,u-112,bottom,top,wall,wall,wall)
        box(bd-8,bd+8,u+112,u+128,bottom,top,wall,wall,wall)
      end
      local ax,ay = point_xy(b.d1-64,u)
      local bx,by = point_xy(b.d2+64,u)
      b.ax,b.ay,b.bx,b.by = ax,ay,bx,by
      b.az,b.bz = z,z2
      gui.printf("4TAK bridge: bridge=%d kind=tower-tower from=%s to=%s z=%d width=%d clear=%d axis=%s x1=%d y1=%d x2=%d y2=%d z2=%d stair=%d\n",
        b.id,from_room.name,to_room.name,z,b.width,b.clear,axis,ax,ay,bx,by,
        z2,b.stair and 1 or 0)
    end
  end
end

function V.construct(LEVEL,SEEDS,host,plan)
  plan.floors = V.floor_count(plan)
  local graph = LEVEL.storeys or {rooms={}, links={}, towers={}}
  graph.rooms = graph.rooms or {}
  graph.towers = graph.towers or {}
  LEVEL.storeys = graph
  if TAK4_ROOMS and TAK4_ROOMS.sync_story_collection then
    TAK4_ROOMS.sync_story_collection(LEVEL)
  end
  local tower = {id=#graph.towers+1, host=host, host_name=host.name,
                 plan=plan, floors=plan.floors, base=plan.base, top=plan.top,
                 rooms={}, links={}}
  table.insert(graph.towers,tower)
  local previous
  for level=1,plan.floors-1 do
    local p = table.copy(plan)
    p.level,p.previous,p.extra,p.full_top,p.tower = level,previous,plan.turn,plan.top,tower
    p.base = plan.base+(level-1)*V.pitch
    p.ground_datum = plan.base
    p.core_rx1,p.core_ry1,p.core_rx2,p.core_ry2 = plan.rx1,plan.ry1,plan.rx2,plan.ry2
    p.annex = not not (plan.annex_levels and plan.annex_levels[level])
    p.annex_above = not not (plan.annex_levels and plan.annex_levels[level+1])
    p.is_top = level == plan.floors-1
    if p.annex then
      p.rx1,p.ry1,p.rx2,p.ry2 = V.expanded_bounds(plan,level)
    end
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
  V.refresh_story_ownership(tower)
  gui.printf("4TAK tower: tower=%d host=%s floors=%d base=%d roof=%d\n",
    tower.id,host.name,plan.floors,plan.base,plan.top)
  return true
end

-- Account for hull radius at the jambs, including diagonal links and
-- placements whose centres lie just outside the divider brush.
function V.clear(plate,x,y,radius)
  local doors = plate.doors or (plate.door and {plate.door})
  if not doors or #doors == 0 then return true end
  for _,door in ipairs(doors) do
    local u,v = x,y
    if door.dir == 2 or door.dir == 8 then u,v = y,x end
    if math.abs(u-door.line) < 8+radius and
       math.abs(v-door.center) > door.width/2-radius then return false end
  end
  return true
end

function V.link(plate,a,b)
  local doors = plate.doors or (plate.door and {plate.door})
  if not doors or #doors == 0 or a.storey == b.storey then return true end
  local dx,dy = b.x-a.x,b.y-a.y
  local groups = {}
  for _,door in ipairs(doors) do
    local horizontal = door.dir == 2 or door.dir == 8
    local key = door.dir..":"..door.line
    local g = groups[key]
    if not g then g = {horizontal=horizontal,line=door.line,spans={}}
      groups[key]=g end
    table.insert(g.spans,{center=door.center,half=door.width/2})
  end
  for _,g in pairs(groups) do
    local u,d = a.x,dx
    local v0,dv = a.y,dy
    if g.horizontal then u,d = a.y,dy; v0,dv = a.x,dx end
    if d ~= 0 then
      local entered = false
      for _,off in ipairs({-24,24}) do
        local t = (g.line+off-u)/d
        if t >= 0 and t <= 1 then
          entered = true
          local v = v0+t*dv
          local ok = false
          for _,sp in ipairs(g.spans) do
            if math.abs(v-sp.center) <= sp.half-16 then ok = true end
          end
          if not ok then return false end
        end
      end
    end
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
    c.slab_owner,c.roof_owner = c,c
    table.insert(LEVEL.tak4_crossings,c)
    if LEVEL.storeys then table.insert(LEVEL.storeys.links,c) end
    if TAK4_ROOMS and TAK4_ROOMS.register_link then
      TAK4_ROOMS.register_link(LEVEL, c)
    end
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
