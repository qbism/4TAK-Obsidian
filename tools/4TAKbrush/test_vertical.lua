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
