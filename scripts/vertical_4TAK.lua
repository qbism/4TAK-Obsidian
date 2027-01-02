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
