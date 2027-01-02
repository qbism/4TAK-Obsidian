# City sealing and terrain navigation fixes

## BSP sealing

* `e3u1/window4_1` is a stock City wall texture whose WAL defaults to
  `CONTENTS_WINDOW`. q2tool reports mixed face contents and leaves the
  brush unable to seal. `scripts/brush.lua` now sets explicit
  `CONTENTS_SOLID` on that texture's faces for ordinary structural solids
  only; authored glass, liquids, details, noclip and entity brushes keep
  their existing flags. The texture itself is unchanged. A six-seed City
  sweep produced zero mixed-content brushes.
* Enclosed-cave skylights above the nominal cave ceiling could leave the
  rim of the structural roof fill open. `scripts/render.lua` now clamps
  such isolated cave skylights to the host ceiling plane before the writer
  expands the sky slab. Outdoor parks, scenic areas and grouped sky
  regions keep their own planes. This removed the remaining Highbay leak.
* A ceiling fan candidate could be overtaken by a train or conveyor
  reservation after candidate scoring. `scripts/facility_4TAK.lua`
  rechecks its seed before emitting geometry, preventing the overlapping
  span crash seen on Dandruff Foxhole.

## Terrain navigation

* Liquid park cells have a walkable surface height but a bed 256 units
  below it. Floor traces therefore dropped or omitted those cells and
  split large wilderness rooms. Nature cell probes now create swim-plane
  nodes flagged `NODE_UNDERWATER` (plus hazard flags for damaging liquids)
  and validate short swim links by headroom and span.
* Cell probes keep up to two opposing cells per nature seed instead of
  every cell; this preserves narrow paths without exhausting node limits.
  Optional cycle shortcuts in nature rooms are skipped so the NAV3 link
  budget goes to connectivity. The directed link budget is raised from
  26000 to 32000, below the NAV3 writer's 32767 limit.

## Verification

All runs use isolated copies of the stock configuration. City themes are
forced in the scratch runner only.

| Map | Result | Navigation |
| --- | --- | --- |
| City Deanship | 0 errors, 1 layout warning | 7552 nodes, 12241 links; exit, all keys, 420/420 upper nodes and 29/29 rooms reachable (previously exit and blue key unreachable) |
| City Steel | 0 errors | 6836 nodes, 29722 directed links; 22/22 rooms, 240/240 upper nodes |
| City Highbay | 0 errors, 1 layout warning | 6927/7163 nodes reachable, exit and 482/482 upper nodes reachable; 34/35 rooms (one optional room remains unreachable; link cap 32000) |
| City Dandruff Foxhole | 0 errors, 1 layout warning | 6849/6853 nodes; 37/37 rooms, 290/290 upper nodes |
| City Freight | 0 errors, 1 layout warning | 6206/6268 nodes; 38/38 rooms, 658/658 upper nodes |
| City Foundry | 0 errors, 1 layout warning | 6897/6955 nodes; 34/34 rooms, 934/934 upper nodes |
| Base Deanship | 0 errors | 5724/5758 nodes, 33/33 rooms, 844/844 upper nodes |
| Industrial Deanship | 0 errors | 5563/5633 nodes, 32/32 rooms, 238/238 upper nodes |

`check_storeys.js` on compiled City Deanship passed 288 floor and
headroom probes and the movement replay passed 28 Pmove waypoints along
the four-floor tower. `mixed.js` reported zero mixed-content brushes, and
base/industrial controls retained their previous reachability.

The Deanship layout avoidable-fraction warning is a retained generation
quality hint, not a navigation error. `tools/4TAKbrush/test_city.lua`
covers the structural face override.
