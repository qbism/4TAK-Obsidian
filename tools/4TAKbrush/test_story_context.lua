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
    assert(#rendered.slabs == 1 and #rendered.walls == 1)
    local slab = rendered.slabs[1]
    assert(slab.T.x1 == 0 and slab.T.y1 == 0 and slab.T.x2 == 512
      and slab.T.y2 == 256 and slab.T.z == 144 and slab.T.fitted_z == 48)
    assert(slab.w == "w" and slab.f == "f" and slab.c == "c")
    assert(rendered.walls[1].area.room == entry)
    assert(#rendered.walls[1].walls == #plate.story_shell.walls)
    -- Wing floor/ceiling chunks and entry ceiling chunk do not duplicate.
    local wing_ctx = TAK4_STORY_CONTEXT.for_room(level, wing, { grid = grid })
    TAK4_STORY_CONTEXT.render_chunk(level, wing.story_chunks.floor[1], wing_ctx)
    TAK4_STORY_CONTEXT.render_chunk(level, entry.story_chunks.ceil[1], ctx)
    assert(#rendered.slabs == 1 and #rendered.walls == 1)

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

    assert(#slabs == 1 and slabs[1].w == "wallx"
      and slabs[1].f == "floorx" and slabs[1].c == "ceilx",
      "story slab must use shared material pipeline")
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
      assert(p.reqs.group == "square", "theme window group must be respected")
      assert(p.reqs.height == 144)
    end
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

  _G.SEEDS = saved_seeds
end

print("Story context and renderer routing passed")
