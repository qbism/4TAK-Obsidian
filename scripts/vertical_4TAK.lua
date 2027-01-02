-- Global 3D vertical-space index for 4TAK.
--
-- Base room areas still populate S.area during the horizontal layout pass.
-- This module records the z-aware spaces on every seed and exposes queries
-- that do not assume a single area per XY cell.

TAK4_VERTICAL = { spaces = {}, by_seed = {}, by_area = {} }

local function room_of(area, span)
  if span and span.cell and span.cell.room then return span.cell.room end
  if span and span.owner and span.owner.name and span.kind == "room" then
    return span.owner
  end
  return area and area.room or nil
end

local function span_area(S,span)
  return span.area or (span.cell and span.cell.area) or S:base_area()
end

local function register(S,span,source,index)
  local area = span_area(S,span)
  local z1,z2 = span.z1,span.z2
  if z2 < z1 then z1,z2 = z2,z1 end
  local space = {
    id = #index.spaces + 1,
    seed = S, sx = S.sx, sy = S.sy,
    x1 = S.x1, y1 = S.y1, x2 = S.x2, y2 = S.y2,
    area = area,
    room = room_of(area,span),
    kind = span.kind or source,
    owner = span.owner,
    source = source,
    span = span,
    z1 = z1, z2 = z2,
    floor_h = span.floor_h,
    ceil_h = span.ceil_h or (span.cell and span.cell.ceil_h) or z2,
    tower = span.cell and span.cell.room and span.cell.room.tower or nil,
    level = span.cell and span.cell.room and span.cell.room.level or nil,
  }
  table.insert(index.spaces,space)
  index.by_seed[S] = index.by_seed[S] or {}
  table.insert(index.by_seed[S],space)
  if space.area then
    index.by_area[space.area] = index.by_area[space.area] or {}
    table.insert(index.by_area[space.area],space)
  end
  S.spaces = index.by_seed[S]
  if span.cell then span.cell.space = space end
  span.space = space
  return space
end

local function index_seed(S,index)
  S.spaces = nil
  local spans = S.z_spans or {}
  if #spans > 0 then
    for _,span in ipairs(spans) do
      register(S,span,span.kind or "span",index)
    end
    return
  end

  local A = S:base_area()
  if not A then return end
  local z1 = S.floor_h or A.floor_h
  local z2 = S.ceil_h or A.ceil_h
  if z1 and z2 and z2 > z1 then
    register(S,{z1=z1,z2=z2,floor_h=z1,ceil_h=z2,
      kind="base",owner=A.room or A,area=A},"base",index)
  end
end

function TAK4_VERTICAL.index(LEVEL,SEEDS)
  local index = { spaces = {}, by_seed = {}, by_area = {} }
  for sx = 1,SEED_W do
    for sy = 1,SEED_H do
      local S = SEEDS[sx] and SEEDS[sx][sy]
      if S then
        index_seed(S,index)
        if S.top then index_seed(S.top,index) end
      end
    end
  end
  LEVEL.tak4_vertical = index
  LEVEL.spaces = index.spaces
  return index
end

function TAK4_VERTICAL.get(LEVEL)
  return LEVEL and LEVEL.tak4_vertical or TAK4_VERTICAL
end

local function lookup(list,z)
  if not list then return end
  for _,space in ipairs(list) do
    if z >= space.z1 and z < space.z2 then return space end
  end
end

function TAK4_VERTICAL.space_at(LEVEL,S,z)
  local index = TAK4_VERTICAL.get(LEVEL)
  return lookup(index.by_seed[S] or S.spaces,z)
end

local function resolve_area(S,z,space)
  if space then return space.area end
  -- Towers and crossings are planned before the level index exists.
  local span = S:z_span_at(z)
  if span then return span_area(S,span) end
  return S:base_area()
end

function TAK4_VERTICAL.area_at(LEVEL,S,z)
  return resolve_area(S,z,TAK4_VERTICAL.space_at(LEVEL,S,z))
end

function TAK4_VERTICAL.spaces_in(LEVEL,area)
  local index = TAK4_VERTICAL.get(LEVEL)
  return (index.by_area and index.by_area[area]) or {}
end

-- Seed-facing aliases used by migrated callers.
function SEED_CLASS.space_at(S,z)
  return lookup(S.spaces,z)
end

function SEED_CLASS.spaces_in(S,z1,z2)
  local out = {}
  for _,space in ipairs(S.spaces or {}) do
    if z1 < space.z2 and space.z1 < z2 then table.insert(out,space) end
  end
  return out
end

function SEED_CLASS.area_at(S,z)
  return resolve_area(S,z,S:space_at(z))
end

-- Unified room view. Base rooms remain ROOM_CLASS records in LEVEL.rooms;
-- storey/gallery rooms live in LEVEL.storeys.rooms and carry the same
-- minimal room-facing surface (env, theme, size, story elevation, budgets).
TAK4_ROOMS = TAK4_ROOMS or {}

function TAK4_ROOMS.each(LEVEL, callback)
  for _,R in ipairs(LEVEL.rooms or {}) do callback(R,"base") end
  if LEVEL.storeys and LEVEL.storeys.rooms then
    for _,R in ipairs(LEVEL.storeys.rooms) do callback(R,"storey") end
  end
end

function TAK4_ROOMS.all(LEVEL)
  local out={}
  TAK4_ROOMS.each(LEVEL,function(R) table.insert(out,R) end)
  return out
end

function TAK4_ROOMS.story_rooms(LEVEL)
  return LEVEL.storeys and LEVEL.storeys.rooms or {}
end

function TAK4_ROOMS.is_story_room(R)
  return R and R.is_story_room == true
end

-- Classify room boundary edges at the room's own floor elevation.
-- A neighbouring cell may be open air/atrium, an outdoor yard/park, sky,
-- or another storey room at the same level. These tags let any story use
-- window/overlook prefabs without checking whether it is story one.
function TAK4_ROOMS.exposure(LEVEL,R)
  if not R or not R.cells then return {dirs={},has_open=false,has_yard=false,has_sky=false} end
  local z=R.floor_h
  local dirs={}
  local priority={open=1,sky=2,yard=3}
  local function mark(dir,kind)
    local old=dirs[dir]
    if not old or priority[kind]>priority[old] then dirs[dir]=kind end
  end
  for _,cell in ipairs(R.cells) do
    local S=cell.seed
    if S then
      for _,dir in ipairs({2,4,6,8}) do
        local dx,dy=geom.delta(dir)
        local col=SEEDS and SEEDS[S.sx+dx]
        local N=col and col[S.sy+dy]
        local kind
        if not N then
          kind="sky"
        else
          local occupied=(N.storey_at and N:storey_at(z))
          if not occupied or occupied.room~=R then
            local B=N:base_area()
            if not B or B.mode=="void" or B.mode=="scenic" then
              kind="open"
            elseif B.mode=="nature" or (B.room and B.room.is_cave) then
              kind="open"
            elseif B.is_outdoor or (B.room and (B.room.is_outdoor or B.room.is_park)) then
              kind="yard"
            elseif not B:is_closed_to_sky() or B.ceil_mat=="_SKY" then
              kind="sky"
            elseif B.mode=="floor" and B.floor_h and B.ceil_h and
                   B.ceil_h >= z + 128 then
              -- Open hall/atrium volume or another storey's airspace.
              kind="open"
            end
          end
        end
        if kind then mark(dir,kind) end
      end
    end
  end
  local has_open,has_yard,has_sky=false,false,false
  for _,kind in pairs(dirs) do
    if kind=="yard" then has_yard=true end
    if kind=="sky" then has_sky=true end
    if kind=="open" or kind=="sky" then has_open=true end
  end
  R.exposure={dirs=dirs,has_open=has_open,has_yard=has_yard,has_sky=has_sky}
  R.has_open_edges=has_open
  R.has_yard_edges=has_yard
  R.has_sky_edges=has_sky
  return R.exposure
end

function TAK4_ROOMS.refresh_room(LEVEL,R)
  if not TAK4_ROOMS.is_story_room(R) then return end
  TAK4_ROOMS.exposure(LEVEL,R)
  R.cell_count=#(R.cells or {})
  R.svolume=R.cell_count
end

function TAK4_ROOMS.refresh_all(LEVEL)
  for _,R in ipairs(TAK4_ROOMS.story_rooms(LEVEL)) do
    TAK4_ROOMS.refresh_room(LEVEL,R)
  end
end

-- Room-facing helpers for systems that need to treat all stories alike.
function TAK4_ROOMS.floor_of(R) return R and R.floor_h end

function TAK4_ROOMS.queue_links(LEVEL,reach,changed_ref)
  -- Story links are unlocked room-to-room links. Used by post-build quest
  -- validation or diagnostics; pre-build callers have no storeys yet.
  if not (LEVEL.storeys and LEVEL.storeys.links) then return end
  for _=1,16 do
    local changed=false
    for _,L in ipairs(LEVEL.storeys.links) do
      local a,b=L.from,L.to
      if a and b and reach then
        if reach[a] and not reach[b] then reach[b]=true; changed=true end
        if reach[b] and not reach[a] then reach[a]=true; changed=true end
      end
    end
    if not changed then break end
    if changed_ref then changed_ref.changed=true end
  end
end
