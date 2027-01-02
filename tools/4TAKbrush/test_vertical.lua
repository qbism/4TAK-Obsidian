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
