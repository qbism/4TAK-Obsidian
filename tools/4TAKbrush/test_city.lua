-- Run from the repository root with Lua 5.4.
GAME = {format="4TAK"}
AMBIENT_LIGHT = {0}
TAK4_DIAG = {}
gui = {add_brush=function() end}
dofile("scripts/brush.lua")

local function submit(props,contents)
  local face={x=0,y=0,tex="e3u1/window4_1",contents=contents}
  local other={x=0,y=128,tex="e3u1/citycomp1"}
  raw_add_brush({props,face,other,{x=128,y=0},{b=0},{t=128}})
  assert(other.contents==nil)
  return face.contents
end
assert(submit({m="solid"})==1)
assert(submit({m="solid"},2)==2)
assert(submit({m="solid",contents=2})==nil)
assert(submit({m="solid",detail=1})==nil)
assert(submit({m="solid",link_entity="door"})==nil)
assert(submit({m="liquid"})==nil)
print("City structural face flags passed")
