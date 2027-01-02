-- From the repository root: lua tools/4TAKbrush/test_story_context.lua
-- Stage B1 story-local renderer/prefab context tests: explicit seed lookup
-- (base vs story, no global SEEDS), populated story_chunks/story_edges,
-- story exposure refresh/window eligibility, and V.build structural output.
do
  local saved_seeds = rawget(_G, "SEEDS")
  _G.SEEDS = nil

  dofile("scripts/seed.lua")
  dofile("scripts/vertical_4TAK.lua")
  dofile("scripts/story_context_4TAK.lua")

  if not math.clamp then
    function math.clamp(a, x, b) return math.max(a, math.min(x, b)) end
  end
  SEED_SIZE = 128
  BASE_X, BASE_Y = 0, 0
  geom = geom or {}
  geom.delta = function(dir)
    if dir == 2 then return 0, -1 end
    if dir == 4 then return -1, 0 end
    if dir == 6 then return 1, 0 end
    if dir == 8 then return 0, 1 end
    error("bad dir")
  end
  geom.nudge = function(x, y, dir, dist)
    local dx, dy = geom.delta(dir)
    dist = dist or 1
    return x + dx * dist, y + dy * dist
  end

  local function make_seed(sx, sy)
    local S = setmetatable({
      sx = sx, sy = sy,
      x1 = (sx - 1) * 128, y1 = (sy - 1) * 128,
      x2 = sx * 128, y2 = sy * 128,
      mid_x = (sx - 1) * 128 + 64, mid_y = (sy - 1) * 128 + 64,
      edge = {},
    }, { __index = SEED_CLASS })
    S:set_base_area(nil)
    return S
  end

  local function make_grid(w, h)
    SEED_W, SEED_H = w, h
    local grid = {}
    for sx = 1, w do
      grid[sx] = {}
      for sy = 1, h do grid[sx][sy] = make_seed(sx, sy) end
    end
    return grid
  end

  local function make_area(mode, opts)
    opts = opts or {}
    local A = {
      mode = mode,
      floor_h = opts.floor_h or 0,
      ceil_h = opts.ceil_h or 256,
      is_outdoor = opts.is_outdoor,
      ceil_mat = opts.ceil_mat,
      room = opts.room,
    }
    if not opts.no_methods then
      A.is_closed_to_sky = function(self)
        if self.mode == "scenic" then return false end
        if not self.is_outdoor then return true end
        if self.mode == "void" then return true end
        return false
      end
    end
    return A
  end

  local function add_story_cell(R, S, area, z, top)
    local cell = {
      sx = S.sx, sy = S.sy, sz = 1, room = R,
      floor_h = z, ceil_h = top, area = area, seed = S,
    }
    table.insert(R.cells, cell)
    S:add_z_span({ z1 = z, z2 = top, floor_h = z, kind = "room", owner = R, cell = cell })
    return cell
  end

  -- 1. Context lookup: base adapter vs story, explicit grid, no global SEEDS.
  do
    local grid = make_grid(3, 2)
    local base_area = make_area("floor", { floor_h = 16, ceil_h = 256 })
    local base_room = { name = "ROOM_1", areas = { base_area }, floor_chunks = {} }
    base_area.room = base_room
    for sx = 1, 3 do
      for sy = 1, 2 do grid[sx][sy]:set_base_area(base_area) end
    end
    local level = {
      rooms = { base_room }, areas = { base_area },
      tak4_seeds = grid, tak4_seed_w = 3, tak4_seed_h = 2,
    }
    TAK4_ROOMS.sync_story_collection(level)
    assert(TAK4_ROOMS.render_context, "TAK4_ROOMS.render_context missing")
    assert(TAK4_STORY_CONTEXT and TAK4_STORY_CONTEXT.IS_STORY_CONTEXT)
    local bctx = TAK4_ROOMS.render_context(level, base_room, { grid = grid })
    assert(bctx.IS_STORY_CONTEXT and bctx.is_base and not bctx.is_story)
    assert(bctx.story_index == 0)
    assert(bctx.ground_datum == 16 and bctx.floor_h == 16 and bctx.ceil_h == 256)
    assert(bctx:seed_at(2, 1) == grid[2][1])
    assert(bctx:seed_at(0, 1) == nil and bctx:seed_at(4, 1) == nil)
    assert(bctx:seed_from_coord(200, 100) == grid[2][1])
    local N = bctx:neighbor(grid[2][1], 6, nil)
    assert(N == grid[3][1], "base context east neighbor")
    assert(bctx:seed_at(2, 1) == grid[2][1], "global SEEDS must not be consulted")
    assert(type(base_room.story_chunks) == "table"
      and next(base_room.story_chunks.floor) == nil,
      "base story containers stay untouched")

    -- Story context with a signed negative index and explicit datum.
    local below_area = make_area("floor", { floor_h = 0, ceil_h = 384 })
    local below = {
      name = "BELOW_ROOM", is_story_room = true,
      story_index = -1, ground_datum = 0,
      floor_h = -192, ceil_h = -48,
      cells = {},
      story_chunks = { floor = {}, ceil = {}, liquid = {} },
      story_edges = { floor = {}, ceil = {} },
    }
    local cell = {
      sx = 2, sy = 1, sz = -1, room = below,
      floor_h = -192, ceil_h = -48, area = below_area, seed = grid[2][1],
    }
    table.insert(below.cells, cell)
    local sctx = TAK4_ROOMS.render_context(level, below, {
      grid = grid,
      materials = { wall = "w", floor = "f", ceil = "c" },
    })
    assert(sctx.is_story and not sctx.is_base)
    assert(sctx.story_index == -1 and sctx.ground_datum == 0)
    assert(sctx.ground_datum ~= sctx.story_index)
    assert(sctx.floor_h == -192 and sctx.ceil_h == -48)
    assert(sctx:seed_at(2, 1) == grid[2][1])
    assert(sctx:cell_of_seed(grid[2][1]) == cell)
    assert(sctx:cell_at(grid[2][1], -192) == cell)
    assert(sctx:cell_at(grid[2][1], -1000) == nil)
    assert(sctx.chunks == below.story_chunks and sctx.edges == below.story_edges)
    assert(sctx.materials.wall == "w" and sctx.materials.floor == "f"
      and sctx.materials.ceil == "c")
    local view = sctx:area_view()
    assert(view.room == below and view.floor_h == -192 and view.ceil_h == -48)
    assert(view.floor_mat == "f" and view.ceil_mat == "c")
    -- Explicit grid lookup works even when the level has no grid stored.
    local saved_grid = level.tak4_seeds
    level.tak4_seeds = nil
    local explicit = TAK4_STORY_CONTEXT.for_room(level, below, { grid = grid })
    assert(explicit:seed_at(1, 2) == grid[1][2])
    level.tak4_seeds = saved_grid
  end

  -- 2. story_chunks / story_edges population from cells/walls/openings/doors.
  do
    local grid = make_grid(2, 1)
    local host = make_area("floor", { floor_h = 0, ceil_h = 384 })
    local R = {
      id = 7, name = "STOREY_ROOM_7", is_story_room = true,
      story_index = 1, ground_datum = 0, floor_h = 192, ceil_h = 336,
      cells = {},
      story_chunks = { floor = {}, ceil = {}, liquid = {} },
      story_edges = { floor = {}, ceil = {} },
    }
    local other = { id = 8, name = "STOREY_ROOM_8", is_story_room = true }
    local S1, S2 = grid[1][1], grid[2][1]
    add_story_cell(R, S1, host, 192, 336)
    add_story_cell(R, S2, host, 192, 336)
    local level = { tak4_seeds = grid, tak4_seed_w = 2, tak4_seed_h = 1 }
    local mats = { wall = "wallx", floor = "floorx", ceil = "ceilx" }
    local slab = {
      x1 = 0, y1 = 0, x2 = 256, y2 = 128, z1 = 144, z2 = 192,
      wall = "wallx", floor = "floorx", ceil = "ceilx",
    }
    local roof = {
      x1 = 0, y1 = 0, x2 = 256, y2 = 128, z1 = 336, z2 = 384,
      wall = "wallx", floor = "floorx", ceil = "ceilx",
    }
    local walls = {
      { dir = 2, outside = 8, u1 = 0, u2 = 256, z1 = 192, z2 = 336,
        material = "wallx", plain = true, room = R, key = "w1" },
      { dir = 6, outside = 248, u1 = 0, u2 = 128, z1 = 192, z2 = 336,
        material = "wallx", plain = true, room = R, key = "w2" },
    }
    local openings = { { dir = 6, line = 248, u1 = 128, u2 = 248 } }
    local doors = {
      { kind = "door", dir = 4, line = 8, center = 64, width = 192,
        from = R, to = other, floor_h = 192 },
    }
    local shell = { walls = walls, slab = slab, materials = mats }
    TAK4_STORY_CONTEXT.populate(level, R, {
      grid = grid, grid_w = 2, grid_h = 1, materials = mats,
      host_area = host, walls = walls, openings = openings, doors = doors,
      slab_slot = slab, roof_slot = roof, shell = shell, primary = true,
    })
    assert(R.story_materials == mats and R.story_shell == shell)
    assert(#R.story_chunks.floor == 1 and #R.story_chunks.ceil == 1)
    assert(#R.story_chunks.liquid == 0)
    local floor_chunk = R.story_chunks.floor[1]
    assert(floor_chunk.is_story_chunk and floor_chunk.story_room == R)
    assert(floor_chunk.kind == "story_floor" and floor_chunk.slot == "plate_slab")
    assert(floor_chunk.slab == slab and floor_chunk.shell == shell)
    assert(floor_chunk.sw == 2 and floor_chunk.sh == 1)
    assert(floor_chunk.x1 == 0 and floor_chunk.x2 == 256
      and floor_chunk.y1 == 0 and floor_chunk.y2 == 128)
    assert(floor_chunk.floor_h == 192 and floor_chunk.ceil_h == 336)
    assert(floor_chunk.floor_mat == "floorx" and floor_chunk.ceil_mat == "ceilx")
    assert(floor_chunk.cell_count == 2)
    local ceil_chunk = R.story_chunks.ceil[1]
    assert(ceil_chunk.kind == "story_ceil" and ceil_chunk.slot == "roof_cap")
    assert(ceil_chunk.roof == roof and ceil_chunk.story_room == R)

    -- Edges are keyed by direction then line and carry cells/walls/doors.
    local map2 = R.story_edges.floor[2]
    assert(type(map2) == "table" and type(map2[8]) == "table")
    assert(map2[8].kind == "wall" and #map2[8].runs > 0)
    local map6 = R.story_edges.floor[6]
    assert(type(map6) == "table" and type(map6[248]) == "table")
    assert(#map6[248].openings == 1 and map6[248].openings[1].u1 == 128)
    local map4 = R.story_edges.floor[4]
    assert(type(map4) == "table" and type(map4[8]) == "table")
    assert(#map4[8].doors == 1 and map4[8].doors[1].width == 192)
    local ceil_map = R.story_edges.ceil[6]
    assert(type(ceil_map) == "table" and type(ceil_map[256]) == "table")
    assert(ceil_map[256].floor_h == 192 and ceil_map[256].ceil_h == 336)

    -- Base rooms are never populated through the story path.
    local base_room = { name = "ROOM_BASE" }
    TAK4_ROOMS.sync_story_collection({ rooms = { base_room } })
    TAK4_STORY_CONTEXT.populate(level, base_room, { grid = grid })
    assert(next(base_room.story_chunks.floor) == nil
      and next(base_room.story_edges.floor) == nil)
  end

  -- 3. Exposure metadata refresh after index + window eligibility hook.
  do
    local grid = make_grid(3, 3)
    local host = make_area("floor", { floor_h = 0, ceil_h = 384 })
    grid[1][2]:set_base_area(make_area("void", { ceil_h = 0 }))
    grid[3][2]:set_base_area(make_area("floor", { is_outdoor = true }))
    grid[2][1]:set_base_area(make_area("floor", { ceil_h = 256 }))
    grid[2][3]:set_base_area(make_area("floor", { ceil_h = 400, no_methods = true }))
    grid[2][2]:set_base_area(host)
    local R = {
      name = "STOREY_ROOM_EXPOSURE", is_story_room = true,
      story_index = 1, ground_datum = 0, floor_h = 192, ceil_h = 320,
      cells = {}, story_chunks = { floor = {}, ceil = {}, liquid = {} },
      story_edges = { floor = {}, ceil = {} },
    }
    local level = {
      rooms = {}, areas = { host },
      storeys = { rooms = { R }, links = {}, towers = {} },
    }
    add_story_cell(R, grid[2][2], host, 192, 320)
    TAK4_VERTICAL.index(level, grid)
    assert(level.tak4_seeds == grid)
    assert(R.exposure, "index must refresh story exposure metadata")
    assert(R.exposure.dirs[4] == "open", "void neighbour should be open")
    assert(R.exposure.dirs[6] == "yard", "outdoor neighbour should be yard")
    assert(R.exposure.dirs[2] == nil, "sealed low neighbour should be sealed")
    assert(R.exposure.dirs[8] == "open", "tall open hall should be open")
    assert(R.exposure.has_open and R.exposure.has_yard and not R.exposure.has_sky)
    assert(R.has_open_edges and R.has_yard_edges and not R.has_sky_edges)
    assert(R.cell_count == 1 and R.svolume == 1)
    assert(TAK4_ROOMS.window_eligible(level, R, 4) == true)
    assert(TAK4_ROOMS.window_eligible(level, R, 6) == true)
    assert(TAK4_ROOMS.window_eligible(level, R, 8) == true)
    assert(TAK4_ROOMS.window_eligible(level, R, 2) == false)
    local any, _ = TAK4_STORY_CONTEXT.window_eligible(R)
    assert(any == true)
    local ctx = TAK4_STORY_CONTEXT.for_room(level, R, { grid = grid })
    assert(ctx:window_eligible(6) == true)
    local eligible, kind = ctx:window_eligible(2)
    assert(eligible == false and kind == nil)
    -- Explicit context/grid exposure works even without LEVEL.tak4_seeds.
    local saved_grid = level.tak4_seeds
    level.tak4_seeds = nil
    local exp = TAK4_ROOMS.exposure(level, R, ctx)
    assert(exp.dirs[4] == "open" and exp.dirs[6] == "yard"
      and exp.dirs[2] == nil and exp.dirs[8] == "open")
    level.tak4_seeds = saved_grid
  end

  -- 4. V.build structural behavior: no direct room-shell emission, slots and
  -- story containers published, shared story chunk render emits once.
  do
    if not table.set_class then
      table.set_class = function(child, parent)
        child.__parent = parent
        setmetatable(child, {
          __index = function(t, k)
            if t.__parent then return t.__parent[k] end
          end,
          __tostring = function(t) return t.name or tostring(t) end,
        })
      end
    end
    MEZZANINE = MEZZANINE or { slab = 48 }
    PARAM = PARAM or {}
    if not ob_param_or then
      function ob_param_or(_, default) return default end
    end
    if not ROOM_CLASS then dofile("scripts/room.lua") end
    if not TAK4_STOREYS then dofile("scripts/storeys_4TAK.lua") end
    if not gui then
      gui = { printf = function() end, debugf = function() end }
    end

    local emitted = { slab = 0, walls = 0 }
    local saved_geometry = TAK4_GEOMETRY
    TAK4_GEOMETRY = {
      slab = function() emitted.slab = emitted.slab + 1 end,
      build_walls = function() emitted.walls = emitted.walls + 1 end,
    }
    local saved_trans = Trans
    Trans = Trans or {
      box_transform = function(x1, y1, x2, y2, z, dir)
        return { x1 = x1, y1 = y1, x2 = x2, y2 = y2, z = z, dir = dir }
      end,
    }

    local grid = make_grid(4, 2)
    local host_area = make_area("floor", { floor_h = 0, ceil_h = 800 })
    local host = {
      id = 1, name = "ROOM_1", areas = { host_area },
      theme = { walls = { "w" } }, main_tex = "w",
    }
    host_area.room = host
    for sx = 1, 4 do
      for sy = 1, 2 do grid[sx][sy]:set_base_area(host_area) end
    end
    local level = { rooms = { host }, areas = { host_area }, ids = {} }
    local plate = {
      id = 1, floor_h = 192, slab_bottom = 144,
      stair_width = 192, stair_steps = 12,
      x1 = 0, y1 = 0, x2 = 512, y2 = 256,
      seeds = {},
    }
    local plan = {
      A = host_area, base = 0, top = 336, full_top = 336,
      level = 1, dir = 2, wing = true, center = 192,
      rx1 = 1, ry1 = 1, rx2 = 4, ry2 = 2,
      exits = { [2] = {} },
      shell_materials = { wall = "w", floor = "f", ceil = "c" },
    }
    TAK4_STOREYS.build(level, grid, plate, plan, "w")
    assert(emitted.slab == 0 and emitted.walls == 0,
      "V.build must not emit room-shell walls/slabs directly")

    local entry = assert(plate.entry)
    local wing = assert(plan.exit_room)
    assert(entry ~= wing)
    assert(plate.connector and plate.connector.kind == "stair")
    assert(plate.door and plate.door.kind == "door"
      and plate.door.from == entry and plate.door.to == wing)
    assert(level.story_rooms and #level.story_rooms == 3)
    assert(entry.story_chunks.floor[1].slot == "plate_slab")
    assert(entry.story_chunks.floor[1].slab == plate.slab_slot)
    assert(plate.slab_slot.x1 == 0 and plate.slab_slot.x2 == 512
      and plate.slab_slot.z1 == 144 and plate.slab_slot.z2 == 192)
    assert(#plate.story_shell.walls > 0)
    assert(#plate.story_shell.cells == 8, "shell must expose every plate cell")
    assert(plate.story_shell.stair_cuts and #plate.story_shell.stair_cuts == 1
      and plate.story_shell.stair_cuts[1].dir == plan.dir,
      "shell must publish stair cut intervals")
    local has_decorable_wall = false
    for _, w in ipairs(plate.story_shell.walls) do
      if not w.plain then has_decorable_wall = true end
    end
    assert(has_decorable_wall, "full-height story walls keep shared prefab dressing")
    assert(#entry.story_chunks.floor == 1 and #entry.story_chunks.ceil == 1)
    assert(#wing.story_chunks.floor == 1 and #wing.story_chunks.ceil == 1)
    assert(next(entry.story_edges.floor) ~= nil)
    assert(next(wing.story_edges.floor) ~= nil)
    local has_door = false
    for _, byline in pairs(entry.story_edges.floor) do
      for _, bucket in pairs(byline) do
        if bucket.doors and #bucket.doors > 0 then has_door = true end
      end
    end
    assert(has_door, "story_edges should include the wing door")
    assert(entry.exposure and entry.exposure.dirs)
    assert(host.story_chunks and next(host.story_chunks.floor) == nil,
      "base room story containers stay empty")

    -- Stage D1: V.build publishes normal link records (R1/R2,
    -- other_room) into story conns and prepares ordinary story metadata
    -- without rewriting the base host graph.
    assert(plate.connector.R1 == host and plate.connector.R2 == entry
      and plate.connector.from == host and plate.connector.to == entry)
    assert(plate.connector:other_room(entry) == host
      and plate.connector:other_room(host) == entry)
    assert(plate.door.R1 == entry and plate.door.R2 == wing
      and plate.door:other_room(entry) == wing)
    assert(host.conns == nil or #host.conns == 0,
      "base host conns are not rewritten by story stairs")
    assert(host.story_role == nil and host.tak4_budget == nil
      and host.cell_count == nil and host.cells == nil)
    local entry_has_stair, entry_has_door = false, false
    for _,C in ipairs(entry.conns) do
      if C == plate.connector then entry_has_stair = true end
      if C == plate.door then entry_has_door = true end
    end
    assert(entry_has_stair and entry_has_door)
    local wing_has_door = false
    for _,C in ipairs(wing.conns) do
      if C == plate.door then wing_has_door = true end
    end
    assert(wing_has_door)
    assert(entry.is_entry and entry.story_role == "entry"
      and wing.is_wing and wing.story_role == "wing")
    assert(entry.cell_count == 4 and entry.svolume == 4)
    assert(entry.tak4_budget and entry.tak4_budget.items >= 1
      and wing.tak4_budget and wing.tak4_budget.monsters >= 1)
    assert(entry.theme == host.theme and entry.main_tex == host.main_tex)
    assert(TAK4_ROOMS.room_links(level, host)[1] == plate.connector,
      "base host sees the stair through the unified room-link view")
    assert(#TAK4_ROOMS.all_links(level) == 2)

    -- Shared story renderer emits the plate slab + wall shell exactly once.
    local rendered = { slabs = {}, walls = {} }
    TAK4_GEOMETRY = {
      slab = function(L, T, w, f, c)
        table.insert(rendered.slabs, { T = T, w = w, f = f, c = c })
      end,
      build_walls = function(L, area, walls)
        table.insert(rendered.walls, { area = area, walls = walls })
      end,
    }
    local ctx = TAK4_STORY_CONTEXT.for_room(level, entry, { grid = grid })
    TAK4_STORY_CONTEXT.render_chunk(level, entry.story_chunks.floor[1], ctx)
    local function count_structural_slabs()
      local n = 0
      for _, s in ipairs(rendered.slabs) do
        if s.T.fitted_z == 48 then n = n + 1 end
      end
      return n
    end
    local function count_trim_slabs()
      local n = 0
      for _, s in ipairs(rendered.slabs) do
        if s.T.fitted_z == 1 and s.w == "tak4_base_trim" then n = n + 1 end
      end
      return n
    end
    assert(count_structural_slabs() == 1 and #rendered.walls == 1)
    assert(count_trim_slabs() > 0,
      "story floor/ceiling surface pass must add trimmed inlays")
    local slab
    for _, s in ipairs(rendered.slabs) do
      if s.T.fitted_z == 48 then slab = s end
    end
    assert(slab.T.x1 == 0 and slab.T.y1 == 0 and slab.T.x2 == 512
      and slab.T.y2 == 256 and slab.T.z == 144 and slab.T.fitted_z == 48)
    assert(slab.w == "w" and slab.f == "f" and slab.c == "c")
    assert(rendered.walls[1].area.room == entry)
    assert(#rendered.walls[1].walls == #plate.story_shell.walls)
    -- Wing floor/ceiling chunks and entry ceiling chunk do not duplicate the
    -- plate slab/walls, but each chunk adds its own surface trim/content.
    local wing_ctx = TAK4_STORY_CONTEXT.for_room(level, wing, { grid = grid })
    local trim_before = count_trim_slabs()
    TAK4_STORY_CONTEXT.render_chunk(level, wing.story_chunks.floor[1], wing_ctx)
    TAK4_STORY_CONTEXT.render_chunk(level, entry.story_chunks.ceil[1], ctx)
    assert(count_structural_slabs() == 1 and #rendered.walls == 1)
    assert(count_trim_slabs() > trim_before)
    local trims_after = count_trim_slabs()
    TAK4_STORY_CONTEXT.render_chunk(level, wing.story_chunks.floor[1], wing_ctx)
    assert(count_trim_slabs() == trims_after,
      "surface content emission must be idempotent per chunk")

    TAK4_GEOMETRY = saved_geometry
    Trans = saved_trans
  end

  -- 5. Stage B2: story prefab/material/skinning parity through the shared
  -- pipeline. Exposed story boundary edges get windows, sealed/lintel/stair
  -- edges do not, door links get non-blocking arch frames, and the shared
  -- slab/build_walls/Fab_pick/Fabricate path is used without global SEEDS.
  do
    local saved_geometry = TAK4_GEOMETRY
    local saved_trans = Trans
    local saved_prefabs = rawget(_G, "PREFABS")
    local saved_fab_pick = rawget(_G, "Fab_pick")
    local saved_fabricate = rawget(_G, "Fabricate")
    local saved_w, saved_h = SEED_W, SEED_H

    local grid = make_grid(5, 5)
    local host_area = make_area("floor", { floor_h = 0, ceil_h = 640 })
    local host = {
      id = 1, name = "ROOM_1", areas = { host_area },
      theme = { walls = { "wallx" }, window_groups = { square = 100 } },
      main_tex = "wallx",
    }
    host_area.room = host
    host_area.zone = { window_group = "square" }
    local sealed = make_area("floor", { floor_h = 0, ceil_h = 256 })
    local void = make_area("void", { ceil_h = 0 })
    local yard = make_area("floor", { is_outdoor = true, ceil_h = 256 })
    for _, sx in ipairs({ 2, 3 }) do
      for _, sy in ipairs({ 2, 3 }) do
        grid[sx][sy]:set_base_area(host_area)
      end
      grid[sx][1]:set_base_area(sealed)
      grid[sx][4]:set_base_area(sealed)
    end
    grid[1][2]:set_base_area(void)
    grid[1][3]:set_base_area(void)
    grid[4][2]:set_base_area(yard)
    grid[4][3]:set_base_area(yard)

    local R = {
      id = 7, name = "STOREY_ROOM_7", is_story_room = true,
      story_index = 1, ground_datum = 0, floor_h = 192, ceil_h = 336,
      cells = {}, story_chunks = { floor = {}, ceil = {}, liquid = {} },
      story_edges = { floor = {}, ceil = {} },
    }
    local other = {
      id = 8, name = "STOREY_ROOM_8", is_story_room = true,
      story_index = 1, ground_datum = 0, floor_h = 192, ceil_h = 336,
      cells = {}, story_chunks = { floor = {}, ceil = {}, liquid = {} },
      story_edges = { floor = {}, ceil = {} },
    }
    local cells = {}
    for _, sx in ipairs({ 2, 3 }) do
      for _, sy in ipairs({ 2, 3 }) do
        local cell = add_story_cell(R, grid[sx][sy], host_area, 192, 336)
        cells[#cells + 1] = cell
      end
    end
    local function cell_at(sx, sy)
      for _, c in ipairs(cells) do
        if c.sx == sx and c.sy == sy then return c end
      end
    end
    local mats = { wall = "wallx", floor = "floorx", ceil = "ceilx" }
    local x, y, X, Y = 128, 128, 384, 384
    local floors = {
      x1 = x, y1 = y, x2 = X, y2 = Y, z1 = 144, z2 = 192,
      wall = "wallx", floor = "floorx", ceil = "ceilx",
    }
    local walls = {
      { dir = 2, outside = y + 8, u1 = x + 8, u2 = X - 8, z1 = 192, z2 = 336,
        plain = false, material = "wallx", room = R, key = "top" },
      { dir = 8, outside = Y - 8, u1 = x + 8, u2 = X - 8, z1 = 192, z2 = 336,
        plain = false, material = "wallx", room = R, key = "bottom" },
      { dir = 4, outside = x + 8, u1 = y + 8, u2 = Y - 8, z1 = 192, z2 = 336,
        plain = false, material = "wallx", room = R, key = "west" },
      { dir = 6, outside = X - 8, u1 = y + 8, u2 = Y - 8, z1 = 192, z2 = 336,
        plain = false, material = "wallx", room = R, key = "east" },
    }
    local openings = {
      -- Blocks only the north-west (sy2) window candidate on the west wall.
      { dir = 4, line = x + 8, u1 = 220, u2 = 260 },
    }
    local stair_cuts = {
      -- Blocks only the south-east (sy3) window candidate on the east wall.
      { dir = 6, line = X - 8, u1 = 256, u2 = 384 },
    }
    local door = {
      kind = "door", dir = 2, line = y + 8, center = 256, width = 192,
      from = R, to = other, floor_h = 192,
    }
    local shell = {
      walls = walls, slab = floors, materials = mats, openings = openings,
      doors = { door }, stair_cuts = stair_cuts, cells = cells,
    }
    TAK4_STORY_CONTEXT.populate({
      rooms = { host, R, other }, areas = { host_area }, ids = {},
      tak4_seeds = grid, tak4_seed_w = 5, tak4_seed_h = 5,
    }, R, {
      grid = grid, grid_w = 5, grid_h = 5, materials = mats,
      host_area = host_area, walls = walls, openings = openings,
      doors = { door }, slab_slot = floors, shell = shell, primary = true,
    })
    local level = {
      rooms = { host }, areas = { host_area }, ids = {},
      tak4_seeds = grid, tak4_seed_w = 5, tak4_seed_h = 5,
    }
    local ctx = TAK4_STORY_CONTEXT.for_room(level, R, {
      grid = grid, grid_w = 5, grid_h = 5, materials = mats,
      host_area = host_area,
    })
    TAK4_STORY_CONTEXT.refresh_exposure(level, R, ctx)
    assert(R.exposure.cell_dirs, "per-cell exposure metadata missing")
    local west_cell = cell_at(2, 2)
    local east_cell = cell_at(3, 2)
    assert(R.exposure.cell_dirs[west_cell][4] == "open")
    assert(R.exposure.cell_dirs[east_cell][6] == "yard")
    assert(R.exposure.cell_dirs[west_cell][2] == nil)
    assert(TAK4_STORY_CONTEXT.edge_window_eligible(ctx, west_cell, 4) == true)
    assert(TAK4_STORY_CONTEXT.edge_window_eligible(ctx, east_cell, 6) == true)
    assert(TAK4_STORY_CONTEXT.edge_window_eligible(ctx, west_cell, 2) == false)
    assert(TAK4_STORY_CONTEXT.edge_window_eligible(ctx, west_cell, 8) == false)
    -- Base rooms never receive exposure metadata / story window eligibility.
    TAK4_ROOMS.sync_story_collection(level)
    assert(host.exposure == nil and not TAK4_ROOMS.window_eligible(level, host, 4))

    local win_def = {
      name = "Test_Window", file = "window/test.map", kind = "window",
      where = "edge", deep = 16, over = 16, prob = 100, use_prob = 100,
      bound_z2 = 144,
    }
    local arch_def = {
      name = "Test_Arch", file = "door/test.map", kind = "arch",
      where = "edge", deep = 16, over = 16, prob = 100, use_prob = 100,
      bound_z2 = 144,
    }
    PREFABS = { Test_Window = win_def, Test_Arch = arch_def }
    local picks, fabricated, slabs, wall_calls = {}, {}, {}, {}
    Fab_pick = function(L, reqs, allow_none)
      picks[#picks + 1] = { reqs = reqs, allow_none = allow_none }
      if reqs.kind == "window" then return win_def end
      if reqs.kind == "arch" then return arch_def end
      return nil
    end
    Fabricate = function(L, room, def, T, skins)
      fabricated[#fabricated + 1] = {
        room = room, def = def, T = T, skin = skins and skins[1],
      }
    end
    TAK4_GEOMETRY = {
      slab = function(L, T, w, f, c)
        slabs[#slabs + 1] = { T = T, w = w, f = f, c = c }
      end,
      build_walls = function(L, area, list)
        wall_calls[#wall_calls + 1] = { area = area, walls = list }
      end,
    }
    Trans = {
      box_transform = function(x1, y1, x2, y2, z, dir)
        return { x1 = x1, y1 = y1, x2 = x2, y2 = y2, z = z, dir = dir }
      end,
    }
    _G.SEEDS, _G.SEED_W, _G.SEED_H = nil, nil, nil
    local original_walls = #shell.walls
    TAK4_STORY_CONTEXT.render_chunk(level, R.story_chunks.floor[1], ctx)

    local structural_slab_count, trim_slab_count = 0, 0
    for _, s in ipairs(slabs) do
      if s.T.fitted_z == 48 then
        structural_slab_count = structural_slab_count + 1
        assert(s.w == "wallx" and s.f == "floorx" and s.c == "ceilx",
          "story slab must use shared material pipeline")
      elseif s.T.fitted_z == 1 then
        trim_slab_count = trim_slab_count + 1
        assert(s.w == "tak4_base_trim" and s.f == "tak4_base_trim"
          and s.c == "tak4_base_trim",
          "story trim must use story theme trim material")
      end
    end
    assert(structural_slab_count == 1,
      "story slab must use shared material pipeline")
    assert(trim_slab_count > 0,
      "story floor chunk must emit trim/sink inlay material boxes")
    assert(#wall_calls == 1 and wall_calls[1].area.room == R)
    local cut_walls = wall_calls[1].walls
    assert(#cut_walls == 6 and #shell.walls == original_walls,
      "window openings should split only exposed wall runs")

    -- Only the two exposed, non-excluded cells produce window requests.
    local win_picks, arch_picks = {}, {}
    for _, p in ipairs(picks) do
      if p.reqs.kind == "window" then win_picks[#win_picks + 1] = p
      elseif p.reqs.kind == "arch" then arch_picks[#arch_picks + 1] = p end
    end
    assert(#win_picks == 2 and #arch_picks == 1,
      "expected two exposed story windows and one door frame")
    for _, p in ipairs(win_picks) do
      assert(p.reqs.where == "edge" and p.reqs.seed_w == 1)
      assert(p.reqs.seed_h == nil,
        "square story windows must keep edge-only requests")
      assert(p.reqs.group == "square", "theme window group must be respected")
      assert(p.reqs.height == 144)
    end
    assert(type(TAK4_STORY_CONTEXT.plan_shell(level, ctx, shell)) == "table")
    assert(#(shell._story_plan.diagonal_walls or {}) == 0,
      "square story cells must not emit diagonal wall pieces")
    assert(arch_picks[1].reqs.where == "edge"
      and arch_picks[1].reqs.seed_w == 2)

    local win_fabs, arch_fabs = {}, {}
    for _, f in ipairs(fabricated) do
      if f.def == win_def then win_fabs[#win_fabs + 1] = f
      elseif f.def == arch_def then arch_fabs[#arch_fabs + 1] = f end
      assert(f.room == R)
      assert(f.skin and f.skin.wall == "wallx"
        and f.skin.floor == "floorx" and f.skin.ceil == "ceilx"
        and f.skin.trim == "tak4_base_trim",
        "story prefab skin must carry story materials")
    end
    assert(#win_fabs == 2 and #arch_fabs == 1)
    local west_fab, east_fab
    for _, f in ipairs(win_fabs) do
      if f.T.x1 < f.T.x2 and f.T.z == 192 then
        if f.T.y1 == 264 and f.T.y2 == 368 then west_fab = f end
        if f.T.y1 == 144 and f.T.y2 == 248 then east_fab = f end
      end
    end
    assert(west_fab and west_fab.T.x1 == 120 and west_fab.T.x2 == 152,
      "west window fitted to wall centerline")
    assert(east_fab and east_fab.T.x1 == 360 and east_fab.T.x2 == 392,
      "east window fitted to wall centerline")
    local arch = arch_fabs[1]
    assert(arch.T.x1 == 128 and arch.T.x2 == 384
      and arch.T.y1 == 120 and arch.T.y2 == 152 and arch.T.z == 192,
      "arch frame spans 256 around the 192-wide door link")
    -- Door link record is never mutated or converted into a blocking door.
    assert(door.width == 192 and door.center == 256 and door.dir == 2
      and door.line == y + 8 and door.from == R and door.to == other)

    -- No cut wall piece covers either window interval at full height.
    for _, w in ipairs(cut_walls) do
      if w.dir == 4 then
        assert(not (w.u1 < 368 and w.u2 > 264), "west window wall gap")
      elseif w.dir == 6 then
        assert(not (w.u1 < 248 and w.u2 > 144), "east window wall gap")
      end
    end

    _G.SEED_W, _G.SEED_H = saved_w, saved_h
    TAK4_GEOMETRY = saved_geometry
    Trans = saved_trans
    PREFABS = saved_prefabs
    Fab_pick = saved_fab_pick
    Fabricate = saved_fabricate
  end

  -- 5b. Story door prefabs/func_door leaf parity: every 192-wide story door
  -- link selects a shared kind="door" prefab (not an arch-only frame),
  -- fabricates it through the shared pipeline at the link's center/line floor
  -- elevation and base edge-door orientation, keeps the 192-wide link intact,
  -- emits explicitly secret-flagged links with a secret prefab only when
  -- flagged (no automatic secret assignment), is idempotent on repeat render,
  -- and counts/logs through TAK4_STORY_CONTEXT.door_stats/summarize_doors.
  do
    local saved_geometry = TAK4_GEOMETRY
    local saved_trans = Trans
    local saved_prefabs = rawget(_G, "PREFABS")
    local saved_fab_pick = rawget(_G, "Fab_pick")
    local saved_fabricate = rawget(_G, "Fabricate")
    local saved_w, saved_h = SEED_W, SEED_H
    local saved_printf = type(gui) == "table" and gui.printf or nil

    local grid = make_grid(4, 4)
    local host_area = make_area("floor", { floor_h = 0, ceil_h = 640 })
    local host = {
      id = 1, name = "ROOM_1", areas = { host_area },
      theme = { name = "theme_doors" }, main_tex = "wallx",
    }
    host_area.room = host
    local sealed = make_area("floor", { floor_h = 0, ceil_h = 200 })
    for sx = 1, 4 do
      for sy = 1, 4 do
        if sx >= 2 and sx <= 3 and sy >= 2 and sy <= 3 then
          grid[sx][sy]:set_base_area(host_area)
        else
          grid[sx][sy]:set_base_area(sealed)
        end
      end
    end
    local R = {
      id = 7, name = "STOREY_ROOM_7", is_story_room = true,
      story_index = 1, ground_datum = 0, floor_h = 192, ceil_h = 336,
      cells = {}, story_chunks = { floor = {}, ceil = {}, liquid = {} },
      story_edges = { floor = {}, ceil = {} },
    }
    local other = {
      id = 8, name = "STOREY_ROOM_8", is_story_room = true,
      story_index = 1, ground_datum = 0, floor_h = 192, ceil_h = 336,
      cells = {}, story_chunks = { floor = {}, ceil = {}, liquid = {} },
      story_edges = { floor = {}, ceil = {} },
    }
    local cells = {}
    for sx = 2, 3 do
      for sy = 2, 3 do
        cells[#cells + 1] = add_story_cell(R, grid[sx][sy], host_area, 192, 336)
      end
    end
    local mats = { wall = "wallx", floor = "floorx", ceil = "ceilx" }
    local x, y, X, Y = 128, 128, 384, 384
    local floors = {
      x1 = x, y1 = y, x2 = X, y2 = Y, z1 = 144, z2 = 192,
      wall = "wallx", floor = "floorx", ceil = "ceilx",
    }
    local door_normal = {
      kind = "door", dir = 2, line = y + 8, center = 256, width = 192,
      from = R, to = other, floor_h = 192,
    }
    local door_secret = {
      kind = "door", dir = 6, line = X - 8, center = 256, width = 192,
      from = R, to = other, floor_h = 192, is_secret = true,
    }
    local shell = {
      walls = {}, slab = floors, materials = mats, openings = {},
      doors = { door_normal, door_secret }, stair_cuts = {}, cells = cells,
    }
    local level = {
      id = 88, rooms = { host }, areas = { host_area }, ids = {},
      tak4_seeds = grid, tak4_seed_w = 4, tak4_seed_h = 4,
    }
    TAK4_STORY_CONTEXT.populate(level, R, {
      grid = grid, grid_w = 4, grid_h = 4, materials = mats,
      host_area = host_area, walls = {}, openings = {},
      doors = { door_normal, door_secret }, slab_slot = floors,
      shell = shell, primary = true,
    })
    local ctx = TAK4_STORY_CONTEXT.for_room(level, R, {
      grid = grid, grid_w = 4, grid_h = 4, materials = mats,
      host_area = host_area,
    })
    -- Edge buckets preserve normal/secret door flags for future links.
    local nbucket = R.story_edges.floor[2][y + 8]
    assert(nbucket and nbucket.doors[1]
      and nbucket.doors[1].is_secret == false
      and nbucket.doors[1].secret == false)
    local sbucket = R.story_edges.floor[6][X - 8]
    assert(sbucket and sbucket.doors[1]
      and sbucket.doors[1].is_secret == true
      and sbucket.doors[1].secret == true)

    local door_def = {
      name = "Test_Door", file = "door/test.map", kind = "door",
      where = "edge", seed_w = 2, deep = 16, over = 16, bound_z2 = 144,
      door_action = "S1_OpenDoor", use_prob = 100,
    }
    local secret_def = {
      name = "Test_Secret_Door", file = "door/test_secret.map", kind = "door",
      where = "edge", seed_w = 2, deep = 16, over = 16, bound_z2 = 144,
      door_action = "S1_OpenDoor", use_prob = 100, secret = true,
    }
    local arch_def = {
      name = "Test_Arch", file = "door/arch.map", kind = "arch",
      where = "edge", seed_w = 2, deep = 16, over = 16, bound_z2 = 144,
      use_prob = 100,
    }
    PREFABS = {
      Test_Door = door_def, Test_Secret_Door = secret_def,
      Test_Arch = arch_def,
    }
    local picks, fabricated = {}, {}
    Fab_pick = function(L, reqs, allow_none)
      picks[#picks + 1] = { reqs = reqs, allow_none = allow_none }
      if reqs.kind == "door" then
        if reqs.secret == true then return secret_def end
        return door_def
      end
      return nil
    end
    Fabricate = function(L, room, def, T, skins)
      fabricated[#fabricated + 1] = {
        room = room, def = def, T = T, skin = skins and skins[1],
      }
    end
    TAK4_GEOMETRY = {
      slab = function(L, T, w, f, c) end,
      build_walls = function() end,
    }
    Trans = {
      box_transform = function(x1, y1, x2, y2, z, dir)
        return { x1 = x1, y1 = y1, x2 = x2, y2 = y2, z = z, dir = dir }
      end,
    }
    _G.SEEDS, _G.SEED_W, _G.SEED_H = nil, nil, nil
    TAK4_STORY_CONTEXT.render_chunk(level, R.story_chunks.floor[1], ctx)

    local door_picks, arch_picks = {}, {}
    for _, p in ipairs(picks) do
      if p.reqs.kind == "door" then door_picks[#door_picks + 1] = p
      elseif p.reqs.kind == "arch" then arch_picks[#arch_picks + 1] = p end
    end
    assert(#door_picks == 2 and #arch_picks == 0,
      "story door links must select door prefabs, not arch-only frames")
    local seen_normal, seen_secret = false, false
    for _, p in ipairs(door_picks) do
      assert(p.reqs.where == "edge" and p.reqs.seed_w == 2
        and p.reqs.height == 144)
      if p.reqs.secret == true then
        seen_secret = true
      else
        assert(p.reqs.secret == nil)
        seen_normal = true
      end
    end
    assert(seen_normal and seen_secret)

    local nfab, sfab
    for _, f in ipairs(fabricated) do
      assert(f.room == R)
      assert(f.def == door_def or f.def == secret_def)
      assert(f.skin and f.skin.wall == "wallx"
        and f.skin.floor == "floorx" and f.skin.ceil == "ceilx"
        and f.skin.trim == "tak4_base_trim",
        "story door prefab skin must carry story materials")
      if f.def == secret_def then sfab = f else nfab = f end
    end
    assert(#fabricated == 2 and nfab and sfab)
    assert(door_def.kind == "door" and door_def.door_action == "S1_OpenDoor")
    -- North link: 256-wide frame centered at x=256 on wall line y=136,
    -- floor elevation 192, base edge-door orientation 10-2=8.
    assert(nfab.T.x1 == 128 and nfab.T.x2 == 384
      and nfab.T.y1 == 120 and nfab.T.y2 == 152
      and nfab.T.z == 192 and nfab.T.dir == 8,
      "normal story door transform must center on the 192-wide link")
    assert(nfab.T.tak4_ceil == true and nfab.T.tak4_lintel == 336)
    -- East secret link: same 256x32 footprint on wall line x=376, orientation 4.
    assert(sfab.T.x1 == 360 and sfab.T.x2 == 392
      and sfab.T.y1 == 128 and sfab.T.y2 == 384
      and sfab.T.z == 192 and sfab.T.dir == 4,
      "secret story door keeps the same centered transform")
    assert(sfab.T.tak4_ceil == true and sfab.T.tak4_lintel == 336)

    local plan = shell._story_plan
    assert(plan and #plan.doors == 2 and #plan.frames == 0)
    assert(plan.doors[1].def == door_def
      and plan.doors[1].is_secret == false
      and plan.doors[1].secret == false)
    assert(plan.doors[2].def == secret_def
      and plan.doors[2].is_secret == true
      and plan.doors[2].secret == true)
    -- Link records stay intact: width 192, center/dir/line, no auto-secret.
    assert(door_normal.width == 192 and door_normal.center == 256
      and door_normal.dir == 2 and door_normal.line == y + 8
      and door_normal.from == R and door_normal.to == other
      and door_normal.is_secret == nil)
    assert(door_secret.width == 192 and door_secret.center == 256
      and door_secret.dir == 6 and door_secret.line == X - 8
      and door_secret.is_secret == true)
    assert(R.is_secret == nil and other.is_secret == nil,
      "explicit door secret flag must not auto-mark rooms")

    local dstats = TAK4_STORY_CONTEXT.door_stats(level)
    assert(dstats.doors == 2 and dstats.secret == 1
      and dstats.arch_frames == 0)
    local logged = {}
    gui.printf = function(fmt, ...)
      logged[#logged + 1] = string.format(fmt, ...)
    end
    assert(TAK4_STORY_CONTEXT.summarize_doors(level) == 2)
    assert((logged[#logged]:gsub("%s+$", "")) ==
      "4TAK story doors: doors=2 secret=1 arch_frames=0")

    -- Repeat render/render_openings must not duplicate picks, prefabs or stats.
    local npicks, nfabs = #picks, #fabricated
    TAK4_STORY_CONTEXT.render_chunk(level, R.story_chunks.floor[1], ctx)
    TAK4_STORY_CONTEXT.render_openings(level, ctx, shell, plan)
    assert(#picks == npicks and #fabricated == nfabs,
      "story door emission must be idempotent")
    assert(TAK4_STORY_CONTEXT.door_stats(level).doors == 2
      and TAK4_STORY_CONTEXT.door_stats(level).secret == 1)

    -- Base adapter/rooms stay untouched and never claim a story door plan.
    assert(host.entities == nil and host.story_role == nil
      and (host.story_chunks == nil
        or next(host.story_chunks.floor or {}) == nil))
    local bctx = TAK4_STORY_CONTEXT.base(level, host, {
      grid = grid, grid_w = 4, grid_h = 4,
    })
    local bp = TAK4_STORY_CONTEXT.plan_shell(level, bctx, nil)
    assert(#(bp.doors or {}) == 0 and #(bp.frames or {}) == 0)
    assert(TAK4_STORY_CONTEXT.render_openings(level, bctx, nil) == nil)

    _G.SEED_W, _G.SEED_H = saved_w, saved_h
    TAK4_GEOMETRY = saved_geometry
    Trans = saved_trans
    PREFABS = saved_prefabs
    Fab_pick = saved_fab_pick
    Fabricate = saved_fabricate
    if type(gui) == "table" then gui.printf = saved_printf end
  end

  -- 6. Story floor/ceiling content: trim/sink bands, floor prefab footprint,
  -- ceiling lighting/fixtures through the shared bounded 4TAK_LIGHT helper,
  -- isolated deterministic surface streams, and guard/footprint validation.
  do
    local saved_geometry = TAK4_GEOMETRY
    local saved_trans = Trans
    local saved_prefabs = rawget(_G, "PREFABS")
    local saved_fab_pick = rawget(_G, "Fab_pick")
    local saved_fabricate = rawget(_G, "Fabricate")
    local saved_game = rawget(_G, "GAME")
    local saved_rand = rawget(_G, "rand")
    local saved_light = rawget(_G, "TAK4_LIGHT")
    local saved_push = rawget(_G, "Ambient_push")
    local saved_pop = rawget(_G, "Ambient_pop")
    local saved_w, saved_h = SEED_W, SEED_H

    if not TAK4_LIGHT then dofile("scripts/prefab_4TAK.lua") end
    if not TAK4_ROOMS.sync_story_collection then
      -- test_vertical-style stub already loaded; no-op when present
    end

    local grid = make_grid(6, 5)
    local host_area = make_area("floor", { floor_h = 0, ceil_h = 960 })
    local host = {
      id = 1, name = "ROOM_1", areas = { host_area },
      theme = { name = "theme_surface", ceil_light_prob = 100 },
      main_tex = "wallx", floor_mat = "floorx", ceil_mat = "ceilx",
    }
    host_area.room = host
    for sx = 2, 5 do
      for sy = 2, 3 do grid[sx][sy]:set_base_area(host_area) end
    end
    local level = {
      id = 77, name = "SURFACE_TEST", rooms = { host }, areas = { host_area },
      ids = {}, tak4_seeds = grid, tak4_seed_w = 6, tak4_seed_h = 5,
      theme_name = "4TAKbase", light_group = { blue = 1 },
    }
    local R = {
      id = 7, name = "STOREY_ROOM_7", is_story_room = true,
      story_index = 1, ground_datum = 0, floor_h = 192, ceil_h = 336,
      cells = {}, story_chunks = { floor = {}, ceil = {}, liquid = {} },
      story_edges = { floor = {}, ceil = {} }, host = host,
      theme = host.theme,
      tak4_budget = { dressing = 3, units = 2, eligible = true,
        items = 1, monsters = 2, secrets = 0 },
      tak4_budget_used = { items = 0, monsters = 0, secrets = 0, dressing = 0 },
    }
    level.story_rooms = { host, R }
    level.storeys = { rooms = { R }, links = {}, towers = {} }
    local cells = {}
    for sx = 2, 5 do
      for sy = 2, 3 do
        cells[#cells + 1] = add_story_cell(R, grid[sx][sy], host_area, 192, 336)
      end
    end
    local x, y, X, Y = 128, 128, 640, 384
    local mats = { wall = "wallx", floor = "floorx", ceil = "ceilx" }
    local floors = {
      x1 = x, y1 = y, x2 = X, y2 = Y, z1 = 144, z2 = 192,
      wall = "wallx", floor = "floorx", ceil = "ceilx",
    }
    local walls = {
      { dir = 2, outside = y + 8, u1 = x + 8, u2 = X - 8, z1 = 192, z2 = 336,
        plain = false, material = "wallx", room = R, key = "top" },
      { dir = 8, outside = Y - 8, u1 = x + 8, u2 = X - 8, z1 = 192, z2 = 336,
        plain = false, material = "wallx", room = R, key = "bottom" },
      { dir = 4, outside = x + 8, u1 = y + 8, u2 = Y - 8, z1 = 192, z2 = 336,
        plain = false, material = "wallx", room = R, key = "west" },
      { dir = 6, outside = X - 8, u1 = y + 8, u2 = Y - 8, z1 = 192, z2 = 336,
        plain = false, material = "wallx", room = R, key = "east" },
    }
    local door = {
      kind = "door", dir = 6, line = X - 8, center = 256, width = 192,
      from = R, to = host, floor_h = 192,
    }
    local stair_cuts = {
      { dir = 2, line = y + 8, u1 = 384, u2 = 576 },
    }
    local shell = {
      walls = walls, slab = floors, materials = mats, openings = {},
      doors = { door }, stair_cuts = stair_cuts, cells = cells,
    }
    TAK4_STORY_CONTEXT.populate(level, R, {
      grid = grid, grid_w = 6, grid_h = 5, materials = mats,
      host_area = host_area, walls = walls, openings = {},
      doors = { door }, stair_cuts = stair_cuts, slab_slot = floors,
      shell = shell, primary = true,
    })
    assert(R.story_chunks.floor[1] and R.story_chunks.ceil[1])

    local ceil_def = {
      name = "TAK4_Ceiling_Twin", kind = "fixture", where = "point",
      file = "architecture/ceiling_twin.map", _ceil_top = 12,
    }
    local blue_def = {
      name = "TAK4_Light_Blue", kind = "light", where = "point",
      file = "light/4TAK_light_blue.map", size = 32, light_color = "blue",
    }
    local hanging_def = {
      name = "TAK4_Light_Hanging", kind = "light", where = "point",
      file = "light/4TAK_hanging.map", size = 32, light_color = "white",
      _ceil_top = 128,
    }
    local floor_def = {
      name = "Test_Floor_Content", kind = "decor", where = "point",
      size = 64, _tak4_bbox = { x1 = 0, y1 = 0, x2 = 96, y2 = 48,
        z1 = 0, z2 = 60 },
    }
    PREFABS = {
      TAK4_Ceiling_Twin = ceil_def, Test_Light_Blue = blue_def,
      Test_Hanging = hanging_def, Test_Floor_Content = floor_def,
    }
    GAME = { format = "4TAK" }

    local picks, fabs, slabs, walls_called, stream_keys = {}, {}, {}, {}, {}
    local light_calls = 0
    Fab_pick = function(L, reqs, allow_none)
      picks[#picks + 1] = {
        kind = reqs.kind, size = reqs.size,
        color = reqs.light_color, height = reqs.height,
      }
      if reqs.kind == "decor" then return floor_def end
      if reqs.kind == "light" then
        light_calls = light_calls + 1
        if light_calls == 1 then return hanging_def end
        return blue_def
      end
      return nil
    end
    Fabricate = function(L, room, def, T, skins)
      fabs[#fabs + 1] = { room = room, def = def, T = T,
        skin = skins and skins[1] }
    end
    TAK4_GEOMETRY = {
      slab = function(L, T, w, f, c)
        slabs[#slabs + 1] = { T = T, w = w, f = f, c = c }
      end,
      build_walls = function(L, area, list)
        walls_called[#walls_called + 1] = { area = area, walls = list }
      end,
    }
    Trans = {
      box_transform = function(x1, y1, x2, y2, z, dir)
        return { x1 = x1, y1 = y1, x2 = x2, y2 = y2, z = z, dir = dir }
      end,
      spot_transform = function(px, py, pz, dir)
        local angles = { [2] = 0, [8] = 180, [4] = 270, [6] = 90 }
        return { add_x = px, add_y = py, add_z = pz,
          rotate = angles[dir or 2] or 0, dir = dir or 2 }
      end,
    }
    rand = {
      with_stream = function(key, fn)
        stream_keys[#stream_keys + 1] = key
        return fn()
      end,
      odds = function() return true end,
      key_by_probs = function(tab)
        local keys = {}
        for k in pairs(tab) do keys[#keys + 1] = k end
        table.sort(keys, function(a, b) return tostring(a) < tostring(b) end)
        return keys[1]
      end,
    }
    Ambient_push = function() end
    Ambient_pop = function() end
    _G.SEEDS, _G.SEED_W, _G.SEED_H = nil, nil, nil

    local ctx = TAK4_STORY_CONTEXT.for_room(level, R, {
      grid = grid, grid_w = 6, grid_h = 5, materials = mats,
      host_area = host_area,
    })
    local guards = TAK4_STORY_CONTEXT.room_guards(level, R)
    local saw_door, saw_stair = false, false
    for _, g in ipairs(guards) do
      if g.kind == "door" then saw_door = true end
      if g.kind == "stair" then saw_stair = true end
    end
    assert(saw_door and saw_stair, "shared room guards missing mouths")

    -- Floor render: structural slab + trim/sink bands + floor content prefab.
    TAK4_STORY_CONTEXT.render_chunk(level, R.story_chunks.floor[1], ctx)
    local floor_plan = assert(R.story_chunks.floor[1]._story_surface_plan)
    local saw_surface_key = false
    for _, k in ipairs(stream_keys) do
      if k:find("^tak4%-story%-surface:") then saw_surface_key = true end
    end
    assert(saw_surface_key,
      "story surface render must use an isolated deterministic stream")
    assert(#floor_plan.trims > 0, "floor trim/sink bands missing")
    for _, b in ipairs(floor_plan.trims) do
      assert(b.z1 == 192 and b.z2 == 193, "floor trim height mismatch")
      assert(math.abs((b.x2 - b.x1) - 12) < 0.01 or
        math.abs((b.y2 - b.y1) - 12) < 0.01, "floor trim band width")
      assert(b.material == "tak4_base_trim")
      for _, g in ipairs(guards) do
        assert(not TAK4_STORY_CONTEXT.rect_intersects(b, g),
          "floor trim must stay clear of door/stair/solid guards")
      end
    end
    assert(#floor_plan.content == 1, "floor content prefab not selected")
    local fc = floor_plan.content[1]
    assert(fc.def == floor_def)
    assert(fc.x1 >= x and fc.x2 <= X and fc.y1 >= y and fc.y2 <= Y)
    for _, c in ipairs(cells) do
      local S = c.seed
      local mx, my = S.mid_x or ((S.x1 + S.x2) / 2),
                    S.mid_y or ((S.y1 + S.y2) / 2)
      assert(not (fc.x1 <= mx and fc.x2 >= mx and
        fc.y1 <= my and fc.y2 >= my),
        "floor content prefab must not cover a cell center probe")
    end
    for _, g in ipairs(guards) do
      assert(not TAK4_STORY_CONTEXT.rect_intersects(fc, g),
        "floor content prefab overlaps guard")
    end
    assert(R.tak4_budget_used.dressing == 1 and R.entities == 1,
      "rendered floor content should consume one dressing budget slot")
    assert(#R._tak4_surface_rects == 1
      and R._tak4_surface_rects[1].def == floor_def)
    local floor_fab
    for _, f in ipairs(fabs) do
      if f.def == floor_def then floor_fab = f end
    end
    assert(floor_fab and floor_fab.room == R
      and floor_fab.T.add_z == 192
      and floor_fab.skin.floor == "floorx"
      and floor_fab.skin.ceil == "ceilx"
      and floor_fab.skin.trim == "tak4_base_trim")
    local struct_slab, trim_slabs = 0, 0
    for _, s in ipairs(slabs) do
      if s.T.fitted_z == 48 then
        struct_slab = struct_slab + 1
        assert(s.w == "wallx" and s.f == "floorx" and s.c == "ceilx")
      elseif s.T.fitted_z == 1 then
        trim_slabs = trim_slabs + 1
        assert(s.w == "tak4_base_trim" and s.f == "tak4_base_trim"
          and s.c == "tak4_base_trim")
      end
    end
    assert(struct_slab == 1 and trim_slabs == #floor_plan.trims)
    local fab_n, slab_n, key_n = #fabs, #slabs, #stream_keys
    TAK4_STORY_CONTEXT.render_chunk(level, R.story_chunks.floor[1], ctx)
    assert(#fabs == fab_n and #slabs == slab_n and #stream_keys == key_n,
      "floor surface render must be idempotent")

    -- Ceiling render: ceiling trim + shared ceiling fixture/light selection.
    TAK4_STORY_CONTEXT.render_chunk(level, R.story_chunks.ceil[1], ctx)
    local ceil_plan = assert(R.story_chunks.ceil[1]._story_surface_plan)
    assert(#ceil_plan.trims > 0, "ceiling trim bands missing")
    for _, b in ipairs(ceil_plan.trims) do
      assert(b.z1 == 335 and b.z2 == 336, "ceiling trim height mismatch")
      assert(b.material == "tak4_base_trim")
      for _, g in ipairs(guards) do
        assert(not TAK4_STORY_CONTEXT.rect_intersects(b, g),
          "ceiling trim must stay clear of guards")
      end
    end
    assert(light_calls >= 2,
      "incompatible hanging light must be rejected before flush fixture")
    assert(#ceil_plan.lights >= 1 and #ceil_plan.lights <= 2,
      "story ceiling light budget/placement mismatch")
    assert(#R._tak4_lights == #ceil_plan.lights)
    for _, l in ipairs(R._tak4_lights) do
      assert(l.room == nil and l.story_room == R)
      assert(l.def == ceil_def, "story lights must resolve to flush fixture")
      assert(l.T.tak4_tint == "blue" and l.T.tak4_throw == 144)
      assert(l.T.add_z == 324 and l.T.add_z >= 192 + 128,
        "ceiling fixture must hang flush below the story ceiling")
      for _, g in ipairs(guards) do
        local lr = { x1 = l.x - 32, y1 = l.y - 32,
          x2 = l.x + 32, y2 = l.y + 32 }
        assert(not TAK4_STORY_CONTEXT.rect_intersects(lr, g),
          "ceiling fixture footprint overlaps guard")
      end
    end
    local light_fabs = 0
    for i = fab_n + 1, #fabs do
      local f = fabs[i]
      if f.def == ceil_def then
        light_fabs = light_fabs + 1
        assert(f.room == R and f.skin.ceil == "ceilx")
      end
    end
    assert(light_fabs == #ceil_plan.lights)
    local ceil_slab_n, ceil_key_n = #slabs, #stream_keys
    TAK4_STORY_CONTEXT.render_chunk(level, R.story_chunks.ceil[1], ctx)
    assert(#slabs == ceil_slab_n and #stream_keys == ceil_key_n
      and #R._tak4_lights == #ceil_plan.lights,
      "ceiling surface render must be idempotent")
    assert(R.entities == 1,
      "ceiling trim/lights must not change entity/dressing counts")

    -- Footprint/height validators: tall, oversized and center-covering kits.
    local tall_def = {
      name = "Test_Tall", kind = "decor", where = "point", size = 64,
      _tak4_bbox = { x1 = 0, y1 = 0, x2 = 64, y2 = 64, z1 = 0, z2 = 160 },
    }
    local huge_def = {
      name = "Test_Huge", kind = "decor", where = "point", size = 512,
      _tak4_bbox = { x1 = 0, y1 = 0, x2 = 400, y2 = 400, z1 = 0, z2 = 80 },
    }
    local square_def = {
      name = "Test_Square128", kind = "decor", where = "point", size = 128,
      _tak4_bbox = { x1 = 0, y1 = 0, x2 = 128, y2 = 128, z1 = 0, z2 = 80 },
    }
    assert(TAK4_STORY_CONTEXT.find_prefab_spot(level, R, tall_def, {
      guards = guards, pad = 8, ctx = ctx }) == nil,
      "tall prop kit must be rejected below story clearance")
    assert(TAK4_STORY_CONTEXT.find_prefab_spot(level, R, huge_def, {
      guards = guards, pad = 8, ctx = ctx }) == nil,
      "oversized prop kit must be rejected when footprint cannot fit")
    assert(TAK4_STORY_CONTEXT.find_prefab_spot(level, R, square_def, {
      guards = guards, pad = 8, ctx = ctx }) == nil,
      "prop kits must not cover story cell center probes")
    assert(#TAK4_STORY_CONTEXT.center_guards(R, 8) == #cells)
    assert(host.entities == nil and host.tak4_budget == nil
      and host.tak4_budget_used == nil
      and (host.story_chunks == nil or
           next(host.story_chunks.floor or {}) == nil),
      "story surface rendering must not mutate the base host")
    assert(_G.SEEDS == nil and _G.SEED_W == nil and _G.SEED_H == nil)

    _G.SEED_W, _G.SEED_H = saved_w, saved_h
    TAK4_GEOMETRY = saved_geometry
    Trans = saved_trans
    PREFABS = saved_prefabs
    Fab_pick = saved_fab_pick
    Fabricate = saved_fabricate
    GAME = saved_game
    rawset(_G, "rand", saved_rand)
    TAK4_LIGHT = saved_light or rawget(_G, "TAK4_LIGHT")
    Ambient_push, Ambient_pop = saved_push, saved_pop
  end

  -- 7. Real shared door prefab asset: TAK4_Door_1 parses to one func_door
  -- entity linked to a 192-wide leaf brush inside a 256-wide frame whose
  -- jambs leave the story passage clear, with the normal wait/speed/angle
  -- and door_action metadata used by base doorways.
  do
    if type(Fab_load_map) ~= "function" then
      dofile("scripts/prefab_4TAK.lua")
    end
    local saved_game = rawget(_G, "GAME")
    local saved_prefabs = rawget(_G, "PREFABS")
    local saved_gui = rawget(_G, "gui")
    local saved_key = rawget(_G, "Key_canonical_name")
    local saved_bit = rawget(_G, "bit")
    local saved_copy = rawget(table, "copy")
    local saved_deep = rawget(table, "deep_copy")
    local saved_tostr = rawget(table, "tostr")
    local saved_determine = rawget(_G, "Fab_determine_bbox")
    if not Fab_determine_bbox then
      function Fab_determine_bbox(fab)
        fab.bbox = { x1 = 0, y1 = 0, x2 = 0, y2 = 0, dx = 0, dy = 0,
                     z1 = 0, z2 = 0, dz = 0 }
      end
    end

    local function deep_copy(v)
      if type(v) ~= "table" then return v end
      local out = {}
      for k, x in pairs(v) do out[k] = deep_copy(x) end
      return out
    end
    if not table.copy then table.copy = deep_copy end
    if not table.deep_copy then table.deep_copy = deep_copy end
    if not table.tostr then table.tostr = function() return "{}" end end
    if not bit then
      bit = { band = function(a, b) return a & b end }
    end
    if not Key_canonical_name then
      Key_canonical_name = function(name) return name end
    end
    GAME = { format = "4TAK", cached_mapfabs = {} }
    gui = {
      debugf = function() end,
      printf = function() end,
      load_text_file = function(path)
        local f = assert(io.open(path, "rb"))
        local text = f:read("*a")
        f:close()
        return text
      end,
    }
    PREFABS = {}
    dofile("games/4TAK/fabs/door/4TAK_door_1.lua")
    local def = assert(PREFABS.TAK4_Door_1, "TAK4_Door_1 prefab missing")
    assert(def.kind == "door" and def.door_action == "S1_OpenDoor"
      and def.where == "edge" and def.seed_w == 2
      and def.deep == 16 and def.over == 16 and def.bound_z2 == 144)
    def.dir_name = "games/4TAK/fabs"
    local fab = Fab_load_map(def)

    local door_entities = {}
    for _, E in ipairs(fab.entities) do
      if E.id == "func_door" then door_entities[#door_entities + 1] = E end
    end
    assert(#door_entities == 1, "door prefab needs one func_door entity")
    local door = door_entities[1]
    assert(door.link_id and door.wait == "-1" and door.speed == "200"
      and door.angle == 0 and door.key == nil,
      "func_door must keep shared wait/speed/angle and no key by default")

    local function bounds(B)
      local x1, y1, x2, y2, z1, z2
      for _, C in ipairs(B) do
        if C.x then
          if not x1 then
            x1, x2 = C.x, C.x
            y1, y2 = C.y, C.y
          else
            x1 = math.min(x1, C.x) ; x2 = math.max(x2, C.x)
            y1 = math.min(y1, C.y) ; y2 = math.max(y2, C.y)
          end
        end
        if C.b then z1 = z1 and math.min(z1, C.b) or C.b end
        if C.t then z2 = z2 and math.max(z2, C.t) or C.t end
      end
      return x1, y1, x2, y2, z1, z2
    end

    local leaf, frame = nil, {}
    for _, B in ipairs(fab.brushes) do
      if B[1].link_entity == door.link_id then
        leaf = B
      elseif not B[1].link_entity and B[1].m == "solid" then
        frame[#frame + 1] = B
      end
    end
    assert(leaf, "func_door must own its linked leaf brush")
    local lx1, ly1, lx2, ly2, lz1, lz2 = bounds(leaf)
    assert(lx2 - lx1 == 192 and lx1 == 32 and lx2 == 224,
      "door leaf must span the 192-wide story passage")
    assert(lz1 == 0 and lz2 == 128, "door leaf height must fit 144 clear")
    assert(ly2 - ly1 == 16, "door leaf thickness")

    local min_x, max_x, left_jamb, right_jamb = 1e9, -1e9, nil, nil
    for _, B in ipairs(frame) do
      local bx1, by1, bx2, by2, bz1, bz2 = bounds(B)
      min_x = math.min(min_x, bx1) ; max_x = math.max(max_x, bx2)
      if bz1 == 0 and bz2 == 144 and bx2 - bx1 == 32 then
        if bx2 == 32 then left_jamb = bx2 end
        if bx1 == 224 then right_jamb = bx1 end
      end
    end
    assert(max_x - min_x == 256, "door frame spans 256 around the link")
    assert(left_jamb == 32 and right_jamb == 224
      and right_jamb - left_jamb == 192,
      "door frame jambs must leave the 192-wide passage clear")

    PREFABS = saved_prefabs
    GAME = saved_game
    gui = saved_gui
    Key_canonical_name = saved_key
    bit = saved_bit
    if saved_copy then table.copy = saved_copy else table.copy = nil end
    if saved_deep then table.deep_copy = saved_deep else table.deep_copy = nil end
    if saved_tostr then table.tostr = saved_tostr else table.tostr = nil end
    Fab_determine_bbox = saved_determine
  end

  -- 8. Stage B diagonal story-cell gap: diagonal halves expose only their two
  -- cardinal outer borders plus the diagonal split side (explicit context
  -- lookup, no global SEEDS); exposed split sides select shared diagonal
  -- window prefabs and emit 45-degree strip/jamb/lintel geometry while sealed
  -- splits/internal edges stay opaque. Both diagonal directions/halves and
  -- square-cell behavior are covered.
  do
    local saved_geometry = TAK4_GEOMETRY
    local saved_trans = Trans
    local saved_prefabs = rawget(_G, "PREFABS")
    local saved_fab_pick = rawget(_G, "Fab_pick")
    local saved_fabricate = rawget(_G, "Fabricate")
    local saved_printf = type(gui) == "table" and gui.printf or nil
    local saved_w, saved_h = SEED_W, SEED_H

    local function split_grid_case(diag_bottom, top_half)
      -- 3x3 grid, center seed split; all neighbours sealed low indoor so
      -- only the chosen exposed split side can drive a window.
      local grid = make_grid(3, 3)
      local sealed = make_area("floor", { floor_h = 0, ceil_h = 256 })
      local void = make_area("void", { ceil_h = 0 })
      local yard = make_area("floor", { is_outdoor = true, ceil_h = 256 })
      for sx = 1, 3 do
        for sy = 1, 3 do grid[sx][sy]:set_base_area(sealed) end
      end
      local S = grid[2][2]
      local T = make_seed(2, 2)
      S.diagonal, T.diagonal = diag_bottom, 10 - diag_bottom
      S.top, T.bottom = T, S
      S:calc_mid_point() ; T:calc_mid_point()
      local cell_seed = top_half and T or S
      local sibling = top_half and S or T
      sibling:set_base_area(void)
      local host_area = make_area("floor", { floor_h = 0, ceil_h = 640 })
      local host = {
        id = 1, name = "ROOM_1", areas = { host_area },
        theme = { walls = { "wallx" }, window_groups = { square = 100 } },
        main_tex = "wallx",
      }
      host_area.room = host
      host_area.zone = { window_group = "square" }
      local R = {
        id = 7, name = "STOREY_ROOM_7", is_story_room = true,
        story_index = 1, ground_datum = 0, floor_h = 192, ceil_h = 336,
        cells = {}, story_chunks = { floor = {}, ceil = {}, liquid = {} },
        story_edges = { floor = {}, ceil = {} },
        theme = host.theme, zone = host.zone,
      }
      local cell = add_story_cell(R, cell_seed, host_area, 192, 336)
      local level = {
        id = 90 + diag_bottom + (top_half and 100 or 0),
        rooms = { host }, areas = { host_area }, ids = {},
        tak4_seeds = grid, tak4_seed_w = 3, tak4_seed_h = 3,
      }
      local mats = { wall = "wallx", floor = "floorx", ceil = "ceilx" }
      local slab = {
        x1 = 128, y1 = 128, x2 = 256, y2 = 256, z1 = 144, z2 = 192,
        wall = "wallx", floor = "floorx", ceil = "ceilx",
      }
      local roof = {
        x1 = 128, y1 = 128, x2 = 256, y2 = 256, z1 = 336, z2 = 384,
        wall = "wallx", floor = "floorx", ceil = "ceilx",
      }
      local shell = {
        walls = {}, slab = slab, materials = mats, openings = {},
        doors = {}, stair_cuts = {}, cells = { cell },
      }
      -- make_grid helper sets globals; clear them so all story lookups must
      -- use the explicit context/grid under test.
      _G.SEED_W, _G.SEED_H = nil, nil
      return {
        grid = grid, sealed = sealed, void = void, yard = yard,
        S = S, T = T, host_area = host_area, host = host, R = R,
        cell = cell, cell_seed = cell_seed, level = level, mats = mats,
        slab = slab, roof = roof, shell = shell,
      }
    end

    -- 8a. Exposure: cardinal outer borders vs committed split/neighbour rules.
    do
      local c = split_grid_case(1, false)
      local R = c.R
      local ctx = TAK4_STORY_CONTEXT.for_room(c.level, R, {
        grid = c.grid, grid_w = 3, grid_h = 3,
        materials = c.mats, host_area = c.host_area,
      })
      TAK4_STORY_CONTEXT.populate(c.level, R, {
        grid = c.grid, grid_w = 3, grid_h = 3, materials = c.mats,
        host_area = c.host_area, walls = {}, openings = {}, doors = {},
        slab_slot = c.slab, roof_slot = c.roof, shell = c.shell,
        primary = true,
      })
      TAK4_STORY_CONTEXT.refresh_exposure(c.level, R, ctx)
      -- Only the split dir 9 is exposed (sibling top half is void). The two
      -- invalid cardinals (east/south) are never reported even though their
      -- grid neighbours are cells; the two valid borders are sealed.
      assert(R.exposure.cell_dirs[c.cell][9] == "open")
      assert(R.exposure.cell_dirs[c.cell][6] == nil)
      assert(R.exposure.cell_dirs[c.cell][8] == nil)
      assert(R.exposure.cell_dirs[c.cell][2] == nil)
      assert(R.exposure.cell_dirs[c.cell][4] == nil)
      assert(R.exposure.dirs[9] == "open" and R.exposure.has_open)
      assert(TAK4_ROOMS.window_eligible(c.level, R, 9) == true)
      assert(TAK4_STORY_CONTEXT.edge_window_eligible(ctx, c.cell, 9) == true)
      assert(TAK4_STORY_CONTEXT.edge_exposure_kind(ctx, c.cell, 9) == "open")
      -- Story edge descriptors carry geometry for both valid cardinals and
      -- the diagonal split, and none for the invalid cardinal sides.
      assert(R.story_edges.floor[6] == nil and R.story_edges.floor[8] == nil)
      assert(R.story_edges.floor[2][128] and R.story_edges.floor[4][128])
      local dbucket = R.story_edges.floor[9][384]
      assert(dbucket and dbucket.diagonal == true)
      assert(dbucket.dir == 9 and dbucket.length > 180)
      local drun = dbucket.runs[1]
      assert(drun.diagonal == true and drun.x1 == 128 and drun.y1 == 256
        and drun.x2 == 256 and drun.y2 == 128)
      assert(R.story_edges.ceil[9][384]
        and R.story_edges.ceil[9][384].diagonal == true)

      -- Open/yard classification for the two valid cardinal outer borders.
      c.grid[2][1]:set_base_area(c.void)
      c.grid[1][2]:set_base_area(c.yard)
      TAK4_STORY_CONTEXT.refresh_exposure(c.level, R, ctx)
      assert(R.exposure.cell_dirs[c.cell][2] == "open")
      assert(R.exposure.cell_dirs[c.cell][4] == "yard")
      assert(R.exposure.cell_dirs[c.cell][9] == "open")
      assert(R.exposure.dirs[2] == "open" and R.exposure.dirs[4] == "yard")

      -- Sealed split sibling closes the diagonal edge again.
      c.T:set_base_area(c.sealed)
      TAK4_STORY_CONTEXT.refresh_exposure(c.level, R, ctx)
      assert(R.exposure.cell_dirs[c.cell][9] == nil)
      assert(R.exposure.dirs[9] == nil)
      c.T:set_base_area(c.void)

      -- Map edge still reports sky only on the two cardinal outer borders
      -- of a diagonal half; a sealed split side stays opaque.
      local edge_grid = make_grid(1, 1)
      _G.SEED_W, _G.SEED_H = nil, nil
      local edge_base = make_area("floor", { floor_h = 0, ceil_h = 256 })
      local edge_sealed = make_area("floor", { floor_h = 0, ceil_h = 256 })
      local ES = edge_grid[1][1]
      local ET = make_seed(1, 1)
      ES.diagonal, ET.diagonal = 1, 9
      ES.top, ET.bottom = ET, ES
      ES:calc_mid_point() ; ET:calc_mid_point()
      ES:set_base_area(edge_base)
      ET:set_base_area(edge_sealed)
      local ER = {
        id = 71, name = "STOREY_ROOM_DIAG_EDGE", is_story_room = true,
        story_index = 1, ground_datum = 0, floor_h = 192, ceil_h = 336,
        cells = {}, story_chunks = { floor = {}, ceil = {}, liquid = {} },
        story_edges = { floor = {}, ceil = {} },
      }
      local ecell = add_story_cell(ER, ES, edge_base, 192, 336)
      local elevel = {
        rooms = {}, areas = { edge_base }, ids = {},
        tak4_seeds = edge_grid, tak4_seed_w = 1, tak4_seed_h = 1,
      }
      TAK4_STORY_CONTEXT.refresh_exposure(elevel, ER,
        TAK4_STORY_CONTEXT.for_room(elevel, ER, { grid = edge_grid }))
      local ecount = 0
      for _ in pairs(ER.exposure.cell_dirs[ecell]) do ecount = ecount + 1 end
      assert(ER.exposure.cell_dirs[ecell][2] == "sky"
        and ER.exposure.cell_dirs[ecell][4] == "sky")
      assert(ER.exposure.cell_dirs[ecell][9] == nil)
      assert(ecount == 2, "diagonal half must expose only its two outers")

      -- Top half diagonal (diag 9) exposes its two outers (6/8) and its
      -- split side (1) via sibling lookup.
      local top_grid = make_grid(1, 1)
      _G.SEED_W, _G.SEED_H = nil, nil
      local TS = top_grid[1][1]
      local TT = make_seed(1, 1)
      TS.diagonal, TT.diagonal = 3, 7
      TS.top, TT.bottom = TT, TS
      TS:calc_mid_point() ; TT:calc_mid_point()
      TS:set_base_area(make_area("void", { ceil_h = 0 }))
      TT:set_base_area(edge_sealed)
      local TR = {
        id = 72, name = "STOREY_ROOM_DIAG_TOP", is_story_room = true,
        story_index = 1, ground_datum = 0, floor_h = 192, ceil_h = 336,
        cells = {}, story_chunks = { floor = {}, ceil = {}, liquid = {} },
        story_edges = { floor = {}, ceil = {} },
      }
      local tcell = add_story_cell(TR, TT, edge_sealed, 192, 336)
      local tlevel = {
        rooms = {}, areas = { edge_sealed }, ids = {},
        tak4_seeds = top_grid, tak4_seed_w = 1, tak4_seed_h = 1,
      }
      TAK4_STORY_CONTEXT.refresh_exposure(tlevel, TR,
        TAK4_STORY_CONTEXT.for_room(tlevel, TR, { grid = top_grid }))
      assert(TR.exposure.cell_dirs[tcell][3] == "open",
        "top half split side resolves bottom sibling")
      assert(TR.exposure.cell_dirs[tcell][4] == "sky"
        and TR.exposure.cell_dirs[tcell][8] == "sky")
      assert(TR.exposure.cell_dirs[tcell][2] == nil
        and TR.exposure.cell_dirs[tcell][6] == nil)
    end

    local edge_def = {
      name = "Test_Window_Edge", file = "window/edge.map", kind = "window",
      where = "edge", seed_w = 1, deep = 16, over = 16, bound_z2 = 128,
      group = "any", use_prob = 100, prob = 100,
    }
    local diag_def = {
      name = "Test_Window_Diagonal", file = "window/diag.map",
      kind = "window", where = "diagonal", seed_w = 1, seed_h = 1,
      deep = 16, over = 16, bound_z2 = 128, group = "any",
      use_prob = 100, prob = 100,
    }
    PREFABS = { Test_Window_Edge = edge_def, Test_Window_Diagonal = diag_def }
    local picks, fabricated, slabs, wall_calls = {}, {}, {}, {}
    Fab_pick = function(L, reqs, allow_none)
      picks[#picks + 1] = { reqs = reqs, allow_none = allow_none }
      if reqs.kind == "window" then
        if reqs.where == "diagonal" then return diag_def end
        if reqs.where == "edge" then return edge_def end
      end
      return nil
    end
    Fabricate = function(L, room, def, T, skins)
      fabricated[#fabricated + 1] = {
        room = room, def = def, T = T, skin = skins and skins[1],
      }
    end
    TAK4_GEOMETRY = {
      slab = function(L, T, w, f, c)
        slabs[#slabs + 1] = { T = T, w = w, f = f, c = c }
      end,
      build_walls = function(L, area, list)
        wall_calls[#wall_calls + 1] = { area = area, walls = list }
      end,
    }
    Trans = {
      box_transform = function(x1, y1, x2, y2, z, dir)
        return { x1 = x1, y1 = y1, x2 = x2, y2 = y2, z = z, dir = dir }
      end,
    }
    _G.SEEDS, _G.SEED_W, _G.SEED_H = nil, nil, nil

    local function reset_captures()
      picks, fabricated, slabs, wall_calls = {}, {}, {}, {}
    end
    local function apply_t(T, lx, ly)
      local rad = (T.rotate or 0) * math.pi / 180
      local c, s = math.cos(rad), math.sin(rad)
      return T.add_x + lx * c - ly * s, T.add_y + lx * s + ly * c
    end
    local function approx(a, b, eps)
      eps = eps or 0.02
      return math.abs(a - b) <= eps
    end

    -- 8b. All four diagonal half orientations: exposed split selects shared
    -- diagonal prefab, 45-degree transform faces the half interior, and wall
    -- cuts leave 8-unit jambs plus a lintel on taller stories.
    local cases = {
      { diag = 1, top = false, split = 9, angle = 135,
        nx = -1, ny = -1, ax = 256, ay = 128, bx = 128, by = 256,
        name = "bottom diag1" },
      { diag = 3, top = false, split = 7, angle = -135,
        nx = 1, ny = -1, ax = 256, ay = 256, bx = 128, by = 128,
        name = "bottom diag3" },
      { diag = 3, top = true, split = 3, angle = 45,
        nx = -1, ny = 1, ax = 128, ay = 128, bx = 256, by = 256,
        name = "top diag7" },
      { diag = 1, top = true, split = 1, angle = -45,
        nx = 1, ny = 1, ax = 128, ay = 256, bx = 256, by = 128,
        name = "top diag9" },
    }
    for _, case in ipairs(cases) do
      reset_captures()
      local c = split_grid_case(case.diag, case.top)
      local R = c.R
      local ctx = TAK4_STORY_CONTEXT.for_room(c.level, R, {
        grid = c.grid, grid_w = 3, grid_h = 3,
        materials = c.mats, host_area = c.host_area,
      })
      TAK4_STORY_CONTEXT.populate(c.level, R, {
        grid = c.grid, grid_w = 3, grid_h = 3, materials = c.mats,
        host_area = c.host_area, walls = {}, openings = {}, doors = {},
        slab_slot = c.slab, roof_slot = c.roof, shell = c.shell,
        primary = true,
      })
      TAK4_STORY_CONTEXT.refresh_exposure(c.level, R, ctx)
      assert(R.exposure.cell_dirs[c.cell][case.split] == "open",
        case.name .. ": exposed split side")
      local only = 0
      for _ in pairs(R.exposure.cell_dirs[c.cell]) do only = only + 1 end
      assert(only == 1, case.name .. ": only split side open")

      TAK4_STORY_CONTEXT.render_chunk(c.level, R.story_chunks.floor[1], ctx)
      local plan = assert(c.shell._story_plan)
      local win_picks = {}
      for _, p in ipairs(picks) do
        if p.reqs.kind == "window" then win_picks[#win_picks + 1] = p end
      end
      assert(#win_picks == 1, case.name .. ": one diagonal window pick")
      assert(win_picks[1].reqs.where == "diagonal"
        and win_picks[1].reqs.seed_w == 1
        and win_picks[1].reqs.seed_h == 1
        and win_picks[1].reqs.group == "square"
        and win_picks[1].reqs.height == 144,
        case.name .. ": diagonal Fab_pick request")
      assert(#plan.windows == 1 and plan.windows[1].diagonal == true
        and plan.windows[1].dir == case.split)
      assert(plan.cut_walls and #plan.cut_walls >= 2,
        case.name .. ": synthesized cardinal outer walls published")

      local win_fab
      for _, f in ipairs(fabricated) do
        assert(f.room == R)
        assert(f.def == diag_def, case.name .. ": diagonal prefab selected")
        assert(f.skin and f.skin.wall == "wallx"
          and f.skin.floor == "floorx" and f.skin.ceil == "ceilx"
          and f.skin.trim == "tak4_base_trim",
          case.name .. ": diagonal window story skin")
        win_fab = f
      end
      assert(win_fab, case.name .. ": diagonal window fabricated")
      local T = win_fab.T
      local L = 128 * math.sqrt(2)
      assert(T.diagonal == true and T.add_z == 192)
      assert(approx(T.rotate, case.angle, 0.001),
        case.name .. ": 45-degree orientation")
      assert(approx(T.fitted_x, L - 16, 0.05),
        case.name .. ": window width fits chord minus jambs")
      assert(approx(T.fitted_y, 32, 0.01),
        case.name .. ": window depth 32 around centerline")
      -- Local center must sit at the cell center on the diagonal chord and
      -- local +Y must face into the story half.
      local cx, cy = apply_t(T, T.fitted_x / 2, T.fitted_y / 2)
      assert(approx(cx, 192, 0.05) and approx(cy, 192, 0.05),
        case.name .. ": diagonal window centered on chord midpoint")
      local rad = T.rotate * math.pi / 180
      local ux, uy = -math.sin(rad), math.cos(rad)
      assert((ux * case.nx + uy * case.ny) > 0.99,
        case.name .. ": prefab front faces story interior")
      -- Endpoints of the transformed strip centerline sit 8 units in from
      -- the diagonal chord corners, matching the cut interval [8, L-8].
      local ex1, ey1 = apply_t(T, 0, T.fitted_y / 2)
      local ex2, ey2 = apply_t(T, T.fitted_x, T.fitted_y / 2)
      local ux, uy = (case.bx - case.ax) / L, (case.by - case.ay) / L
      assert(approx(ex1, case.ax + ux * 8, 0.05)
        and approx(ey1, case.ay + uy * 8, 0.05),
        case.name .. ": transformed strip starts at chord inset")
      assert(approx(ex2, case.bx - ux * 8, 0.05)
        and approx(ey2, case.by - uy * 8, 0.05),
        case.name .. ": transformed strip ends at chord inset")

      -- Wall cut geometry: two 8-unit jambs at the chord ends, rotated 45
      -- degrees via shared slab path.
      local diag_slabs = {}
      for _, s in ipairs(slabs) do
        if s.T and s.T.diagonal_wall then diag_slabs[#diag_slabs + 1] = s end
      end
      assert(#diag_slabs == 2, case.name .. ": two diagonal jamb pieces")
      local total = 0
      for _, s in ipairs(diag_slabs) do
        assert(approx(s.T.rotate, case.angle, 0.001))
        assert(approx(s.T.fitted_z, 144, 0.01) and s.T.add_z == 192)
        assert(approx(s.T.fitted_y, 16, 0.01))
        assert(s.w == "wallx")
        total = total + s.T.fitted_x
      end
      assert(approx(total, 16, 0.05), case.name .. ": jambs total 16")
      local ends = {}
      for _, piece in ipairs(plan.diagonal_walls) do
        ends[#ends + 1] = { piece.u1, piece.u2 }
      end
      assert(#ends == 2
        and approx(ends[1][1], 0, 0.01) and approx(ends[1][2], 8, 0.01)
        and approx(ends[2][1], L - 8, 0.01)
        and approx(ends[2][2], L, 0.01),
        case.name .. ": diagonal jambs cover chord ends")
    end

    -- 8c. Taller stories keep a diagonal lintel above the 144-clear window.
    do
      reset_captures()
      local c = split_grid_case(1, false)
      local R = c.R
      R.ceil_h = 400
      c.cell.ceil_h = 400
      local ctx = TAK4_STORY_CONTEXT.for_room(c.level, R, {
        grid = c.grid, grid_w = 3, grid_h = 3,
        materials = c.mats, host_area = c.host_area,
      })
      TAK4_STORY_CONTEXT.populate(c.level, R, {
        grid = c.grid, grid_w = 3, grid_h = 3, materials = c.mats,
        host_area = c.host_area, walls = {}, openings = {}, doors = {},
        slab_slot = c.slab, roof_slot = c.roof, shell = c.shell,
        primary = true,
      })
      TAK4_STORY_CONTEXT.refresh_exposure(c.level, R, ctx)
      TAK4_STORY_CONTEXT.render_chunk(c.level, R.story_chunks.floor[1], ctx)
      local plan = assert(c.shell._story_plan)
      assert(#plan.windows == 1 and plan.windows[1].diagonal == true)
      assert(plan.windows[1].ceil_h == 400)
      -- Window request height carries the taller story headroom.
      local win_req
      for _, p in ipairs(picks) do
        if p.reqs.kind == "window" then win_req = p.reqs end
      end
      assert(win_req and win_req.where == "diagonal"
        and win_req.height == 208,
        "diagonal window request must carry 144+ story height")
      local jambs, lintels = 0, 0
      local L = 128 * math.sqrt(2)
      for _, piece in ipairs(plan.diagonal_walls) do
        if piece.z1 == 192 and piece.z2 == 400 then
          jambs = jambs + 1
        elseif piece.z1 == 192 + 144 and piece.z2 == 400 then
          lintels = lintels + 1
          assert(piece.u1 > 7 and piece.u2 < L - 7,
            "lintel spans the window cut interval")
        end
      end
      assert(jambs == 2 and lintels == 1,
        "tall diagonal story needs two jambs and one lintel")
    end

    -- 8d. Diagonal openings/doors/stair cuts keep the opening opaque.
    for _, field in ipairs({ "openings", "doors", "stair_cuts" }) do
      reset_captures()
      local c = split_grid_case(1, false)
      local R = c.R
      c.shell[field] = {
        { dir = 9, line = 384, u1 = 80, u2 = 120, center = 100, width = 40 },
      }
      local ctx = TAK4_STORY_CONTEXT.for_room(c.level, R, {
        grid = c.grid, grid_w = 3, grid_h = 3,
        materials = c.mats, host_area = c.host_area,
      })
      TAK4_STORY_CONTEXT.populate(c.level, R, {
        grid = c.grid, grid_w = 3, grid_h = 3, materials = c.mats,
        host_area = c.host_area, walls = {}, openings = {},
        doors = {}, shell = c.shell, primary = true,
      })
      TAK4_STORY_CONTEXT.refresh_exposure(c.level, R, ctx)
      local plan = TAK4_STORY_CONTEXT.plan_shell(c.level, ctx, c.shell)
      assert(#plan.windows == 0,
        "diagonal " .. field .. " must block the window candidate")
      assert(#plan.diagonal_walls == 1
        and approx(plan.diagonal_walls[1].z1, 192, 0.01)
        and approx(plan.diagonal_walls[1].z2, 336, 0.01),
        "blocked diagonal edge keeps its full-height wall sealed")
    end

    -- 8e. Explicit diagonal wall descriptors are populated on story_edges,
    -- cut for the window and kept out of the cardinal build_walls list.
    do
      reset_captures()
      local c = split_grid_case(1, false)
      local R = c.R
      R.ceil_h = 400
      c.cell.ceil_h = 400
      c.shell.walls = {
        { dir = 9, diagonal = true, x1 = 128, y1 = 256, x2 = 256, y2 = 128,
          z1 = 192, z2 = 400, material = "wallx2", plain = true,
          room = R, key = "diagwall" },
      }
      local ctx = TAK4_STORY_CONTEXT.for_room(c.level, R, {
        grid = c.grid, grid_w = 3, grid_h = 3,
        materials = c.mats, host_area = c.host_area,
      })
      TAK4_STORY_CONTEXT.populate(c.level, R, {
        grid = c.grid, grid_w = 3, grid_h = 3, materials = c.mats,
        host_area = c.host_area, walls = c.shell.walls, openings = {},
        doors = {}, slab_slot = c.slab, roof_slot = c.roof, shell = c.shell,
        primary = true,
      })
      local db = R.story_edges.floor[9][384]
      assert(db and db.diagonal == true and #db.runs >= 2)
      local saw_wall = false
      for _, run in ipairs(db.runs) do
        if run.kind == "wall" and run.material == "wallx2" then saw_wall = true end
      end
      assert(saw_wall, "explicit diagonal wall run attached to story edge")
      TAK4_STORY_CONTEXT.refresh_exposure(c.level, R, ctx)
      TAK4_STORY_CONTEXT.render_chunk(c.level, R.story_chunks.floor[1], ctx)
      local plan = assert(c.shell._story_plan)
      assert(#plan.windows == 1 and plan.windows[1].diagonal == true)
      local lintels = 0
      for _, piece in ipairs(plan.diagonal_walls) do
        assert(piece.material == "wallx2")
        if piece.z1 > 192 then lintels = lintels + 1 end
      end
      assert(#plan.diagonal_walls == 3 and lintels == 1)
      for _, w in ipairs(plan.cut_walls) do
        assert(not w.diagonal and not (w.dir == 9),
          "diagonal runs must not reach cardinal build_walls")
      end
      assert(TAK4_STORY_CONTEXT.diagonal_wall_transform(
        plan.diagonal_walls[1]) ~= nil)
    end

    -- 8f. Exposed cardinal outer border of a diagonal half also gets the
    -- normal shared edge window path (not the diagonal prefab).
    do
      reset_captures()
      local c = split_grid_case(1, false)
      c.T:set_base_area(c.sealed) -- close split side
      c.grid[2][1]:set_base_area(c.void) -- open north outer border
      local R = c.R
      local ctx = TAK4_STORY_CONTEXT.for_room(c.level, R, {
        grid = c.grid, grid_w = 3, grid_h = 3,
        materials = c.mats, host_area = c.host_area,
      })
      TAK4_STORY_CONTEXT.populate(c.level, R, {
        grid = c.grid, grid_w = 3, grid_h = 3, materials = c.mats,
        host_area = c.host_area, walls = {}, openings = {}, doors = {},
        slab_slot = c.slab, roof_slot = c.roof, shell = c.shell,
        primary = true,
      })
      TAK4_STORY_CONTEXT.refresh_exposure(c.level, R, ctx)
      TAK4_STORY_CONTEXT.render_chunk(c.level, R.story_chunks.floor[1], ctx)
      local plan = assert(c.shell._story_plan)
      assert(#plan.windows == 1 and plan.windows[1].diagonal ~= true
        and plan.windows[1].dir == 2)
      local win_req
      for _, p in ipairs(picks) do
        if p.reqs.kind == "window" then win_req = p.reqs end
      end
      assert(win_req and win_req.where == "edge"
        and win_req.seed_h == nil,
        "cardinal outer border uses normal edge prefab request")
      assert(#plan.diagonal_walls == 1
        and plan.diagonal_walls[1].u1 == 0
        and approx(plan.diagonal_walls[1].u2, 128 * math.sqrt(2), 0.05),
        "unexposed split side remains a sealed diagonal wall")
    end

    assert(_G.SEEDS == nil and _G.SEED_W == nil and _G.SEED_H == nil,
      "diagonal story path must not read global SEEDS/SEED_W/SEED_H")
    _G.SEED_W, _G.SEED_H = saved_w, saved_h
    TAK4_GEOMETRY = saved_geometry
    Trans = saved_trans
    PREFABS = saved_prefabs
    Fab_pick = saved_fab_pick
    Fabricate = saved_fabricate
    if type(gui) == "table" then gui.printf = saved_printf end
  end

  _G.SEEDS = saved_seeds
end

print("Story context and renderer routing passed")
