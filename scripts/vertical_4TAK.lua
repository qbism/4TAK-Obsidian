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
--      each_playable/playable_rooms, story_rooms, links, story_links,
--      each_link/all_links/room_links, register_link/link_endpoints/
--      link_locked/link_open/is_story_room, prepare_story_room/set_secret/
--      prepare_level (game-facing story metadata and budgets), exposure
--      (with file-local seed lookup/classification helpers), refresh_room,
--      refresh_all, floor_of, queue_links.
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
    -- tower was built (base/surface story records with story_index = 0),
    -- normalize story links and prepare ordinary room metadata/budgets.
    if TAK4_ROOMS and TAK4_ROOMS.prepare_level then
      TAK4_ROOMS.prepare_level(LEVEL)
    elseif TAK4_ROOMS and TAK4_ROOMS.sync_story_collection then
      TAK4_ROOMS.sync_story_collection(LEVEL)
    end
    -- Refresh per-story exposure once cells and the explicit grid lookup
    -- exist. Base room exposure is left untouched.
    if TAK4_ROOMS and TAK4_ROOMS.refresh_all then
      TAK4_ROOMS.refresh_all(LEVEL)
    end
    -- 4TAK encounter arc: give story rooms their own paced metadata when
    -- the arc module is loaded (no-op before storeys exist).
    if ArcTAK4_sync_story_rooms then
      ArcTAK4_sync_story_rooms(LEVEL)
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

-- Gameplay/quest/report iteration over every playable room: base rooms
-- (LEVEL.rooms) first, then upper story/gallery rooms (same references as
-- LEVEL.story_rooms), each exactly once. The host base room is never
-- duplicated by the story view. Before storeys exist this is exactly the
-- base-only view. Use each_base/each_story for explicit single-layer loops.
function TAK4_ROOMS.each_playable(LEVEL, callback)
  if type(LEVEL) ~= "table" or type(callback) ~= "function" then return end
  local seen = {}
  for _,R in ipairs(LEVEL.rooms or {}) do
    if type(R) == "table" and not seen[R] then
      seen[R] = true
      callback(R, "base")
    end
  end
  for _,R in ipairs(TAK4_ROOMS.upper_story_rooms(LEVEL)) do
    if type(R) == "table" and not seen[R] then
      seen[R] = true
      callback(R, "storey")
    end
  end
end

function TAK4_ROOMS.playable_rooms(LEVEL)
  local out = {}
  TAK4_ROOMS.each_playable(LEVEL, function(R) table.insert(out, R) end)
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

-- Unified story-link view: LEVEL.storeys.links plus raised crossings even
-- when no tower was built (same refs, no duplicates).
function TAK4_ROOMS.story_links(LEVEL)
  local out, seen = {}, {}
  local function add(L)
    if type(L) ~= "table" or seen[L] then return end
    seen[L] = true
    table.insert(out, L)
  end
  if type(LEVEL) == "table" then
    if type(LEVEL.storeys) == "table" and type(LEVEL.storeys.links) == "table" then
      for _,L in ipairs(LEVEL.storeys.links) do add(L) end
    end
    if type(LEVEL.tak4_crossings) == "table" then
      for _,L in ipairs(LEVEL.tak4_crossings) do add(L) end
    end
  end
  return out
end

function TAK4_ROOMS.is_story_room(R)
  return R and R.is_story_room == true
end

-- Normal room-connection semantics for story links. Existing storey records
-- keep kind/from/to and kind-specific fields; link records also get R1/R2
-- aliases, other_room() and lock/eligibility flags. Base LEVEL.conns and
-- base room arrays are never modified (story rooms are attached only).
local function link_endpoints(L)
  if type(L) ~= "table" then return nil, nil end
  local a = L.R1
  if a == nil then a = L.from end
  local b = L.R2
  if b == nil then b = L.to end
  return a, b
end

function TAK4_ROOMS.link_endpoints(L)
  return link_endpoints(L)
end

function TAK4_ROOMS.other_room(L, R)
  local a, b = link_endpoints(L)
  if R == a then return b end
  if R == b then return a end
  error("wrong room for story link")
end

local function story_link_other_room(self, R)
  return TAK4_ROOMS.other_room(self, R)
end

function TAK4_ROOMS.link_locked(L)
  if type(L) ~= "table" then return false end
  if L.lock ~= nil and L.lock ~= false then return true end
  if L.locked == true or L.is_locked == true then return true end
  return false
end

-- Cross-layer link eligibility: unlocked/open by default; secrets and
-- locked/disabled links are excluded unless opts explicitly allows them
-- (allow_locked, allow_secrets) or supplies a lock_ok/goal_ok predicate.
function TAK4_ROOMS.link_open(L, opts)
  if type(L) ~= "table" then return false end
  opts = opts or {}
  if L.enabled == false then return false end
  if L.is_secret and not opts.allow_secrets then return false end
  if TAK4_ROOMS.link_locked(L) then
    if opts.allow_locked then return true end
    if type(opts.lock_ok) == "function" then
      return opts.lock_ok(L) and true or false
    end
    if type(L.lock) == "table" and type(opts.goal_ok) == "function" then
      for _,G in ipairs(L.lock.goals or {}) do
        if not opts.goal_ok(G) then return false end
      end
      return true
    end
    return false
  end
  return true
end

-- Register/normalize one story link record. Idempotent. Attaches the link
-- to story-room conns only; a base host endpoint keeps its original conns
-- array (unified room_links sees the incident story link instead).
function TAK4_ROOMS.register_link(LEVEL, L)
  if type(L) ~= "table" then return L end
  local a, b = link_endpoints(L)
  if L.R1 == nil and a ~= nil then L.R1 = a end
  if L.R2 == nil and b ~= nil then L.R2 = b end
  if L.from == nil and a ~= nil then L.from = a end
  if L.to == nil and b ~= nil then L.to = b end
  if type(L.other_room) ~= "function" then L.other_room = story_link_other_room end
  if L.is_secret == nil then L.is_secret = false end
  if L.is_locked == nil then L.is_locked = TAK4_ROOMS.link_locked(L) end
  if L.enabled == nil then L.enabled = true end
  local function attach(R)
    if type(R) ~= "table" then return end
    if not TAK4_ROOMS.is_story_room(R) then return end
    if type(R.conns) ~= "table" then R.conns = {} end
    for _,existing in ipairs(R.conns) do
      if existing == L then return end
    end
    table.insert(R.conns, L)
  end
  attach(a)
  attach(b)
  L._tak4_registered = true
  return L
end

-- Unified room-link iteration: base LEVEL.conns first ("base"), then story
-- links ("storey"). Before storeys exist this is the base-only view.
function TAK4_ROOMS.each_link(LEVEL, callback)
  if type(LEVEL) ~= "table" or type(callback) ~= "function" then return end
  local seen = {}
  for _,C in ipairs(LEVEL.conns or {}) do
    if type(C) == "table" and not seen[C] then
      seen[C] = true
      callback(C, "base")
    end
  end
  for _,L in ipairs(TAK4_ROOMS.story_links(LEVEL)) do
    if not seen[L] then
      seen[L] = true
      callback(L, "storey")
    end
  end
end

function TAK4_ROOMS.all_links(LEVEL)
  local out = {}
  TAK4_ROOMS.each_link(LEVEL, function(L) table.insert(out, L) end)
  return out
end

-- Incident normal room links for a room: its own conns plus any story link
-- whose endpoints touch R (lets base hosts participate without mutating
-- their conns/ownership arrays).
function TAK4_ROOMS.room_links(LEVEL, R)
  local out, seen = {}, {}
  local function add(L)
    if type(L) ~= "table" or seen[L] then return end
    seen[L] = true
    table.insert(out, L)
  end
  if type(R) == "table" then
    for _,C in ipairs(R.conns or {}) do add(C) end
  end
  for _,L in ipairs(TAK4_ROOMS.story_links(LEVEL)) do
    local a, b = link_endpoints(L)
    if a == R or b == R then add(L) end
  end
  return out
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

-- Corner direction tangent to a diagonal half's split edge (1->9, 3->7,
-- 7->3, 9->1); nil for square/dead seeds. The split side is a real boundary
-- between the two halves, never a map edge.
local function diagonal_split_dir(S)
  local d = type(S) == "table" and S.diagonal or nil
  if d == 1 or d == 3 or d == 7 or d == 9 then return 10 - d end
  return nil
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
  local outer = is_border_dir(S,dir)
  local split = (diagonal_split_dir(S) == dir)
  if not outer and not split then return nil end

  local N = neighbor_seed(S,dir,seeds,ctx)
  if not N then
    -- Valid outer border with no neighbouring seed: the edge of the seed grid.
    -- A missing split sibling is sealed (it is never a map edge).
    if outer then return "sky" end
    return nil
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
        local function check_dir(dir)
          local kind = classify_exposure(LEVEL,R,cell,z,dir,seeds,ctx)
          if kind then
            mark(dir,kind)
            bydir = bydir or {}
            bydir[dir] = kind
          end
        end
        for _,dir in ipairs(CARDINAL_DIRS) do check_dir(dir) end
        -- Diagonal halves also have one diagonal split edge (corner dir);
        -- classify it from the sibling half with the same sealed/open rules.
        local split = diagonal_split_dir(cell.seed)
        if split then check_dir(split) end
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
  if TAK4_ROOMS.prepare_story_room then
    TAK4_ROOMS.prepare_story_room(LEVEL,R)
  end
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

-- Story room secret flag support (mirrors is_secret/secret; never touches
-- the host base room or its area ownership).
function TAK4_ROOMS.set_secret(R, on)
  if type(R) ~= "table" then return R end
  R.is_secret = on and true or false
  R.secret = R.is_secret
  if type(R.tak4_budget) == "table" then
    R.tak4_budget.secret_room = R.is_secret
  end
  return R
end

local STORY_ARC_PRESSURE = {
  intro = "low",
  ambush = "high",
  arena = "high",
  climax = "high",
  exit = "high",
}

local function default_story_flow()
  return { hub = 0, loop = 1, balcony = 1, bridge = 1, upper_room = 1, gallery = 1 }
end

-- Give an upper story/gallery room ordinary room-facing gameplay metadata:
-- inherited theme/zone/quest/main_tex/materials (references/values only; the
-- host room is never modified), role flags, own cell extent, secret support,
-- pressure/arc role and one normal budget unit derived from its own cells and
-- role. Idempotent; D2 executes the budget (items/monsters/secrets/prefab
-- dressing) using story-local spots.
function TAK4_ROOMS.prepare_story_room(LEVEL, R, opts)
  if type(R) ~= "table" then return R end
  if not TAK4_ROOMS.is_story_room(R) then return R end
  opts = opts or {}

  local role = opts.role or R.story_role or R.room_role
  if role == "gallery" or role == "annex" or
     R.annex or R.is_annex or R.is_gallery then
    role = role or "annex"
    R.annex = true
  elseif role == "wing" or R.is_wing then
    role = "wing"
  else
    role = role or "entry"
  end
  R.story_role = role
  R.room_role = role
  R.is_entry = (role == "entry")
  R.is_wing = (role == "wing")
  R.is_annex = (role == "annex" or role == "gallery")
  R.is_gallery = R.is_annex
  if R.is_annex then R.annex = true end

  local host = R.host
  if not host then
    local cell = R.cells and R.cells[1]
    local area = cell and cell.area
    host = area and area.room or nil
    if host then R.host = host end
  end

  local mats = R.story_materials
  if type(mats) == "table" then
    if R.main_tex == nil then R.main_tex = mats.wall end
    if R.floor_mat == nil then R.floor_mat = mats.floor end
    if R.ceil_mat == nil then R.ceil_mat = mats.ceil end
  end
  if host then
    if R.theme == nil then R.theme = host.theme end
    if R.zone == nil then R.zone = host.zone end
    if R.quest == nil then R.quest = host.quest end
    if R.main_tex == nil then R.main_tex = host.main_tex end
    if R.floor_mat == nil then R.floor_mat = host.floor_mat end
    if R.ceil_mat == nil then R.ceil_mat = host.ceil_mat end
    if R.light_level == nil then R.light_level = host.light_level end
  end
  if R.host_area == nil then
    local cell = R.cells and R.cells[1]
    local A = cell and cell.area
    if not A and host and host.areas then A = host.areas[1] end
    if A then R.host_area = A end
  end

  if R.openness == nil then
    R.openness = (host and host.openness) or 0.5
  end
  if R.lev_along == nil then
    R.lev_along = (host and host.lev_along) or 0
  end
  if type(R.tak4_budget_used) ~= "table" then
    R.tak4_budget_used = { items = 0, monsters = 0, secrets = 0, dressing = 0 }
  end

  local cells = #(R.cells or {})
  R.cell_count = cells
  R.svolume = cells
  if R.is_secret == nil then R.is_secret = false end
  R.is_secret = R.is_secret == true
  R.secret = R.is_secret

  if type(R.tak4_flow) ~= "table" then
    if host and type(host.tak4_flow) == "table" then
      local flow = {}
      for k, v in pairs(host.tak4_flow) do flow[k] = v end
      R.tak4_flow = flow
    else
      R.tak4_flow = default_story_flow()
    end
  end
  if R.tak4_role == nil then
    R.tak4_role = (host and host.tak4_role) or ("story_" .. role)
  end

  if R.tak4_arc_role == nil then
    R.tak4_arc_role = (host and host.tak4_arc_role) or "build"
  end
  if R.tak4_arc_phase == nil and host then
    R.tak4_arc_phase = host.tak4_arc_phase
  end
  if R.tak4_arc_on_path == nil then R.tak4_arc_on_path = false end
  if R.pressure == nil then
    local want = STORY_ARC_PRESSURE[R.tak4_arc_role]
    if want == nil and host then want = host.pressure end
    R.pressure = want or "medium"
  end

  local units = math.max(1, math.ceil(cells / 4))
  local weight = (role == "annex" or role == "gallery") and 1.5 or 1.0
  local budget_units = math.max(1, math.floor(units * weight + 0.5))
  local items = math.max(1, math.ceil(budget_units * 0.5))
  local monsters = math.max(1, budget_units)
  local secrets = (role == "annex" or role == "gallery") and
    math.max(0, budget_units - 1) or 0
  local dressing = math.max(1, budget_units * 2)
  local budget = R.tak4_budget
  if type(budget) ~= "table" then budget = {}; R.tak4_budget = budget end
  budget.role = role
  budget.cells = cells
  budget.units = budget_units
  budget.items = items
  budget.monsters = monsters
  budget.secrets = secrets
  budget.dressing = dressing
  budget.pressure = R.pressure
  budget.arc_role = R.tak4_arc_role
  budget.secret_room = R.is_secret
  budget.eligible = true
  return R
end

-- Idempotent level-level preparation: canonical collection, story metadata/
-- budgets and normal link semantics for every story link. Safe before
-- storeys exist (base-only no-op).
function TAK4_ROOMS.prepare_level(LEVEL)
  if type(LEVEL) ~= "table" then return LEVEL end
  TAK4_ROOMS.sync_story_collection(LEVEL)
  for _,L in ipairs(TAK4_ROOMS.story_links(LEVEL)) do
    TAK4_ROOMS.register_link(LEVEL, L)
  end
  for _,R in ipairs(TAK4_ROOMS.upper_story_rooms(LEVEL)) do
    TAK4_ROOMS.prepare_story_room(LEVEL, R)
  end
  return LEVEL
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

function TAK4_ROOMS.queue_links(LEVEL,reach,changed_ref,opts)
  -- Story links are normal room-to-room links. Unlocked/open links propagate
  -- reachability; locked/secret/disabled links are excluded unless opts
  -- explicitly allows them (allow_locked/allow_secrets/lock_ok/goal_ok).
  -- Pre-build callers have no storeys/links yet (no-op).
  if type(LEVEL) ~= "table" or type(reach) ~= "table" then
    return
  end
  local links = TAK4_ROOMS.story_links(LEVEL)
  if #links == 0 then return end
  for _=1,16 do
    local changed=false
    for _,L in ipairs(links) do
      if TAK4_ROOMS.link_open(L, opts) then
        local a,b = link_endpoints(L)
        if a and b then
          if reach[a] and not reach[b] then reach[b]=true; changed=true end
          if reach[b] and not reach[a] then reach[a]=true; changed=true end
        end
      end
    end
    if not changed then break end
    if changed_ref then changed_ref.changed=true end
  end
end
