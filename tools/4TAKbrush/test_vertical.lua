-- From the repository root: lua tools/4TAKbrush/test_vertical.lua
dofile("scripts/seed.lua")
dofile("scripts/vertical_4TAK.lua")

SEED_W, SEED_H = 2, 1
local function seed(x, area)
  local S = setmetatable({sx=x, sy=1, edge={}}, {__index=SEED_CLASS})
  S:set_base_area(area)
  return S
end

local base = {floor_h=-64, ceil_h=320, edges={}}
local upper = {floor_h=128, ceil_h=256, edges={}}
local other = {floor_h=0, ceil_h=128, edges={}}
local S, N = seed(1,base), seed(2,other)
local level, grid = {}, {{S},{N}}
local room = {name="upper",level=1}
local cell = {room=room,area=upper}
S:add_z_span({z1=-64,z2=128,kind="base",owner=base})
S:add_z_span({z1=128,z2=256,kind="room",owner=room,cell=cell})
N.top = seed(2,base)
N.diagonal, N.top.diagonal = 1, 9

local function check_ownership()
  assert(S:base_area()==base and S:area_at(127)==base)
  assert(S:area_at(128)==upper and S:area_at(256)==base)
  assert(TAK4_VERTICAL.area_at(level,S,128)==upper)
end
check_ownership()
TAK4_VERTICAL.index(level,grid)
check_ownership()
assert(S:space_at(128)==cell.space and cell.space.room==room)
assert(S:space_at(127).ceil_h==128 and not S:space_at(256))
assert(#S:spaces_in(128,256)==1)
assert(N:space_at(0).area==other and N.top:space_at(0).area==base)
assert(#TAK4_VERTICAL.spaces_in(level,upper)==1)

-- A window's two edges use the opening elevation. A layout connection
-- without an elevation still belongs to the horizontal area.
geom = {RIGHT={[6]=2,[4]=8,[8]=6}}
function Corner_add_edge() end
function S:neighbor(dir) if dir==6 then return N end end
function N:neighbor() end
local a,b = Edge_new_pair("window","nothing",S,6,1,level,grid,128)
assert(a.area==upper and b.area==other and upper.edges[1]==a)
assert(Edge_new("nothing",S,8,1,level,grid).area==base)

-- An explicit span area wins over both the cell and the horizontal area.
cell.space.span.area = other
TAK4_VERTICAL.index(level,grid)
assert(S:area_at(128)==other and #TAK4_VERTICAL.spaces_in(level,upper)==0)
print("Vertical seed ownership passed")

-- TAK4_ROOMS facade: iteration, links and conservative exposure semantics.
if not SEED_CLASS.storey_at then
  function SEED_CLASS.storey_at(self,z)
    local span = self:z_span_at(z)
    return span and span.cell or nil
  end
end
if not geom.delta then
  geom.delta = function(dir)
    if dir == 2 then return 0,-1 end
    if dir == 4 then return -1,0 end
    if dir == 6 then return 1,0 end
    if dir == 8 then return 0,1 end
    error("geom.delta: bad dir: "..tostring(dir))
  end
end
if not geom.nudge then
  geom.nudge = function(x,y,dir,dist)
    if not dist then dist = 1 end
    local dx,dy = geom.delta(dir)
    return x + dx*dist, y + dy*dist
  end
end

do
  local base_room = {name="ROOM_1"}
  local story_room = {name="STOREY_ROOM_1", is_story_room=true}
  local lvl = {rooms={base_room}, storeys={rooms={story_room}, links={}}}
  local seen = {}
  TAK4_ROOMS.each(lvl, function(R,kind)
    table.insert(seen, kind..":"..R.name)
  end)
  assert(#seen == 2 and seen[1] == "base:ROOM_1"
     and seen[2] == "storey:STOREY_ROOM_1")
  local base_n, story_n = 0, 0
  TAK4_ROOMS.each_base(lvl, function(R,kind)
    base_n = base_n + 1
    assert(kind == "base" and R == base_room)
  end)
  TAK4_ROOMS.each_story(lvl, function(R,kind)
    story_n = story_n + 1
    assert(kind == "storey" and R == story_room)
  end)
  assert(base_n == 1 and story_n == 1)
  assert(#TAK4_ROOMS.all(lvl) == 2)
  assert(TAK4_ROOMS.story_rooms(lvl)[1] == story_room)
  assert(TAK4_ROOMS.is_story_room(story_room)
         and not TAK4_ROOMS.is_story_room(base_room))
  assert(TAK4_ROOMS.links(lvl) == lvl.storeys.links
         and #TAK4_ROOMS.links(lvl) == 0)
  TAK4_ROOMS.each(nil, function() error("callback without level") end)
  TAK4_ROOMS.each_base(nil, function() error("callback without level") end)
  TAK4_ROOMS.each_story({}, function() error("callback without storeys") end)
  assert(#TAK4_ROOMS.story_rooms(nil) == 0)
  assert(#TAK4_ROOMS.links(nil) == 0)
  TAK4_ROOMS.refresh_all(nil)
end

do
  local A,B,C,D,E = {name="A"},{name="B"},{name="C"},{name="D"},{name="E"}
  local links = {
    {kind="stair",from=A,to=B},
    {kind="door",from=B,to=C},
    {kind="bridge",from=C,to=D},
    {kind="crossing"}, -- missing endpoints are ignored
    {kind="door",from=D,to=E},
  }
  local lvl = {storeys={links=links, rooms={}}}
  assert(#TAK4_ROOMS.links(lvl) == 5)
  local reach = {[A]=true}
  local changed = {}
  TAK4_ROOMS.queue_links(lvl, reach, changed)
  assert(reach[A] and reach[B] and reach[C] and reach[D] and reach[E])
  assert(changed.changed == true)
  local closed = {}
  for _,r in ipairs({A,B,C,D,E}) do closed[r] = true end
  local stable = {}
  TAK4_ROOMS.queue_links(lvl, closed, stable)
  assert(stable.changed == nil)
  TAK4_ROOMS.queue_links(nil, reach, changed)
  TAK4_ROOMS.queue_links({}, reach, changed)
  TAK4_ROOMS.queue_links({storeys={links={}}}, nil, changed)
end

local function make_seed(sx,sy,area)
  local S = setmetatable({sx=sx, sy=sy,
    x1=(sx-1)*128, y1=(sy-1)*128, x2=sx*128, y2=sy*128, edge={}},
    {__index=SEED_CLASS})
  if area then S:set_base_area(area) end
  return S
end

local function make_area(mode, opts)
  opts = opts or {}
  local A = {mode=mode, floor_h=opts.floor_h or 0, ceil_h=opts.ceil_h or 256,
             is_outdoor=opts.is_outdoor, ceil_mat=opts.ceil_mat,
             room=opts.room}
  if not opts.no_methods then
    A.is_closed_to_sky = function(self)
      if self.mode == "scenic" then return false end
      if not self.is_outdoor then return true end
      if self.mode == "void" then return true end
      local ck = self.chunk
      if ck and (ck.kind == "closet" or ck.kind == "joiner") then
        return true
      end
      return false
    end
  end
  return A
end

local function with_fixture(w,h,build,check)
  local old_w,old_h = SEED_W,SEED_H
  SEED_W,SEED_H = w,h
  local grid = {}
  for sx = 1,w do
    grid[sx] = {}
    for sy = 1,h do grid[sx][sy] = make_seed(sx,sy) end
  end
  local level = {rooms={}, areas={}}
  build(grid, level)
  TAK4_VERTICAL.index(level, grid)
  local ok, err = pcall(check, grid, level)
  SEED_W,SEED_H = old_w,old_h
  if not ok then error(err, 0) end
end

local function add_story_cell(R, S, base, z, top)
  local cell = {sx=S.sx, sy=S.sy, sz=1, room=R, floor_h=z, ceil_h=top,
                area=base, seed=S}
  table.insert(R.cells, cell)
  S:add_z_span({z1=z, z2=top, floor_h=z, kind="room", owner=R, cell=cell})
  return cell
end

-- Open void, outdoor yard, tall open hall and a sealed low neighbour.
with_fixture(3,3, function(grid,level)
  local host = make_area("floor", {floor_h=0, ceil_h=192})
  grid[1][2]:set_base_area(make_area("void", {ceil_h=0}))
  grid[2][1]:set_base_area(make_area("floor", {is_outdoor=true}))
  grid[3][2]:set_base_area(make_area("floor", {ceil_h=400, no_methods=true}))
  grid[2][3]:set_base_area(make_area("floor", {ceil_h=256}))
  grid[2][2]:set_base_area(host)
  local R = {name="STOREY_ROOM_1", is_story_room=true, floor_h=192, cells={}}
  add_story_cell(R, grid[2][2], host, 192, 320)
  level.storeys = {rooms={R}, links={}, towers={}}
end, function(grid,level)
  local R = TAK4_ROOMS.story_rooms(level)[1]
  assert(level.tak4_seeds == grid)
  local exp = TAK4_ROOMS.exposure(level, R)
  assert(exp == R.exposure)
  assert(exp.dirs[4] == "open", "void neighbour should be open")
  assert(exp.dirs[2] == "yard", "outdoor neighbour should be yard")
  assert(exp.dirs[6] == "open", "tall hall should be open")
  assert(exp.dirs[8] == nil, "sealed low neighbour should not be exposed")
  assert(exp.has_open and exp.has_yard and not exp.has_sky)
  assert(R.has_open_edges and R.has_yard_edges and not R.has_sky_edges)
  TAK4_ROOMS.refresh_room(level, R)
  assert(R.cell_count == 1 and R.svolume == 1)
end)

-- Map edge reports sky for a square cell.
with_fixture(1,1, function(grid,level)
  local base = make_area("floor", {ceil_h=256})
  grid[1][1]:set_base_area(base)
  local R = {name="STOREY_ROOM_EDGE", is_story_room=true, floor_h=192, cells={}}
  add_story_cell(R, grid[1][1], base, 192, 320)
  level.storeys = {rooms={R}}
end, function(grid,level)
  local R = level.storeys.rooms[1]
  local exp = TAK4_ROOMS.exposure(level, R)
  assert(exp.has_sky and exp.has_open and not exp.has_yard)
  for _,dir in ipairs({2,4,6,8}) do
    assert(exp.dirs[dir] == "sky")
  end
end)

-- A diagonal half only exposes its two border cardinals, not sky on split sides.
with_fixture(1,1, function(grid,level)
  local base = make_area("floor", {ceil_h=256})
  local S = grid[1][1]
  S:set_base_area(base)
  S.diagonal = 1
  local R = {name="STOREY_ROOM_DIAG", is_story_room=true, floor_h=192, cells={}}
  add_story_cell(R, S, base, 192, 320)
  level.storeys = {rooms={R}}
end, function(grid,level)
  local R = level.storeys.rooms[1]
  local exp = TAK4_ROOMS.exposure(level, R)
  assert(exp.dirs[2] == "sky" and exp.dirs[4] == "sky")
  assert(exp.dirs[6] == nil and exp.dirs[8] == nil)
  local count = 0
  for _ in pairs(exp.dirs) do count = count + 1 end
  assert(count == 2)
end)

-- Cardinal neighbour lookup resolves the diagonal top half via SEED_CLASS.neighbor.
with_fixture(2,1, function(grid,level)
  local left_base = make_area("floor", {ceil_h=256})
  local S1 = grid[1][1]
  S1:set_base_area(left_base)
  local N = grid[2][1]
  local Ntop = make_seed(2,1,nil)
  N.diagonal, Ntop.diagonal = 3, 7
  N.top, Ntop.bottom = Ntop, N
  N:set_base_area(make_area("floor", {ceil_h=256}))
  Ntop:set_base_area(make_area("void", {ceil_h=0}))
  local R = {name="STOREY_ROOM_TOP", is_story_room=true, floor_h=192, cells={}}
  add_story_cell(R, S1, left_base, 192, 320)
  level.storeys = {rooms={R}}
end, function(grid,level)
  local R = level.storeys.rooms[1]
  local exp = TAK4_ROOMS.exposure(level, R)
  assert(exp.dirs[6] == "open", "diagonal top half should be resolved east")
  assert(exp.dirs[2] == "sky" and exp.dirs[4] == "sky" and exp.dirs[8] == "sky")
end)

-- Diagonal split side classification: sibling half open/yard/sealed and
-- occupied siblings seal; explicit grid lookups only (no global SEEDS).
with_fixture(2,1, function(grid,level)
  local base = make_area("floor", {ceil_h=256})
  local S = grid[1][1]
  S:set_base_area(base)
  local T = make_seed(1,1,make_area("void", {ceil_h=0}))
  S.diagonal, T.diagonal = 1, 9
  S.top, T.bottom = T, S
  local R = {name="STOREY_ROOM_DIAG_SPLIT", is_story_room=true, floor_h=192, cells={}}
  add_story_cell(R, S, base, 192, 320)
  level.storeys = {rooms={R}, links={}, towers={}}
end, function(grid,level)
  local R = level.storeys.rooms[1]
  local cell = R.cells[1]
  local T = grid[1][1].top
  local exp = TAK4_ROOMS.exposure(level, R, grid)
  assert(exp.cell_dirs[cell][9] == "open", "diagonal split sibling void is open")
  assert(exp.dirs[9] == "open", "aggregate diagonal dir exposes split")
  assert(exp.dirs[2] == "sky" and exp.dirs[4] == "sky")
  assert(exp.dirs[6] == nil and exp.dirs[8] == nil,
    "invalid diagonal half cardinals stay sealed")
  local saved_grid = level.tak4_seeds
  level.tak4_seeds = nil
  local explicit = TAK4_ROOMS.classify_exposure(level, R, cell, 9, grid)
  assert(explicit == "open", "explicit grid split classification")
  level.tak4_seeds = saved_grid

  T:set_base_area(make_area("floor", {ceil_h=256}))
  local sealed = TAK4_ROOMS.exposure(level, R, grid)
  assert(sealed.cell_dirs[cell][9] == nil and sealed.dirs[9] == nil,
    "sealed split sibling keeps diagonal edge opaque")

  T:set_base_area(make_area("floor", {is_outdoor=true, ceil_h=256}))
  local yard = TAK4_ROOMS.exposure(level, R, grid)
  assert(yard.cell_dirs[cell][9] == "yard" and yard.has_yard)

  local Q = {name="STOREY_ROOM_OTHER", is_story_room=true, floor_h=192, cells={}}
  add_story_cell(Q, T, grid[1][1]:base_area(), 192, 320)
  local busy = TAK4_ROOMS.exposure(level, R, grid)
  assert(busy.cell_dirs[cell][9] == nil,
    "occupied sibling story cell seals diagonal split")
end)

-- Top half (diag 7) resolves its split direction 3 through the bottom
-- sibling and keeps only its two cardinal outer borders.
with_fixture(1,1, function(grid,level)
  local base = make_area("floor", {ceil_h=256})
  local S = grid[1][1]
  S:set_base_area(make_area("void", {ceil_h=0}))
  local T = make_seed(1,1,base)
  S.diagonal, T.diagonal = 3, 7
  S.top, T.bottom = T, S
  local R = {name="STOREY_ROOM_DIAG_TOP_SPLIT", is_story_room=true, floor_h=192, cells={}}
  add_story_cell(R, T, base, 192, 320)
  level.storeys = {rooms={R}, links={}, towers={}}
end, function(grid,level)
  local R = level.storeys.rooms[1]
  local exp = TAK4_ROOMS.exposure(level, R)
  assert(exp.cell_dirs[R.cells[1]][3] == "open")
  assert(exp.dirs[4] == "sky" and exp.dirs[8] == "sky")
  assert(exp.dirs[2] == nil and exp.dirs[6] == nil)
  local count = 0
  for _ in pairs(exp.dirs) do count = count + 1 end
  assert(count == 3, "two outer cardinals plus the diagonal split")
end)

-- Another occupied storey cell at the same elevation seals the edge.
with_fixture(2,1, function(grid,level)
  local base = make_area("floor", {ceil_h=256})
  local tall = make_area("floor", {ceil_h=400})
  local S1,S2 = grid[1][1],grid[2][1]
  S1:set_base_area(base)
  S2:set_base_area(tall)
  local R = {name="STOREY_ROOM_A", is_story_room=true, floor_h=192, cells={}}
  local Q = {name="STOREY_ROOM_B", is_story_room=true, floor_h=192, cells={}}
  add_story_cell(R, S1, base, 192, 320)
  add_story_cell(Q, S2, tall, 192, 320)
  level.storeys = {rooms={R,Q}}
end, function(grid,level)
  local R = level.storeys.rooms[1]
  local exp = TAK4_ROOMS.exposure(level, R)
  assert(exp.dirs[6] == nil, "occupied storey cell should seal exposure")
  assert(exp.dirs[2] == "sky" and exp.dirs[4] == "sky" and exp.dirs[8] == "sky")
  assert(exp.has_open and exp.has_sky and not exp.has_yard)
end)

-- Missing level/grid/cell fields never crash and never claim exposure.
do
  local empty = TAK4_ROOMS.exposure(nil, {cells={{}}})
  assert(type(empty) == "table" and next(empty.dirs) == nil)
  assert(not empty.has_open and not empty.has_yard and not empty.has_sky)
  local R = {cells={{}}}
  local exp = TAK4_ROOMS.exposure({}, R)
  assert(exp == R.exposure and next(exp.dirs) == nil)
  assert(not exp.has_open and not R.has_open_edges)
  local missing = TAK4_ROOMS.exposure({}, {})
  assert(type(missing) == "table" and not missing.has_open)
  assert(type(TAK4_ROOMS.exposure(nil, nil)) == "table")
end

print("TAK4_ROOMS facade passed")

-- Stage A story-room data model: canonical collection, explicit story fields,
-- ownership, story-local containers and compatibility alias.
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

  local saved_seeds = rawget(_G, "SEEDS")
  _G.SEEDS = nil

  local base = { name = "ROOM_1",
    areas = { { floor_h = 32, ceil_h = 256 }, { floor_h = 64, ceil_h = 224 } },
    floor_chunks = { { name = "base_chunk" } }, ceil_chunks = {} }
  local level = { rooms = { base }, ids = {} }
  local list = TAK4_ROOMS.sync_story_collection(level)
  assert(list == level.story_rooms)
  assert(#list == 1 and list[1] == base, "base room included by reference")
  assert(base.is_story_room == nil)
  assert(base.story_index == 0, "surface story index is 0")
  assert(base.floor_h == 32 and base.ceil_h == 256,
    "base floor/ceil derived from areas")
  assert(base.ground_datum == 32 and base.ground_datum ~= base.story_index,
    "ground datum stored separately from story index")
  assert(base.slab_owner == base and base.roof_owner == base)
  assert(type(base.story_chunks) == "table"
    and next(base.story_chunks.floor) == nil
    and next(base.story_chunks.ceil) == nil
    and next(base.story_chunks.liquid) == nil)
  assert(type(base.story_edges) == "table"
    and next(base.story_edges.floor) == nil
    and next(base.story_edges.ceil) == nil)
  assert(base.floor_chunks[1].name == "base_chunk",
    "base chunk lists are not overwritten")
  TAK4_ROOMS.sync_story_collection(level)
  assert(#level.story_rooms == 1 and level.story_rooms[1] == base,
    "repeated sync stays idempotent")
  local preset = { name = "ROOM_2", floor_h = 111, ceil_h = 222,
    areas = { { floor_h = 0, ceil_h = 256 } } }
  TAK4_ROOMS.sync_story_collection({ rooms = { preset } })
  assert(preset.floor_h == 111 and preset.ceil_h == 222,
    "existing base floor/ceil fields are preserved")
  assert(preset.story_index == 0 and preset.ground_datum == 111)

  local graph = { rooms = {}, links = {}, towers = {} }
  local tower = { base = 32, rooms = {}, links = {} }
  level.storeys = graph
  local story = TAK4_STOREYS.new_story_room(level, graph, tower, {
    level = 1, name = "STOREY_ROOM_1", floor_h = 224, ceil_h = 480,
    host = base, annex = true,
  })
  assert(story.name == "STOREY_ROOM_1" and story.id == 1 and story.level == 1)
  assert(story.story_index == 1 and story.is_story_room == true)
  assert(story.annex == true)
  assert(story.floor_h == 224 and story.ceil_h == 480)
  assert(story.ground_datum == 32 and story.ground_datum ~= story.story_index)
  assert(story.slab_owner == story and story.roof_owner == base)
  assert(story.host == base and story.tower == tower)
  assert(type(story.story_chunks) == "table"
    and type(story.story_chunks.floor) == "table"
    and type(story.story_chunks.ceil) == "table"
    and type(story.story_chunks.liquid) == "table")
  assert(type(story.story_edges) == "table"
    and type(story.story_edges.floor) == "table"
    and type(story.story_edges.ceil) == "table")
  assert(story.story_chunks.floor ~= base.story_chunks.floor,
    "story containers are room-local")
  assert(#level.story_rooms == 2 and level.story_rooms[1] == base
    and level.story_rooms[2] == story)
  assert(graph.rooms[1] == story and #graph.rooms == 1,
    "compat LEVEL.storeys.rooms holds upper stories only")
  assert(#level.rooms == 1 and level.rooms[1] == base,
    "upper story room is not inserted into LEVEL.rooms")
  assert(getmetatable(story) and story.__parent == ROOM_CLASS,
    "story records use the shared ROOM_CLASS-compatible shape")
  assert(story:get_env() == "building")
  assert(type(story.areas) == "table" and type(story.floor_chunks) == "table"
    and type(story.liquid_chunks) == "table"
    and type(story.triggers) == "table")

  TAK4_ROOMS.sync_story_collection(level)
  assert(#level.story_rooms == 2 and level.story_rooms[2] == story,
    "canonical collection has no duplicate story records")
  assert(TAK4_ROOMS.story_collection(level) == level.story_rooms)
  assert(TAK4_ROOMS.all_story_rooms(level) == level.story_rooms)
  assert(#TAK4_ROOMS.upper_story_rooms(level) == 1
    and TAK4_ROOMS.upper_story_rooms(level)[1] == story)
  assert(TAK4_ROOMS.story_rooms(level)[1] == story)
  assert(TAK4_ROOMS.is_story_room(story)
    and not TAK4_ROOMS.is_story_room(base))

  story.cells = {
    { slab_owner = story, roof_owner = story },
    { roof_owner = base },
  }
  TAK4_STOREYS.refresh_story_ownership(tower)
  assert(story.roof_owner == story)
  assert(story.cells[2].roof_owner == base)
  assert(story.cells[2].slab_owner == story)

  local below = { name = "BELOW_ROOM" }
  TAK4_ROOMS.set_story_fields(below, {
    story_index = -1, floor_h = -192, ceil_h = -48, ground_datum = 0,
    slab_owner = below, roof_owner = base,
  })
  assert(below.story_index == -1, "negative story_index is representable")
  assert(below.floor_h == -192 and below.ceil_h == -48)
  assert(below.ground_datum == 0 and below.ground_datum ~= below.story_index)
  assert(type(below.story_chunks) == "table"
    and type(below.story_edges) == "table")
  local below2 = {}
  TAK4_ROOMS.set_story_index(below2, -3)
  assert(below2.story_index == -3)
  assert(TAK4_ROOMS.story_index(below) == -1)
  assert(TAK4_ROOMS.ground_datum(below) == 0)

  _G.SEEDS = saved_seeds
end

print("Story room data model passed")
