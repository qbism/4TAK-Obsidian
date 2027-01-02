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
--      story collection/fields/containers (sync_story_collection,
--      story_collection, upper_story_rooms, set_story_index/fields,
--      story_chunks/story_edges), each_base, each_story, each, all,
--      story_rooms, links, is_story_room, exposure (with file-local seed
--      lookup/classification helpers), refresh_room, refresh_all, floor_of,
--      queue_links.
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
    if type(SEED_W) == "number" and type(SEED_H) == "number" then
      LEVEL.tak4_seed_w, LEVEL.tak4_seed_h = SEED_W, SEED_H
    end
    -- Ensure the canonical unified story collection exists even when no
    -- tower was built (base/surface story records with story_index = 0).
    if TAK4_ROOMS and TAK4_ROOMS.sync_story_collection then
      TAK4_ROOMS.sync_story_collection(LEVEL)
    end
    -- Refresh per-story exposure once cells and the explicit grid lookup
    -- exist. Base room exposure is left untouched.
    if TAK4_ROOMS and TAK4_ROOMS.refresh_all then
      TAK4_ROOMS.refresh_all(LEVEL)
    end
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

-- Unified room view. Base rooms remain ROOM_CLASS records in LEVEL.rooms and
-- are referenced (same objects) in the canonical LEVEL.story_rooms collection
-- with story_index = 0. Upper storey/gallery rooms are ordinary ROOM_CLASS-
-- compatible records created by ROOM_CLASS.new_story_record, live in
-- LEVEL.story_rooms (but NOT in LEVEL.rooms), and mirror into the deprecated
-- LEVEL.storeys.rooms view as the same object references.
TAK4_ROOMS = TAK4_ROOMS or {}
TAK4_ROOMS.SURFACE_STORY_INDEX = 0

local function new_story_chunks()
  return { floor = {}, ceil = {}, liquid = {} }
end

local function new_story_edges()
  return { floor = {}, ceil = {} }
end

-- Story-local renderer/prefab context containers. Empty at creation; stage B
-- fills them from story-local state; never read global SEEDS here.
function TAK4_ROOMS.new_story_containers()
  return { story_chunks = new_story_chunks(), story_edges = new_story_edges() }
end

function TAK4_ROOMS.ensure_story_containers(R)
  if type(R) ~= "table" then return R end
  if type(R.story_chunks) ~= "table" then R.story_chunks = new_story_chunks() end
  local chunks = R.story_chunks
  if type(chunks.floor) ~= "table" then chunks.floor = {} end
  if type(chunks.ceil) ~= "table" then chunks.ceil = {} end
  if type(chunks.liquid) ~= "table" then chunks.liquid = {} end
  if type(R.story_edges) ~= "table" then R.story_edges = new_story_edges() end
  local edges = R.story_edges
  if type(edges.floor) ~= "table" then edges.floor = {} end
  if type(edges.ceil) ~= "table" then edges.ceil = {} end
  return R
end

-- Signed integer story index: 0 = surface, positive = upper, negative =
-- below ground. Only integrality is checked; sign is intentionally free.
function TAK4_ROOMS.set_story_index(R, story_index)
  if type(R) ~= "table" then return R end
  assert(type(story_index) == "number" and story_index == math.floor(story_index),
    "story_index must be a signed integer")
  R.story_index = story_index
  return R
end

function TAK4_ROOMS.set_story_fields(R, fields)
  if type(R) ~= "table" or type(fields) ~= "table" then return R end
  if fields.story_index ~= nil then TAK4_ROOMS.set_story_index(R, fields.story_index) end
  if fields.floor_h ~= nil then R.floor_h = fields.floor_h end
  if fields.ceil_h ~= nil then R.ceil_h = fields.ceil_h end
  if fields.ground_datum ~= nil then R.ground_datum = fields.ground_datum end
  if fields.slab_owner ~= nil then R.slab_owner = fields.slab_owner end
  if fields.roof_owner ~= nil then R.roof_owner = fields.roof_owner end
  TAK4_ROOMS.ensure_story_containers(R)
  return R
end

function TAK4_ROOMS.story_index(R)
  return type(R) == "table" and R.story_index or nil
end

function TAK4_ROOMS.ground_datum(R)
  return type(R) == "table" and R.ground_datum or nil
end

local function base_area_bounds(R)
  local lo, hi
  for _,A in ipairs(R.areas or {}) do
    if type(A) == "table" then
      if type(A.floor_h) == "number" then
        lo = (lo == nil) and A.floor_h or math.min(lo, A.floor_h)
      end
      if type(A.ceil_h) == "number" then
        hi = (hi == nil) and A.ceil_h or math.max(hi, A.ceil_h)
      end
    end
  end
  local extreme = (EXTREME_H or 32000) - 1
  if lo == nil then
    local v = R.min_floor_h
    if type(v) ~= "number" or v <= -extreme or v >= extreme then v = R.floor_h end
    if type(v) == "number" then lo = v end
  end
  if hi == nil then
    local v = R.max_ceil_h
    if type(v) ~= "number" or v <= -extreme or v >= extreme then v = R.ceil_h end
    if type(v) == "number" then hi = v end
  end
  return lo, hi
end

-- Populate story metadata on an existing base ROOM record in place (never a
-- copy). Base rooms are the surface story (story_index = 0); floor_h/ceil_h
-- are derived from the base areas only when not already present, preserving
-- existing base room fields.
function TAK4_ROOMS.init_base_story_record(R)
  if type(R) ~= "table" then return R end
  if R.story_index == nil then
    TAK4_ROOMS.set_story_index(R, TAK4_ROOMS.SURFACE_STORY_INDEX)
  end
  if R.floor_h == nil or R.ceil_h == nil then
    local lo, hi = base_area_bounds(R)
    if R.floor_h == nil then R.floor_h = lo end
    if R.ceil_h == nil then R.ceil_h = hi end
  end
  if R.ground_datum == nil then R.ground_datum = R.floor_h end
  if R.slab_owner == nil then R.slab_owner = R end
  if R.roof_owner == nil then R.roof_owner = R end
  TAK4_ROOMS.ensure_story_containers(R)
  return R
end

local function story_collection_has(list, R)
  for _,item in ipairs(list) do
    if item == R then return true end
  end
  return false
end

-- Idempotently synchronize the canonical LEVEL.story_rooms collection:
-- base rooms first as the same object references, then any upper story rooms
-- already present in the deprecated LEVEL.storeys.rooms compatibility view.
function TAK4_ROOMS.sync_story_collection(LEVEL)
  if type(LEVEL) ~= "table" then return {} end
  if type(LEVEL.story_rooms) ~= "table" then LEVEL.story_rooms = {} end
  local list = LEVEL.story_rooms
  for _,R in ipairs(LEVEL.rooms or {}) do
    if type(R) == "table" then
      TAK4_ROOMS.init_base_story_record(R)
      if not story_collection_has(list, R) then table.insert(list, R) end
    end
  end
  local legacy = type(LEVEL.storeys) == "table" and LEVEL.storeys.rooms or nil
  if type(legacy) == "table" then
    for _,R in ipairs(legacy) do
      if type(R) == "table" then
        if R.story_index == nil then
          TAK4_ROOMS.set_story_fields(R, { story_index = R.level or 1 })
        end
        if R.ground_datum == nil then
          local datum = R.tower and R.tower.base
          if datum == nil then datum = R.floor_h end
          if datum ~= nil then R.ground_datum = datum end
        end
        if R.slab_owner == nil then R.slab_owner = R end
        if R.roof_owner == nil then R.roof_owner = R.host or R end
        TAK4_ROOMS.ensure_story_containers(R)
        if not story_collection_has(list, R) then table.insert(list, R) end
      end
    end
  end
  return list
end

function TAK4_ROOMS.story_collection(LEVEL)
  if type(LEVEL) ~= "table" then return {} end
  if type(LEVEL.story_rooms) == "table" then return LEVEL.story_rooms end
  return {}
end

function TAK4_ROOMS.all_story_rooms(LEVEL)
  return TAK4_ROOMS.story_collection(LEVEL)
end

local function is_upper_story_record(R)
  if type(R) ~= "table" then return false end
  if R.is_story_room == true then return true end
  return type(R.story_index) == "number" and
    R.story_index ~= TAK4_ROOMS.SURFACE_STORY_INDEX
end

-- Upper story/gallery room view. Prefers the canonical LEVEL.story_rooms
-- collection; falls back to the deprecated LEVEL.storeys.rooms view only for
-- legacy/synthetic levels that have not been synchronized yet.
function TAK4_ROOMS.upper_story_rooms(LEVEL)
  if type(LEVEL) ~= "table" then return {} end
  if type(LEVEL.story_rooms) ~= "table" then
    if type(LEVEL.storeys) == "table" and type(LEVEL.storeys.rooms) == "table" then
      return LEVEL.storeys.rooms
    end
    return {}
  end
  local out = {}
  for _,R in ipairs(LEVEL.story_rooms) do
    if is_upper_story_record(R) then table.insert(out, R) end
  end
  return out
end

function TAK4_ROOMS.each_base(LEVEL, callback)
  if type(LEVEL) ~= "table" or type(callback) ~= "function" then return end
  for _,R in ipairs(LEVEL.rooms or {}) do callback(R,"base") end
end

function TAK4_ROOMS.each_story(LEVEL, callback)
  if type(LEVEL) ~= "table" or type(callback) ~= "function" then return end
  for _,R in ipairs(TAK4_ROOMS.upper_story_rooms(LEVEL)) do callback(R,"storey") end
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

-- Compatibility name: returns the upper story-room view (canonical collection
-- filtered to story rooms, or the legacy LEVEL.storeys.rooms fallback). Use
-- TAK4_ROOMS.story_collection / TAK4_ROOMS.all_story_rooms for every story
-- record including base/surface rooms.
function TAK4_ROOMS.story_rooms(LEVEL)
  return TAK4_ROOMS.upper_story_rooms(LEVEL)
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
local DIR_DY = {[2]=-1,[4]=0,[6]=0,[8]=1}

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

local function neighbor_seed(S,dir,seeds,ctx)
  if not S then return nil end
  if ctx and type(ctx.neighbor) == "function" then
    return ctx:neighbor(S,dir,nil)
  end
  if not seeds then return nil end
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

local function classify_exposure(LEVEL,R,cell,z,dir,seeds,ctx)
  local S = type(cell) == "table" and cell.seed or nil
  if type(seeds) ~= "table" or type(S) ~= "table" or S.is_dead then return nil end
  if not is_border_dir(S,dir) then return nil end

  local N = neighbor_seed(S,dir,seeds,ctx)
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
-- Seeded from TAK4_VERTICAL.index(LEVEL,SEEDS): uses LEVEL.tak4_seeds (or an
-- explicit story context/grid passed as the third argument, never a global)
-- and context/SEED_CLASS neighbor resolution for diagonal/top halves.
-- Missing level/cell/grid data yields a sealed result, never a crash or
-- spurious sky exposure. `has_open` is true for either "open" or "sky";
-- `has_yard` and `has_sky` report those exact kinds.
local function resolve_exposure_input(LEVEL, ctx_or_grid)
  if type(ctx_or_grid) == "table" then
    if ctx_or_grid.IS_STORY_CONTEXT then
      local grid = ctx_or_grid.grid
      if grid == nil and type(LEVEL) == "table" then grid = LEVEL.tak4_seeds end
      return grid, ctx_or_grid
    end
    return ctx_or_grid, nil
  end
  return (type(LEVEL) == "table" and LEVEL.tak4_seeds or nil), nil
end

function TAK4_ROOMS.exposure(LEVEL,R,ctx_or_grid)
  if type(R) ~= "table" or type(R.cells) ~= "table" then
    return {dirs={},has_open=false,has_yard=false,has_sky=false}
  end
  local seeds,ctx = resolve_exposure_input(LEVEL,ctx_or_grid)
  if type(seeds) ~= "table" and ctx then seeds = ctx.grid end
  local dirs={}
  local cell_dirs={}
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
        local bydir
        for _,dir in ipairs(CARDINAL_DIRS) do
          local kind = classify_exposure(LEVEL,R,cell,z,dir,seeds,ctx)
          if kind then
            mark(dir,kind)
            bydir = bydir or {}
            bydir[dir] = kind
          end
        end
        if bydir then cell_dirs[cell] = bydir end
      end
    end
  end
  local has_open,has_yard,has_sky=false,false,false
  for _,kind in pairs(dirs) do
    if kind=="yard" then has_yard=true end
    if kind=="sky" then has_sky=true end
    if kind=="open" or kind=="sky" then has_open=true end
  end
  R.exposure={dirs=dirs,cell_dirs=cell_dirs,has_open=has_open,has_yard=has_yard,has_sky=has_sky}
  R.has_open_edges=has_open
  R.has_yard_edges=has_yard
  R.has_sky_edges=has_sky
  return R.exposure
end

-- Classify one story-cell border direction with explicit context/grid lookup.
-- Returns "open", "sky", "yard" or nil (sealed/unknown). Never reads global
-- SEEDS/SEED_W/SEED_H when a context is supplied.
function TAK4_ROOMS.classify_exposure(LEVEL,R,cell,dir,ctx_or_grid)
  if type(cell) ~= "table" then return nil end
  local seeds,ctx = resolve_exposure_input(LEVEL,ctx_or_grid)
  if type(seeds) ~= "table" and ctx then seeds = ctx.grid end
  local z = type(R) == "table" and R.floor_h or nil
  if z == nil then z = cell.floor_h end
  if z == nil then return nil end
  return classify_exposure(LEVEL,R,cell,z,dir,seeds,ctx)
end

function TAK4_ROOMS.refresh_room(LEVEL,R,ctx_or_grid)
  if not TAK4_ROOMS.is_story_room(R) then return end
  TAK4_ROOMS.exposure(LEVEL,R,ctx_or_grid)
  R.cell_count=#(R.cells or {})
  R.svolume=R.cell_count
end

function TAK4_ROOMS.refresh_all(LEVEL,ctx_or_grid)
  local grid = ctx_or_grid
  if type(grid) == "table" and grid.IS_STORY_CONTEXT then grid = grid.grid end
  if grid == nil and type(LEVEL) == "table" then grid = LEVEL.tak4_seeds end
  for _,R in ipairs(TAK4_ROOMS.upper_story_rooms(LEVEL)) do
    if TAK4_STORY_CONTEXT and TAK4_STORY_CONTEXT.for_room then
      local ctx = TAK4_STORY_CONTEXT.for_room(LEVEL,R,{ grid = grid })
      TAK4_ROOMS.refresh_room(LEVEL,R,ctx)
    elseif grid ~= nil then
      TAK4_ROOMS.refresh_room(LEVEL,R,grid)
    else
      TAK4_ROOMS.refresh_room(LEVEL,R)
    end
  end
end

-- Room-facing helpers for systems that need to treat all stories alike.
function TAK4_ROOMS.floor_of(R) return R and R.floor_h end

-- Window eligibility from refreshed per-story exposure metadata. `dir` may be
-- a cardinal direction or nil (any exposed edge). Sealed/nil edges are false.
local WINDOW_EXPOSURE = { open = true, sky = true, yard = true }
function TAK4_ROOMS.window_eligible(LEVEL, R, dir, ctx_or_grid)
  if type(R) ~= "table" then return false, nil end
  if R.exposure == nil and LEVEL ~= nil then
    TAK4_ROOMS.exposure(LEVEL, R, ctx_or_grid)
  end
  local exp = R.exposure
  if type(exp) ~= "table" then return false, nil end
  if dir == nil then
    return (exp.has_open == true or exp.has_yard == true or
            exp.has_sky == true), nil
  end
  local kind = type(exp.dirs) == "table" and exp.dirs[dir] or nil
  return (kind ~= nil and WINDOW_EXPOSURE[kind] == true), kind
end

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
