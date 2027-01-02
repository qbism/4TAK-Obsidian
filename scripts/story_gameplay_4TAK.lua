-- 4TAK story-room gameplay execution (stage D2).
--
-- Stage D1 prepared ordinary room metadata and tak4_budget ceilings for
-- upper story/gallery rooms in canonical LEVEL.story_rooms. This module
-- executes those budgets with story-local placement context/spots:
--   * geometric + engine spot generation from story cells and shell geometry
--     (no global SEEDS/base 2D spots for story rooms),
--   * small, non-blocking prefab dressing through the shared Fab_pick/
--     Fabricate/skinning pipeline in an isolated deterministic RNG stream,
--   * shared placement bookkeeping (tak4_budget_used, room.entities, storey
--     plate occupants) consumed by the normal monster/item pipelines,
--   * a compact summary line for logs/balance reports.
--
-- Normal encounter/pickup planning in monster.lua/item.lua calls the
-- bookkeeping helpers and includes story rooms in isolated RNG streams.
-- Stages B1/B2/D1 data contracts live in docs/4TAK-data-contracts.md.

TAK4_STORY_GAMEPLAY = TAK4_STORY_GAMEPLAY or {}

local G = TAK4_STORY_GAMEPLAY

local CARDINAL_DIRS = { 2, 4, 6, 8 }
local SIDE_DX = { [2] = 0, [8] = 0, [4] = -1, [6] = 1 }
local SIDE_DY = { [2] = -1, [8] = 1, [4] = 0, [6] = 0 }

local EDGE_CLEAR = 28        -- wall/trim inset for free cells/dressing
local MOUTH_PAD = 16         -- extra clearance beside door/stair mouths
local DOOR_DEPTH = 48        -- doorway/arch threshold depth into the room
local STAIR_DEPTH = 72       -- stair cut/landing depth into the room
local BRIDGE_DEPTH = 64      -- bridge mouth depth into the room
local PROP_MAX_SIZE = 32     -- small wall-corner props only (non-blocking)
local PROP_PAD = 8           -- spacing between dressing props/spots

local function is_budget_room(R)
  return type(R) == "table" and R.is_story_room == true and
    type(R.tak4_budget) == "table" and R.tak4_budget.eligible ~= false
end

function G.is_budget_room(R)
  return is_budget_room(R)
end

local function ensure_used(R)
  if type(R) ~= "table" then return end
  local used = R.tak4_budget_used
  if type(used) ~= "table" then
    used = { items = 0, monsters = 0, secrets = 0, dressing = 0 }
    R.tak4_budget_used = used
  end
  return used
end

function G.used(R)
  return ensure_used(R)
end

local function find_plate(R, x, y)
  local host = type(R) == "table" and R.host or nil
  local list = host and host.mezzanines
  if type(list) ~= "table" then return nil end
  for _, MEZ in ipairs(list) do
    if type(MEZ) == "table" and MEZ.kind == "storey" and
       type(MEZ.floor_h) == "number" and
       math.abs(MEZ.floor_h - (R.floor_h or 0)) < 0.5 then
      if x and y and type(MEZ.room_at) == "function" then
        if MEZ.room_at(x, y) == R then return MEZ end
      elseif MEZ.entry == R or MEZ.exit_room == R then
        return MEZ
      end
    end
  end
  -- Annex/gallery plates swap exit_room after build; match bounds/floor.
  for _, MEZ in ipairs(list) do
    if type(MEZ) == "table" and MEZ.kind == "storey" and
       type(MEZ.x1) == "number" and x and y and
       x >= MEZ.x1 and x <= MEZ.x2 and y >= MEZ.y1 and y <= MEZ.y2 and
       math.abs((MEZ.floor_h or 0) - (R.floor_h or 0)) < 0.5 then
      return MEZ
    end
  end
end

local function record_occupant(R, x, y, z)
  if not (x and y) then return end
  local MEZ = find_plate(R, x, y)
  if not MEZ then return end
  MEZ.occupants = MEZ.occupants or {}
  for _, P in ipairs(MEZ.occupants) do
    if P.x == x and P.y == y then return end
  end
  table.insert(MEZ.occupants, { x = x, y = y, z = z or R.floor_h })
end

-- Shared placement bookkeeping. `kind` is item, secret_item, monster,
-- dressing or decor (encounter decor). Every emitted gameplay entity counts
-- in room.entities; item/secret/monster/dressing also fill tak4_budget_used.
function G.note_placed(R, kind, n, x, y, z)
  if type(R) ~= "table" then return 0 end
  n = n or 1
  local used = ensure_used(R)
  if type(used) ~= "table" then return 0 end
  local field = ({
    item = "items",
    secret_item = "items",
    monster = "monsters",
    dressing = "dressing",
    decor = "decor",
  })[kind] or kind
  if kind == "secret_item" then
    used.items = (used.items or 0) + n
    used.secrets = (used.secrets or 0) + n
  elseif field then
    used[field] = (used[field] or 0) + n
  end
  R.entities = (R.entities or 0) + n
  if R.is_story_room then record_occupant(R, x, y, z) end
  return n
end

function G.record_occupant(R, x, y, z)
  record_occupant(R, x, y, z)
end

function G.item_target(R)
  if not is_budget_room(R) then return 0 end
  local b = R.tak4_budget
  local n = math.max(0, math.floor(b.items or 0))
  -- Secret rooms may spend their explicit secret-slot ceiling in addition
  -- to normal items. Non-secret gallery/annex rooms leave secrets unspent.
  if R.is_secret then n = n + math.max(0, math.floor(b.secrets or 0)) end
  return n
end

function G.story_rooms(LEVEL)
  local out = {}
  if type(LEVEL) ~= "table" or not TAK4_ROOMS or
     type(TAK4_ROOMS.upper_story_rooms) ~= "function" then
    return out
  end
  for _, R in ipairs(TAK4_ROOMS.upper_story_rooms(LEVEL)) do
    if type(R) == "table" then table.insert(out, R) end
  end
  return out
end

local function room_cells(R)
  if type(R) ~= "table" or type(R.cells) ~= "table" then return {} end
  local cells = {}
  for _, cell in ipairs(R.cells) do
    if type(cell) == "table" and type(cell.seed) == "table" then
      table.insert(cells, cell)
    end
  end
  return cells
end

local function cell_seed(cell)
  return type(cell) == "table" and cell.seed or nil
end

local function room_bounds(R)
  local x1, y1, x2, y2
  for _, cell in ipairs(room_cells(R)) do
    local S = cell_seed(cell)
    if type(S) == "table" and type(S.x1) == "number" then
      if not x1 or S.x1 < x1 then x1 = S.x1 end
      if not x2 or S.x2 > x2 then x2 = S.x2 end
      if not y1 or S.y1 < y1 then y1 = S.y1 end
      if not y2 or S.y2 > y2 then y2 = S.y2 end
    end
  end
  return x1, y1, x2, y2
end

local function rect_intersects(a, b)
  if type(a) ~= "table" or type(b) ~= "table" then return false end
  if not (a.x1 and a.y1 and a.x2 and a.y2 and b.x1 and b.y1 and b.x2 and b.y2) then
    return false
  end
  return a.x1 < b.x2 and a.x2 > b.x1 and a.y1 < b.y2 and a.y2 > b.y1
end

local function rect_overlaps_any(rect, list, pad)
  if type(list) ~= "table" then return false end
  pad = pad or 0
  for _, other in ipairs(list) do
    if rect_intersects({
      x1 = rect.x1 - pad, y1 = rect.y1 - pad,
      x2 = rect.x2 + pad, y2 = rect.y2 + pad,
    }, other) then
      return true
    end
  end
  return false
end

local function bounds_overlap_room(R, x1, y1, x2, y2)
  for _, cell in ipairs(room_cells(R)) do
    local S = cell_seed(cell)
    if S and x1 < S.x2 and x2 > S.x1 and y1 < S.y2 and y2 > S.y1 then
      return true
    end
  end
  return false
end

local function context_for(LEVEL, R)
  if TAK4_STORY_CONTEXT and TAK4_STORY_CONTEXT.for_room then
    return TAK4_STORY_CONTEXT.for_room(LEVEL, R)
  end
  return nil
end

local function ctx_cell_for_seed(ctx, S)
  if ctx and type(ctx.cell_of_seed) == "function" then
    local cell = ctx:cell_of_seed(S)
    if cell then return cell end
  end
  return nil
end

-- A cell side is a room boundary when the neighbour in that direction is
-- missing or belongs to another room. Uses explicit story-context lookup,
-- never the global SEEDS grid.
local function cell_side_boundary(R, ctx, cell, dir)
  local S = cell_seed(cell)
  if type(S) ~= "table" then return true end
  local N
  if ctx and type(ctx.neighbor) == "function" then
    N = ctx:neighbor(S, dir, nil)
  end
  if not N then
    -- Missing context lookup is conservative: keep the side clear only
    -- when there is no matching neighbour cell in this same room.
    return true
  end
  local Ncell = ctx_cell_for_seed(ctx, N)
  if Ncell then return Ncell.room ~= R end
  return true
end

local function add_guard(list, kind, x1, y1, x2, y2, R)
  if x2 <= x1 or y2 <= y1 then return end
  if R and not bounds_overlap_room(R, x1, y1, x2, y2) then return end
  table.insert(list, {
    x1 = x1, y1 = y1, x2 = x2, y2 = y2, kind = kind,
  })
end

local function wall_side_guards(R, list, kind, dir, line, u1, u2, depth)
  if type(dir) ~= "number" or type(line) ~= "number" or depth <= 0 then return end
  local a, b = type(u1) == "number" and u1 or nil,
               type(u2) == "number" and u2 or nil
  if not a or not b or b <= a then
    if type(u1) == "number" and type(u2) == "number" then
      a, b = math.min(u1, u2), math.max(u1, u2)
    else
      return
    end
  end
  if dir == 2 or dir == 8 then
    -- Horizontal wall line: line is Y, u spans X.
    add_guard(list, kind, a - MOUTH_PAD, line - depth, b + MOUTH_PAD, line, R)
    add_guard(list, kind, a - MOUTH_PAD, line, b + MOUTH_PAD, line + depth, R)
  else
    -- Vertical wall line: line is X, u spans Y.
    add_guard(list, kind, line - depth, a - MOUTH_PAD, line, b + MOUTH_PAD, R)
    add_guard(list, kind, line, a - MOUTH_PAD, line + depth, b + MOUTH_PAD, R)
  end
end

local function link_mouth_guards(LEVEL, R, list)
  if not TAK4_ROOMS or type(TAK4_ROOMS.room_links) ~= "function" then return end
  local x1, y1, x2, y2 = room_bounds(R)
  for _, L in ipairs(TAK4_ROOMS.room_links(LEVEL, R)) do
    local kind = L and L.kind
    if kind == "door" and type(L.dir) == "number" and
       type(L.line) == "number" and type(L.center) == "number" then
      local half = (tonumber(L.width) or 192) / 2
      wall_side_guards(R, list, "door", L.dir, L.line,
        L.center - half, L.center + half, DOOR_DEPTH)
    elseif kind == "stair" and type(L.dir) == "number" and
           type(L.center) == "number" then
      -- Stairs connect at an outer plate wall cut. The lower flight opens at
      -- center into the destination room; the return/switchback flight opens
      -- at departure into the previous room. Reserve the landing side inside
      -- this room accordingly.
      local center = L.center
      local width = tonumber(L.width) or 192
      if L.from == R and type(L.departure) == "number" then
        center = L.departure
        width = math.max(width, 224)
      end
      local half = width / 2
      local line
      if L.dir == 2 then line = y1 + 8
      elseif L.dir == 8 then line = y2 - 8
      elseif L.dir == 4 then line = x1 + 8
      elseif L.dir == 6 then line = x2 - 8 end
      if line then
        wall_side_guards(R, list, "stair", L.dir, line,
          center - half, center + half, STAIR_DEPTH)
      end
    elseif kind == "bridge" then
      local ex, ey
      if L.from == R then ex, ey = L.ax, L.ay
      elseif L.to == R then ex, ey = L.bx, L.by end
      if type(ex) == "number" and type(ey) == "number" then
        local half = (tonumber(L.width) or 192) / 2 + 16
        local depth = BRIDGE_DEPTH
        local axis = L.axis
        if axis == "x" then
          add_guard(list, "bridge", ex - depth, ey - half, ex + depth, ey + half, R)
        elseif axis == "y" then
          add_guard(list, "bridge", ex - half, ey - depth, ex + half, ey + depth, R)
        else
          add_guard(list, "bridge", ex - half, ey - half, ex + half, ey + half, R)
        end
      end
    end
  end
end

-- Reserved/mouth rectangles for clear spot/dressing placement. These keep
-- wall thresholds, doors/arches, stair cuts/landings, bridge mouths, solid
-- prefab entities, dressing props and overlapping reserved spans clear.
function G.guard_rects(LEVEL, R)
  local out = {}
  if type(R) ~= "table" then return out end
  local ctx = context_for(LEVEL, R)

  local shell = R.story_shell
  if type(shell) == "table" then
    for _, op in ipairs(shell.openings or {}) do
      if type(op) == "table" and op.dir and op.line then
        wall_side_guards(R, out, "opening", op.dir, op.line,
          op.u1, op.u2, DOOR_DEPTH)
      end
    end
    for _, op in ipairs(shell.doors or {}) do
      if type(op) == "table" and op.dir and op.line and op.center then
        local half = (tonumber(op.width) or 192) / 2
        wall_side_guards(R, out, "door", op.dir, op.line,
          op.center - half, op.center + half, DOOR_DEPTH)
      end
    end
    for _, cut in ipairs(shell.stair_cuts or {}) do
      if type(cut) == "table" and cut.dir and cut.line then
        wall_side_guards(R, out, "stair", cut.dir, cut.line,
          cut.u1, cut.u2, STAIR_DEPTH)
      end
    end
  end

  -- Room-local story edges also work for synthetic records without shell.
  local edges = R.story_edges and R.story_edges.floor
  if type(edges) == "table" then
    for dir, byline in pairs(edges) do
      if type(byline) == "table" then
        for line, bucket in pairs(byline) do
          if type(bucket) == "table" then
            for _, op in ipairs(bucket.openings or {}) do
              if type(op) == "table" then
                wall_side_guards(R, out, "opening", dir, line,
                  op.u1, op.u2, DOOR_DEPTH)
              end
            end
            for _, door in ipairs(bucket.doors or {}) do
              if type(door) == "table" and door.center then
                local half = (tonumber(door.width) or 192) / 2
                wall_side_guards(R, out, "door", dir, line,
                  door.center - half, door.center + half, DOOR_DEPTH)
              end
            end
          end
        end
      end
    end
  end

  link_mouth_guards(LEVEL, R, out)

  -- Solid entities recorded by prefabs (if any).
  for _, ent in ipairs(R.solid_ents or {}) do
    if type(ent) == "table" and ent.x and ent.y then
      local r = (tonumber(ent.r) or 32) + 8
      add_guard(out, "solid", ent.x - r, ent.y - r,
        ent.x + r, ent.y + r, R)
    end
  end

  -- Placed story prefab dressing footprints.
  for _, d in ipairs(R._tak4_dress_rects or {}) do
    if type(d) == "table" then
      add_guard(out, "dressing", d.x1 - PROP_PAD, d.y1 - PROP_PAD,
        d.x2 + PROP_PAD, d.y2 + PROP_PAD, R)
    end
  end

  -- Machinery/fixture reservations overlapping this story's clear volume.
  local floor_h, ceil_h = R.floor_h, R.ceil_h
  if type(floor_h) == "number" and type(ceil_h) == "number" then
    for _, mov in ipairs(LEVEL and LEVEL.tak4_motion or {}) do
      if type(mov) == "table" and mov.x1 and mov.y1 and mov.x2 and mov.y2 then
        local z1 = tonumber(mov.z1) or floor_h
        local z2 = tonumber(mov.z2) or z1
        if z1 < ceil_h and z2 > floor_h + 4 then
          add_guard(out, "motion", mov.x1 - 16, mov.y1 - 16,
            mov.x2 + 16, mov.y2 + 16, R)
        end
      end
    end
  end

  -- Reserved non-room spans on a cell make that cell unavailable (e.g.
  -- machinery or another vertical structure intersecting the clear volume).
  for _, cell in ipairs(room_cells(R)) do
    local S = cell_seed(cell)
    if S and type(floor_h) == "number" and type(ceil_h) == "number" then
      for _, sp in ipairs(S.z_spans or {}) do
        local kind = sp.kind
        if kind == "machinery" or kind == "crossing" or kind == "stair" or
           kind == "bridge" then
          if (sp.z1 or 0) < ceil_h - 16 and (sp.z2 or 0) > floor_h + 8 and
             sp.owner ~= R then
            add_guard(out, "span", S.x1, S.y1, S.x2, S.y2, nil)
          end
        end
      end
    end
  end

  return out
end

local function intersects_guards(rect, guards, pad)
  if rect_overlaps_any(rect, guards or {}, pad or 0) then return true end
  return false
end

-- Trace/clearance validation. Uses the engine's gui.trace_ray when present
-- (same mechanics as base clearance probes); in standalone tests without a
-- geometry backend the geometric reservations are authoritative.
local function trace_clear_point(R, x, y, z, height)
  if type(gui) ~= "table" or type(gui.trace_ray) ~= "function" then
    return true
  end
  local top = math.min(z + (height or 96), (R.ceil_h or (z + 128)) - 8)
  if top > z + 8 and gui.trace_ray(x, y, z + 8, x, y, top, "p") then
    return false
  end
  -- The slab top is at floor_h; probe a short distance below the walk plane.
  if gui.trace_ray(x, y, z + 8, x, y, z - 24, "p") then
    return true
  end
  return false
end

local function trace_clear_spot(R, spot)
  if type(gui) ~= "table" or type(gui.trace_ray) ~= "function" then
    return true
  end
  local z = spot.z1
  local mx, my = (spot.x1 + spot.x2) / 2, (spot.y1 + spot.y2) / 2
  local w, h = spot.x2 - spot.x1, spot.y2 - spot.y1
  local points = { { mx, my } }
  if w >= 32 and h >= 32 then
    local ix = math.min(12, w / 4)
    local iy = math.min(12, h / 4)
    table.insert(points, { spot.x1 + ix, spot.y1 + iy })
    table.insert(points, { spot.x2 - ix, spot.y1 + iy })
    table.insert(points, { spot.x1 + ix, spot.y2 - iy })
    table.insert(points, { spot.x2 - ix, spot.y2 - iy })
  end
  local height = math.min(96, math.max(32, (spot.z2 or z + 96) - z - 8))
  for _, p in ipairs(points) do
    if not trace_clear_point(R, p[1], p[2], z, height) then
      return false
    end
  end
  return true
end

local function trace_rect_clear(R, rect, z)
  if type(gui) ~= "table" or type(gui.trace_ray) ~= "function" then
    return true
  end
  local x1, y1, x2, y2 = rect.x1 + 2, rect.y1 + 2, rect.x2 - 2, rect.y2 - 2
  local mx, my = (x1 + x2) / 2, (y1 + y2) / 2
  local height = math.min(96, math.max(32, (R.ceil_h or (z + 128)) - z - 16))
  local points = {
    { mx, my }, { x1, y1 }, { x2, y1 }, { x1, y2 }, { x2, y2 },
  }
  for _, p in ipairs(points) do
    if not trace_clear_point(R, p[1], p[2], z, height) then
      return false
    end
  end
  return true
end

-- Geometric free-space decomposition used by the engine-free fallback and
-- by prefab dressing validators. Crops each cell by outer wall clearance
-- and splits around guard rectangles.
local function cell_inner_rect(R, ctx, cell)
  local S = cell_seed(cell)
  if type(S) ~= "table" then return nil end
  local x1, y1, x2, y2 = S.x1, S.y1, S.x2, S.y2
  if cell_side_boundary(R, ctx, cell, 4) then x1 = x1 + EDGE_CLEAR end
  if cell_side_boundary(R, ctx, cell, 6) then x2 = x2 - EDGE_CLEAR end
  if cell_side_boundary(R, ctx, cell, 2) then y1 = y1 + EDGE_CLEAR end
  if cell_side_boundary(R, ctx, cell, 8) then y2 = y2 - EDGE_CLEAR end
  if x2 - x1 < 16 or y2 - y1 < 16 then return nil end
  return { x1 = x1, y1 = y1, x2 = x2, y2 = y2 }
end

local function split_rect_by_guard(rect, g, out)
  if not rect_intersects(rect, g) then
    table.insert(out, rect)
    return
  end
  local x1, y1, x2, y2 = rect.x1, rect.y1, rect.x2, rect.y2
  local cell = rect.cell
  -- Vertical slices: left of guard, right of guard.
  if g.x1 > x1 then
    table.insert(out, { x1 = x1, y1 = y1, x2 = math.min(x2, g.x1), y2 = y2,
      cell = cell })
  end
  if g.x2 < x2 then
    table.insert(out, { x1 = math.max(x1, g.x2), y1 = y1, x2 = x2, y2 = y2,
      cell = cell })
  end
  -- Horizontal slices between x-overlap of the guard.
  local ix1, ix2 = math.max(x1, g.x1), math.min(x2, g.x2)
  if ix2 > ix1 then
    if g.y1 > y1 then
      table.insert(out, { x1 = ix1, y1 = y1, x2 = ix2,
        y2 = math.min(y2, g.y1), cell = cell })
    end
    if g.y2 < y2 then
      table.insert(out, { x1 = ix1, y1 = math.max(y1, g.y2), x2 = ix2,
        y2 = y2, cell = cell })
    end
  end
end

local function free_rects(LEVEL, R, guards)
  local ctx = context_for(LEVEL, R)
  local rects = {}
  for _, cell in ipairs(room_cells(R)) do
    local r = cell_inner_rect(R, ctx, cell)
    if r and (R.ceil_h == nil or R.floor_h == nil or
              R.ceil_h - R.floor_h >= 127.5) then
      r.cell = cell
      table.insert(rects, r)
    end
  end
  for _, g in ipairs(guards or {}) do
    local next_rects = {}
    for _, r in ipairs(rects) do
      split_rect_by_guard(r, g, next_rects)
    end
    rects = next_rects
    if #rects == 0 then break end
  end
  local cleaned = {}
  for _, r in ipairs(rects) do
    if r.x2 - r.x1 >= 16 and r.y2 - r.y1 >= 16 then
      table.insert(cleaned, r)
    end
  end
  return cleaned
end

local function add_story_spot(list, spot, kind)
  spot._story_spot = true
  spot.kind = spot.kind or kind
  table.insert(list, spot)
  return spot
end

local function strip_story_spots(list)
  if type(list) ~= "table" then return {} end
  local out = {}
  for _, spot in ipairs(list) do
    if not (type(spot) == "table" and spot._story_spot) then
      table.insert(out, spot)
    end
  end
  return out
end

local function valid_spot_bounds(R, spot, bounds)
  if type(spot) ~= "table" then return false end
  if not (spot.x1 and spot.y1 and spot.x2 and spot.y2 and spot.z1) then return false end
  if spot.x2 <= spot.x1 or spot.y2 <= spot.y1 then return false end
  if bounds and (spot.x2 <= bounds.x1 or spot.x1 >= bounds.x2 or
     spot.y2 <= bounds.y1 or spot.y1 >= bounds.y2) then
    return false
  end
  return true
end

local function geometric_spots(LEVEL, R, guards)
  local items, mons = {}, {}
  local free = free_rects(LEVEL, R, guards)
  local floor_h = R.floor_h or 0
  local ceil_h = R.ceil_h or (floor_h + 144)
  local spot_low_h = tonumber(spot_low_h) or 72
  local spot_high_h = tonumber(spot_high_h) or 128
  local low_top = math.min(spot_low_h, ceil_h - floor_h - 16)
  for _, rect in ipairs(free) do
    -- Item spots: non-overlapping 16x16 squares along the free boundary.
    local step = 32
    local ix1 = rect.x1 + 8
    local iy1 = rect.y1 + 8
    for y = iy1, rect.y2 - 24, step do
      for x = ix1, rect.x2 - 24, step do
        local s = {
          x1 = x, y1 = y, x2 = x + 16, y2 = y + 16,
          z1 = floor_h, z2 = floor_h + math.max(32, low_top),
        }
        -- Keep spots out of walls/mouths even after guard splitting.
        if not intersects_guards(s, guards, 0) then
          add_story_spot(items, s, "item")
        end
      end
    end
    -- Monster spots: one or more rectangular regions per free piece.
    local w, h = rect.x2 - rect.x1, rect.y2 - rect.y1
    if w >= 40 and h >= 40 then
      local max_span = 224
      local nx = math.max(1, math.ceil(w / max_span))
      local ny = math.max(1, math.ceil(h / max_span))
      local sw, sh = w / nx, h / ny
      for ix = 0, nx - 1 do
        for iy = 0, ny - 1 do
          local x1 = math.floor(rect.x1 + ix * sw + 0.5)
          local y1 = math.floor(rect.y1 + iy * sh + 0.5)
          local x2 = math.floor(rect.x1 + (ix + 1) * sw + 0.5)
          local y2 = math.floor(rect.y1 + (iy + 1) * sh + 0.5)
          if x2 - x1 >= 40 and y2 - y1 >= 40 then
            local s = {
              x1 = x1, y1 = y1, x2 = x2, y2 = y2,
              z1 = floor_h,
              z2 = floor_h + math.max(32, math.min(spot_high_h,
                math.max(spot_low_h, ceil_h - floor_h - 8))),
            }
            if not intersects_guards(s, guards, 0) then
              add_story_spot(mons, s, "monster")
            end
          end
        end
      end
    end
  end
  return items, mons
end

local function has_engine_spots()
  return type(gui) == "table" and
    type(gui.spots_begin) == "function" and
    type(gui.spots_fill_poly) == "function" and
    type(gui.spots_fill_box) == "function" and
    type(gui.spots_apply_brushes) == "function" and
    type(gui.spots_get_items) == "function" and
    type(gui.spots_get_mons) == "function" and
    type(gui.spots_end) == "function"
end

local function engine_spots(LEVEL, R, guards, cells, bounds)
  if not has_engine_spots() then return nil, nil end
  local floor_h = R.floor_h or 0
  local int_floor = math.floor(floor_h + 0.5)
  local pad = 48
  gui.spots_begin(bounds.x1 - pad, bounds.y1 - pad,
                  bounds.x2 + pad, bounds.y2 + pad, int_floor, SPOT_LEDGE)
  for _, cell in ipairs(cells) do
    local S = cell_seed(cell)
    if S then
      gui.spots_fill_poly({
        { x = S.x1, y = S.y1 }, { x = S.x2, y = S.y1 },
        { x = S.x2, y = S.y2 }, { x = S.x1, y = S.y2 },
      }, SPOT_CLEAR)
    end
  end
  for _, g in ipairs(guards or {}) do
    gui.spots_fill_box(math.floor(g.x1), math.floor(g.y1),
      math.ceil(g.x2), math.ceil(g.y2), SPOT_LEDGE)
  end
  if type(R.spots_do_decor) == "function" and PARAM and
     PARAM.spot_low_h and PARAM.spot_high_h then
    R:spots_do_decor(int_floor)
  end
  gui.spots_apply_brushes()
  local items, mons = {}, {}
  gui.spots_get_items(items)
  gui.spots_get_mons(mons)
  gui.spots_end()
  return items, mons
end

local function mark_entry_spots(LEVEL, R)
  -- Build a small entry marker near each incident door/stair/bridge mouth.
  -- These are visibility/reward anchors, not spawn spots.
  local floor_h = R.floor_h or 0
  local seen_cells = {}
  local added = 0
  local function add_marker(x, y, z, kind)
    local spot = {
      x1 = x - 32, y1 = y - 32, x2 = x + 32, y2 = y + 32,
      z1 = floor_h, z2 = floor_h + 72, kind = kind or "entry",
      _story_spot = true,
    }
    if R.add_entry_spot then
      R:add_entry_spot(spot)
    else
      R.entry_spots = R.entry_spots or {}
      table.insert(R.entry_spots, spot)
    end
    added = added + 1
  end
  local function cell_center_inside(x, y)
    for _, cell in ipairs(room_cells(R)) do
      local S = cell_seed(cell)
      if S and x > S.x1 + 8 and x < S.x2 - 8 and
         y > S.y1 + 8 and y < S.y2 - 8 then
        return true
      end
    end
    return false
  end
  local links = (TAK4_ROOMS and TAK4_ROOMS.room_links) and
    TAK4_ROOMS.room_links(LEVEL, R) or {}
  for _, L in ipairs(links) do
    local kind = L and L.kind
    if kind == "door" and type(L.dir) == "number" and
       type(L.line) == "number" and type(L.center) == "number" then
      local depth = 48
      local px, py
      if L.dir == 2 or L.dir == 8 then
        px = L.center
        py = cell_center_inside(px, L.line + depth) and (L.line + depth)
          or (L.line - depth)
      else
        py = L.center
        px = cell_center_inside(L.line + depth, py) and (L.line + depth)
          or (L.line - depth)
      end
      if cell_center_inside(px, py) then
        add_marker(px, py, floor_h, "door")
      end
    elseif kind == "stair" and type(L.center) == "number" then
      local bx1, by1, bx2, by2 = room_bounds(R)
      local px, py = bx1 + 64, by1 + 64
      if L.dir == 2 then px, py = L.center, by1 + 64
      elseif L.dir == 8 then px, py = L.center, by2 - 64
      elseif L.dir == 4 then px, py = bx1 + 64, L.center
      elseif L.dir == 6 then px, py = bx2 - 64, L.center end
      if cell_center_inside(px, py) then add_marker(px, py, floor_h, "stair") end
    elseif kind == "bridge" then
      local px, py
      if L.from == R then px, py = L.ax, L.ay
      elseif L.to == R then px, py = L.bx, L.by end
      if px and py and cell_center_inside(px, py) then
        add_marker(px, py, floor_h, "bridge")
      end
    end
  end
  if added == 0 then
    local cells = room_cells(R)
    local cell = cells[1]
    local S = cell and cell_seed(cell)
    if S then
      add_marker(S.mid_x or (S.x1 + S.x2) / 2,
        S.mid_y or (S.y1 + S.y2) / 2, floor_h, "room")
    end
  end
end

function G.plan_spots(LEVEL, R, SEEDS)
  if not is_budget_room(R) then return R end
  local ctx = context_for(LEVEL, R)
  local cells = room_cells(R)
  if #cells == 0 then return R end
  local bx1, by1, bx2, by2 = room_bounds(R)
  if not bx1 then return R end
  local bounds = { x1 = bx1, y1 = by1, x2 = bx2, y2 = by2 }
  local guards = G.guard_rects(LEVEL, R)

  R.mon_spots = strip_story_spots(R.mon_spots)
  R.item_spots = strip_story_spots(R.item_spots)
  R.big_spots = strip_story_spots(R.big_spots)
  R.entry_spots = strip_story_spots(R.entry_spots)
  R.important_spots = strip_story_spots(R.important_spots)
  R.entry_coord = nil

  local items, mons
  local e_items, e_mons = engine_spots(LEVEL, R, guards, cells, bounds)
  if e_items and e_mons then
    items, mons = {}, {}
    for _, s in ipairs(e_items) do
      if valid_spot_bounds(R, s, bounds) and trace_clear_spot(R, s) then
        s.z1 = R.floor_h or s.z1
        s.z2 = s.z2 or ((R.floor_h or 0) + 72)
        s.story_room = R
        table.insert(items, s)
      end
    end
    for _, s in ipairs(e_mons) do
      if valid_spot_bounds(R, s, bounds) and trace_clear_spot(R, s) then
        s.z1 = R.floor_h or s.z1
        s.z2 = s.z2 or ((R.floor_h or 0) + 128)
        s.story_room = R
        table.insert(mons, s)
      end
    end
    -- Engine grid orientation can differ from geometric free space; still
    -- filter explicit guards so mouths are never used.
    items = (function()
      local out = {}
      for _, s in ipairs(items) do
        if not intersects_guards(s, guards, 0) then table.insert(out, s) end
      end
      return out
    end)()
    mons = (function()
      local out = {}
      for _, s in ipairs(mons) do
        if not intersects_guards(s, guards, 0) then table.insert(out, s) end
      end
      return out
    end)()
  else
    items, mons = geometric_spots(LEVEL, R, guards)
  end

  -- Never leave an allocated budget without a usable story-local spot:
  -- merge geometric spots (or carve an item spot from a free monster
  -- rectangle) when the engine grid found too few for the story budget.
  local want_items = math.max(1, G.item_target(R))
  local want_mons = math.max(1, math.floor(R.tak4_budget.monsters or 0))
  local need_geo = (#items < want_items) or (#mons < want_mons)
  local gi, gm
  if need_geo then
    gi, gm = geometric_spots(LEVEL, R, guards)
    for _, s in ipairs(gi) do
      if #items >= want_items then break end
      if valid_spot_bounds(R, s, bounds) and
         not intersects_guards(s, guards, 0) and trace_clear_spot(R, s) then
        table.insert(items, s)
      end
    end
    if #mons == 0 then
      for _, s in ipairs(gm) do
        if valid_spot_bounds(R, s, bounds) and
           not intersects_guards(s, guards, 0) and trace_clear_spot(R, s) then
          table.insert(mons, s)
          if #mons >= want_mons then break end
        end
      end
    end
  end
  if #items < want_items then
    for _, ms in ipairs(mons) do
      if #items >= want_items then break end
      local w, h = ms.x2 - ms.x1, ms.y2 - ms.y1
      if w >= 32 and h >= 32 then
        local x = math.floor(ms.x1 + (w - 16) / 2)
        local y = math.floor(ms.y1 + (h - 16) / 2)
        local s = {
          x1 = x, y1 = y, x2 = x + 16, y2 = y + 16,
          z1 = R.floor_h or ms.z1,
          z2 = (R.floor_h or ms.z1) + 72, kind = "item",
        }
        if valid_spot_bounds(R, s, bounds) and
           not intersects_guards(s, guards, 0) and trace_clear_spot(R, s) then
          table.insert(items, s)
        end
      end
    end
  end

  for _, s in ipairs(items) do
    s.story_room = R
    add_story_spot(R.item_spots, s, "item")
  end
  for _, s in ipairs(mons) do
    s.story_room = R
    add_story_spot(R.mon_spots, s, "monster")
  end

  -- Big-item spots: normal large monster spots qualify via
  -- Monster_collect_big_spots; otherwise provide one guard-free free-space
  -- marker so important story rewards can use the normal big-spot path too.
  local has_big_mon = false
  for _, s in ipairs(R.mon_spots) do
    if (s.x2 - s.x1) >= 220 and (s.y2 - s.y1) >= 220 then
      has_big_mon = true
      break
    end
  end
  if not has_big_mon and #R.big_spots == 0 then
    local best, best_area
    for _, rect in ipairs(free_rects(LEVEL, R, guards)) do
      local w, h = rect.x2 - rect.x1, rect.y2 - rect.y1
      if w >= 48 and h >= 48 then
        local area = w * h
        if not best_area or area > best_area then
          best, best_area = rect, area
        end
      end
    end
    if best then
      local s = {
        x1 = best.x1, y1 = best.y1, x2 = best.x2, y2 = best.y2,
        z1 = R.floor_h or 0, z2 = (R.floor_h or 0) + 128,
        kind = "big_item", score = 1, _story_spot = true, story_room = R,
      }
      table.insert(R.big_spots, s)
    end
  end

  -- Prefab spots (e.g. from dressing) can supply big/important markers.
  mark_entry_spots(LEVEL, R)
  if type(R.exclude_monsters) == "function" then R:exclude_monsters() end

  -- Important marker copies for reporting/placement; consumed big spots are
  -- populated by Monster_collect_big_spots from large monster spots.
  local marked = 0
  for _, s in ipairs(R.mon_spots) do
    if (s.x2 - s.x1) >= 128 and (s.y2 - s.y1) >= 128 then
      local copy = {}
      for k, v in pairs(s) do copy[k] = v end
      copy.kind = "important"
      copy._story_spot = true
      table.insert(R.important_spots, copy)
      marked = marked + 1
      if marked >= 2 then break end
    end
  end
  if marked == 0 and R.big_spots[1] then
    local copy = {}
    for k, v in pairs(R.big_spots[1]) do copy[k] = v end
    copy.kind = "important"
    copy._story_spot = true
    table.insert(R.important_spots, copy)
  end
  R.story_spot_count = { items = #R.item_spots, monsters = #R.mon_spots }
  return R
end

local function anchor_for_rect(rect, dir)
  if dir == 2 then return rect.x1, rect.y1 end
  if dir == 4 then return rect.x1, rect.y2 end
  if dir == 6 then return rect.x2, rect.y1 end
  return rect.x2, rect.y2
end

local function dir_toward_room_center(R, rect)
  local cx, cy = rect.x1 + 32, rect.y1 + 32
  local bx1, by1, bx2, by2 = room_bounds(R)
  if not bx1 then return 2 end
  local mx, my = (bx1 + bx2) / 2, (by1 + by2) / 2
  local dx, dy = mx - cx, my - cy
  if math.abs(dx) >= math.abs(dy) then
    return dx >= 0 and 6 or 4
  end
  return dy >= 0 and 8 or 2
end

local function dress_candidates(LEVEL, R, guards)
  local out = {}
  local seen = {}
  local size = PROP_MAX_SIZE
  local function add(x1, y1, cell)
    local x2, y2 = x1 + size, y1 + size
    local key = tostring(math.floor(x1)) .. ":" .. tostring(math.floor(y1))
    if seen[key] then return end
    seen[key] = true
    table.insert(out, {
      x1 = x1, y1 = y1, x2 = x2, y2 = y2, cell = cell,
    })
  end
  for _, rect in ipairs(free_rects(LEVEL, R, guards)) do
    if rect.x2 - rect.x1 >= size and rect.y2 - rect.y1 >= size then
      local cell = rect.cell
      add(rect.x1, rect.y1, cell)
      add(rect.x2 - size, rect.y1, cell)
      add(rect.x1, rect.y2 - size, cell)
      add(rect.x2 - size, rect.y2 - size, cell)
    end
  end
  return out
end

local function prefab_skin(LEVEL, rctx)
  local m = (rctx and rctx.materials) or {}
  local wall, floor = m.wall, m.floor or m.wall
  local ceil = m.ceil or wall
  local theme = (rctx and rctx.room and rctx.room.theme)
    or (LEVEL and LEVEL.theme_name)
  local theme_name = type(theme) == "table" and theme.name or theme
  if theme_name == nil and rctx and rctx.LEVEL then
    theme_name = rctx.LEVEL.theme_name
  end
  if theme_name == nil and LEVEL then theme_name = LEVEL.theme_name end
  local prefix = ({ ["4TAKcity"] = "tak4_city_",
    ["4TAKindustrial"] = "tak4_ind_" })[theme_name] or "tak4_base_"
  if TAK4_STORY_CONTEXT and TAK4_STORY_CONTEXT.prefab_skin then
    return TAK4_STORY_CONTEXT.prefab_skin(rctx, nil, prefix)
  end
  return {
    wall = wall, outer = wall, floor = floor, floor2 = floor,
    ceil = ceil, ceil2 = ceil, trim = prefix .. "trim",
    panel = prefix .. "trim",
  }
end

-- Place small non-blocking story prop prefabs through shared Fab_pick/
-- Fabricate/skinning in an isolated RNG stream. Idempotent per room.
function G.place_dressing(LEVEL, R)
  if not is_budget_room(R) then return 0 end
  local budget = R.tak4_budget
  local target = math.max(0, math.floor(budget.dressing or 0))
  if target <= 0 then return 0 end
  local used = ensure_used(R)
  local have = math.max(0, math.floor(used.dressing or 0))
  if have >= target then return 0 end
  if type(Fab_pick) ~= "function" or type(Fabricate) ~= "function" or
     type(Trans) ~= "table" or type(Trans.spot_transform) ~= "function" then
    return 0
  end
  if type(PREFABS) ~= "table" then return 0 end

  local ctx = context_for(LEVEL, R)
  local guards = G.guard_rects(LEVEL, R)
  local dress = R._tak4_dress_rects or {}
  R._tak4_dress_rects = dress
  local floor_h = R.floor_h or 0
  local ceil_h = R.ceil_h or (floor_h + 144)
  local height = math.max(64, ceil_h - floor_h - 8)
  local skin = prefab_skin(LEVEL, ctx)
  local placed = 0
  local used_cells = {}

  local dress_guards = {}
  for _, g in ipairs(guards) do
    dress_guards[#dress_guards + 1] = {
      x1 = g.x1 - PROP_PAD, y1 = g.y1 - PROP_PAD,
      x2 = g.x2 + PROP_PAD, y2 = g.y2 + PROP_PAD, kind = g.kind,
    }
  end
  local candidates = dress_candidates(LEVEL, R, dress_guards)
  -- Deterministic order: cells sorted by coordinate, then corner order.
  table.sort(candidates, function(a, b)
    if a.cell ~= b.cell then
      local sa, sb = cell_seed(a.cell), cell_seed(b.cell)
      if sa.sx ~= sb.sx then return sa.sx < sb.sx end
      return sa.sy < sb.sy
    end
    if a.y1 ~= b.y1 then return a.y1 < b.y1 end
    if a.x1 ~= b.x1 then return a.x1 < b.x1 end
    return a.y2 < b.y2
  end)

  local function clears_cell_center(cand)
    local S = cell_seed(cand.cell)
    if not S or type(S.mid_x) ~= "number" then return true end
    local mx, my = (S.x1 + S.x2) / 2, (S.y1 + S.y2) / 2
    if cand.x1 <= mx + 1 and cand.x2 >= mx - 1 and
       cand.y1 <= my + 1 and cand.y2 >= my - 1 then
      return false
    end
    return true
  end

  for _, cand in ipairs(candidates) do
    if placed >= target - have then break end
    if not used_cells[cand.cell] and clears_cell_center(cand) and
       not intersects_guards(cand, dress_guards, 0) and
       not rect_overlaps_any(cand, dress, PROP_PAD) and
       trace_rect_clear(R, cand, floor_h) then
      local reqs = {
        kind = "decor",
        where = "point",
        size = PROP_MAX_SIZE,
        height = height,
        env = (type(R.get_env) == "function" and R:get_env()) or "building",
      }
      if R.theme and R.theme.theme_override then
        reqs.theme_override = R.theme.theme_override
      end
      local def = Fab_pick(LEVEL, reqs, "none_ok")
      if not def then
        reqs.env = nil
        def = Fab_pick(LEVEL, reqs, "none_ok")
      end
      if def then
        local dir = dir_toward_room_center(R, cand)
        local ax, ay = anchor_for_rect(cand, dir)
        local T = Trans.spot_transform(ax, ay, floor_h, dir)
        local ok = true
        if type(gui) == "table" and type(gui.trace_ray) == "function" then
          ok = trace_rect_clear(R, cand, floor_h)
        end
        if ok then
          Fabricate(LEVEL, R, def, T, { skin })
          table.insert(dress, {
            x1 = cand.x1, y1 = cand.y1, x2 = cand.x2, y2 = cand.y2,
            def = def, dir = dir,
          })
          used_cells[cand.cell] = true
          G.note_placed(R, "dressing", 1,
            (cand.x1 + cand.x2) / 2, (cand.y1 + cand.y2) / 2, floor_h)
          placed = placed + 1
        end
      end
    end
  end
  return placed
end

-- Render_determine_spots story pass: place dressing first so its solid
-- geometry shapes the story-local spot grid, then generate spots.
function G.determine_spots(LEVEL, SEEDS)
  local rooms = G.story_rooms(LEVEL)
  if #rooms == 0 then return end
  local function run()
    for _, R in ipairs(rooms) do
      if is_budget_room(R) then G.place_dressing(LEVEL, R) end
    end
    for _, R in ipairs(rooms) do
      if is_budget_room(R) then G.plan_spots(LEVEL, R, SEEDS) end
    end
  end
  if type(rand) == "table" and type(rand.with_stream) == "function" then
    local key = table.concat({
      "tak4-story-spots", tostring(LEVEL and LEVEL.id or 0),
      tostring(LEVEL and LEVEL.tak4_retry or 0),
    }, ":")
    rand.with_stream(key, run)
  else
    run()
  end
  local is, im, ib, ie, ii = 0, 0, 0, 0, 0
  for _, R in ipairs(rooms) do
    is = is + #(R.item_spots or {})
    im = im + #(R.mon_spots or {})
    ib = ib + #(R.big_spots or {})
    ie = ie + #(R.entry_spots or {})
    ii = ii + #(R.important_spots or {})
  end
  gui.printf("4TAK story spots: rooms=%d item_spots=%d mon_spots=%d big_spots=%d entry_spots=%d important_spots=%d\n",
    #rooms, is, im, ib, ie, ii)
end

function G.summarize(LEVEL)
  local rooms = G.story_rooms(LEVEL)
  if #rooms == 0 then return end
  local items, mons, secrets, dressing, entities = 0, 0, 0, 0, 0
  local bi, bm, bs, bd = 0, 0, 0, 0
  for _, R in ipairs(rooms) do
    local u = ensure_used(R)
    items = items + (u.items or 0)
    mons = mons + (u.monsters or 0)
    secrets = secrets + (u.secrets or 0)
    dressing = dressing + (u.dressing or 0)
    entities = entities + (R.entities or 0)
    local b = R.tak4_budget or {}
    bi = bi + (b.items or 0)
    bm = bm + (b.monsters or 0)
    bs = bs + (b.secrets or 0)
    bd = bd + (b.dressing or 0)
  end
  gui.printf("4TAK story gameplay: rooms=%d items=%d/%d monsters=%d/%d secrets=%d/%d dressing=%d/%d entities=%d\n",
    #rooms, items, bi, mons, bm, secrets, bs, dressing, bd, entities)
  LEVEL.tak4_story_gameplay = {
    rooms = #rooms,
    used = { items = items, monsters = mons, secrets = secrets,
             dressing = dressing, entities = entities },
    budget = { items = bi, monsters = bm, secrets = bs, dressing = bd },
  }
end

local function with_story_stream(LEVEL, name, fn)
  if type(rand) == "table" and type(rand.with_stream) == "function" then
    local key = table.concat({
      name, tostring(LEVEL and LEVEL.id or 0),
      tostring(LEVEL and LEVEL.tak4_retry or 0),
    }, ":")
    return rand.with_stream(key, fn)
  end
  return fn()
end

-- Story-encounter pass: run after base rooms in Monster_make_battles so base
-- room output/RNG is unchanged. Normal monster fill/simulation/gates/palette
-- helpers are reused with story-local spots and budget ceilings.
function G.run_encounters(LEVEL, SEEDS)
  if GAME.format ~= "4TAK" then return end
  local rooms = G.story_rooms(LEVEL)
  if #rooms == 0 then return end
  local grid = SEEDS or (LEVEL and LEVEL.tak4_seeds)
  with_story_stream(LEVEL, "tak4-story-encounters", function()
    for _, R in ipairs(rooms) do
      Player_give_room_stuff(LEVEL, R)
      Monster_collect_big_spots(R)
      Monster_visibility(R)
      Monster_fill_room(LEVEL, R, grid)
      Item_simulate_battle(LEVEL, R)
      gui.ticker()
    end
  end)
end

return G
