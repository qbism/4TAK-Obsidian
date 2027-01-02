# 4TAK vertical level design

## Goal

Generate maps that read and play as connected multi-storey places: towers with
distinct floor plates, open atria and overlooks, bridges and balconies at
different elevations, and routes that make those spaces useful rather than
decorative.

## Existing foundation and constraint

4TAK exports true 3D brush geometry. The generator already has:

- A layout seed grid and rooms with floor/ceiling heights.
- A procedural mezzanine that can place a second walkable surface, opening,
  railing and stair inside a tall room.
- Per-seed `z_spans` used by mezzanine/elevator reservations.
- Specialized mezzanine navigation, plus a parametrically built multi-stop
  freight elevator.

Horizontal growth, area assignment and room collection use `S:base_area()`
and `S:set_base_area(A)` before heights exist. The backing `S.area` remains
available to legacy callers. Once a caller knows the elevation, use
`S:area_at(z)` for ownership or `S:space_at(z)` for an indexed interval.
An area lookup falls back to base ownership in a gap; it cannot establish
clearance. Upper rooms can share their host area, so use `space.room` for
room identity.

The index covers both halves of diagonal seeds. Explicit span areas take
precedence over cell areas and base ownership, including during planning
before indexing. Windows pass their opening elevation through both edge
constructors; connections retain the resulting edge areas. Edge storage is
still one slot per direction. Rendering, navigation and placement still
have callers to migrate. Run `lua tools/4TAKbrush/test_vertical.lua` from
the repository root with Lua 5.4 for the ownership regression test.

## First connected storeys

`scripts/storeys_4TAK.lua` searches eligible indoor floors before the legacy
platform pass. A building uses its own ground elevation as Z origin. The
128×128×192 cells have a 48-unit intermediate slab and 144 units clear below.
The top cell uses the existing ceiling, with at least 144 units of clearance.
`S:storey_at(z)` returns the cell containing a clear-space elevation. The
slab and staircase have separate reservations without walkable room cells.

The planner tests all four orientations for a 2×2 entry room, a 2×4 stair
and apron, and an optional adjoining 2×2 room. The stair climbs 12 steps
of 16 units over 288 units, leaving 224 for the approach. Both the stair
and internal doorway are 192 wide. `LEVEL.storeys` records upper rooms and
links. Navigation counts upper room nodes separately from stair nodes.
Rewards and encounters use the upper floor and respect the divider jambs.

Every eligible room/site may become an independent tower; there is no
configured tower-count limit. Tower count is separate from `tak4_storeys`
(floors per tower) and from the legacy mezzanine budget. Each tower gets a stable record and its storey rooms
keep global `STOREY_ROOM_N` names plus a tower id. Storey log lines include
`tower=<id>` so `check_storeys.js` can group and validate each stack
independently.

Tower ground floors connect through the base room graph. Upper floors may also
receive a direct tower bridge when two selected towers have backing rooms in
the same unlocked component, contiguous host space, and matching absolute
floor elevations. The bridge reserves 192-wide x 144-clear endpoints before
walls, emits its deck, walls and roof, opens only the local wall segment, and
projects a bidirectional NAV route. It is skipped when those conditions do not
hold; no bridge is fabricated across a lock boundary. The legacy raised room
crossing is now a collection (`LEVEL.tak4_crossings`, up to two non-overlapping
instances), each with its own NAV route and validation.

### Tower bridge regression

Normal selection takes one candidate per room. The `Deanship` test adds a
second candidate within ROOM_8's high bay. Both towers are built by the
generator; the test supplies no geometry, NAV links or key locations. This
exercises same-hall traversal without relying on a rare alignment of separate
rooms. `tools/4TAKbrush/test_bridges.lua` covers separate rooms on both axes
and rejects locked, offset, obstructed, low and uneven spans.

In a **fresh scratch runner** with current scripts and game data, use single
map, Base, auto size, four storeys, normal gameplay and seed `Deanship`.
From the repository root, with `$r` pointing to that copy:

```powershell
Add-Content "$r/scripts/mezzanine.lua" -Value ("`n" + (Get-Content tools/4TAKbrush/bridge_fixture.lua -Raw)) -Encoding ascii
./tools/seed_sweep.ps1 -Runner $r -Seeds Deanship -Compile
$map = "$r/leakcheck_build/maps/4TAK_01"
node tools/4TAKbrush/check_storeys.js "$map.map" "$r/LOGS.txt" --bridge --key --crossing "--route=$r/route.txt"
./tools/traversal/test.ps1 -Bsp "$map.bsp" -Route "$r/route.txt"
```

The single-tower control uses a fresh copy with `local selected = {tower_candidates[1]}`
in `Mezzanine_build_all`, omits the fixture and replaces `--bridge` with
`--floors=4`. For the unmodified selection, omit both floor and bridge flags.
`--bridge` checks distinct landings, three lanes, headroom, NAV3 index limits,
the reachable exit and each withheld-key flood. The movement route travels
both ways across the deck and replays each tower's stairs separately.

| Deanship selection | Reachable upper nodes | Geometry probes | Pmove waypoints |
| --- | ---: | ---: | ---: |
| First tower only | 354/354 | 286 | 30 |
| Normal four towers | 844/844 | 645 | 61 |
| Five towers with bridge | 892/892 | 794 | 69 |

All three compiled. The bridge linked STOREY_ROOM_17 and STOREY_ROOM_8
at z=160, with four NAV links. Aggregate usage was 5,760 nodes and 26,042
directed links. Withholding blue, red or yellow separately blocked the exit.

`bool_tak4_mezzanine` still controls the vertical pass. Generic mezzanines
keep their own `max_per_level` budget; tower floors no longer consume it.

### Repeated storeys and switchbacks

Before adjacent ceilings and sky planes are finalized, one eligible indoor
ceiling group can request `192 * floors - 48` units of height. Set **Tower
Floors** in the 4TAK options or `tak4_storeys = 4` under `@4TAK_ui` in a
batch config. This includes ground. The slider accepts 2–170; the planner
limits the height to leave 128 units below the map coordinate limit.
Very tall maps can still hit BSP, entity, performance or NAV3 limits.
The final pass rechecks occupancy after machinery placement.
A third floor needs both 2×2 rooms, the 2×4 lower stair approach and six
more cells alongside the stair for the return flight. Smaller spaces keep
the two-storey plan where possible.

Each intermediate floor has two openings. The player arrives in the first room,
crosses the divider into the second and climbs two guarded six-step flights.
The landing provides a 192-unit clear turn. The return flight runs over
the lower stair. Its nav chain starts in the previous wing and ends in
the next entry room. Each plate owns a separate set of room cells at the
same XY coordinates.

### Elevated crossing and key progression

The planner can replace two adjacent wall segments with a raised stair
crossing. Both sides must be clear indoor floors in different rooms of the
same unlocked component. The component search excludes locked, secret and
teleporter links and does not cross quest boundaries. The two approaches
meet on a 192-wide landing 96–192 units above the lower floor. A partition
remains beneath the landing. Navigation checks both ends and each segment.
This connects adjacent rooms independently of the tower site.

Navigation first records when each node becomes reachable with the original
keys. One required key may move to a clear upper node reached in the same
round, before that key is granted. The planner prefers the highest eligible
floor and the original quest. It retains the original position if no safe
candidate exists. Navigation then starts with empty inventory and verifies
progression again, including an independent exit check withholding each key.
The generator no longer creates emergency teleporters for unreachable rooms
or isolated stair approaches. Legacy logs distinguish direct and repaired
reachability; both counts now describe the same graph. Progression failures
block packaging even when strict navigation is off. Check `NAV WARNING:`
and `NAVBRIDGE` for the affected room and coordinates. A disconnected
sample alone does not establish whether the player can see that geometry.

### Park routes, key anchors and real portal endpoints

Park-generation pools and raised terrain cells are checked before their
heights are installed. On each terrace, `protect_park_routes` finds the
cheapest connection between every walk rectangle and stair endpoint, treating
liquid and tower cells as costly. It clears only those paths, so a pool may
still fill the rest of the park without cutting the route to a doorway,
pickup or stair. This addresses the actual terrain gaps behind the previous
`ROOM_7`, `ROOM_42` and `ROOM_25` failures.

Key goals anchor navigation at the emitted pickup position, including Z,
and the storey relocation pass compares that same node's progression tier.
An XY-only lookup could otherwise select the roof of a `TAK4_Item_Closet`
above the pickup. Teleporter connections no longer add graph-only shortcuts:
the renderer records each planned 4TAK pad site, navigation validates the pad
and an outward landing clear of the reverse trigger, and the exporter emits
paired `misc_teleporter` and `misc_teleporter_dest` entities plus a directed
teleport link. A blocked planned endpoint fails progression even when strict
navigation checks are off. Teleporters remain selected by the trunk planner
between grown room clusters, not as isolated-room fallbacks.

### Regression and dedicated-server movement checks

`node tools/genfabs.cjs --storeys-only` regenerates the stair components
and two 384-unit wall inserts for large interiors. `node tools/gen_4TAK_showcase.cjs`
then updates the gallery and catalog.

For a single-map run that generated a stack, keep the matching generation
log and run `node tools/4TAKbrush/check_storeys.js <map> <LOGS.txt>`.
Append `--floors=N`, `--key` or `--crossing` to require a particular result.
This samples exported world solids on every floor, across each flight,
landing and doorway, and checks per-room navigation counts. Use q2tool BSP
for leaks. For a compiled four-floor fixture whose final attempt logged both
`4TAK crossing:` and `4TAK upstairs key:`:

```powershell
$maps = 'path\to\leakcheck_build\maps'
node tools/4TAKbrush/check_storeys.js "$maps\4TAK_01.map" 'path\to\LOGS.txt' --floors=4 --key --crossing --route=route.txt
.\tools\traversal\test.ps1 -Bsp "$maps\4TAK_01.bsp" -Route route.txt
```

For a map with planned teleporter trunks, run
`node tools/4TAKbrush/check_portals.js <map> <LOGS.txt>` against the final
attempt. It checks every emitted `4TAK portal:` line against map entities,
flooring, clear 32x56 player hulls at both ends, and separation of every
landing from every solid portal pad. Actual player touch/teleport transfer is
an engine callback and is not exercised by the Pmove-only adapter; the
compiled BSP entity lump and pad geometry are checked statically. Manual
in-game testing has confirmed the paired teleporters transfer players; the
automated dedicated-server touch-path test is still the follow-up.

The Windows test requires VS 2022 x64, the matching `4TAK-dll/rerelease`
headers and an installed `4TAKded.exe`, `baseq2/game_x64.dll` and base
assets. Override `-GameDir`, `-Headers` or `-VS` as needed. It builds an
adapter in a temporary copy, loads the BSP in the dedicated server, spawns
entities and calls the real DLL's `Pmove` with server collision traces. Each
route starts at its own approach, then walks continuously up and back down
without jump commands. This tests movement against the spawned scene. It
does not run combat, collect items, activate triggers or test two clients.

## Design model

Keep three related but distinct structures:

1. **Plan topology** — the current horizontal room and corridor graph.
2. **Vertical spaces** — walkable floor regions with XY footprint, floor
   elevation, ceiling/headroom, owning room/building, and floor identity.
3. **Traversal graph** — stairs, lifts, ramps, bridges and balcony links
   between vertical spaces, with explicit entry/exit footprints.

Do not treat a seed's occupied volume as a walkable surface, or a visual bridge
as a route until its endpoints connect to floor regions. Preserve the current
2D `S.area` behavior while introducing the vertical model; migrate call sites
to z-aware queries incrementally instead of changing hundreds of assumptions
in one pass.

### Occupancy contract

- A seed may contain multiple non-overlapping occupied ranges, sorted by
  elevation.
- Ranges use `[z1,z2)` semantics: touching boundaries are permitted, but
  queries at a shared boundary resolve consistently.
- A range may name a `floor_h` walk surface inside its volume. Machinery and
  solid-only reservations need not have one.
- Every range has an owner and kind for diagnostics. A failed overlap reports
  the seed and both owners/ranges.
- Reserved shafts exclude unrelated floors, props and encounters without
  suppressing valid spaces elsewhere in the same XY column.

Stage 1 currently applies and validates this contract for registered
mezzanine and machinery spans. The base room graph is still the legacy
single-area representation; this is a guardrail, not the completed 3D index.

## Stages

### 1. Vertical occupancy guardrails — foundation landed

- Centralize span validation and ordering on the seed API.
- Record walk-surface elevations for the existing lower room and mezzanine.
- Validate all registered spans after vertical construction, with one summary
  line in the generation log.
- Preserve the existing geometry and horizontal topology.

### 2. Variable-pitch upper plates — first increment landed

- Upper-room candidates now consider 192/256/320-unit floor pitches when the
  measured ceiling clearance allows them, retaining the adaptive fallback for
  shorter rooms.
- Mezzanine plates now consider larger 4x3, 3x4, 4x4 and 2x5/5x2 footprints.
- Taller, broad plates receive sparse perimeter support posts, helping the
  raised geometry read as a structure instead of a floating slab.
- The storey graph now gives upper rooms distinct identities. Setbacks,
  atrium openings remain future work. See the bridge regression above.

### 3. Vertical circulation and elevated connections — existing integration, next increment

- The current mezzanine stair geometry and nav-node chain share the selected
  rise and step count; the 320-unit case is included in the compiled smoke
  check below.
- Generalize this into stair/elevator cores linking named storeys, rather than
  relying on the single mezzanine-specialized path.
- Attach bridge and balcony endpoints to actual floor regions at their own
  elevations. Support aligned links first, then deliberate changes in height.
- Reserve landings, headroom and co-op widths before room decoration.
- Use the traversal graph to require a valid route to every gameplay-bearing
  upper space and to prevent bridges from terminating over void.

### 4. Navigation, gameplay and quality validation

- Project every walkable floor and connector into the 4TAK nav graph.
- Place starts, items, monsters and encounters on the correct floor identity.
- Check route reachability, vertical bypasses, falls/void edges, ceiling
  clearance, elevator access, and two-player landing/bridge widths.
- Test repeated seeds, compile BSP/VIS/RAD, then inspect representative maps
  with the target DLL and multiple clients. Keep visual variation subordinate
  to readable circulation and landmarks.

## Initial geometry targets

- Use a **64-unit module-dimension quantum**, while retaining 16-unit internal
  geometry alignment for slab thickness, stair details and centered openings.
  The quantum is a composition/alignment rule, not a requirement that every
  brush vertex sit on a 64-unit grid.
- Preserve the current 128-unit XY planning grid and 16-unit internal
  alignment while introducing vertical occupancy. Larger 256/384-unit
  footprints can compose from existing planner cells; changing legacy seed
  dimensions requires separate map-quality validation.
- Use **192 units floor-to-floor as the starting pitch**: it accommodates the
  current 48-unit slab with roughly 144 units clear below it. Lower pitches
  require a separate headroom/slab study rather than silently shrinking
  clearance.
- Retain at least 128 units of clear walkable headroom as the first-pass
  generator minimum; treat the target runtime's collision hull as authoritative.
- Use 192 units as the initial clear width for shared player routes. A railing,
  stair, door frame or lift opening must not reduce the actual clear width
  below that target.
- Expose one readable vertical landmark (atrium, exterior tower face, shaft or
  framed vista) for each major multi-storey cluster; avoid repeating identical
  floor plates as an unbroken stack.

These are generator starting constraints, not proof of runtime fit. BSP
compilation and in-engine two-player traversal remain required.

## Dedicated-server regression results

All five fixtures passed q2tool BSP leak checks, fixed-solid overlap checks
and round-trip movement. The key detour walks within five units of the
exported pickup XY on the expected floor. The crossing has its own start.

| Seed | Floors | Geometry probes | Movement waypoints | Coverage |
| --- | ---: | ---: | ---: | --- |
| Deanship | 4 | 286 | 30 | Blue key detour and ROOM_25 ↔ ROOM_30 |
| Dandruff Foxhole | 4 | 237 | 21 | Stairs and dividers |
| Highbay | 5 | 326 | 29 | Stairs and dividers; red key checked in export |
| Freight | 6 | 414 | 41 | Yellow key detour |
| Freight | 16 | 1294 | 121 | Yellow key detour; 460/460 upper nodes reachable |

The original `Deanship` crossing is conditional: a coverage reroll can
replace it with a four-floor tower and no crossing. Use the final attempt's
log to select the checks. The 16-floor run uses sparse navigation with
explicit stair landing nodes.

The navigation-root-cause checkpoint rechecked the compiled pad-free fixtures:
`Dandruff Foxhole` passed 238 probes and 25 movement waypoints (blue key on
the fourth floor), `VerticalStageOne` passed 62 probes and 9 waypoints, and
the `Deanship` map 1 control compiled cleanly on its reroll after the first
attempt failed progression on an unreachable yellow key (its separate map 3
still has a pre-existing leak outside any changed geometry). `check_portals.js`
passed all three Dandruff trunk connections, each with a matched pad and
landing.
Both Freight runs flagged a buried infantry spawn outside the tower and an
avoidable fraction of 0.66. Highbay also reported a layout metric warning.

## Earlier three-storey regression results

`Deanship` (ROOM_8) and `Dandruff Foxhole` (ROOM_33) each generated a
third floor, passed 149 geometry probes and reached all four upper rooms
directly. Each stack has 197 nav nodes including stairs and landing.
`Dandruff Foxhole rEmS`, `Foundry` and `VerticalStageOne` retained two
storeys and passed 61 probes apiece. `VerticalStageOne` still needed a
ROOM_54 access pad to reach the upper rooms. All five passed q2tool BSP
without rerolls, fixed-solid overlaps or sky mismatches. In-engine stair
and co-op movement remain untested.

## Earlier two-storey regression results

The initial five-seed q2tool BSP sweep passed with zero errors and no
rerolls. Each map generated two upper rooms, passed 61 exported geometry
probes and reached all 96 stack nodes (84 room nodes and 12 stair nodes)
after access repairs. The sweep covered all four stair orientations.

| Seed | Host | Stair direction | Upper rooms reachable before access repairs |
| --- | --- | --- | --- |
| Dandruff Foxhole rEmS | ROOM_20 | 6 | 2/2 |
| Dandruff Foxhole | ROOM_25 | 4 | 0/2 |
| Foundry | ROOM_58 | 4 | 2/2 |
| Deanship | ROOM_40 | 8 | 2/2 |
| VerticalStageOne | ROOM_25 | 2 | 0/2 |

The two indirect routes used access pads to ROOM_10 and ROOM_54,
respectively. Both stair endpoints connected in each case. These checks
do not establish in-engine traversal.

## Earlier mezzanine verification

The four-seed compile sweep completed 4/4 with zero final check errors (one
seed used one reroll). The targeted 320-unit upper-floor case compiled with
zero warnings, validated 12 spans on 6 seeds, and had 48/48 upper nav nodes
reachable. The exported map check found 1 single-player and 4 co-op starts.
This confirms generator/compiler behavior only; it is not an in-game movement
or visual acceptance test.
