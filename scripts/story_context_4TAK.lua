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
local DIR_DX = { [1] = -1, [2] = 0, [3] = 1, [4] = -1, [6] = 1, [7] = -1, [8] = 0, [9] = 1 }
local DIR_DY = { [1] = 1, [2] = -1, [3] = 1, [4] = 0, [6] = 0, [7] = -1, [8] = 1, [9] = -1 }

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
  for _, cell in ipairs(cells) do
    local S = type(cell) == "table" and cell.seed or nil
    if type(S) == "table" then
      for _, dir in ipairs(CARDINAL_DIRS) do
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
    end
  end

  -- Structural wall runs computed by the storey builder (jambs/headers
  -- included). Only runs owned by this room (or plate-wide runs without an
  -- owner) are attached.
  for _, w in ipairs(data.walls or {}) do
    if w.room == nil or w.room == R then
      local dir, line = w.dir, w.outside
      if type(dir) == "number" and type(line) == "number" then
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

  -- Door links attached to this room.
  for _, door in ipairs(data.doors or {}) do
    if type(door) == "table" and (door.from == R or door.to == R) and
       door.dir and door.line then
      local map = edge_map(floor_edges, door.dir)
      local bucket = new_edge_bucket(map, door.dir, door.line, R, "door")
      table.insert(bucket.doors, {
        center = door.center, width = door.width,
        from = door.from, to = door.to, floor_h = door.floor_h,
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
    return { windows = {}, frames = {}, cut_walls = {} }
  end
  if shell._story_plan then return shell._story_plan end
  local plan = {
    windows = {},
    frames = {},
    cut_walls = type(shell.walls) == "table" and shell.walls or {},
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

  local room_ctx_cache = {}
  local candidates = {}
  for _,cell in ipairs(cells) do
    local S = cell.seed
    if type(S) == "table" and not S.diagonal and not S.top then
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
            for _,w in ipairs(walls) do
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
      where = "edge",
      seed_w = 1,
      group = story_window_group(LEVEL, cand.rctx, cand.cell),
      height = math.max(128, cand.ceil_h - cand.floor_h),
    }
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
      cuts[cand.wall] = cuts[cand.wall] or {}
      table.insert(cuts[cand.wall], {a = cand.u1, b = cand.u2, z = cand.floor_h})
    end
  end

  if next(cuts) then
    local out_walls = {}
    for _,w in ipairs(walls) do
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
    doors[#doors + 1] = {
      dir = dir, line = line, center = center, width = width,
      floor_h = d.floor_h, from = d.from, to = d.to,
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

  local frames = {}
  for _,door in ipairs(doors) do
    local R = (type(door.from) == "table" and door.from.is_story_room and door.from)
      or (type(door.to) == "table" and door.to.is_story_room and door.to)
      or (ctx and ctx.room)
    local rctx = story_room_context(LEVEL, ctx, R, room_ctx_cache)
    local floor_h = door.floor_h or (R and R.floor_h) or (rctx and rctx.floor_h)
    local ceil_h = (R and R.ceil_h) or (rctx and rctx.ceil_h)
    if rctx and floor_h and ceil_h and ceil_h - floor_h >= 143.5 then
      local reqs = {
        kind = "arch", where = "edge", seed_w = 2,
        height = math.max(128, ceil_h - floor_h),
        env = (type(R) == "table" and type(R.get_env) == "function")
          and R:get_env() or "building",
      }
      if R and R.theme and R.theme.theme_override then
        reqs.theme_override = R.theme.theme_override
      end
      local def = Fab_pick(LEVEL, reqs, "none_ok")
      local function fits_144(d)
        return d and (tonumber(d.bound_z2) or tonumber(d.height) or 144) <= 144.5
      end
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
          room = R, rctx = rctx,
          material = (rctx and rctx.materials and rctx.materials.wall) or "wall",
          deep = type(def.deep) == "number" and def.deep or 16,
          over = type(def.over) == "number" and def.over or 16,
          def = def,
        }
      end
    end
  end
  table.sort(frames, function(a, b)
    if a.dir ~= b.dir then return a.dir < b.dir end
    if a.line ~= b.line then return a.line < b.line end
    return a.center < b.center
  end)
  plan.frames = frames
  shell._story_plan = plan
  return plan
end

function C.window_transform(win)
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

-- Emit story window/overlook prefabs and door-frame arches through the shared
-- Fabricate/material/skinning pipeline. Returns the cached shell plan.
function C.render_openings(LEVEL, ctx, shell, plan)
  if type(shell) ~= "table" then return nil end
  plan = plan or C.plan_shell(LEVEL, ctx, shell)
  if plan.emitted or type(Fabricate) ~= "function" then return plan end
  plan.emitted = true
  local prefix = story_wall_prefix(LEVEL)
  for _,win in ipairs(plan.windows or {}) do
    local T = win.def and C.window_transform(win)
    if T then
      local skin = story_prefab_skin(win.rctx, win.material, prefix)
      Fabricate(LEVEL, win.room, win.def, T, { skin })
    end
  end
  for _,fr in ipairs(plan.frames or {}) do
    local T = fr.def and C.frame_transform(fr)
    if T then
      local skin = story_prefab_skin(fr.rctx, fr.material, prefix)
      Fabricate(LEVEL, fr.room, fr.def, T, { skin })
    end
  end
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
  if C.render_shell_hook then C.render_shell_hook(LEVEL, ctx, chunk) end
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
