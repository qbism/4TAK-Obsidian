-- 4TAK vertical-space index and unified room facade.
--
-- Public namespaces:
--   TAK4_VERTICAL - z-space index and ownership queries.
--   TAK4_ROOMS    - unified base/storey room iteration and story metadata.
--   SEED_CLASS    - elevation aliases: space_at, spaces_in, area_at, and
--                   storey_at (defined in scripts/storeys_4TAK.lua).
--
-- Section order:
--   1. TAK4_VERTICAL state and local helpers
--      (room_of, span_area, register, index_seed).
--   2. TAK4_VERTICAL.index / get / space_at / area_at / spaces_in.
--   3. SEED_CLASS elevation aliases (space_at, spaces_in, area_at).
--   4. TAK4_ROOMS facade:
--      each_base, each_story, each, all, story_rooms, links, is_story_room,
--      exposure (with file-local seed lookup/classification helpers),
--      refresh_room, refresh_all, floor_of, queue_links.
--
-- Private helpers stay local to this file; public names are module-prefixed.
-- See docs/4TAK-data-contracts.md and scripts/types_4TAK.lua for the record
-- schemas and ownership/lifecycle rules.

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
  if LEVEL then
    LEVEL.tak4_vertical = index
    LEVEL.spaces = index.spaces
    -- Keep the active seed grid on the level so facade queries
    -- (TAK4_ROOMS.exposure) never depend on a global SEEDS lookup.
    LEVEL.tak4_seeds = SEEDS
  end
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
-- minimal room-facing surface (is_story_room, env, theme, size, story
-- elevation, budgets as the migration lands).
TAK4_ROOMS = TAK4_ROOMS or {}

function TAK4_ROOMS.each_base(LEVEL, callback)
  if type(LEVEL) ~= "table" or type(callback) ~= "function" then return end
  for _,R in ipairs(LEVEL.rooms or {}) do callback(R,"base") end
end

function TAK4_ROOMS.each_story(LEVEL, callback)
  if type(LEVEL) ~= "table" or type(callback) ~= "function" then return end
  for _,R in ipairs(TAK4_ROOMS.story_rooms(LEVEL)) do callback(R,"storey") end
end

function TAK4_ROOMS.each(LEVEL, callback)
  TAK4_ROOMS.each_base(LEVEL, callback)
  TAK4_ROOMS.each_story(LEVEL, callback)
end

function TAK4_ROOMS.all(LEVEL)
  local out={}
  TAK4_ROOMS.each(LEVEL,function(R) table.insert(out,R) end)
  return out
end

function TAK4_ROOMS.story_rooms(LEVEL)
  if type(LEVEL) ~= "table" or type(LEVEL.storeys) ~= "table" then return {} end
  return LEVEL.storeys.rooms or {}
end

-- Story links in insertion order: stair, door, bridge and crossing records.
-- The returned table is the live LEVEL.storeys.links list; treat as read-only.
function TAK4_ROOMS.links(LEVEL)
  if type(LEVEL) ~= "table" or type(LEVEL.storeys) ~= "table" then return {} end
  return LEVEL.storeys.links or {}
end

function TAK4_ROOMS.is_story_room(R)
  return R and R.is_story_room == true
end

-- Exposure classification helpers. These are deliberately conservative:
-- missing seed grids, cells or area methods never claim an opening, and an
-- adjacent occupied storey cell at the same elevation blocks exposure.
local CARDINAL_DIRS = {2,4,6,8}
local DIR_DX = {[2]=0,[4]=-1,[6]=1,[8]=0}
local DIR_DY = {[2]=-1,[4]=0,[6]=1,[8]=1}

local function seed_base_area(S)
  if type(S) ~= "table" then return nil end
  if type(S.base_area) == "function" then return S:base_area() end
  return S.area
end

local function seed_storey_at(S,z)
  if type(S) ~= "table" or z == nil then return nil end
  if type(S.storey_at) ~= "function" then return nil end
  return S:storey_at(z)
end

-- A diagonal half only borders two cardinal directions; the other sides are
-- the diagonal split or map boundary and must not be reported as sky.
local function is_border_dir(S,dir)
  local d = S.diagonal
  if not d then return true end
  if d == 1 then return dir == 2 or dir == 4 end
  if d == 3 then return dir == 2 or dir == 6 end
  if d == 7 then return dir == 4 or dir == 8 end
  if d == 9 then return dir == 6 or dir == 8 end
  return false
end

local function neighbor_seed(S,dir,seeds)
  if not seeds or not S then return nil end
  if type(S.neighbor) == "function" then
    return S:neighbor(dir,nil,seeds)
  end
  local sx,sy = S.sx,S.sy
  if type(sx) ~= "number" or type(sy) ~= "number" then return nil end
  local col = seeds[sx + DIR_DX[dir]]
  local N = type(col) == "table" and col[sy + DIR_DY[dir]] or nil
  if N and N.diagonal then
    -- Same diagonal-half resolution as SEED_CLASS.neighbor for square seeds.
    if dir == 2 and N.top then return N.top end
    if dir == 4 and N.diagonal == 1 and N.top then return N.top end
    if dir == 6 and N.diagonal == 3 and N.top then return N.top end
  end
  return N
end

local function classify_exposure(LEVEL,R,cell,z,dir)
  local seeds = type(LEVEL) == "table" and LEVEL.tak4_seeds or nil
  local S = type(cell) == "table" and cell.seed or nil
  if type(seeds) ~= "table" or type(S) ~= "table" or S.is_dead then return nil end
  if not is_border_dir(S,dir) then return nil end

  local N = neighbor_seed(S,dir,seeds)
  if not N then
    -- Valid border with no neighbouring seed: the edge of the seed grid.
    return "sky"
  end
  if N.is_dead then return nil end

  -- Any indexed walkable storey cell at this elevation seals the edge,
  -- whether it belongs to this room or another interior story room.
  if seed_storey_at(N,z) then return nil end

  local B = seed_base_area(N)
  if not B then
    -- A live seed inside the grid with no base area: open void in the
    -- base plan.
    return "open"
  end
  if B.mode == "void" or B.mode == "scenic" then return "open" end
  if B.mode == "nature" or (B.room and B.room.is_cave) then return "open" end
  if B.is_outdoor or (B.room and (B.room.is_outdoor or B.room.is_park)) then
    return "yard"
  end

  -- Missing helper is treated as closed (no false window claim).
  local closed = true
  if type(B.is_closed_to_sky) == "function" then closed = B:is_closed_to_sky() end
  if not closed or B.ceil_mat == "_SKY" then return "sky" end

  if B.mode == "floor" and B.floor_h and B.ceil_h and
     B.ceil_h >= z + 128 then
    -- Open hall/atrium volume or another storey's airspace above the base.
    return "open"
  end
  return nil
end

-- Classify room boundary edges at the room's own floor elevation.
-- A neighbouring cell may be open air/atrium, an outdoor yard/park, sky,
-- or another storey room at the same level. These tags let any story use
-- window/overlook prefabs without checking whether it is story one.
--
-- Seeded from TAK4_VERTICAL.index(LEVEL,SEEDS): uses LEVEL.tak4_seeds
-- (not a global) and SEED_CLASS.neighbor for diagonal/top halves.
-- Missing level/cell/grid data yields a sealed result, never a crash or
-- spurious sky exposure. `has_open` is true for either "open" or "sky";
-- `has_yard` and `has_sky` report those exact kinds.
function TAK4_ROOMS.exposure(LEVEL,R)
  if type(R) ~= "table" or type(R.cells) ~= "table" then
    return {dirs={},has_open=false,has_yard=false,has_sky=false}
  end
  local dirs={}
  local priority={open=1,sky=2,yard=3}
  local function mark(dir,kind)
    local old=dirs[dir]
    if not old or priority[kind]>priority[old] then dirs[dir]=kind end
  end
  for _,cell in ipairs(R.cells) do
    if type(cell) == "table" then
      local z = R.floor_h
      if z == nil then z = cell.floor_h end
      if z ~= nil then
        for _,dir in ipairs(CARDINAL_DIRS) do
          local kind = classify_exposure(LEVEL,R,cell,z,dir)
          if kind then mark(dir,kind) end
        end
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
  if type(LEVEL) ~= "table" or type(LEVEL.storeys) ~= "table" or
     type(LEVEL.storeys.links) ~= "table" or type(reach) ~= "table" then
    return
  end
  for _=1,16 do
    local changed=false
    for _,L in ipairs(LEVEL.storeys.links) do
      local a,b=L.from,L.to
      if a and b then
        if reach[a] and not reach[b] then reach[b]=true; changed=true end
        if reach[b] and not reach[a] then reach[a]=true; changed=true end
      end
    end
    if not changed then break end
    if changed_ref then changed_ref.changed=true end
  end
end
