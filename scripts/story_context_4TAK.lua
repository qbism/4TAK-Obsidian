-- 4TAK story-local renderer/prefab context (stages B1/B2).
--
-- A story context makes the renderer and prefab-facing helpers independent of
-- the global 2D SEEDS grid and of base-area assumptions. It carries:
--   * an explicit seed-grid lookup (grid/grid_w/grid_h; never global SEEDS),
--   * the story room's cells, floor/ceil Z, signed story_index and ground datum,
--   * room/area views, materials, chunks and edges,
--   * exposure metadata and per-cell window eligibility hooks.
--
-- Base rooms use the same context shape through the base adapter
-- (TAK4_STORY_CONTEXT.base / TAK4_ROOMS.render_context) so shared render
-- helpers keep their exact base behavior.
--
-- Public namespace: TAK4_STORY_CONTEXT. Facts:
--   TAK4_ROOMS.render_context(LEVEL, R, opts_or_grid) is the room-facing entry
--   point for both base and story rooms.
--   Story renderer entry: TAK4_STORY_CONTEXT.render_chunk(LEVEL, chunk, ctx)
--   called by Render_chunk for story-local chunks.
--   Stage B2 shell dressing: plan_shell / render_openings / window_transform /
--   frame_transform emit exposed-edge window prefabs and 192-wide door arch
--   frames through shared Fab_pick/Fabricate with story material skins.
--
-- See docs/4TAK-data-contracts.md for STORY_ROOM/STORY_CHUNK/STORY_EDGE and
-- renderer context contracts.

TAK4_STORY_CONTEXT = TAK4_STORY_CONTEXT or {}
local C = TAK4_STORY_CONTEXT
C.IS_STORY_CONTEXT = true
C.WINDOW_EXPOSURE = { open = true, sky = true, yard = true }

local CARDINAL_DIRS = { 2, 4, 6, 8 }
local CORNER_DIRS = { 1, 3, 7, 9 }
local DIR_DX = { [1] = -1, [2] = 0, [3] = 1, [4] = -1, [6] = 1, [7] = -1, [8] = 0, [9] = 1 }
local DIR_DY = { [1] = 1, [2] = -1, [3] = 1, [4] = 0, [6] = 0, [7] = -1, [8] = 1, [9] = -1 }

local function is_corner_dir(dir)
  return dir == 1 or dir == 3 or dir == 7 or dir == 9
end

-- Valid seed-half helpers (numeric 1/3/7/9 only; "dead" halves are inert).
local function seed_diagonal(S)
  local d = type(S) == "table" and S.diagonal or nil
  if d == 1 or d == 3 or d == 7 or d == 9 then return d end
  return nil
end

local function diagonal_split_dir(S)
  local d = seed_diagonal(S)
  return d and (10 - d) or nil
end

-- The two cardinal outer borders of a diagonal half.
local function diagonal_outer_dirs(S)
  local d = seed_diagonal(S)
  if d == 1 then return { 2, 4 } end
  if d == 3 then return { 2, 6 } end
  if d == 7 then return { 4, 8 } end
  if d == 9 then return { 6, 8 } end
  return nil
end

-- Constant used to key one diagonal line inside a direction bucket.
-- NE-SW lines (corner dirs 1/9) use x+y; NW-SE lines (3/7) use y-x.
local function diagonal_line(S, dir)
  local x1, y1 = S.x1 or 0, S.y1 or 0
  local y2 = S.y2 or y1
  if dir == 1 or dir == 9 then return x1 + y2 end
  if dir == 3 or dir == 7 then return y1 - x1 end
  return nil
end

-- Diagonal edge endpoints in the seed/edge orientation (outward normal is
-- the edge dir). Used for edge descriptors and bucket geometry.
local function diagonal_edge_endpoints(S, dir)
  local x1, y1, x2, y2 = S.x1, S.y1, S.x2, S.y2
  if dir == 9 then return x1, y2, x2, y1 end
  if dir == 1 then return x2, y1, x1, y2 end
  if dir == 7 then return x1, y1, x2, y2 end
  if dir == 3 then return x2, y2, x1, y1 end
  return nil
end

-- Prefab orientation for a diagonal half: local +X runs along the split
-- chord, local +Y points into the half (matching the prefab front convention).
local function diagonal_axis(S)
  local d = seed_diagonal(S)
  if not d then return nil end
  local x1, y1, x2, y2 = S.x1, S.y1, S.x2, S.y2
  local ax, ay, bx, by
  if d == 1 then ax, ay, bx, by = x2, y1, x1, y2
  elseif d == 9 then ax, ay, bx, by = x1, y2, x2, y1
  elseif d == 3 then ax, ay, bx, by = x2, y2, x1, y1
  else ax, ay, bx, by = x1, y1, x2, y2 end
  local dx, dy = bx - ax, by - ay
  local len = math.sqrt(dx * dx + dy * dy)
  if len < 0.001 then return nil end
  return ax, ay, bx, by, len
end

local function diagonal_point(ax, ay, bx, by, len, u)
  if len < 0.001 then return ax, ay end
  local t = u / len
  return ax + (bx - ax) * t, ay + (by - ay) * t
end

local function diagonal_angle(ax, ay, bx, by)
  return math.deg(math.atan(by - ay, bx - ax))
end

local function diagonal_projection(ax, ay, bx, by, px, py)
  local dx, dy = bx - ax, by - ay
  local len = math.sqrt(dx * dx + dy * dy)
  if len < 0.001 then return 0, 0 end
  return ((px - ax) * dx + (py - ay) * dy) / len, len
end

-- Normalize a diagonal wall descriptor supplied by a storey builder or
-- synthetic test into {diagonal=true, dir, line, x1..y2, length, u1,u2,...}.
local function normalize_diagonal_wall(w)
  if type(w) ~= "table" then return nil end
  local dir = w.dir
  if not is_corner_dir(dir) then return nil end
  local S = w.seed or w.cell and w.cell.seed
  local x1, y1, x2, y2 = w.x1, w.y1, w.x2, w.y2
  if type(x1) ~= "number" or type(y1) ~= "number" or
     type(x2) ~= "number" or type(y2) ~= "number" then
    if type(S) == "table" then
      local ax, ay, bx, by = diagonal_edge_endpoints(S, dir)
      if ax then x1, y1, x2, y2 = ax, ay, bx, by end
    end
  end
  if type(x1) ~= "number" or type(y1) ~= "number" or
     type(x2) ~= "number" or type(y2) ~= "number" then
    return nil
  end
  local dx, dy = x2 - x1, y2 - y1
  local len = math.sqrt(dx * dx + dy * dy)
  if len < 0.001 then return nil end
  local line = w.line
  if type(line) ~= "number" then
    if dir == 1 or dir == 9 then line = x1 + y1
    else line = y1 - x1 end
  end
  local nw = {}
  for k, v in pairs(w) do nw[k] = v end
  nw.diagonal = true
  nw.dir = dir
  nw.line = line
  nw.x1, nw.y1, nw.x2, nw.y2 = x1, y1, x2, y2
  nw.length = len
  nw.u1 = type(w.u1) == "number" and w.u1 or 0
  nw.u2 = type(w.u2) == "number" and w.u2 or len
  return nw
end

local Context = {}
Context.__index = Context

local function ensure_containers(R)
  if TAK4_ROOMS and TAK4_ROOMS.ensure_story_containers then
    return TAK4_ROOMS.ensure_story_containers(R)
  end
  if type(R) ~= "table" then return R end
  if type(R.story_chunks) ~= "table" then
    R.story_chunks = { floor = {}, ceil = {}, liquid = {} }
  end
  if type(R.story_chunks.floor) ~= "table" then R.story_chunks.floor = {} end
  if type(R.story_chunks.ceil) ~= "table" then R.story_chunks.ceil = {} end
  if type(R.story_chunks.liquid) ~= "table" then R.story_chunks.liquid = {} end
  if type(R.story_edges) ~= "table" then R.story_edges = { floor = {}, ceil = {} } end
  if type(R.story_edges.floor) ~= "table" then R.story_edges.floor = {} end
  if type(R.story_edges.ceil) ~= "table" then R.story_edges.ceil = {} end
  return R
end

local function is_story_record(R)
  if type(R) ~= "table" then return false end
  if R.is_story_room == true then return true end
  return type(R.story_index) == "number" and R.story_index ~= 0 and
    type(R.cells) == "table"
end

local function host_area_for(R)
  if type(R) ~= "table" then return nil end
  if R.host_area then return R.host_area end
  if type(R.cells) == "table" and R.cells[1] and R.cells[1].area then
    return R.cells[1].area
  end
  if type(R.areas) == "table" and R.areas[1] then return R.areas[1] end
end

local function grid_bounds(grid, LEVEL, opts)
  if type(opts) == "table" then
    if type(opts.grid_w) == "number" and type(opts.grid_h) == "number" then
      return opts.grid_w, opts.grid_h
    end
  end
  if type(LEVEL) == "table" and type(LEVEL.tak4_seed_w) == "number" and
     type(LEVEL.tak4_seed_h) == "number" then
    return LEVEL.tak4_seed_w, LEVEL.tak4_seed_h
  end
  if type(grid) ~= "table" then return 0, 0 end
  local w = #grid
  local h = 0
  for i = 1, w do
    local col = grid[i]
    if type(col) == "table" then
      local n = #col
      if n > h then h = n end
    end
  end
  return w, h
end

function Context:seed_valid(sx, sy)
  return type(sx) == "number" and type(sy) == "number" and
    sx >= 1 and sy >= 1 and sx <= self.grid_w and sy <= self.grid_h
end

function Context:seed_at(sx, sy)
  if not self.grid or not self:seed_valid(sx, sy) then return nil end
  local col = self.grid[sx]
  return type(col) == "table" and col[sy] or nil
end

function Context:raw_neighbor(S, dir, dist)
  if type(S) ~= "table" then return nil end
  local dx, dy = DIR_DX[dir], DIR_DY[dir]
  if not dx then return nil end
  local d = dist or 1
  return self:seed_at((S.sx or 0) + dx * d, (S.sy or 0) + dy * d)
end

function Context:seed_from_coord(x, y)
  if type(x) ~= "number" or type(y) ~= "number" or self.grid_w < 1 or self.grid_h < 1 then
    return nil
  end
  local size = self.seed_size
  local sx = 1 + math.floor((x - self.base_x) / size)
  local sy = 1 + math.floor((y - self.base_y) / size)
  if sx < 1 then sx = 1 elseif sx > self.grid_w then sx = self.grid_w end
  if sy < 1 then sy = 1 elseif sy > self.grid_h then sy = self.grid_h end
  return self:seed_at(sx, sy)
end

function Context:neighbor(S, dir, nodir)
  if type(S) ~= "table" then return nil end
  local N
  if not S.diagonal then
    if not (dir == 2 or dir == 4 or dir == 6 or dir == 8) then return nodir end
    N = self:raw_neighbor(S, dir)
    if N then
      if dir == 2 and N.diagonal then return N.top end
      if dir == 4 and N.diagonal == 1 then return N.top end
      if dir == 6 and N.diagonal == 3 then return N.top end
    end
    return N
  end
  if (S.diagonal == 7 or S.diagonal == 9) and dir == 8 then
    return self:raw_neighbor(S, dir)
  end
  if (S.diagonal == 1 or S.diagonal == 3) and dir == 2 then
    N = self:raw_neighbor(S, dir)
    if N and N.diagonal then return N.top end
    return N
  end
  if (S.diagonal == 1 or S.diagonal == 7) and dir == 4 then
    N = self:raw_neighbor(S, dir)
    if N and N.diagonal == 1 then return N.top end
    return N
  end
  if (S.diagonal == 3 or S.diagonal == 9) and dir == 6 then
    N = self:raw_neighbor(S, dir)
    if N and N.diagonal == 3 then return N.top end
    return N
  end
  if S.diagonal == 1 and dir == 9 then return S.top end
  if S.diagonal == 3 and dir == 7 then return S.top end
  if S.diagonal == 7 and dir == 3 then return S.bottom end
  if S.diagonal == 9 and dir == 1 then return S.bottom end
  return nodir
end

function Context:cell_of_seed(S)
  if type(S) ~= "table" then return nil end
  return self.cells_by_seed and self.cells_by_seed[S] or nil
end

function Context:cell_at(S, z)
  local cell = self:cell_of_seed(S)
  if not cell then return nil end
  if z == nil then return cell end
  local lo = cell.floor_h or self.floor_h
  local hi = cell.ceil_h or self.ceil_h
  if lo and hi and z >= lo and z < hi then return cell end
  return nil
end

function Context:chunks(kind)
  local chunks = self.chunks
  if type(chunks) ~= "table" then return {} end
  if kind == nil then return chunks end
  return chunks[kind] or {}
end

function Context:edges(kind)
  local edges = self.edges
  if type(edges) ~= "table" then return {} end
  if kind == nil then return edges end
  return edges[kind] or {}
end

-- Area view used by shared geometry/skinning helpers. It exposes story-local
-- floor/ceil/materials while delegating map metadata to the host base area.
function Context:area_view()
  if self._area_view then return self._area_view end
  local R = self.room
  local host = self.host_area
  local view = {
    is_story_area = true,
    context = self,
    id = host and host.id or (R and R.id) or 0,
    name = ((R and R.name) or "STORY") .. "_AREA",
    mode = host and host.mode or "floor",
    room = R,
    host_area = host,
    host_room = host and host.room or nil,
    cells = self.cells,
    floor_h = self.floor_h,
    ceil_h = self.ceil_h,
    floor_mat = self.materials.floor,
    ceil_mat = self.materials.ceil,
    floor_side = host and host.floor_side or nil,
    ceil_side = host and host.ceil_side or nil,
    is_outdoor = host and host.is_outdoor or false,
    zone = host and host.zone or (R and R.zone) or nil,
    lighting = host and host.lighting or 144,
    edges = self.edges and self.edges.floor or {},
    seeds = {},
  }
  if host then
    setmetatable(view, { __index = function(_, k) return host[k] end })
  end
  self._area_view = view
  return view
end

function Context:exposure_flags()
  local exp = self.room and self.room.exposure
  if type(exp) ~= "table" then
    return { has_open = false, has_yard = false, has_sky = false, dirs = {} }
  end
  return exp
end

function Context:window_eligible(dir)
  return C.window_eligible(self, dir)
end

local function infer_materials(LEVEL, R, host_area, is_story, opts)
  if type(opts) == "table" and type(opts.materials) == "table" then
    return opts.materials
  end
  if type(R) == "table" and type(R.story_materials) == "table" then
    return R.story_materials
  end
  local host_room = host_area and host_area.room or nil
  local wall = type(R) == "table" and (R.wall_mat or R.main_tex) or nil
  if not wall and host_room then wall = host_room.main_tex end
  local floor = type(R) == "table" and R.floor_mat or nil
  if not floor and host_area then floor = host_area.floor_mat end
  local ceil = type(R) == "table" and R.ceil_mat or nil
  if not ceil and host_area then ceil = host_area.ceil_mat end
  if not is_story and host_area then
    wall = host_room and host_room.main_tex or wall or host_area.floor_mat
    floor = host_area.floor_mat or floor or wall
    ceil = host_area.ceil_mat or ceil or wall
  else
    floor = floor or wall
    ceil = ceil or wall
  end
  return { wall = wall, floor = floor, ceil = ceil }
end

-- Build a story context. opts:
--   grid / grid_w / grid_h  explicit seed-grid lookup (default LEVEL.tak4_seeds)
--   host_area               explicit host base area
--   materials               explicit {wall, floor, ceil}
--   base                    force base adapter mode
function C.new(LEVEL, R, opts)
  opts = opts or {}
  if type(opts) ~= "table" or opts.IS_STORY_CONTEXT then opts = { context = opts } end
  if type(R) == "table" and R.IS_STORY_CONTEXT then
    -- allow new(LEVEL, context) shorthand
    return R
  end
  local is_story = (not opts.base) and is_story_record(R)
  local host_area = opts.host_area or host_area_for(R)
  local grid = opts.grid
  if grid == nil and type(LEVEL) == "table" then grid = LEVEL.tak4_seeds end
  if type(grid) == "table" and grid.IS_STORY_CONTEXT then grid = grid.grid end
  local gw, gh = grid_bounds(grid, LEVEL, opts)

  local floor_h = type(R) == "table" and R.floor_h or nil
  local ceil_h = type(R) == "table" and R.ceil_h or nil
  if floor_h == nil and host_area and not is_story then floor_h = host_area.floor_h end
  if ceil_h == nil and host_area and not is_story then ceil_h = host_area.ceil_h end
  if floor_h == nil and host_area then floor_h = host_area.floor_h end
  if ceil_h == nil and host_area then ceil_h = host_area.ceil_h end

  local story_index = type(R) == "table" and R.story_index or nil
  if story_index == nil then
    if is_story then story_index = R.level or 1 else story_index = 0 end
  end
  local ground_datum = type(R) == "table" and R.ground_datum or nil
  if ground_datum == nil then
    if is_story then
      ground_datum = (R.tower and R.tower.base) or floor_h
    else
      ground_datum = floor_h
    end
  end

  local materials = infer_materials(LEVEL, R, host_area, is_story, opts)
  local cells = type(R) == "table" and type(R.cells) == "table" and R.cells or {}
  local cells_by_seed
  for _, cell in ipairs(cells) do
    if type(cell) == "table" and cell.seed then
      cells_by_seed = cells_by_seed or {}
      cells_by_seed[cell.seed] = cell
    end
  end

  local chunks, edges
  if is_story and type(R) == "table" then
    ensure_containers(R)
    chunks = R.story_chunks
    edges = R.story_edges
    -- Story rooms inherit appearance metadata from the host base room when
    -- they do not override it themselves. Never touches the host room.
    R.host_area = R.host_area or host_area
    if R.theme == nil and host_area and host_area.room then R.theme = host_area.room.theme end
    if R.zone == nil and host_area then R.zone = host_area.zone end
    if R.main_tex == nil and host_area and host_area.room then R.main_tex = host_area.room.main_tex end
    if R.floor_mat == nil then R.floor_mat = materials.floor end
    if R.ceil_mat == nil then R.ceil_mat = materials.ceil end
  else
    chunks = {
      floor = type(R) == "table" and R.floor_chunks or {},
      ceil = type(R) == "table" and R.ceil_chunks or {},
      liquid = type(R) == "table" and R.liquid_chunks or {},
    }
    edges = { floor = {}, ceil = {} }
  end

  local self = setmetatable({
    IS_STORY_CONTEXT = true,
    LEVEL = LEVEL,
    room = R,
    host_area = host_area,
    host_room = host_area and host_area.room or nil,
    is_base = not is_story,
    is_story = is_story,
    story_index = story_index,
    floor_h = floor_h,
    ceil_h = ceil_h,
    ground_datum = ground_datum,
    cells = cells,
    cells_by_seed = cells_by_seed,
    grid = grid,
    grid_w = gw,
    grid_h = gh,
    base_x = type(opts) == "table" and opts.base_x or (BASE_X or 0),
    base_y = type(opts) == "table" and opts.base_y or (BASE_Y or 0),
    seed_size = type(opts) == "table" and opts.seed_size or (SEED_SIZE or 128),
    materials = materials,
    chunks = chunks,
    edges = edges,
    exposure = type(R) == "table" and R.exposure or nil,
  }, Context)
  return self
end

function C.base(LEVEL, R, grid_or_opts)
  local opts
  if type(grid_or_opts) == "table" and
     (grid_or_opts.grid or grid_or_opts.grid_w or grid_or_opts.materials or
      grid_or_opts.IS_STORY_CONTEXT) then
    opts = grid_or_opts
  elseif grid_or_opts ~= nil then
    opts = { grid = grid_or_opts }
  else
    opts = {}
  end
  opts.base = true
  return C.new(LEVEL, R, opts)
end

function C.story(LEVEL, R, grid_or_opts)
  local opts
  if type(grid_or_opts) == "table" and
     (grid_or_opts.grid or grid_or_opts.grid_w or grid_or_opts.materials or
      grid_or_opts.IS_STORY_CONTEXT) then
    opts = grid_or_opts
  elseif grid_or_opts ~= nil then
    opts = { grid = grid_or_opts }
  else
    opts = {}
  end
  return C.new(LEVEL, R, opts)
end

function C.resolve(LEVEL, arg, opts)
  if type(arg) == "table" and arg.IS_STORY_CONTEXT then return arg end
  if type(arg) == "table" then
    return C.new(LEVEL, nil, { grid = arg, base = true })
  end
  return nil
end

function C.for_room(LEVEL, R, opts_or_grid)
  if type(opts_or_grid) == "table" and opts_or_grid.IS_STORY_CONTEXT then
    if opts_or_grid.room == R then return opts_or_grid end
    return C.for_room(LEVEL, R, { grid = opts_or_grid.grid })
  end
  local opts
  if type(opts_or_grid) == "table" and
     (opts_or_grid.grid or opts_or_grid.grid_w or opts_or_grid.materials or
      opts_or_grid.host_area) then
    opts = opts_or_grid
  elseif opts_or_grid ~= nil then
    opts = { grid = opts_or_grid }
  else
    opts = {}
  end
  if is_story_record(R) then
    opts.base = false
    return C.new(LEVEL, R, opts)
  end
  opts.base = true
  return C.new(LEVEL, R, opts)
end

C.is_context = function(v)
  return type(v) == "table" and v.IS_STORY_CONTEXT == true
end

C.grid_from = function(v)
  if type(v) == "table" and v.IS_STORY_CONTEXT then return v.grid end
  return v
end

-- ------------------------------------------------------------------------
-- Story-local chunks/edges population (stage B1)
-- ------------------------------------------------------------------------

local function boundary_line(S, dir)
  if dir == 2 then return S.y1 end
  if dir == 8 then return S.y2 end
  if dir == 4 then return S.x1 end
  if dir == 6 then return S.x2 end
end

local function cell_u_range(S, dir)
  if dir == 2 or dir == 8 then return S.x1, S.x2 end
  return S.y1, S.y2
end

local function edge_map(container, dir)
  local map = container[dir]
  if type(map) ~= "table" then
    map = {}
    container[dir] = map
  end
  return map
end

local function new_edge_bucket(map, dir, line, R, kind)
  local bucket = map[line]
  if type(bucket) ~= "table" then
    bucket = {
      dir = dir,
      line = line,
      kind = kind,
      room = R,
      floor_h = R.floor_h,
      ceil_h = R.ceil_h,
      cells = {},
      runs = {},
      openings = {},
      doors = {},
    }
    map[line] = bucket
  elseif kind and bucket.kind == nil then
    bucket.kind = kind
  end
  return bucket
end

local function new_diagonal_bucket(map, dir, line, S, R, kind, ax, ay, bx, by, len)
  local bucket = map[line]
  if type(bucket) ~= "table" then
    bucket = {
      dir = dir,
      line = line,
      kind = kind,
      diagonal = true,
      room = R,
      floor_h = R.floor_h,
      ceil_h = R.ceil_h,
      cells = {},
      runs = {},
      openings = {},
      doors = {},
      seed = S,
      x1 = ax, y1 = ay, x2 = bx, y2 = by,
      length = len,
    }
    map[line] = bucket
  elseif kind and bucket.kind == nil then
    bucket.kind = kind
  end
  bucket.diagonal = true
  if bucket.x1 == nil and ax then
    bucket.seed = S
    bucket.x1, bucket.y1, bucket.x2, bucket.y2 = ax, ay, bx, by
    bucket.length = len
  end
  return bucket
end

-- Populate a story room's story_chunks/story_edges from its cells and the
-- structural shell data (wall runs, openings, doors, slab/roof slots).
-- data fields: grid/grid_w/grid_h, walls, openings, doors, slab_slot,
--              roof_slot, shell, primary.
function C.populate(LEVEL, R, data)
  if type(R) ~= "table" or not is_story_record(R) then return R end
  data = data or {}
  ensure_containers(R)
  local ctx = C.for_room(LEVEL, R, {
    grid = data.grid,
    grid_w = data.grid_w,
    grid_h = data.grid_h,
    host_area = data.host_area,
    materials = data.materials,
  })
  if data.materials then R.story_materials = data.materials end
  if data.shell then R.story_shell = data.shell end
  if data.roof_slot then R.story_roof_slot = data.roof_slot end

  R.story_chunks.floor = {}
  R.story_chunks.ceil = {}
  R.story_chunks.liquid = {}
  R.story_edges.floor = {}
  R.story_edges.ceil = {}

  local cells = R.cells or {}
  local min_sx, max_sx, min_sy, max_sy
  local min_x, max_x, min_y, max_y
  for _, cell in ipairs(cells) do
    local S = type(cell) == "table" and cell.seed or nil
    if type(S) == "table" then
      if not min_sx or S.sx < min_sx then min_sx = S.sx end
      if not max_sx or S.sx > max_sx then max_sx = S.sx end
      if not min_sy or S.sy < min_sy then min_sy = S.sy end
      if not max_sy or S.sy > max_sy then max_sy = S.sy end
      if not min_x or S.x1 < min_x then min_x = S.x1 end
      if not max_x or S.x2 > max_x then max_x = S.x2 end
      if not min_y or S.y1 < min_y then min_y = S.y1 end
      if not max_y or S.y2 > max_y then max_y = S.y2 end
    end
  end
  if not min_sx then
    return R
  end

  local seq = 0
  local function next_chunk(kind)
    seq = seq + 1
    local id = (R.id or 0) * 10 + seq
    return {
      id = id,
      name = string.format("STORY_CHUNK_%s_%d", tostring(R.name or R.id or "?"), seq),
      kind = kind,
      content = "STORY_SHELL",
      story_room = R,
      is_story_chunk = true,
      room = R,
      host_area = ctx.host_area,
      area = ctx.host_area,
      zone = ctx.host_area and ctx.host_area.zone or nil,
      cells = cells,
      cell_count = #cells,
      sx1 = min_sx, sy1 = min_sy, sx2 = max_sx, sy2 = max_sy,
      sw = max_sx - min_sx + 1,
      sh = max_sy - min_sy + 1,
      x1 = min_x, y1 = min_y, x2 = max_x, y2 = max_y,
      mx = (min_x + max_x) / 2,
      my = (min_y + max_y) / 2,
      floor_h = ctx.floor_h,
      ceil_h = ctx.ceil_h,
      floor_mat = ctx.materials.floor,
      ceil_mat = ctx.materials.ceil,
    }
  end

  local floor_chunk = next_chunk("story_floor")
  floor_chunk.z1, floor_chunk.z2 = ctx.floor_h, ctx.ceil_h
  local ceil_chunk = next_chunk("story_ceil")
  ceil_chunk.z1, ceil_chunk.z2 = ctx.floor_h, ctx.ceil_h
  if data.primary then
    if data.slab_slot then
      floor_chunk.slot = "plate_slab"
      floor_chunk.slab = data.slab_slot
    end
    if data.shell then
      floor_chunk.shell = data.shell
    end
  end
  if data.roof_slot then
    ceil_chunk.slot = "roof_cap"
    ceil_chunk.roof = data.roof_slot
  end
  table.insert(R.story_chunks.floor, floor_chunk)
  table.insert(R.story_chunks.ceil, ceil_chunk)

  local floor_edges = R.story_edges.floor
  local ceil_edges = R.story_edges.ceil

  -- Cell boundaries: explicit story-context neighbor lookup (never SEEDS).
  -- Square cells check all four cardinals (unchanged). A diagonal half only
  -- owns its two cardinal outer borders plus its diagonal split side.
  for _, cell in ipairs(cells) do
    local S = type(cell) == "table" and cell.seed or nil
    if type(S) == "table" then
      local dirs = diagonal_outer_dirs(S) or CARDINAL_DIRS
      for _, dir in ipairs(dirs) do
        local N = ctx:neighbor(S, dir, nil)
        local Ncell = N and ctx:cell_of_seed(N) or nil
        local Nroom = Ncell and Ncell.room or nil
        local skip = false
        if Ncell and (Ncell == cell or Nroom == R) then skip = true end
        if not skip then
          local line = boundary_line(S, dir)
          local u1, u2 = cell_u_range(S, dir)
          local fmap = edge_map(floor_edges, dir)
          local bucket = new_edge_bucket(fmap, dir, line, R, "wall")
          table.insert(bucket.cells, cell)
          table.insert(bucket.runs, {
            u1 = math.min(u1, u2), u2 = math.max(u1, u2),
            z1 = ctx.floor_h, z2 = ctx.ceil_h, kind = "boundary",
          })
          local cmap = edge_map(ceil_edges, dir)
          local cbucket = new_edge_bucket(cmap, dir, line, R, "ceil")
          table.insert(cbucket.cells, cell)
          table.insert(cbucket.runs, {
            u1 = math.min(u1, u2), u2 = math.max(u1, u2),
            z = ctx.ceil_h, kind = "ceil",
          })
        end
      end
      local split_dir = diagonal_split_dir(S)
      if split_dir then
        local N = ctx:neighbor(S, split_dir, nil)
        local Ncell = N and ctx:cell_of_seed(N) or nil
        local Nroom = Ncell and Ncell.room or nil
        local skip = false
        if Ncell and (Ncell == cell or Nroom == R) then skip = true end
        if not skip then
          local ax, ay, bx, by = diagonal_edge_endpoints(S, split_dir)
          local dx, dy = bx - ax, by - ay
          local len = math.sqrt(dx * dx + dy * dy)
          local line = diagonal_line(S, split_dir)
          local fmap = edge_map(floor_edges, split_dir)
          local bucket = new_diagonal_bucket(fmap, split_dir, line, S, R,
                                             "wall", ax, ay, bx, by, len)
          table.insert(bucket.cells, cell)
          table.insert(bucket.runs, {
            u1 = 0, u2 = len, x1 = ax, y1 = ay, x2 = bx, y2 = by,
            diagonal = true, dir = split_dir, length = len,
            z1 = ctx.floor_h, z2 = ctx.ceil_h, kind = "boundary",
          })
          local cmap = edge_map(ceil_edges, split_dir)
          local cbucket = new_diagonal_bucket(cmap, split_dir, line, S, R,
                                               "ceil", ax, ay, bx, by, len)
          table.insert(cbucket.cells, cell)
          table.insert(cbucket.runs, {
            u1 = 0, u2 = len, x1 = ax, y1 = ay, x2 = bx, y2 = by,
            diagonal = true, dir = split_dir, length = len,
            z = ctx.ceil_h, kind = "ceil",
          })
        end
      end
    end
  end

  -- Structural wall runs computed by the storey builder (jambs/headers
  -- included). Only runs owned by this room (or plate-wide runs without an
  -- owner) are attached. Diagonal wall runs use the corner direction and
  -- endpoints (or seed/dir) instead of a cardinal outside line.
  for _, w in ipairs(data.walls or {}) do
    if w.room == nil or w.room == R then
      local nw = normalize_diagonal_wall(w)
      if nw then
        local map = edge_map(floor_edges, nw.dir)
        local bucket = new_diagonal_bucket(map, nw.dir, nw.line,
                                           nw.seed or (nw.cell and nw.cell.seed),
                                           R, "wall", nw.x1, nw.y1, nw.x2, nw.y2,
                                           nw.length)
        bucket.kind = "wall"
        table.insert(bucket.runs, {
          u1 = nw.u1, u2 = nw.u2, x1 = nw.x1, y1 = nw.y1, x2 = nw.x2, y2 = nw.y2,
          diagonal = true, dir = nw.dir, length = nw.length,
          z1 = nw.z1, z2 = nw.z2, material = nw.material,
          plain = nw.plain, kind = "wall",
        })
      else
        local dir, line = w.dir, w.outside
        if type(dir) == "number" and type(line) == "number" and
           not is_corner_dir(dir) then
          local map = edge_map(floor_edges, dir)
          local bucket = new_edge_bucket(map, dir, line, R, "wall")
          bucket.kind = "wall"
          table.insert(bucket.runs, {
            u1 = w.u1, u2 = w.u2, z1 = w.z1, z2 = w.z2,
            material = w.material, plain = w.plain, kind = "wall",
          })
        end
      end
    end
  end

  -- Openings (doorways / bridge mouths) become structured edge entries.
  for _, op in ipairs(data.openings or {}) do
    if type(op) == "table" and op.dir and op.line then
      local dir = op.dir
      local map = edge_map(floor_edges, dir)
      local bucket = map[op.line]
      if bucket then
        table.insert(bucket.openings, { u1 = op.u1, u2 = op.u2, kind = "opening" })
        if bucket.kind == nil then bucket.kind = "opening" end
      end
    end
  end

  -- Door links attached to this room. Preserve optional lock/secret flags so
  -- story door planning stays compatible with future hidden-access links.
  for _, door in ipairs(data.doors or {}) do
    if type(door) == "table" and (door.from == R or door.to == R) and
       door.dir and door.line then
      local map = edge_map(floor_edges, door.dir)
      local bucket = new_edge_bucket(map, door.dir, door.line, R, "door")
      local secret = door.is_secret == true or door.secret == true
      table.insert(bucket.doors, {
        kind = door.kind or "door",
        center = door.center, width = door.width,
        from = door.from, to = door.to, floor_h = door.floor_h,
        is_secret = secret, secret = secret,
        is_locked = door.is_locked, locked = door.locked,
        lock = door.lock, enabled = door.enabled,
        key = door.key, door_key = door.door_key,
      })
    end
  end

  return R
end

-- ------------------------------------------------------------------------
-- Story prefab/edge parity (stage B2)
-- ------------------------------------------------------------------------

-- Per-cell exposure lookup. Uses the refreshed story exposure metadata
-- (R.exposure.cell_dirs) with an explicit-context classification fallback;
-- never a global SEEDS/SEED_W/SEED_H lookup.
function C.edge_exposure_kind(ctx, cell, dir)
  local R = ctx and ctx.room
  local exp = R and R.exposure
  if type(exp) ~= "table" then return nil end
  local cell_dirs = exp.cell_dirs
  if type(cell_dirs) == "table" then
    local mcell = cell
    if ctx and ctx.cell_of_seed and type(cell) == "table" and cell.seed then
      mcell = ctx:cell_of_seed(cell.seed) or cell
    end
    local d = cell_dirs[cell] or cell_dirs[mcell]
    return type(d) == "table" and d[dir] or nil
  end
  if cell and TAK4_ROOMS and TAK4_ROOMS.classify_exposure then
    return TAK4_ROOMS.classify_exposure(ctx and ctx.LEVEL, R, cell, dir, ctx)
  end
  return nil
end

function C.edge_window_eligible(ctx, cell, dir)
  local kind = C.edge_exposure_kind(ctx, cell, dir)
  return (kind ~= nil and C.WINDOW_EXPOSURE[kind] == true), kind
end

local function story_interval_overlaps(a, b, u1, u2)
  return u1 < b - 0.01 and a < u2 - 0.01
end

local function story_overlap_any(list, dir, line, a, b)
  if type(list) ~= "table" then return false end
  for _,it in ipairs(list) do
    if type(it) == "table" then
      local d = it.dir
      local l = it.line
      local u1, u2 = it.u1, it.u2
      if u1 == nil and type(it.center) == "number" and type(it.width) == "number" then
        u1, u2 = it.center - it.width / 2, it.center + it.width / 2
      end
      if d == dir and type(l) == "number" and math.abs(l - line) <= 1.5 and
         type(u1) == "number" and type(u2) == "number" and
         story_interval_overlaps(a, b, u1, u2) then
        return true
      end
    end
  end
  return false
end

-- Story plate outer walls sit 8 units inside the seed boundary on their
-- centerline; cells are matched to their own boundary walls this way.
local function story_cell_wall_line(S, dir)
  if dir == 2 then return S.y1 + 8 end
  if dir == 8 then return S.y2 - 8 end
  if dir == 4 then return S.x1 + 8 end
  if dir == 6 then return S.x2 - 8 end
end

local function story_cell_u_span(S, dir)
  if dir == 2 or dir == 8 then return S.x1, S.x2 end
  return S.y1, S.y2
end

local function story_room_context(LEVEL, base_ctx, R, cache)
  if not R or (base_ctx and R == base_ctx.room) then return base_ctx end
  if cache and cache[R] then return cache[R] end
  local mats = type(R.story_materials) == "table" and R.story_materials
    or (base_ctx and base_ctx.materials)
  local cctx = C.for_room(LEVEL, R, {
    grid = base_ctx and base_ctx.grid,
    grid_w = base_ctx and base_ctx.grid_w,
    grid_h = base_ctx and base_ctx.grid_h,
    host_area = R.host_area or (base_ctx and base_ctx.host_area),
    materials = mats,
  })
  if cache then cache[R] = cctx end
  return cctx
end

local function story_window_group(LEVEL, rctx, cell)
  local R = cell and cell.room or (rctx and rctx.room)
  local zone = R and R.zone
  local host = rctx and rctx.host_area
  if not (zone and zone.window_group) and host then
    zone = host.zone or zone
  end
  if not (zone and zone.window_group) and rctx then
    local view = rctx:area_view()
    zone = view and view.zone or zone
  end
  if zone and zone.window_group then return zone.window_group end
  local theme = R and R.theme
  if not theme and THEME then theme = THEME end
  local groups = theme and theme.window_groups
  if type(groups) == "table" then
    local keys = {}
    for k, v in pairs(groups) do
      if type(k) == "string" and type(v) == "number" and v > 0 then
        keys[#keys + 1] = k
      end
    end
    table.sort(keys)
    if #keys > 0 then
      local id = math.abs((R and R.id) or 0)
      return keys[1 + (id % #keys)]
    end
  end
  return nil
end

local function story_wall_prefix(LEVEL)
  local name = LEVEL and LEVEL.theme_name
  if name == "4TAKcity" then return "tak4_city_" end
  if name == "4TAKindustrial" then return "tak4_ind_" end
  return "tak4_base_"
end

function C.prefab_skin(rctx, material, prefix)
  local m = (rctx and rctx.materials) or {}
  local wall = material or m.wall
  local floor = m.floor or wall
  local ceil = m.ceil or wall
  return {
    wall = wall,
    outer = wall,
    floor = floor,
    floor2 = floor,
    ceil = ceil,
    ceil2 = ceil,
    trim = prefix and (prefix .. "trim") or nil,
    panel = prefix and (prefix .. "trim") or nil,
  }
end

local function story_prefab_skin(rctx, material, prefix)
  return C.prefab_skin(rctx, material, prefix)
end

-- Deterministic story-shell prefab plan: exposed boundary windows and
-- 192-wide door frames plus the wall runs with window openings cut out.
-- Uses only story context/grid lookups and the shared Fab_pick selection.
function C.plan_shell(LEVEL, ctx, shell)
  if type(shell) ~= "table" then
    return { windows = {}, doors = {}, frames = {}, cut_walls = {} }
  end
  if shell._story_plan then return shell._story_plan end
  local plan = {
    windows = {},
    doors = {},
    frames = {},
    cut_walls = type(shell.walls) == "table" and shell.walls or {},
    diagonal_walls = {},
  }
  if type(Fab_pick) ~= "function" or type(Fabricate) ~= "function" or
     type(PREFABS) ~= "table" then
    shell._story_plan = plan
    return plan
  end
  local walls = type(shell.walls) == "table" and shell.walls or {}
  local cells = {}
  local seen_cells = {}
  local function add_cell(cell)
    if type(cell) == "table" and cell.seed and not seen_cells[cell] then
      seen_cells[cell] = true
      cells[#cells + 1] = cell
    end
  end
  if type(shell.cells) == "table" then
    for _,cell in ipairs(shell.cells) do add_cell(cell) end
  end
  if type(ctx.cells) == "table" then
    for _,cell in ipairs(ctx.cells) do add_cell(cell) end
  end
  for _,w in ipairs(walls) do
    local R = w.room
    if type(R) == "table" and type(R.cells) == "table" then
      for _,cell in ipairs(R.cells) do add_cell(cell) end
    end
  end

  -- Split cardinal and diagonal structural wall runs. Cardinal runs keep
  -- their original references/order; diagonal runs are emitted separately
  -- through the rotated slab/window path.
  local card_walls = {}
  local diag_descs = {}
  for _,w in ipairs(walls) do
    if is_corner_dir(w.dir) or w.diagonal then
      local nw = normalize_diagonal_wall(w)
      if nw then diag_descs[#diag_descs + 1] = nw end
    else
      card_walls[#card_walls + 1] = w
    end
  end
  local effective_card = {}
  for _,w in ipairs(card_walls) do effective_card[#effective_card + 1] = w end
  local synthetic_card_added = false
  local function synth_card_wall(dir, line, u1, u2, z1, z2, R, rctx)
    local sw = {
      dir = dir, outside = line, u1 = u1, u2 = u2, z1 = z1, z2 = z2,
      material = rctx and rctx.materials and rctx.materials.wall or "wall",
      plain = false, room = R,
      key = table.concat({ "synth", dir, line, z1, z2 }, ":"),
      synthetic = true,
    }
    effective_card[#effective_card + 1] = sw
    synthetic_card_added = true
    return sw
  end

  local room_ctx_cache = {}
  local candidates = {}
  local diag_plans = {}
  local used_diag_desc = {}
  for _,cell in ipairs(cells) do
    local S = cell.seed
    local diag = seed_diagonal(S)
    if type(S) == "table" and not diag and not S.top then
      -- Square story cell: exact pre-existing behavior.
      local R = cell.room or (ctx and ctx.room)
      local rctx = story_room_context(LEVEL, ctx, R, room_ctx_cache)
      local floor_h = cell.floor_h or (R and R.floor_h) or (rctx and rctx.floor_h)
      local ceil_h = cell.ceil_h or (R and R.ceil_h) or (rctx and rctx.ceil_h)
      if rctx and floor_h and ceil_h and ceil_h - floor_h >= 143.5 then
        for _,dir in ipairs(CARDINAL_DIRS) do
          local eligible = C.edge_window_eligible(rctx, cell, dir)
          if eligible then
            local line = story_cell_wall_line(S, dir)
            local u1, u2 = story_cell_u_span(S, dir)
            for _,w in ipairs(card_walls) do
              if w.dir == dir and type(w.outside) == "number" and
                 math.abs(w.outside - line) <= 0.5 and
                 w.z1 <= floor_h + 0.5 and w.z2 >= ceil_h - 0.5 then
                local a, b = math.max(w.u1, u1), math.min(w.u2, u2)
                if b - a >= 112 then
                  -- Leave a slim mullion of structural wall on each side.
                  local ca, cb = a + 8, b - 8
                  if cb - ca >= 64 and
                     not story_overlap_any(shell.openings, dir, line, ca, cb) and
                     not story_overlap_any(shell.doors, dir, line, ca, cb) and
                     not story_overlap_any(shell.stair_cuts, dir, line, ca, cb) then
                    candidates[#candidates + 1] = {
                      dir = dir, line = line, u1 = ca, u2 = cb,
                      cell = cell, room = R, rctx = rctx, wall = w,
                      z = floor_h, floor_h = floor_h, ceil_h = ceil_h,
                      material = w.material or (rctx.materials and rctx.materials.wall),
                    }
                  end
                end
              end
            end
          end
        end
      end
    elseif type(S) == "table" and diag then
      local R = cell.room or (ctx and ctx.room)
      local rctx = story_room_context(LEVEL, ctx, R, room_ctx_cache)
      local floor_h = cell.floor_h or (R and R.floor_h) or (rctx and rctx.floor_h)
      local ceil_h = cell.ceil_h or (R and R.ceil_h) or (rctx and rctx.ceil_h)
      if rctx and floor_h and ceil_h then
        local eligible_height = (ceil_h - floor_h >= 143.5)
        local function find_card_wall(dir, line)
          for _,w in ipairs(effective_card) do
            if w.dir == dir and type(w.outside) == "number" and
               math.abs(w.outside - line) <= 0.5 and
               w.z1 <= floor_h + 0.5 and w.z2 >= ceil_h - 0.5 then
              return w
            end
          end
        end
        -- Two cardinal outer borders of the half (edge windows).
        for _,dir in ipairs(diagonal_outer_dirs(S) or {}) do
          local line = story_cell_wall_line(S, dir)
          local u1, u2 = story_cell_u_span(S, dir)
          local w = find_card_wall(dir, line)
          if not w then
            w = synth_card_wall(dir, line, math.min(u1, u2), math.max(u1, u2),
                                floor_h, ceil_h, R, rctx)
          end
          if eligible_height and C.edge_window_eligible(rctx, cell, dir) then
            local a, b = math.max(w.u1, u1), math.min(w.u2, u2)
            if b - a >= 112 then
              local ca, cb = a + 8, b - 8
              if cb - ca >= 64 and
                 not story_overlap_any(shell.openings, dir, line, ca, cb) and
                 not story_overlap_any(shell.doors, dir, line, ca, cb) and
                 not story_overlap_any(shell.stair_cuts, dir, line, ca, cb) then
                candidates[#candidates + 1] = {
                  dir = dir, line = line, u1 = ca, u2 = cb,
                  cell = cell, room = R, rctx = rctx, wall = w,
                  z = floor_h, floor_h = floor_h, ceil_h = ceil_h,
                  material = w.material or (rctx.materials and rctx.materials.wall),
                }
              end
            end
          end
        end
        -- Diagonal split side (45-degree diagonal window).
        local split_dir = diagonal_split_dir(S)
        if split_dir then
          local N = ctx and ctx:neighbor(S, split_dir, nil) or nil
          local Ncell = N and ctx:cell_of_seed(N) or nil
          local internal = Ncell and (Ncell == cell or Ncell.room == R)
          if not internal then
            local ax, ay, bx, by, len = diagonal_axis(S)
            if ax then
              local line = diagonal_line(S, split_dir)
              local dsource
              for _,dw in ipairs(diag_descs) do
                if dw.dir == split_dir and math.abs(dw.line - line) <= 0.5 then
                  dsource = dw
                  break
                end
              end
              local z1 = dsource and type(dsource.z1) == "number" and dsource.z1 or floor_h
              local z2 = dsource and type(dsource.z2) == "number" and dsource.z2 or ceil_h
              local wa, wb = 0, len
              if dsource then
                used_diag_desc[dsource] = true
                local t1 = diagonal_projection(ax, ay, bx, by, dsource.x1, dsource.y1)
                local t2 = diagonal_projection(ax, ay, bx, by, dsource.x2, dsource.y2)
                if t1 > t2 then t1, t2 = t2, t1 end
                wa, wb = math.max(0, t1), math.min(len, t2)
                if wb - wa < 1 then wa, wb = 0, len end
              end
              local dw = {
                diagonal = true, dir = split_dir, line = line,
                cell = cell, room = R, seed = S,
                ax = ax, ay = ay, bx = bx, by = by, length = len,
                angle = diagonal_angle(ax, ay, bx, by),
                u1 = wa, u2 = wb, z1 = z1, z2 = z2,
                material = dsource and dsource.material or
                  (rctx.materials and rctx.materials.wall) or "wall",
                plain = dsource and dsource.plain,
                key = dsource and dsource.key or
                  ("synthdiag:" .. split_dir .. ":" .. line .. ":" .. floor_h),
                source = dsource, synthetic = not dsource,
                cuts = {},
              }
              diag_plans[#diag_plans + 1] = dw
              if eligible_height and
                 z1 <= floor_h + 0.5 and z2 >= ceil_h - 0.5 and
                 C.edge_window_eligible(rctx, cell, split_dir) then
                local a, b = wa, wb
                if b - a >= 112 then
                  local ca, cb = a + 8, b - 8
                  if cb - ca >= 64 and
                     not story_overlap_any(shell.openings, split_dir, line, ca, cb) and
                     not story_overlap_any(shell.doors, split_dir, line, ca, cb) and
                     not story_overlap_any(shell.stair_cuts, split_dir, line, ca, cb) then
                    local px1, py1 = diagonal_point(ax, ay, bx, by, len, ca)
                    local px2, py2 = diagonal_point(ax, ay, bx, by, len, cb)
                    candidates[#candidates + 1] = {
                      diagonal = true, dir = split_dir, line = line,
                      u1 = ca, u2 = cb,
                      cell = cell, room = R, rctx = rctx, wall = dw,
                      diag_wall = dw, z = floor_h,
                      floor_h = floor_h, ceil_h = ceil_h,
                      material = dw.material,
                      x1 = px1, y1 = py1, x2 = px2, y2 = py2,
                      length = cb - ca, angle = dw.angle,
                    }
                  end
                end
              end
            end
          end
        end
      end
    end
  end
  -- Preserve any explicit diagonal wall descriptors not matched to a cell
  -- (e.g. boundary runs supplied directly by a synthetic fixture).
  for _,desc in ipairs(diag_descs) do
    if not used_diag_desc[desc] then
      local dx, dy = desc.x2 - desc.x1, desc.y2 - desc.y1
      local len = math.sqrt(dx * dx + dy * dy)
      if len > 0.001 then
        diag_plans[#diag_plans + 1] = {
          diagonal = true, dir = desc.dir, line = desc.line,
          room = desc.room, seed = desc.seed,
          ax = desc.x1, ay = desc.y1, bx = desc.x2, by = desc.y2,
          length = len, angle = diagonal_angle(desc.x1, desc.y1, desc.x2, desc.y2),
          u1 = desc.u1, u2 = desc.u2, z1 = desc.z1, z2 = desc.z2,
          material = desc.material, plain = desc.plain,
          key = desc.key or ("diagwall:" .. desc.dir .. ":" .. desc.line),
          source = desc, synthetic = false, cuts = {},
        }
      end
    end
  end
  table.sort(candidates, function(a, b)
    if a.line ~= b.line then return a.line < b.line end
    if a.dir ~= b.dir then return a.dir < b.dir end
    if a.u1 ~= b.u1 then return a.u1 < b.u1 end
    return tostring(a.room and a.room.id or "") < tostring(b.room and b.room.id or "")
  end)

  local cuts = {}
  local windows = {}
  for _,cand in ipairs(candidates) do
    local reqs = {
      kind = "window",
      where = cand.diagonal and "diagonal" or "edge",
      seed_w = 1,
      group = story_window_group(LEVEL, cand.rctx, cand.cell),
      height = math.max(128, cand.ceil_h - cand.floor_h),
    }
    if cand.diagonal then reqs.seed_h = 1 end
    local def = Fab_pick(LEVEL, reqs, "none_ok")
    if not def and reqs.group then
      reqs.group = nil
      def = Fab_pick(LEVEL, reqs, "none_ok")
    end
    if def then
      cand.def = def
      cand.deep = type(def.deep) == "number" and def.deep or 16
      cand.over = type(def.over) == "number" and def.over or 16
      windows[#windows + 1] = cand
      if cand.diagonal and cand.diag_wall then
        local dw = cand.diag_wall
        dw.cuts[#dw.cuts + 1] = { a = cand.u1, b = cand.u2, z = cand.floor_h }
      else
        cuts[cand.wall] = cuts[cand.wall] or {}
        table.insert(cuts[cand.wall], {a = cand.u1, b = cand.u2, z = cand.floor_h})
      end
    end
  end

  if next(cuts) or #diag_descs > 0 or synthetic_card_added then
    local out_walls = {}
    for _,w in ipairs(effective_card) do
      local list = cuts[w]
      if not list then
        out_walls[#out_walls + 1] = w
      else
        table.sort(list, function(a, b) return a.a < b.a end)
        local cursor = w.u1
        local pieces = 0
        local function add_piece(a, b, z1, z2)
          if b <= a + 0.01 or z2 <= z1 + 0.01 then return end
          pieces = pieces + 1
          local piece = {}
          for k, v in pairs(w) do piece[k] = v end
          piece.u1, piece.u2, piece.z1, piece.z2 = a, b, z1, z2
          piece.key = tostring(w.key or (w.dir .. ":" .. w.outside)) ..
            ":" .. z1 .. ":" .. z2 .. ":" .. pieces
          out_walls[#out_walls + 1] = piece
        end
        for _,cut in ipairs(list) do
          if cursor < cut.a - 0.01 then
            add_piece(cursor, cut.a, w.z1, w.z2)
          end
          local top = cut.z + 144
          if w.z2 > top + 0.5 then
            add_piece(cut.a, cut.b, math.max(w.z1, top), w.z2)
          end
          cursor = math.max(cursor, cut.b)
        end
        if cursor < w.u2 - 0.01 then
          add_piece(cursor, w.u2, w.z1, w.z2)
        end
      end
    end
    plan.cut_walls = out_walls
  end

  -- Cut diagonal wall runs around their windows; residual jambs and taller
  -- lintels keep the 45-degree boundary sealed.
  local diag_out = {}
  for _,dw in ipairs(diag_plans) do
    local function add_diag_piece(a, b, z1, z2)
      if b <= a + 0.01 or z2 <= z1 + 0.01 then return end
      local x1, y1 = diagonal_point(dw.ax, dw.ay, dw.bx, dw.by, dw.length, a)
      local x2, y2 = diagonal_point(dw.ax, dw.ay, dw.bx, dw.by, dw.length, b)
      diag_out[#diag_out + 1] = {
        diagonal = true, dir = dw.dir, line = dw.line, room = dw.room,
        seed = dw.seed, ax = dw.ax, ay = dw.ay, bx = dw.bx, by = dw.by,
        axis_length = dw.length, angle = dw.angle,
        u1 = a, u2 = b, length = b - a,
        x1 = x1, y1 = y1, x2 = x2, y2 = y2,
        z1 = z1, z2 = z2, material = dw.material, plain = dw.plain,
        key = tostring(dw.key) .. ":" .. z1 .. ":" .. z2 .. ":" .. #diag_out,
      }
    end
    local list = dw.cuts
    if #list == 0 then
      add_diag_piece(dw.u1, dw.u2, dw.z1, dw.z2)
    else
      table.sort(list, function(a, b) return a.a < b.a end)
      local cursor = dw.u1
      for _,cut in ipairs(list) do
        if cursor < cut.a - 0.01 then
          add_diag_piece(cursor, cut.a, dw.z1, dw.z2)
        end
        local top = cut.z + 144
        if dw.z2 > top + 0.5 then
          add_diag_piece(cut.a, cut.b, math.max(dw.z1, top), dw.z2)
        end
        cursor = math.max(cursor, cut.b)
      end
      if cursor < dw.u2 - 0.01 then
        add_diag_piece(cursor, dw.u2, dw.z1, dw.z2)
      end
    end
  end
  plan.diagonal_walls = diag_out
  plan.windows = windows

  -- Door frames: only 192-wide story door links get the shared arch prefab.
  local doors = {}
  local seen_doors = {}
  local function add_door(d, bucket_dir, bucket_line)
    if type(d) ~= "table" then return end
    local dir = d.dir or bucket_dir
    local line = d.line or bucket_line
    local center, width = d.center, d.width
    if type(dir) ~= "number" or type(line) ~= "number" or
       type(center) ~= "number" or type(width) ~= "number" then
      return
    end
    if math.abs(width - 192) > 0.5 then return end
    local key = table.concat({
      tostring(dir), tostring(line), tostring(center),
      tostring(d.from and d.from.id or ""),
      tostring(d.to and d.to.id or ""),
    }, ":")
    if seen_doors[key] then return end
    seen_doors[key] = true
    local secret = d.is_secret == true or d.secret == true
    doors[#doors + 1] = {
      dir = dir, line = line, center = center, width = width,
      floor_h = d.floor_h, from = d.from, to = d.to,
      is_secret = secret, secret = secret,
      is_locked = d.is_locked, locked = d.locked, lock = d.lock,
      enabled = d.enabled, key = d.key, door_key = d.door_key,
    }
  end
  if type(shell.doors) == "table" and #shell.doors > 0 then
    for _,door in ipairs(shell.doors) do add_door(door) end
  else
    local scanned = {}
    local function scan_room(R)
      if type(R) ~= "table" or scanned[R] then return end
      scanned[R] = true
      local edges = R.story_edges
      if type(edges) == "table" and type(edges.floor) == "table" then
        for bdir, byline in pairs(edges.floor) do
          if type(byline) == "table" then
            for line, bucket in pairs(byline) do
              if type(bucket) == "table" and type(bucket.doors) == "table" then
                for _,door in ipairs(bucket.doors) do add_door(door, bdir, line) end
              end
            end
          end
        end
      end
    end
    scan_room(ctx and ctx.room)
    for _,w in ipairs(walls) do scan_room(w.room) end
    for _,cell in ipairs(cells) do scan_room(cell.room) end
  end

  local function fits_144(d)
    return d and (tonumber(d.bound_z2) or tonumber(d.height) or 144) <= 144.5
  end
  -- Story passages are fixed 192-wide x 144-clear. Reject 128-wide/128-high
  -- low or rotating doorway prefabs that Fab_pick would otherwise stretch.
  local function fits_story_door(d)
    if not d or d.area_portal then return false end
    if math.floor(tonumber(d.seed_w) or 1) ~= 2 then return false end
    local h = tonumber(d.bound_z2) or tonumber(d.height) or 144
    return h >= 143.5 and h <= 144.5
  end
  local function is_secret_prefab(name, d)
    if type(d) == "table" and (d.secret == true or d.secret_door == true) then
      return true
    end
    if type(name) == "string" and name:find("Door_Secret", 1, true) then
      return true
    end
    if type(d) == "table" and type(d.name) == "string" and
       d.name:find("Door_Secret", 1, true) then
      return true
    end
    return false
  end
  local function fallback_door_def(require_secret)
    if type(PREFABS) ~= "table" then return nil end
    local names = {}
    for name, d in pairs(PREFABS) do
      if type(d) == "table" and d.kind == "door" and d.where == "edge" and
         fits_story_door(d) and (d.use_prob or d.prob or 0) > 0 then
        local secret = is_secret_prefab(name, d)
        if (require_secret and secret) or (not require_secret and not secret) then
          names[#names + 1] = name
        end
      end
    end
    table.sort(names, function(a, b)
      if a == "TAK4_Door_1" then return b ~= "TAK4_Door_1" end
      if b == "TAK4_Door_1" then return false end
      return a < b
    end)
    if names[1] then return PREFABS[names[1]] end
  end
  local function pick_door_def(R, door, floor_h, ceil_h)
    local reqs = {
      kind = "door", where = "edge", seed_w = 2,
      height = math.max(128, ceil_h - floor_h),
      env = (type(R) == "table" and type(R.get_env) == "function")
        and R:get_env() or "building",
    }
    if R and R.theme and R.theme.theme_override then
      reqs.theme_override = R.theme.theme_override
    end
    local secret = door.is_secret == true or door.secret == true
    local def
    if secret then
      reqs.secret = true
      def = Fab_pick(LEVEL, reqs, "none_ok")
      if not fits_story_door(def) or not is_secret_prefab(def and def.name, def) then
        def = nil
      end
      if not def then def = fallback_door_def(true) end
      if not def then
        reqs.secret = nil
        def = Fab_pick(LEVEL, reqs, "none_ok")
        if not fits_story_door(def) or is_secret_prefab(def and def.name, def) then
          def = fallback_door_def(false)
        end
      end
    else
      def = Fab_pick(LEVEL, reqs, "none_ok")
      if not fits_story_door(def) or is_secret_prefab(def and def.name, def) then
        def = fallback_door_def(false)
      end
    end
    return def
  end

  -- Story doors: real kind="door" prefabs (frame + func_door leaf) through the
  -- same shared fabrication path as base doorways. Fall back to the shared
  -- non-blocking arch frame only when no door prefab is available.
  local door_plans, frames = {}, {}
  for _,door in ipairs(doors) do
    local R = (type(door.from) == "table" and door.from.is_story_room and door.from)
      or (type(door.to) == "table" and door.to.is_story_room and door.to)
      or (ctx and ctx.room)
    local rctx = story_room_context(LEVEL, ctx, R, room_ctx_cache)
    local floor_h = door.floor_h or (R and R.floor_h) or (rctx and rctx.floor_h)
    local ceil_h = (R and R.ceil_h) or (rctx and rctx.ceil_h)
    if rctx and floor_h and ceil_h and ceil_h - floor_h >= 143.5 then
      local def = pick_door_def(R, door, floor_h, ceil_h)
      if def then
        local secret = door.is_secret == true or door.secret == true
        door_plans[#door_plans + 1] = {
          door = door, dir = door.dir, line = door.line,
          center = door.center, width = door.width, z = floor_h,
          floor_h = floor_h, ceil_h = ceil_h,
          room = R, rctx = rctx,
          material = (rctx and rctx.materials and rctx.materials.wall) or "wall",
          deep = type(def.deep) == "number" and def.deep or 16,
          over = type(def.over) == "number" and def.over or 16,
          def = def, is_secret = secret, secret = secret,
        }
      else
        local reqs = {
          kind = "arch", where = "edge", seed_w = 2,
          height = math.max(128, ceil_h - floor_h),
          env = (type(R) == "table" and type(R.get_env) == "function")
            and R:get_env() or "building",
        }
        if R and R.theme and R.theme.theme_override then
          reqs.theme_override = R.theme.theme_override
        end
        def = Fab_pick(LEVEL, reqs, "none_ok")
        if not fits_144(def) then
          def = nil
          for _,name in ipairs({"TAK4_Arch_1", "TAK4_Arch_Postarch",
                                 "TAK4_Arch_Widearch", "TAK4_Arch_Steppedarch"}) do
            local d = PREFABS and PREFABS[name]
            if fits_144(d) and (d.use_prob or d.prob or 0) > 0 then
              def = d
              break
            end
          end
        end
        if def then
          frames[#frames + 1] = {
            door = door, dir = door.dir, line = door.line,
            center = door.center, width = door.width, z = floor_h,
            ceil_h = ceil_h, room = R, rctx = rctx,
            material = (rctx and rctx.materials and rctx.materials.wall) or "wall",
            deep = type(def.deep) == "number" and def.deep or 16,
            over = type(def.over) == "number" and def.over or 16,
            def = def,
          }
        end
      end
    end
  end
  local function sort_openings(a, b)
    if a.dir ~= b.dir then return a.dir < b.dir end
    if a.line ~= b.line then return a.line < b.line end
    return a.center < b.center
  end
  table.sort(door_plans, sort_openings)
  table.sort(frames, sort_openings)
  plan.doors = door_plans
  plan.frames = frames
  shell._story_plan = plan
  return plan
end

-- 45-degree box transform for a diagonal wall strip. Local +X follows the
-- diagonal run endpoints (x1,y1)->(x2,y2), local +Y points into the story
-- half (prefab front convention), and local Y spans [-over, +deep] around
-- the wall centerline. Works with arbitrary rotation in Trans.apply_xy.
local function diagonal_strip_transform(x1, y1, x2, y2, z, angle, length,
                                         deep, over, extra)
  local dx, dy = x2 - x1, y2 - y1
  local seg = math.sqrt(dx * dx + dy * dy)
  if seg < 0.001 then return nil end
  if type(length) ~= "number" or length <= 0 then length = seg end
  if type(angle) ~= "number" then angle = diagonal_angle(x1, y1, x2, y2) end
  local rad = angle * math.pi / 180
  -- local +Y direction after rotation = (-sin, cos)
  local nx, ny = -math.sin(rad), math.cos(rad)
  local add_x = x1 - nx * over
  local add_y = y1 - ny * over
  local T = {
    add_x = add_x, add_y = add_y, add_z = z,
    rotate = angle,
    fitted_x = length, fitted_y = deep + over,
    diagonal = true,
  }
  if type(extra) == "table" then
    for k, v in pairs(extra) do T[k] = v end
  end
  -- Bounding box of the rotated strip corners (metadata for placement).
  local cx, cy = math.cos(rad), math.sin(rad)
  local minx, miny, maxx, maxy
  local function corner(lx, ly)
    return add_x + lx * cx - ly * cy, add_y + lx * cy + ly * cx
  end
  local corners = {
    { corner(0, 0) }, { corner(length, 0) },
    { corner(length, deep + over) }, { corner(0, deep + over) },
  }
  for _, p in ipairs(corners) do
    local px, py = p[1], p[2]
    if not minx or px < minx then minx = px end
    if not maxx or px > maxx then maxx = px end
    if not miny or py < miny then miny = py end
    if not maxy or py > maxy then maxy = py end
  end
  T.bbox = { x1 = minx, y1 = miny, x2 = maxx, y2 = maxy }
  T.x1, T.y1, T.x2, T.y2 = x1, y1, x2, y2
  return T
end

function C.diagonal_window_transform(win)
  local x1, y1, x2, y2, z = win.x1, win.y1, win.x2, win.y2, win.z
  if type(x1) ~= "number" or type(y1) ~= "number" or
     type(x2) ~= "number" or type(y2) ~= "number" or
     type(z) ~= "number" then
    return nil
  end
  local deep = tonumber(win.deep) or 16
  local over = tonumber(win.over) or 16
  if deep <= 0 then deep = 16 end
  if over <= 0 then over = 16 end
  return diagonal_strip_transform(x1, y1, x2, y2, z, win.angle,
                                  win.length, deep, over, {
    dir = win.dir, line = win.line,
    diagonal_dir = win.dir,
    diagonal_run = true,
  })
end

function C.window_transform(win)
  if win and win.diagonal then
    return C.diagonal_window_transform(win)
  end
  if type(Trans) ~= "table" or type(Trans.box_transform) ~= "function" then
    return nil
  end
  local dir, line, a, b, z = win.dir, win.line, win.u1, win.u2, win.z
  if type(dir) ~= "number" or type(line) ~= "number" or
     type(a) ~= "number" or type(b) ~= "number" or type(z) ~= "number" then
    return nil
  end
  local deep = win.deep or 16
  local over = win.over or 16
  if deep <= 0 then deep = 16 end
  if over <= 0 then over = 16 end
  local x1, y1, x2, y2
  if dir == 2 then
    x1, x2 = a, b ; y1, y2 = line - over, line + deep
  elseif dir == 8 then
    x1, x2 = a, b ; y1, y2 = line - deep, line + over
  elseif dir == 4 then
    y1, y2 = a, b ; x1, x2 = line - over, line + deep
  elseif dir == 6 then
    y1, y2 = a, b ; x1, x2 = line - deep, line + over
  else
    return nil
  end
  return Trans.box_transform(x1, y1, x2, y2, z, dir)
end

function C.frame_transform(fr)
  if type(Trans) ~= "table" or type(Trans.box_transform) ~= "function" then
    return nil
  end
  local dir, line, center, z = fr.dir, fr.line, fr.center, fr.z
  if type(dir) ~= "number" or type(line) ~= "number" or
     type(center) ~= "number" or type(z) ~= "number" then
    return nil
  end
  local deep = fr.deep or 16
  local over = fr.over or 16
  if deep <= 0 then deep = 16 end
  if over <= 0 then over = 16 end
  local a, b = center - 128, center + 128
  local x1, y1, x2, y2
  if dir == 2 then
    x1, x2 = a, b ; y1, y2 = line - over, line + deep
  elseif dir == 8 then
    x1, x2 = a, b ; y1, y2 = line - deep, line + over
  elseif dir == 4 then
    y1, y2 = a, b ; x1, x2 = line - over, line + deep
  elseif dir == 6 then
    y1, y2 = a, b ; x1, x2 = line - deep, line + over
  else
    return nil
  end
  return Trans.box_transform(x1, y1, x2, y2, z, dir)
end

-- Story door prefabs follow the base edge-door flow: same 256x32 frame
-- footprint around the 192-wide link, oriented with the prefab front facing
-- the link's `from` room (edge doors use the 10-dir rotation).
function C.door_transform(dr)
  if type(Trans) ~= "table" or type(Trans.box_transform) ~= "function" then
    return nil
  end
  local dir, line, center, z = dr.dir, dr.line, dr.center, dr.z
  if type(dir) ~= "number" or type(line) ~= "number" or
     type(center) ~= "number" or type(z) ~= "number" then
    return nil
  end
  local deep = dr.deep or 16
  local over = dr.over or 16
  if deep <= 0 then deep = 16 end
  if over <= 0 then over = 16 end
  local a, b = center - 128, center + 128
  local x1, y1, x2, y2
  if dir == 2 then
    x1, x2 = a, b ; y1, y2 = line - over, line + deep
  elseif dir == 8 then
    x1, x2 = a, b ; y1, y2 = line - deep, line + over
  elseif dir == 4 then
    y1, y2 = a, b ; x1, x2 = line - over, line + deep
  elseif dir == 6 then
    y1, y2 = a, b ; x1, x2 = line - deep, line + over
  else
    return nil
  end
  local orient = (dir >= 1 and dir <= 9) and (10 - dir) or dir
  return Trans.box_transform(x1, y1, x2, y2, z, orient)
end

local function story_door_stats(LEVEL)
  if type(LEVEL) ~= "table" then
    return { doors = 0, secret = 0, arch_frames = 0 }
  end
  local stats = LEVEL._tak4_story_doors
  if type(stats) ~= "table" then
    stats = { doors = 0, secret = 0, arch_frames = 0 }
    LEVEL._tak4_story_doors = stats
  end
  return stats
end

function C.door_stats(LEVEL)
  if type(LEVEL) ~= "table" or type(LEVEL._tak4_story_doors) ~= "table" then
    return { doors = 0, secret = 0, arch_frames = 0 }
  end
  local s = LEVEL._tak4_story_doors
  return { doors = s.doors or 0, secret = s.secret or 0,
           arch_frames = s.arch_frames or 0 }
end

-- Concise stable summary line for the story renderer door pass.
function C.summarize_doors(LEVEL)
  local stats = C.door_stats(LEVEL)
  if type(gui) == "table" and type(gui.printf) == "function" then
    gui.printf("4TAK story doors: doors=%d secret=%d arch_frames=%d\n",
      stats.doors, stats.secret, stats.arch_frames)
  end
  return stats.doors, stats.secret, stats.arch_frames
end

-- Emit story window/overlook prefabs, door prefabs (func_door leaf + frame)
-- and arch fallbacks through the shared Fabricate/material/skinning pipeline.
-- Returns the cached shell plan.
function C.render_openings(LEVEL, ctx, shell, plan)
  if type(shell) ~= "table" then return nil end
  plan = plan or C.plan_shell(LEVEL, ctx, shell)
  if plan.emitted or type(Fabricate) ~= "function" then return plan end
  plan.emitted = true
  local prefix = story_wall_prefix(LEVEL)
  local stats = story_door_stats(LEVEL)
  for _,win in ipairs(plan.windows or {}) do
    local T = win.def and C.window_transform(win)
    if T then
      local skin = story_prefab_skin(win.rctx, win.material, prefix)
      Fabricate(LEVEL, win.room, win.def, T, { skin })
    end
  end
  for _,dr in ipairs(plan.doors or {}) do
    local T = dr.def and C.door_transform(dr)
    if T then
      -- Extend the frame/header to the story ceiling like base doorways.
      T.tak4_ceil = true
      T.tak4_lintel = dr.ceil_h or ((dr.z or 0) + 144)
      local skin = story_prefab_skin(dr.rctx, dr.material, prefix)
      Fabricate(LEVEL, dr.room, dr.def, T, { skin })
      stats.doors = stats.doors + 1
      if dr.is_secret then stats.secret = stats.secret + 1 end
    end
  end
  for _,fr in ipairs(plan.frames or {}) do
    local T = fr.def and C.frame_transform(fr)
    if T then
      local skin = story_prefab_skin(fr.rctx, fr.material, prefix)
      Fabricate(LEVEL, fr.room, fr.def, T, { skin })
      stats.arch_frames = stats.arch_frames + 1
    end
  end
  return plan
end

-- Rotated slab transform for a diagonal wall run piece (jambs/lintels and
-- un-windowed diagonal boundaries). Centered on the chord with 16 backing.
function C.diagonal_wall_transform(piece, thickness)
  if type(piece) ~= "table" or piece.diagonal ~= true then return nil end
  local x1, y1, x2, y2, z = piece.x1, piece.y1, piece.x2, piece.y2, piece.z1
  if type(x1) ~= "number" or type(y1) ~= "number" or
     type(x2) ~= "number" or type(y2) ~= "number" or
     type(z) ~= "number" or type(piece.z2) ~= "number" then
    return nil
  end
  thickness = tonumber(thickness) or tonumber(piece.thickness) or 16
  if thickness <= 0 then thickness = 16 end
  local over = thickness / 2
  local T = diagonal_strip_transform(x1, y1, x2, y2, z, piece.angle,
                                     piece.length, thickness - over, over, {
    diagonal_wall = true, dir = piece.dir, line = piece.line,
  })
  if not T then return nil end
  T.fitted_z = piece.z2 - piece.z1
  T.z1, T.z2 = piece.z1, piece.z2
  return T
end

-- Emit diagonal wall pieces through the shared TAK4_GEOMETRY.slab/material
-- path (rotated boxes) once per plan.
function C.render_diagonal_walls(LEVEL, ctx, plan)
  if type(plan) ~= "table" or plan._diagonal_walls_emitted then return plan end
  plan._diagonal_walls_emitted = true
  local list = plan.diagonal_walls
  if type(list) ~= "table" or #list == 0 then return plan end
  if type(TAK4_GEOMETRY) ~= "table" or type(TAK4_GEOMETRY.slab) ~= "function" then
    return plan
  end
  local prefix = story_wall_prefix(LEVEL)
  for _,piece in ipairs(list) do
    local T = C.diagonal_wall_transform(piece)
    if T then
      local mat = piece.material or
        (ctx and ctx.materials and ctx.materials.wall) or "wall"
      TAK4_GEOMETRY.slab(LEVEL, T, mat, prefix .. "wall1", prefix .. "wall1")
    end
  end
  return plan
end

-- ------------------------------------------------------------------------
-- Shared story clearance / footprint helpers (surface render + gameplay)
-- ------------------------------------------------------------------------

local SURFACE_EDGE_CLEAR = 28
local SURFACE_MOUTH_PAD  = 16
local SURFACE_DOOR_DEPTH = 48
local SURFACE_STAIR_DEPTH = 72
local SURFACE_BRIDGE_DEPTH = 64
local SURFACE_PROP_PAD   = 8
local SURFACE_CENTER_KEEP = 8
local SURFACE_TRIM_WIDTH = 12
local SURFACE_TRIM_DEPTH_SHIFT = 8

local function su_cell_seed(cell)
  return type(cell) == "table" and cell.seed or nil
end

local function su_room_cells(R)
  local cells = {}
  if type(R) ~= "table" or type(R.cells) ~= "table" then return cells end
  for _, cell in ipairs(R.cells) do
    if type(cell) == "table" and type(cell.seed) == "table" then
      cells[#cells + 1] = cell
    end
  end
  return cells
end

C.room_cells = function(R) return su_room_cells(R) end

local function su_room_bounds(R)
  local x1, y1, x2, y2
  for _, cell in ipairs(su_room_cells(R)) do
    local S = su_cell_seed(cell)
    if S then
      if not x1 or S.x1 < x1 then x1 = S.x1 end
      if not y1 or S.y1 < y1 then y1 = S.y1 end
      if not x2 or S.x2 > x2 then x2 = S.x2 end
      if not y2 or S.y2 > y2 then y2 = S.y2 end
    end
  end
  return x1, y1, x2, y2
end

C.room_bounds = function(R) return su_room_bounds(R) end

local function su_rect_intersects(a, b)
  if type(a) ~= "table" or type(b) ~= "table" then return false end
  if not (a.x1 and a.y1 and a.x2 and a.y2 and b.x1 and b.y1 and b.x2 and b.y2) then
    return false
  end
  return a.x1 < b.x2 and a.x2 > b.x1 and a.y1 < b.y2 and a.y2 > b.y1
end

local function su_rect_overlaps_any(rect, list, pad)
  pad = pad or 0
  if type(list) ~= "table" then return false end
  for _, other in ipairs(list) do
    if su_rect_intersects(rect, {
      x1 = other.x1 - pad, y1 = other.y1 - pad,
      x2 = other.x2 + pad, y2 = other.y2 + pad,
    }) then
      return true
    end
  end
  return false
end

C.rect_intersects = function(a, b) return su_rect_intersects(a, b) end
C.rect_overlaps_any = function(rect, list, pad) return su_rect_overlaps_any(rect, list, pad) end

local function su_bounds_overlap_room(R, x1, y1, x2, y2)
  for _, cell in ipairs(su_room_cells(R)) do
    local S = su_cell_seed(cell)
    if S and x1 < S.x2 and x2 > S.x1 and y1 < S.y2 and y2 > S.y1 then
      return true
    end
  end
  return false
end

local function su_add_guard(list, kind, x1, y1, x2, y2, R)
  if x2 <= x1 or y2 <= y1 then return end
  if R and not su_bounds_overlap_room(R, x1, y1, x2, y2) then return end
  list[#list + 1] = { x1 = x1, y1 = y1, x2 = x2, y2 = y2, kind = kind }
end

local function su_wall_side_guards(R, list, kind, dir, line, u1, u2, depth)
  if type(dir) ~= "number" or type(line) ~= "number" or depth <= 0 then return end
  if type(u1) ~= "number" or type(u2) ~= "number" then return end
  local a, b = math.min(u1, u2), math.max(u1, u2)
  if b <= a then return end
  if dir == 2 or dir == 8 then
    su_add_guard(list, kind, a - SURFACE_MOUTH_PAD, line - depth,
      b + SURFACE_MOUTH_PAD, line, R)
    su_add_guard(list, kind, a - SURFACE_MOUTH_PAD, line,
      b + SURFACE_MOUTH_PAD, line + depth, R)
  else
    su_add_guard(list, kind, line - depth, a - SURFACE_MOUTH_PAD,
      line, b + SURFACE_MOUTH_PAD, R)
    su_add_guard(list, kind, line, a - SURFACE_MOUTH_PAD,
      line + depth, b + SURFACE_MOUTH_PAD, R)
  end
end

local function su_link_mouth_guards(LEVEL, R, list)
  if not TAK4_ROOMS or type(TAK4_ROOMS.room_links) ~= "function" then return end
  local x1, y1, x2, y2 = su_room_bounds(R)
  if not x1 then return end
  for _, L in ipairs(TAK4_ROOMS.room_links(LEVEL, R)) do
    local kind = L and L.kind
    if kind == "door" and type(L.dir) == "number" and
       type(L.line) == "number" and type(L.center) == "number" then
      local half = (tonumber(L.width) or 192) / 2
      su_wall_side_guards(R, list, "door", L.dir, L.line,
        L.center - half, L.center + half, SURFACE_DOOR_DEPTH)
    elseif kind == "stair" and type(L.dir) == "number" and
           type(L.center) == "number" then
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
        su_wall_side_guards(R, list, "stair", L.dir, line,
          center - half, center + half, SURFACE_STAIR_DEPTH)
      end
    elseif kind == "bridge" then
      local ex, ey
      if L.from == R then ex, ey = L.ax, L.ay
      elseif L.to == R then ex, ey = L.bx, L.by end
      if type(ex) == "number" and type(ey) == "number" then
        local half = (tonumber(L.width) or 192) / 2 + 16
        local depth = SURFACE_BRIDGE_DEPTH
        local axis = L.axis
        if axis == "x" then
          su_add_guard(list, "bridge", ex - depth, ey - half,
            ex + depth, ey + half, R)
        elseif axis == "y" then
          su_add_guard(list, "bridge", ex - half, ey - depth,
            ex + half, ey + depth, R)
        else
          su_add_guard(list, "bridge", ex - half, ey - half,
            ex + half, ey + half, R)
        end
      end
    end
  end
end

-- Core story placements guards (mouths, solids, moving/reserved spans).
-- Floor dressing/surface content footprints are appended by callers.
function C.room_guards(LEVEL, R)
  local out = {}
  if type(R) ~= "table" then return out end
  local shell = R.story_shell
  if type(shell) == "table" then
    for _, op in ipairs(shell.openings or {}) do
      if type(op) == "table" and op.dir and op.line then
        su_wall_side_guards(R, out, "opening", op.dir, op.line,
          op.u1, op.u2, SURFACE_DOOR_DEPTH)
      end
    end
    for _, op in ipairs(shell.doors or {}) do
      if type(op) == "table" and op.dir and op.line and op.center then
        local half = (tonumber(op.width) or 192) / 2
        su_wall_side_guards(R, out, "door", op.dir, op.line,
          op.center - half, op.center + half, SURFACE_DOOR_DEPTH)
      end
    end
    for _, cut in ipairs(shell.stair_cuts or {}) do
      if type(cut) == "table" and cut.dir and cut.line then
        su_wall_side_guards(R, out, "stair", cut.dir, cut.line,
          cut.u1, cut.u2, SURFACE_STAIR_DEPTH)
      end
    end
  end

  local edges = R.story_edges and R.story_edges.floor
  if type(edges) == "table" then
    for dir, byline in pairs(edges) do
      if type(byline) == "table" and (dir == 2 or dir == 4 or dir == 6 or dir == 8) then
        for line, bucket in pairs(byline) do
          if type(bucket) == "table" and not bucket.diagonal then
            for _, op in ipairs(bucket.openings or {}) do
              if type(op) == "table" then
                su_wall_side_guards(R, out, "opening", dir, line,
                  op.u1, op.u2, SURFACE_DOOR_DEPTH)
              end
            end
            for _, door in ipairs(bucket.doors or {}) do
              if type(door) == "table" and door.center then
                local half = (tonumber(door.width) or 192) / 2
                su_wall_side_guards(R, out, "door", dir, line,
                  door.center - half, door.center + half, SURFACE_DOOR_DEPTH)
              end
            end
          end
        end
      end
    end
  end

  su_link_mouth_guards(LEVEL, R, out)

  for _, ent in ipairs(R.solid_ents or {}) do
    if type(ent) == "table" and ent.x and ent.y then
      local r = (tonumber(ent.r) or 32) + 8
      su_add_guard(out, "solid", ent.x - r, ent.y - r,
        ent.x + r, ent.y + r, R)
    end
  end

  local floor_h, ceil_h = R.floor_h, R.ceil_h
  if type(floor_h) == "number" and type(ceil_h) == "number" then
    for _, mov in ipairs(LEVEL and LEVEL.tak4_motion or {}) do
      if type(mov) == "table" and mov.x1 and mov.y1 and mov.x2 and mov.y2 then
        local z1 = tonumber(mov.z1) or floor_h
        local z2 = tonumber(mov.z2) or z1
        if z1 < ceil_h and z2 > floor_h + 4 then
          su_add_guard(out, "motion", mov.x1 - 16, mov.y1 - 16,
            mov.x2 + 16, mov.y2 + 16, R)
        end
      end
    end
  end

  for _, cell in ipairs(su_room_cells(R)) do
    local S = su_cell_seed(cell)
    if S and type(floor_h) == "number" and type(ceil_h) == "number" then
      for _, sp in ipairs(S.z_spans or {}) do
        local kind = sp.kind
        if kind == "machinery" or kind == "crossing" or kind == "stair" or
           kind == "bridge" then
          if (sp.z1 or 0) < ceil_h - 16 and (sp.z2 or 0) > floor_h + 8 and
             sp.owner ~= R then
            su_add_guard(out, "span", S.x1, S.y1, S.x2, S.y2, nil)
          end
        end
      end
    end
  end
  return out
end

-- Small keep-out boxes around story cell centers. check_storeys probes each
-- cell center for headroom, and navigation anchors route through them.
function C.center_guards(R, radius)
  local out = {}
  local r = radius or SURFACE_CENTER_KEEP
  for _, cell in ipairs(su_room_cells(R)) do
    local S = su_cell_seed(cell)
    local mx = (type(S.mid_x) == "number" and S.mid_x) or (S.x1 + S.x2) / 2
    local my = (type(S.mid_y) == "number" and S.mid_y) or (S.y1 + S.y2) / 2
    out[#out + 1] = { x1 = mx - r, y1 = my - r, x2 = mx + r, y2 = my + r,
                      kind = "center" }
  end
  return out
end

-- Actual physical prefab footprint/height. Uses the authored .map bbox when
-- available (through the shared prefab loader) and falls back to the logical
-- point size/height declarations in standalone tests.
function C.prefab_metrics(LEVEL, def)
  if type(def) ~= "table" then return nil end
  if def._tak4_metrics then return def._tak4_metrics end
  local raw = def._tak4_bbox
  if type(raw) ~= "table" and type(Fab_load_map) == "function" and
     type(def.file) == "string" then
    local ok, fab = pcall(function()
      if def.file:match("%.map$") then return Fab_load_map(def) end
      if type(Fab_load_wad) == "function" then return Fab_load_wad(def) end
      return nil
    end)
    if ok and type(fab) == "table" and type(fab.bbox) == "table" then
      raw = fab.bbox
    end
  end
  local b
  if type(raw) == "table" then
    b = {
      x1 = tonumber(raw.x1) or 0, y1 = tonumber(raw.y1) or 0,
      x2 = tonumber(raw.x2) or 0, y2 = tonumber(raw.y2) or 0,
      z1 = tonumber(raw.z1) or 0, z2 = tonumber(raw.z2) or 0,
    }
  else
    local size = tonumber(def.size) or 0
    b = {
      x1 = 0, y1 = 0, x2 = size, y2 = size,
      z1 = 0, z2 = tonumber(def.height) or size,
    }
  end
  local m = {
    bbox = b,
    x1 = b.x1, y1 = b.y1, x2 = b.x2, y2 = b.y2,
    z1 = b.z1, z2 = b.z2,
    dx = b.x2 - b.x1, dy = b.y2 - b.y1,
    height = math.max(b.z2, 0) - math.min(b.z1, 0),
    size = tonumber(def.size) or 0,
  }
  def._tak4_metrics = m
  return m
end

local function su_cell_side_boundary(R, ctx, cell, dir)
  local S = su_cell_seed(cell)
  if type(S) ~= "table" then return true end
  local N
  if ctx and type(ctx.neighbor) == "function" then
    N = ctx:neighbor(S, dir, nil)
  end
  if not N then return true end
  local Ncell = ctx and type(ctx.cell_of_seed) == "function"
    and ctx:cell_of_seed(N) or nil
  if Ncell then return Ncell.room ~= R end
  return true
end

local function su_cell_inner_rect(R, ctx, cell, inset)
  local S = su_cell_seed(cell)
  if type(S) ~= "table" then return nil end
  local x1, y1, x2, y2 = S.x1, S.y1, S.x2, S.y2
  if su_cell_side_boundary(R, ctx, cell, 4) then x1 = x1 + inset end
  if su_cell_side_boundary(R, ctx, cell, 6) then x2 = x2 - inset end
  if su_cell_side_boundary(R, ctx, cell, 2) then y1 = y1 + inset end
  if su_cell_side_boundary(R, ctx, cell, 8) then y2 = y2 - inset end
  if x2 - x1 < 16 or y2 - y1 < 16 then return nil end
  return { x1 = x1, y1 = y1, x2 = x2, y2 = y2, cell = cell }
end

local function su_room_inner_rect(LEVEL, R, ctx, inset)
  local cells = su_room_cells(R)
  if #cells == 0 then return nil end
  local bx1, by1, bx2, by2 = su_room_bounds(R)
  if not bx1 then return nil end
  -- Story rooms are rectangular cell grids; verify coverage before using the
  -- merged room rectangle so irregular synthetic footprints can fall back.
  local seen, count = {}, 0
  local ok = true
  for _, cell in ipairs(cells) do
    local S = su_cell_seed(cell)
    local sx = cell.sx or (S and S.sx)
    local sy = cell.sy or (S and S.sy)
    if not sx or not sy then ok = false break end
    local key = sx .. ":" .. sy
    if seen[key] then ok = false break end
    seen[key] = true
    count = count + 1
  end
  if ok then
    local sw = math.floor((bx2 - bx1) / 128 + 0.5)
    local sh = math.floor((by2 - by1) / 128 + 0.5)
    if sw < 1 or sh < 1 or sw * sh ~= count then ok = false end
  end
  if ok then
    return {
      x1 = bx1 + inset, y1 = by1 + inset,
      x2 = bx2 - inset, y2 = by2 - inset,
    }
  end
  return nil
end

local function su_split_rect_by_guard(rect, g, out)
  if not su_rect_intersects(rect, g) then
    out[#out + 1] = rect
    return
  end
  local x1, y1, x2, y2 = rect.x1, rect.y1, rect.x2, rect.y2
  local cell = rect.cell
  if g.x1 > x1 then
    out[#out + 1] = { x1 = x1, y1 = y1, x2 = math.min(x2, g.x1), y2 = y2,
                      cell = cell }
  end
  if g.x2 < x2 then
    out[#out + 1] = { x1 = math.max(x1, g.x2), y1 = y1, x2 = x2, y2 = y2,
                      cell = cell }
  end
  local ix1, ix2 = math.max(x1, g.x1), math.min(x2, g.x2)
  if ix2 > ix1 then
    if g.y1 > y1 then
      out[#out + 1] = { x1 = ix1, y1 = y1, x2 = ix2,
                        y2 = math.min(y2, g.y1), cell = cell }
    end
    if g.y2 < y2 then
      out[#out + 1] = { x1 = ix1, y1 = math.max(y1, g.y2), x2 = ix2,
                        y2 = y2, cell = cell }
    end
  end
end

local function su_split_rects(rects, guards, pad)
  pad = pad or 0
  for _, g in ipairs(guards or {}) do
    local pg = pad ~= 0 and {
      x1 = g.x1 - pad, y1 = g.y1 - pad,
      x2 = g.x2 + pad, y2 = g.y2 + pad,
    } or g
    local next_rects = {}
    for _, r in ipairs(rects) do
      su_split_rect_by_guard(r, pg, next_rects)
    end
    rects = next_rects
    if #rects == 0 then break end
  end
  local min_size = 16
  local cleaned = {}
  for _, r in ipairs(rects) do
    if r.x2 - r.x1 >= min_size and r.y2 - r.y1 >= min_size then
      cleaned[#cleaned + 1] = r
    end
  end
  return cleaned
end

function C.free_rects(LEVEL, R, guards, opts)
  opts = opts or {}
  local inset = opts.inset or SURFACE_EDGE_CLEAR
  local ctx = opts.ctx or C.for_room(LEVEL, R)
  local rects = {}
  local whole = su_room_inner_rect(LEVEL, R, ctx, inset)
  if whole then
    rects[1] = whole
  else
    for _, cell in ipairs(su_room_cells(R)) do
      local r = su_cell_inner_rect(R, ctx, cell, inset)
      if r then rects[#rects + 1] = r end
    end
  end
  if opts.min_height and R.ceil_h and R.floor_h and
     R.ceil_h - R.floor_h < opts.min_height - 0.5 then
    return {}
  end
  return su_split_rects(rects, guards, opts.pad or 0)
end

local function su_rotated_rect(m, dir, ax, ay)
  if dir == 2 then
    return { x1 = ax + m.x1, y1 = ay + m.y1, x2 = ax + m.x2, y2 = ay + m.y2 }
  elseif dir == 6 then
    return { x1 = ax - m.y2, y1 = ay + m.x1, x2 = ax - m.y1, y2 = ay + m.x2 }
  elseif dir == 4 then
    return { x1 = ax + m.y1, y1 = ay - m.x2, x2 = ax + m.y2, y2 = ay - m.x1 }
  else
    return { x1 = ax - m.x2, y1 = ay - m.y2, x2 = ax - m.x1, y2 = ay - m.y1 }
  end
end

local function su_anchor_for_rect(m, dir, rect)
  if dir == 2 then
    return rect.x1 - m.x1, rect.y1 - m.y1
  elseif dir == 8 then
    return rect.x1 + m.x2, rect.y1 + m.y2
  elseif dir == 6 then
    return rect.x1 + m.y2, rect.y1 - m.x1
  else
    return rect.x1 - m.y1, rect.y1 + m.x2
  end
end

local function su_rotated_size(m, dir)
  if dir == 2 or dir == 8 then return m.dx, m.dy end
  return m.dy, m.dx
end

C.rotated_rect = function(m, dir, ax, ay)
  return su_rotated_rect(m, dir, ax, ay)
end
C.anchor_for_rect = function(m, dir, rect)
  return su_anchor_for_rect(m, dir, rect)
end

function C.trace_rect_clear(LEVEL, R, rect, z)
  if type(gui) ~= "table" or type(gui.trace_ray) ~= "function" then
    return true
  end
  local x1, y1 = rect.x1 + 2, rect.y1 + 2
  local x2, y2 = rect.x2 - 2, rect.y2 - 2
  local mx, my = (x1 + x2) / 2, (y1 + y2) / 2
  local height = math.min(96, math.max(32, (R.ceil_h or (z + 128)) - z - 16))
  local points = {
    { mx, my }, { x1, y1 }, { x2, y1 }, { x1, y2 }, { x2, y2 },
  }
  for _, p in ipairs(points) do
    local top = math.min(z + height, (R.ceil_h or (z + 128)) - 8)
    if top > z + 8 and gui.trace_ray(p[1], p[2], z + 8, p[1], p[2], top, "p") then
      return false
    end
    if not gui.trace_ray(p[1], p[2], z + 8, p[1], p[2], z - 24, "p") then
      return false
    end
  end
  return true
end

local SU_DIR_ORDER = { 2, 6, 8, 4 }

-- Find a guard-free, center-safe placement for a prefab's actual physical
-- footprint. Uses the shared story context (never global SEEDS).
function C.find_prefab_spot(LEVEL, R, def, opts)
  opts = opts or {}
  if type(R) ~= "table" or type(def) ~= "table" then return nil end
  local m = C.prefab_metrics(LEVEL, def)
  if not m or m.dx <= 0 or m.dy <= 0 then return nil end
  local floor_h = opts.floor_h or R.floor_h or 0
  local ceil_h = opts.ceil_h or R.ceil_h or (floor_h + 144)
  local clear = ceil_h - floor_h
  if m.z1 < -0.5 then return nil end
  if m.z2 > clear - 4 then return nil end
  local guards = {}
  for _, g in ipairs(opts.guards or {}) do guards[#guards + 1] = g end
  if opts.center_keep ~= false then
    for _, g in ipairs(C.center_guards(R, opts.center_radius or SURFACE_CENTER_KEEP)) do
      guards[#guards + 1] = g
    end
  end
  local rects = C.free_rects(LEVEL, R, guards, {
    pad = opts.pad or 0,
    inset = opts.inset or SURFACE_EDGE_CLEAR,
    ctx = opts.ctx,
  })
  if #rects == 0 then return nil end
  local bx1, by1, bx2, by2 = su_room_bounds(R)
  local function wall_score(r)
    local score = 0
    if math.abs(r.x1 - (bx1 + (opts.inset or SURFACE_EDGE_CLEAR))) < 0.6 or
       math.abs(r.x1 - bx1) < 0.6 then score = score + 1 end
    if math.abs(r.x2 - (bx2 - (opts.inset or SURFACE_EDGE_CLEAR))) < 0.6 or
       math.abs(r.x2 - bx2) < 0.6 then score = score + 1 end
    if math.abs(r.y1 - (by1 + (opts.inset or SURFACE_EDGE_CLEAR))) < 0.6 or
       math.abs(r.y1 - by1) < 0.6 then score = score + 1 end
    if math.abs(r.y2 - (by2 - (opts.inset or SURFACE_EDGE_CLEAR))) < 0.6 or
       math.abs(r.y2 - by2) < 0.6 then score = score + 1 end
    return score
  end
  table.sort(rects, function(a, b)
    local sa, sb = wall_score(a), wall_score(b)
    if sa ~= sb then return sa > sb end
    local aa, ab = (a.x2 - a.x1) * (a.y2 - a.y1), (b.x2 - b.x1) * (b.y2 - b.y1)
    if aa ~= ab then return aa > ab end
    if math.abs(a.y1 - b.y1) > 0.01 then return a.y1 < b.y1 end
    if math.abs(a.x1 - b.x1) > 0.01 then return a.x1 < b.x1 end
    return (a.x2 - a.x1) > (b.x2 - b.x1)
  end)
  local seen = {}
  local function try_rect(fr, dir, X, Y, rw, rh)
    if X < fr.x1 - 0.01 or Y < fr.y1 - 0.01 or
       X + rw > fr.x2 + 0.01 or Y + rh > fr.y2 + 0.01 then return nil end
    local key = string.format("%d:%.2f:%.2f:%.2f:%.2f", dir, X, Y, rw, rh)
    if seen[key] then return nil end
    seen[key] = true
    local rect = { x1 = X, y1 = Y, x2 = X + rw, y2 = Y + rh }
    local ax, ay = su_anchor_for_rect(m, dir, rect)
    local actual = su_rotated_rect(m, dir, ax, ay)
    if math.abs(actual.x1 - rect.x1) > 0.6 or
       math.abs(actual.y1 - rect.y1) > 0.6 or
       math.abs(actual.x2 - rect.x2) > 0.6 or
       math.abs(actual.y2 - rect.y2) > 0.6 then return nil end
    if opts.trace ~= false and not C.trace_rect_clear(LEVEL, R, actual, floor_h) then
      return nil
    end
    return {
      x1 = actual.x1, y1 = actual.y1, x2 = actual.x2, y2 = actual.y2,
      dir = dir, ax = ax, ay = ay, def = def, metrics = m,
      z1 = floor_h, z2 = floor_h + math.max(0, m.z2),
    }
  end
  for _, fr in ipairs(rects) do
    for _, dir in ipairs(SU_DIR_ORDER) do
      local rw, rh = su_rotated_size(m, dir)
      if rw <= fr.x2 - fr.x1 + 0.01 and rh <= fr.y2 - fr.y1 + 0.01 then
        local xs = { fr.x1, fr.x2 - rw }
        local ys = { fr.y1, fr.y2 - rh }
        -- Prefer corners touching the outer room bounds first.
        for _, Y in ipairs(ys) do
          for _, X in ipairs(xs) do
            local spot = try_rect(fr, dir, X, Y, rw, rh)
            if spot then return spot end
          end
        end
      end
    end
  end
  return nil
end

-- Shared decor kit lottery wrapper: uses Fab_pick with the requested size
-- class and retries a bounded number of times when a larger class is wanted,
-- so rooms receive a mix of small and larger non-blocking kits.
function C.pick_decor_prefab(LEVEL, R, class_size, opts)
  opts = opts or {}
  if type(Fab_pick) ~= "function" then return nil end
  local attempts = opts.attempts or (class_size > 32 and 3 or 1)
  local reqs = {
    kind = "decor",
    where = "point",
    size = class_size,
    height = opts.height or ((R and R.ceil_h and R.floor_h) and
      math.max(64, R.ceil_h - R.floor_h - 8) or 136),
    env = opts.env,
  }
  if reqs.env == nil and R and type(R.get_env) == "function" then
    local ok, env = pcall(function() return R:get_env() end)
    if ok then reqs.env = env end
  end
  if reqs.env == nil then reqs.env = "building" end
  if R and R.theme and R.theme.theme_override then
    reqs.theme_override = R.theme.theme_override
  end
  local max_height = opts.max_height or
    ((R and R.ceil_h and R.floor_h) and (R.ceil_h - R.floor_h - 4) or 128)
  local last, last_m
  for _ = 1, attempts do
    local def = Fab_pick(LEVEL, reqs, "none_ok")
    if not def and opts.fallback_env then
      reqs.env = nil
      def = Fab_pick(LEVEL, reqs, "none_ok")
    end
    if def then
      local m = C.prefab_metrics(LEVEL, def)
      if m and m.z1 >= -0.5 and m.z2 <= max_height and m.height <= max_height then
        last, last_m = def, m
        if (tonumber(def.size) or 0) >= class_size then
          return def, m
        end
      end
    end
  end
  if class_size <= 32 and last then
    return last, last_m
  end
  return nil
end

-- ------------------------------------------------------------------------
-- Story floor/ceiling content: trim/sink bands, floor prefab, lighting
-- ------------------------------------------------------------------------

local function story_theme_for(LEVEL, R)
  local theme = R and R.theme
  if type(theme) == "table" then return theme end
  local name = LEVEL and LEVEL.theme_name
  if name and type(GAME) == "table" and type(GAME.THEMES) == "table" then
    return GAME.THEMES[name]
  end
  return nil
end

local function story_trim_material(LEVEL, R)
  local prefix = story_wall_prefix(LEVEL)
  local mat = prefix .. "trim"
  if type(GAME) == "table" and type(GAME.MATERIALS) == "table" then
    if not GAME.MATERIALS[mat] then
      mat = (R and (R.main_tex or R.floor_mat)) or "wall"
    end
  end
  return mat, prefix
end

local function su_interval_subtract(a, b, cuts)
  if b <= a then return {} end
  local list = {}
  for _, c in ipairs(cuts or {}) do
    local x, y = math.max(a, c[1]), math.min(b, c[2])
    if y > x then list[#list + 1] = { x, y } end
  end
  table.sort(list, function(p, q)
    if p[1] ~= q[1] then return p[1] < q[1] end
    return p[2] < q[2]
  end)
  local out = {}
  local cur = a
  for _, c in ipairs(list) do
    if c[1] > cur + 0.01 then out[#out + 1] = { cur, c[1] } end
    if c[2] > cur then cur = c[2] end
  end
  if b > cur + 0.01 then out[#out + 1] = { cur, b } end
  return out
end

local function su_plan_trim(LEVEL, ctx, chunk, plan, guards)
  local R = chunk.story_room
  local where = chunk.kind == "story_ceil" and "ceil" or "floor"
  local floor_h = ctx.floor_h or R.floor_h or 0
  local ceil_h = ctx.ceil_h or R.ceil_h or (floor_h + 144)
  local material = story_trim_material(LEVEL, R) or "wall"
  local edges = R.story_edges and R.story_edges.floor
  if type(edges) ~= "table" then return end
  local cell_by_seed = {}
  for _, cell in ipairs(R.cells or {}) do
    if type(cell) == "table" and cell.seed then cell_by_seed[cell.seed] = cell end
  end
  local function boundary_cell_range(S, dir)
    if dir == 2 or dir == 8 then return S.x1, S.x2 end
    return S.y1, S.y2
  end
  local bx1, by1, bx2, by2 = su_room_bounds(R)
  if not bx1 then return end
  local cx, cy = (bx1 + bx2) / 2, (by1 + by2) / 2
  local dirs = {}
  for dir in pairs(edges) do
    if dir == 2 or dir == 4 or dir == 6 or dir == 8 then dirs[#dirs + 1] = dir end
  end
  table.sort(dirs)
  for _, dir in ipairs(dirs) do
    local byline = edges[dir]
    if type(byline) == "table" then
      local lines = {}
      for line in pairs(byline) do lines[#lines + 1] = line end
      table.sort(lines)
      for _, line in ipairs(lines) do
        local bucket = byline[line]
        if type(bucket) == "table" and not bucket.diagonal and type(bucket.runs) == "table" then
          local horizontal = dir == 2 or dir == 8
          local sign
          if horizontal then
            sign = (cy > line) and 1 or -1
          else
            sign = (cx > line) and 1 or -1
          end
          local face = line + sign * SURFACE_TRIM_DEPTH_SHIFT
          local band1 = math.min(face, face + sign * SURFACE_TRIM_WIDTH)
          local band2 = math.max(face, face + sign * SURFACE_TRIM_WIDTH)
          for _, run in ipairs(bucket.runs) do
            if type(run) == "table" and run.kind == "wall" and
               type(run.u1) == "number" and type(run.u2) == "number" and
               type(run.z1) == "number" and type(run.z2) == "number" and
               ((where == "floor" and run.z1 <= floor_h + 0.5) or
                (where == "ceil" and run.z2 >= ceil_h - 0.5)) then
              local a, b = math.min(run.u1, run.u2), math.max(run.u1, run.u2)
              local lo, hi
              if horizontal then lo, hi = bx1 + SURFACE_EDGE_CLEAR, bx2 - SURFACE_EDGE_CLEAR
              else lo, hi = by1 + SURFACE_EDGE_CLEAR, by2 - SURFACE_EDGE_CLEAR end
              a, b = math.max(a, lo), math.min(b, hi)
              if b - a >= 12 then
                local cuts = {}
                local function add_cut(u1, u2, pad)
                  if type(u1) ~= "number" or type(u2) ~= "number" then return end
                  pad = pad or 0
                  cuts[#cuts + 1] = {
                    math.min(u1, u2) - pad, math.max(u1, u2) + pad,
                  }
                end
                local shell = R.story_shell
                if type(shell) == "table" then
                  for _, op in ipairs(shell.openings or {}) do
                    if type(op) == "table" and op.dir == dir and
                       type(op.line) == "number" and
                       math.abs(op.line - line) <= 2 then
                      add_cut(op.u1, op.u2, 8)
                    end
                  end
                  for _, door in ipairs(shell.doors or {}) do
                    if type(door) == "table" and door.dir == dir and
                       type(door.line) == "number" and
                       math.abs(door.line - line) <= 2 and
                       type(door.center) == "number" then
                      local half = (tonumber(door.width) or 192) / 2
                      add_cut(door.center - half, door.center + half, 8)
                    end
                  end
                  for _, cut in ipairs(shell.stair_cuts or {}) do
                    if type(cut) == "table" and cut.dir == dir and
                       type(cut.line) == "number" and
                       math.abs(cut.line - line) <= 2 then
                      add_cut(cut.u1, cut.u2, 8)
                    end
                  end
                end
                for _, op in ipairs(bucket.openings or {}) do
                  if type(op) == "table" then
                    add_cut(op.u1, op.u2, 8)
                  end
                end
                -- Actual exposed story window prefabs cut full-height wall
                -- bays; skip those exact trim intervals so trim never touches
                -- window geometry. (plan_shell is cached and deterministic.)
                if R.story_shell and type(C.plan_shell) == "function" then
                  local shell_plan = C.plan_shell(LEVEL, ctx, R.story_shell)
                  for _, win in ipairs((shell_plan and shell_plan.windows) or {}) do
                    if type(win) == "table" and win.dir == dir and
                       type(win.line) == "number" and
                       math.abs(win.line - line) <= 2 then
                      add_cut(win.u1, win.u2, 4)
                    end
                  end
                end
                -- Project existing clearance guards onto the trim strip.
                for _, g in ipairs(guards or {}) do
                  if type(g) == "table" and g.x1 and g.y1 and g.x2 and g.y2 then
                    local strip = horizontal and {
                      x1 = a, y1 = band1, x2 = b, y2 = band2,
                    } or {
                      x1 = band1, y1 = a, x2 = band2, y2 = b,
                    }
                    if su_rect_intersects(strip, g) then
                      if horizontal then add_cut(g.x1, g.x2, 4)
                      else add_cut(g.y1, g.y2, 4) end
                    end
                  end
                end
                local pieces = su_interval_subtract(a, b, cuts)
                for _, piece in ipairs(pieces) do
                  local p1, p2 = piece[1], piece[2]
                  if p2 - p1 >= 12 then
                    local x1, y1, x2, y2
                    if horizontal then
                      x1, x2, y1, y2 = p1, p2, band1, band2
                    else
                      y1, y2, x1, x2 = p1, p2, band1, band2
                    end
                    plan.trims[#plan.trims + 1] = {
                      x1 = x1, y1 = y1, x2 = x2, y2 = y2,
                      z1 = where == "floor" and floor_h or (ceil_h - 1),
                      z2 = where == "floor" and (floor_h + 1) or ceil_h,
                      material = material, where = where, dir = dir,
                    }
                  end
                end
              end
            end
          end
        end
      end
    end
  end
end

local function su_plan_floor_content(LEVEL, ctx, chunk, plan, guards)
  local R = chunk.story_room
  if R.tak4_budget and R.tak4_budget_used and
     (tonumber(R.tak4_budget_used.dressing) or 0) >=
     (tonumber(R.tak4_budget.dressing) or 0) then
    return
  end
  local floor_h = ctx.floor_h or R.floor_h or 0
  local ceil_h = ctx.ceil_h or R.ceil_h or (floor_h + 144)
  local clear = ceil_h - floor_h
  local max_size = (R.cells and #R.cells >= 6) and 64 or 32
  local classes = max_size >= 64 and { 64, 32 } or { 32 }
  for _, class_size in ipairs(classes) do
    local def, m = C.pick_decor_prefab(LEVEL, R, class_size, {
      height = math.max(64, clear - 8),
      max_height = clear - 4,
      fallback_env = true,
    })
    if def and m then
      local spot = C.find_prefab_spot(LEVEL, R, def, {
        guards = guards,
        pad = SURFACE_PROP_PAD,
        ctx = ctx,
        floor_h = floor_h,
        ceil_h = ceil_h,
      })
      if spot then
        spot.kind = "floor_content"
        plan.content[#plan.content + 1] = spot
        return
      end
    end
  end
end

local function su_light_fits_def(LEVEL, R, def, floor_h, ceil_h)
  if type(TAK4_LIGHT) ~= "table" or type(def) ~= "table" then return nil end
  local resolved = TAK4_LIGHT.resolve(def)
  if not resolved then return nil end
  local top = TAK4_LIGHT.fixture_local_top(resolved)
  local clear = ceil_h - floor_h
  if type(top) ~= "number" or top < 0 or top > clear - 128 then return nil end
  if top <= 0 then return nil end
  return top, resolved
end

local function su_plan_ceiling_lights(LEVEL, ctx, chunk, plan, guards)
  local R = chunk.story_room
  if type(TAK4_LIGHT) ~= "table" or type(TAK4_LIGHT.select) ~= "function" then
    return
  end
  local floor_h = ctx.floor_h or R.floor_h or 0
  local ceil_h = ctx.ceil_h or R.ceil_h or (floor_h + 144)
  local clear = ceil_h - floor_h
  if clear < 144 then return end
  local cells = su_room_cells(R)
  table.sort(cells, function(a, b)
    local sa, sb = su_cell_seed(a), su_cell_seed(b)
    if sa.sx ~= sb.sx then return sa.sx < sb.sx end
    if sa.sy ~= sb.sy then return sa.sy < sb.sy end
    return false
  end)
  local theme = story_theme_for(LEVEL, R)
  local prob = tonumber(theme and theme.ceil_light_prob) or 55
  prob = math.clamp(0, prob + 25 + (R.is_annex and 5 or 0), 100)
  local units = (R.tak4_budget and tonumber(R.tak4_budget.units)) or
    math.max(1, math.ceil(#cells / 4))
  local max_lights = math.max(1, math.floor(units * (R.is_annex and 2 or 1)))
  if max_lights > #cells then max_lights = #cells end
  local placed = 0
  local attempted = 0
  for _, cell in ipairs(cells) do
    if placed >= max_lights then break end
    local S = su_cell_seed(cell)
    local cx = (type(S.mid_x) == "number" and S.mid_x) or (S.x1 + S.x2) / 2
    local cy = (type(S.mid_y) == "number" and S.mid_y) or (S.y1 + S.y2) / 2
    local half = 32
    local light_rect = { x1 = cx - half, y1 = cy - half,
                         x2 = cx + half, y2 = cy + half }
    local blocked = su_rect_overlaps_any(light_rect, guards, 0)
    if not blocked then
      attempted = attempted + 1
      local roll = (attempted == 1) or rand.odds(prob)
      if roll then
        for _ = 1, 3 do
          local candidate = TAK4_LIGHT.select(LEVEL, R, {
            floor_h = floor_h, ceil_h = ceil_h,
            env = (type(R.get_env) == "function" and R:get_env()) or "building",
          })
          if not candidate then break end
          local top = su_light_fits_def(LEVEL, R, candidate, floor_h, ceil_h)
          if top then
            plan.lights[#plan.lights + 1] = {
              def = candidate, x = cx, y = cy, dir = 2,
              fixture_top = top,
            }
            placed = placed + 1
            break
          end
        end
      end
    end
  end
end

local function with_surface_stream(LEVEL, R, chunk, fn)
  if type(rand) == "table" and type(rand.with_stream) == "function" then
    local key = table.concat({
      "tak4-story-surface",
      tostring(LEVEL and LEVEL.id or 0),
      tostring(LEVEL and LEVEL.tak4_retry or 0),
      tostring(R and R.id or ""),
      tostring(R and R.story_index or 0),
      tostring((R and R.floor_h) or 0),
      tostring(chunk and chunk.kind or ""),
    }, ":")
    return rand.with_stream(key, fn)
  end
  return fn()
end

function C.plan_surface(LEVEL, ctx, chunk)
  if type(chunk) ~= "table" then return nil end
  if chunk._story_surface_plan then return chunk._story_surface_plan end
  local R = chunk.story_room
  if type(R) ~= "table" then return nil end
  local function build()
    local plan = {
      kind = chunk.kind,
      trims = {},
      content = {},
      lights = {},
      material = story_trim_material(LEVEL, R),
    }
    local guards = C.room_guards(LEVEL, R)
    for _, rect in ipairs(R._tak4_surface_rects or {}) do
      guards[#guards + 1] = rect
    end
    su_plan_trim(LEVEL, ctx, chunk, plan, guards)
    if chunk.kind == "story_floor" then
      su_plan_floor_content(LEVEL, ctx, chunk, plan, guards)
    elseif chunk.kind == "story_ceil" then
      su_plan_ceiling_lights(LEVEL, ctx, chunk, plan, guards)
    end
    return plan
  end
  local plan = with_surface_stream(LEVEL, R, chunk, build)
  chunk._story_surface_plan = plan
  return plan
end

function C.render_surface(LEVEL, ctx, chunk)
  if type(chunk) ~= "table" then return nil end
  if chunk._story_surface_emitted then return chunk._story_surface_plan end
  local R = chunk.story_room
  if type(R) ~= "table" then return nil end
  ctx = ctx or C.for_room(LEVEL, R)
  local plan = C.plan_surface(LEVEL, ctx, chunk)
  if not plan then return nil end
  chunk._story_surface_emitted = true

  local had_marker = LEVEL._tak4_story_render_room
  LEVEL._tak4_story_render_room = R
  local pushed = false
  if type(Ambient_push) == "function" and type(Ambient_pop) == "function" then
    Ambient_push((ctx.host_area and ctx.host_area.lighting) or 144)
    pushed = true
  end
  for _, b in ipairs(plan.trims or {}) do
    if type(TAK4_GEOMETRY) == "table" and type(TAK4_GEOMETRY.slab) == "function" and
       type(Trans) == "table" and type(Trans.box_transform) == "function" then
      local T = Trans.box_transform(b.x1, b.y1, b.x2, b.y2, b.z1, 2)
      T.fitted_z = b.z2 - b.z1
      TAK4_GEOMETRY.slab(LEVEL, T, b.material, b.material, b.material)
    end
  end
  local skin = story_prefab_skin(ctx, nil, story_wall_prefix(LEVEL))
  for _, c in ipairs(plan.content or {}) do
    if type(Fabricate) == "function" and type(Trans) == "table" and
       type(Trans.spot_transform) == "function" then
      local T = Trans.spot_transform(c.ax, c.ay, R.floor_h or 0, c.dir)
      Fabricate(LEVEL, R, c.def, T, { skin })
      R._tak4_surface_rects = R._tak4_surface_rects or {}
      R._tak4_surface_rects[#R._tak4_surface_rects + 1] = {
        x1 = c.x1, y1 = c.y1, x2 = c.x2, y2 = c.y2,
        def = c.def, dir = c.dir, kind = "floor_content",
        z1 = R.floor_h, z2 = (R.floor_h or 0) + (c.metrics and c.metrics.z2 or 0),
      }
      if type(TAK4_STORY_GAMEPLAY) == "table" and
         type(TAK4_STORY_GAMEPLAY.note_placed) == "function" and
         R.tak4_budget then
        TAK4_STORY_GAMEPLAY.note_placed(R, "dressing", 1,
          (c.x1 + c.x2) / 2, (c.y1 + c.y2) / 2, R.floor_h)
      elseif R.is_story_room and R.tak4_budget and
             type(R.tak4_budget_used) == "table" then
        R.tak4_budget_used.dressing = (R.tak4_budget_used.dressing or 0) + 1
        R.entities = (R.entities or 0) + 1
      end
    end
  end
  local ceil_mat = (ctx.materials and ctx.materials.ceil) or R.ceil_mat
  local ceil_skin = { ceil = ceil_mat }
  for _, l in ipairs(plan.lights or {}) do
    if type(TAK4_LIGHT) == "table" and type(TAK4_LIGHT.emit_ceiling) == "function" then
      local rec = TAK4_LIGHT.emit_ceiling(LEVEL, R, l.def, {
        x = l.x, y = l.y,
        floor_h = R.floor_h, ceil_h = R.ceil_h,
        ceil_mat = ceil_mat, dir = l.dir or 2,
        skin = ceil_skin, require_headroom = true,
      })
      if rec then
        R._tak4_lights = R._tak4_lights or {}
        R._tak4_lights[#R._tak4_lights + 1] = {
          x = l.x, y = l.y, z = rec.z, def = rec.def,
          T = rec.T, kind = "ceiling", story_room = R,
        }
        l.emitted = rec
      end
    end
  end
  if pushed then Ambient_pop() end
  LEVEL._tak4_story_render_room = had_marker

  local trim_len = 0
  for _, b in ipairs(plan.trims or {}) do
    trim_len = trim_len + math.max(0, math.min(b.x2 - b.x1, b.y2 - b.y1))
  end
  local summary = {
    kind = chunk.kind,
    trim_boxes = #(plan.trims or {}),
    trim_length = trim_len,
    content = #(plan.content or {}),
    lights = #(plan.lights or {}),
    emitted = true,
  }
  chunk._story_surface_summary = summary
  local total = R._tak4_story_surface
  if type(total) ~= "table" then
    total = { chunks = 0, trim_boxes = 0, trim_length = 0,
              content = 0, lights = 0, emitted = true }
    R._tak4_story_surface = total
  end
  total.chunks = (total.chunks or 0) + 1
  total.trim_boxes = (total.trim_boxes or 0) + summary.trim_boxes
  total.trim_length = (total.trim_length or 0) + summary.trim_length
  total.content = (total.content or 0) + summary.content
  total.lights = (total.lights or 0) + summary.lights
  total[chunk.kind == "story_ceil" and "ceil" or "floor"] = summary
  return plan
end

-- ------------------------------------------------------------------------
-- Story renderer entry points (called by Render_chunk / Render_all_chunks)
-- ------------------------------------------------------------------------

local function emit_story_box(LEVEL, slot)
  if type(slot) ~= "table" then return end
  local x1, y1, x2, y2 = slot.x1, slot.y1, slot.x2, slot.y2
  local z1, z2 = slot.z1, slot.z2
  if not (x1 and y1 and x2 and y2 and z1 and z2) then return end
  if x2 - x1 < 1 or y2 - y1 < 1 or z2 - z1 < 1 then return end
  local T = Trans.box_transform(x1, y1, x2, y2, z1, 2)
  T.fitted_z = z2 - z1
  TAK4_GEOMETRY.slab(LEVEL, T, slot.wall, slot.floor, slot.ceil)
end

-- Render one story-local chunk through the shared geometry/material path.
-- Structural slab/roof and the shell wall runs use the shared
-- TAK4_GEOMETRY slab/build_walls prefab+material pipeline; exposed boundary
-- edges add windows and 192-wide door links add non-blocking arch frames via
-- shared Fab_pick/Fabricate with explicit story context materials.
function C.render_chunk(LEVEL, chunk, ctx)
  if type(chunk) ~= "table" then return end
  local R = chunk.story_room
  if not R then return end
  if chunk._story_rendered then return chunk end
  ctx = ctx or C.for_room(LEVEL, R)
  if chunk.kind == "story_floor" then
    if chunk.slot == "plate_slab" then
      local shell = chunk.shell or R.story_shell
      local function emit_shell()
        emit_story_box(LEVEL, chunk.slab)
        local plan
        local walls = shell and shell.walls or nil
        if shell then
          plan = C.plan_shell(LEVEL, ctx, shell)
          if plan and plan.cut_walls then walls = plan.cut_walls end
        end
        if type(walls) == "table" and #walls > 0 and
           TAK4_GEOMETRY and TAK4_GEOMETRY.build_walls then
          TAK4_GEOMETRY.build_walls(LEVEL, ctx:area_view(), walls)
        end
        if plan and C.render_diagonal_walls then
          C.render_diagonal_walls(LEVEL, ctx, plan)
        end
        if shell and C.render_openings then
          C.render_openings(LEVEL, ctx, shell, plan)
        end
      end
      -- Keep story prefab selection deterministic and isolated from the
      -- base-room RNG stream; the same seed/ID always yields the same shell.
      if type(rand) == "table" and type(rand.with_stream) == "function" then
        local key = table.concat({
          "tak4-story-render",
          tostring(LEVEL and LEVEL.id or 0),
          tostring(LEVEL and LEVEL.tak4_retry or 0),
          tostring(R.id or ""),
          tostring(ctx.story_index or 0),
          tostring(ctx.floor_h or 0),
        }, ":")
        rand.with_stream(key, emit_shell)
      else
        emit_shell()
      end
    end
  elseif chunk.kind == "story_ceil" then
    if chunk.slot == "roof_cap" then
      emit_story_box(LEVEL, chunk.roof)
    end
  end
  -- Floor/ceiling trim, floor content prefabs and ceiling lighting share the
  -- story context/geometry material path and run in an isolated stream.
  if C.render_surface and (chunk.kind == "story_floor" or chunk.kind == "story_ceil") then
    C.render_surface(LEVEL, ctx, chunk)
  end
  if C.render_shell_hook then C.render_shell_hook(LEVEL, ctx, chunk) end
  chunk._story_rendered = true
  return chunk
end

-- Story rooms that carry renderer chunks (all upper/below-ground stories).
function C.render_rooms(LEVEL)
  local out = {}
  if TAK4_ROOMS and TAK4_ROOMS.upper_story_rooms then
    for _, R in ipairs(TAK4_ROOMS.upper_story_rooms(LEVEL)) do
      if type(R.story_chunks) == "table" and
         (#(R.story_chunks.floor or {}) > 0 or #(R.story_chunks.ceil or {}) > 0 or
          #(R.story_chunks.liquid or {}) > 0) then
        table.insert(out, R)
      end
    end
  end
  return out
end

-- Exposure refresh with explicit story context/grid semantics.
function C.refresh_exposure(LEVEL, R, ctx_or_grid)
  if type(R) ~= "table" then return nil end
  local ctx
  if type(ctx_or_grid) == "table" and ctx_or_grid.IS_STORY_CONTEXT then
    ctx = ctx_or_grid
  else
    local opts = {}
    if type(ctx_or_grid) == "table" then opts.grid = ctx_or_grid end
    ctx = C.for_room(LEVEL, R, opts)
  end
  if TAK4_ROOMS and TAK4_ROOMS.refresh_room then
    TAK4_ROOMS.refresh_room(LEVEL, R, ctx)
  elseif TAK4_ROOMS and TAK4_ROOMS.exposure then
    TAK4_ROOMS.exposure(LEVEL, R, ctx)
  end
  return R.exposure
end

-- Window eligibility helper for any story edge. `dir` may be a cardinal
-- direction, or nil to ask whether any edge is exposed.
function C.window_eligible(ctx_or_R, dir)
  local R = ctx_or_R
  if type(ctx_or_R) == "table" and ctx_or_R.IS_STORY_CONTEXT then
    R = ctx_or_R.room
  end
  if type(R) ~= "table" or type(R.exposure) ~= "table" then return false, nil end
  local exp = R.exposure
  if dir == nil then
    return (exp.has_open == true or exp.has_yard == true or exp.has_sky == true), nil
  end
  local kind = type(exp.dirs) == "table" and exp.dirs[dir] or nil
  return (kind ~= nil and C.WINDOW_EXPOSURE[kind] == true), kind
end

-- Room-facing facade alias. TAK4_ROOMS.window_eligible is defined in
-- vertical_4TAK.lua and returns the same (eligible, kind) contract; the
-- context method above is the story-context entry point.
if TAK4_ROOMS then
  TAK4_ROOMS.render_context = function(LEVEL, R, opts_or_grid)
    return C.for_room(LEVEL, R, opts_or_grid)
  end
end
