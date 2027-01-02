-- 4TAK story-local renderer/prefab context (stage B1).
--
-- A story context makes the renderer and prefab-facing helpers independent of
-- the global 2D SEEDS grid and of base-area assumptions. It carries:
--   * an explicit seed-grid lookup (grid/grid_w/grid_h; never global SEEDS),
--   * the story room's cells, floor/ceil Z, signed story_index and ground datum,
--   * room/area views, materials, chunks and edges,
--   * exposure metadata and window eligibility hooks.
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
-- B1 emits the structural plate slab / roof cap and the structural wall shell
-- (jambs, headers, dividers, stair cuts) with story-context materials.
-- B2 hook: C.render_shell_hook(LEVEL, ctx, chunk) and C.render_openings(...)
-- add prefab dressing, window selection and door/opening frames.
function C.render_chunk(LEVEL, chunk, ctx)
  if type(chunk) ~= "table" then return end
  local R = chunk.story_room
  if not R then return end
  ctx = ctx or C.for_room(LEVEL, R)
  if chunk.kind == "story_floor" then
    if chunk.slot == "plate_slab" then
      emit_story_box(LEVEL, chunk.slab)
      local shell = chunk.shell or R.story_shell
      if shell then
        if type(shell.walls) == "table" and #shell.walls > 0 and
           TAK4_GEOMETRY and TAK4_GEOMETRY.build_walls then
          TAK4_GEOMETRY.build_walls(LEVEL, ctx:area_view(), shell.walls)
        end
        if C.render_openings then C.render_openings(LEVEL, ctx, shell) end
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
