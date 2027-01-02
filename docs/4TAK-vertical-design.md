# 4TAK vertical level design

This file records durable vertical-layout rules and implemented system design.
For current migration status see [vertical migration](4TAK-vertical-migration.md),
for commands and fixtures see [vertical testing](4TAK-vertical-testing.md), and
for historical verification output see [vertical results](4TAK-vertical-results.md).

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
available to legacy callers during the migration. Once a caller knows the
elevation, use `S:area_at(z)` for ownership or `S:space_at(z)` for an indexed
interval. An area lookup falls back to base ownership in a gap; it cannot
establish clearance. Upper rooms can share their host area, so use
`space.room` for room identity.

Base-shell and ground-only code must call `:base_area()` explicitly; never
convert those callers to `area_at()` arbitrarily. Elevation-aware code uses
explicit z geometry (`TAK4_GEOMETRY`, `storeys_4TAK.build`, tower spans).
Edge and chunk `E.area` / `chunk.area` values are real area objects, not the
legacy seed shortcut.

The vertical index covers both halves of diagonal seeds. Explicit span areas
take precedence over cell areas and base ownership, including during planning
before indexing. Windows pass their opening elevation through both edge
constructors; connections retain the resulting edge areas. Edge storage is
still one slot per direction.

## Design model

Keep three related but distinct structures:

1. **Plan topology** - the current horizontal room and corridor graph.
2. **Vertical spaces** - walkable floor regions with XY footprint, floor
   elevation, ceiling/headroom, owning room/building, and floor identity.
3. **Traversal graph** - stairs, lifts, ramps, bridges and balcony links
   between vertical spaces, with explicit entry/exit footprints.

Do not treat a seed's occupied volume as a walkable surface, or a visual bridge
as a route until its endpoints connect to floor regions. Migrate call sites to
z-aware queries incrementally instead of changing hundreds of assumptions in
one pass.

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

The contract is applied and validated for registered storey, mezzanine,
crossing, bridge and machinery spans. The base room graph is still the legacy
single-area representation; this is a guardrail, not the completed 3D index.
See [vertical migration](4TAK-vertical-migration.md) for the remaining work.

## Implemented vertical systems

### Connected storeys and towers

`scripts/storeys_4TAK.lua` searches eligible indoor floors before the legacy
platform pass. A building uses its own ground elevation as Z origin. The
128x128x192 cells have a 48-unit intermediate slab and 144 units clear below.
The top cell uses the existing ceiling, with at least 144 units of clearance.
`S:storey_at(z)` returns the cell containing a clear-space elevation. The
slab and staircase have separate reservations without walkable room cells.

The planner tests all four orientations for a 2x2 entry room, a 2x4 stair
and apron, and an optional adjoining 2x2 room. The stair climbs 12 steps
of 16 units over 288 units, leaving 224 for the approach. Both the stair
and internal doorway are 192 wide. Canonical `LEVEL.story_rooms` holds base
(surface story 0) and upper story rooms; `LEVEL.storeys` records links,
towers and the deprecated upper-only `rooms` compatibility view. Navigation
counts upper room nodes separately from stair nodes.

Every eligible room/site may become an independent tower; there is no
configured tower-count limit. Tower count is separate from `tak4_storeys`
(floors per tower) and from the legacy mezzanine budget. Each tower gets a
stable record and its storey rooms keep global `STOREY_ROOM_N` names plus a
tower id. Storey log lines include `tower=<id>` so `check_storeys.js` can
group and validate each stack independently.

### Repeated storeys and switchbacks

Before adjacent ceilings and sky planes are finalized, one eligible indoor
ceiling group can request `192 * floors - 48` units of height. Set **Tower
Floors** in the 4TAK options or `tak4_storeys = 4` under `@4TAK_ui` in a
batch config. This includes ground. The slider accepts 2-170; the planner
limits the height to leave 128 units below the map coordinate limit. Very
tall maps can still hit BSP, entity, performance or NAV3 limits. The final
pass rechecks occupancy after machinery placement.

A third floor needs both 2x2 rooms, the 2x4 lower stair approach and six more
cells alongside the stair for the return flight. Smaller spaces keep the
two-storey plan where possible. Each intermediate floor has two openings.
The player arrives in the first room, crosses the divider into the second and
climbs two guarded six-step flights. The landing provides a 192-unit clear
turn. The return flight runs over the lower stair. Its nav chain starts in
the previous wing and ends in the next entry room. Each plate owns a separate
set of room cells at the same XY coordinates.

`bool_tak4_mezzanine` still controls the vertical pass. Generic mezzanines
keep their own `max_per_level` budget; tower floors do not consume it.

### Upper galleries and multi-path storeys

Each tower level has its own footprint. A tower whose core has two rooms
(entry and wing) may add an upper gallery behind them on any clear level. The
gallery spans the full core width and receives two 192-wide doorways, one
from each core room, making a loop instead of a dead end. It is placed inside
the host room when its eight cells are free, or above an adjacent indoor roof
when the gallery slab clears that ceiling by at least 32 units, the adjacent
room is in the same unlocked component and no other selected tower owns it.
Other locked rooms, chunks, diagonal cells and reserved spans are rejected.

Doorways are cut like room connections, and the host room and its ground-level
graph are never modified. Its slab, perimeter walls, header and roof are
generated with the level; only levels with a complete clean footprint gain
the extra plate. `V.find` prefers a tower origin with room for this gallery,
while a single planned tall room still supplies the same maximum height.
Hosts whose footprint is irregular or too narrow stay on their core plate.
Ceiling groups are not raised retroactively for neighbours.

### Tower bridges and stair bridges

Tower ground floors connect through the base room graph. Upper floors may
receive a direct tower bridge when two selected towers have backing rooms in
the same unlocked component, contiguous host space, and compatible floor
elevations. The bridge reserves 192-wide x 144-clear endpoints before walls,
emits its deck, walls and roof, opens only the local wall segment, and projects
a bidirectional NAV route. It is skipped when those conditions do not hold;
no bridge is fabricated across a lock boundary.

Bridge planning runs as a separate pass after all upper growth plans; upper
growth never requires or triggers a bridge. It uses each candidate storey's
resulting plate bounds, including any gallery edge, so wider or nearer upper
plates expose their own perimeter and landing cells. Bridge mouths may
therefore open from a gallery wall or a wider core edge.

The planner first prefers equal-level spans. When none fits it can connect two
upper floors whose elevations differ by a multiple of 16 up to one storey
pitch (192), provided the gap holds the 24-unit treads and two 48-unit
landings (minimum 96 units beyond the run), addressing mismatched storey datums
without forcing every tower to share one base elevation. The generated bridge
is a stepped solid deck with side walls rising to the higher roof, its stair
path projected into NAV at each tread, and the usual unrestricted 192-wide
passage. Openings are cut at the two different tower levels and NAV links
both tower chains independently.

### Elevated crossings

The legacy raised room crossing is a collection (`LEVEL.tak4_crossings`, up to
two non-overlapping instances), each with its own NAV route and validation.
The planner can replace two adjacent wall segments with a raised stair
crossing. Both sides must be clear indoor floors in different rooms of the
same unlocked component. The component search excludes locked, secret and
teleporter links and does not cross quest boundaries. The two approaches meet
on a 192-wide landing 96-192 units above the lower floor. A partition remains
beneath the landing. Navigation checks both ends and each segment. This
connects adjacent rooms independently of the tower site.

### Key progression and navigation rules

Navigation first records when each node becomes reachable with the original
keys. One required key may move to a clear upper node reached in the same
round, before that key is granted. The planner prefers the highest eligible
floor and the original quest. It retains the original position if no safe
candidate exists. Navigation then starts with empty inventory and verifies
progression again, including an independent exit check withholding each key.
The generator no longer creates emergency teleporters for unreachable rooms
or isolated stair approaches. Legacy logs distinguish direct and repaired
reachability; both counts now describe the same graph. Progression failures
block packaging even when strict navigation is off. Check `NAV WARNING:` and
`NAVBRIDGE` for the affected room and coordinates. A disconnected sample alone
does not establish whether the player can see that geometry.

### Park routes, key anchors and real portal endpoints

Park-generation pools and raised terrain cells are checked before their
heights are installed. On each terrace, `protect_park_routes` finds the
cheapest connection between every walk rectangle and stair endpoint, treating
liquid and tower cells as costly. It clears only those paths, so a pool may
still fill the rest of the park without cutting the route to a doorway, pickup
or stair.

Key goals anchor navigation at the emitted pickup position, including Z, and
the storey relocation pass compares that same node's progression tier. An
XY-only lookup could otherwise select the roof of a `TAK4_Item_Closet` above
the pickup. Teleporter connections no longer add graph-only shortcuts: the
renderer records each planned 4TAK pad site, navigation validates the pad and
an outward landing clear of the reverse trigger, and the exporter emits paired
`misc_teleporter` and `misc_teleporter_dest` entities plus a directed teleport
link. A blocked planned endpoint fails progression even when strict navigation
checks are off. Teleporters remain selected by the trunk planner between grown
room clusters, not as isolated-room fallbacks.

## Stages

### 1. Vertical occupancy guardrails - foundation landed

- Centralize span validation and ordering on the seed API.
- Record walk-surface elevations for existing lower rooms and mezzanines.
- Validate all registered spans after vertical construction, with one summary
  line in the generation log.
- Preserve the existing geometry and horizontal topology.
- Landed story-room data foundation (stage A): canonical `LEVEL.story_rooms`
  with signed `story_index`, separate ground datum, explicit slab/roof
  ownership and story-local chunk/edge containers; geometry unchanged.
- Landed story-local renderer/prefab context (stage B1): explicit seed-grid
  lookup and story context (`TAK4_STORY_CONTEXT`/`TAK4_ROOMS.render_context`)
  for render/prefab helpers, populated `story_chunks`/`story_edges`, shared
  `Render_chunk`/geometry/material path for upper floors/ceilings/walls, and
  per-story exposure refreshed at index with a window-eligibility helper.
  `TAK4_STOREYS.build` now owns structural slots/opening cuts only.
- Landed story prefab/window/door-frame/skinning parity (stage B2): per-cell
  exposure (`exposure.cell_dirs`) drives existing window prefabs on exposed
  story boundary edges through shared `Fab_pick`/`Fabricate` with story
  material skins; sealed edges, interior dividers, stair cuts and bridge
  mouths stay opaque. Full-height story wall runs use shared `build_walls`
  bays/trim; exposed window cells cut wall runs (with a top lintel on taller
  stories) and 192-wide story door links get shared `kind="door"` prefabs
  (frame + linked `func_door` leaf brush model, `wait=-1`/`speed=200`/
  `door_action`, 192-wide clear leaf inside a 256-wide frame centered on the
  link at the story floor). Door links stay unchanged (`width=192`,
  `center`/`dir`/`line`), use story ceiling lintels and material skins, and
  fall back to the non-blocking arch frame only when no door prefab is
  available. Explicit `is_secret`/`secret` door flags choose the secret
  prefab (automatic secret assignment remains deferred). Picks use an
  isolated deterministic RNG stream; base rooms keep their existing
  window/prefab path. Navigation treats planned story door openings as open
  192-wide static passages so the closed movable leaf does not break links.
- Landed story-room gameplay/quest graph foundation (stage D1): unified
  playable room iteration (`each_playable`/`playable_rooms`) includes base +
  story rooms once (no host double count); story rooms receive ordinary
  room-facing metadata (role flags, inherited theme/zone/main_tex/quest,
  own extent, secret support, arc role/pressure and `tak4_budget` with normal
  items/monsters/secrets/dressing ceilings) without mutating host base areas;
  stair/gallery/bridge/crossing links carry normal connection semantics
  (`R1`/`R2`, `other_room`, kinds, lock/eligibility flags) and attach to
  story `conns` only, with base↔story connectivity exposed non-destructively
  through unified link views; quest reachability/layout and arc/interest/
  balance reports include story rooms/links when storeys exist while
  pre-build behavior stays base-only. Base room budgets/placement stats and
  generated geometry are unchanged (D2 executes the prepared budgets).
- Landed story gameplay execution/spots/dressing (stage D2): story rooms now
  receive story-local placement context/spots derived from their own cells
  and shared engine spot grid (`TAK4_STORY_GAMEPLAY` in
  `scripts/story_gameplay_4TAK.lua`), with wall/trim clearance, doorway/arch,
  stair cut/landing, bridge mouth, railing/solid/span reservations and an
  explicit geometric fallback. Normal encounter and pickup pipelines include
  story rooms after base rooms in isolated deterministic streams, execute
  `tak4_budget` items/monsters/dressing and explicit secret-slot ceilings,
  update `LEVEL.mon_stats`/`LEVEL.item_stats`/`LEVEL.mon_count`,
  `R.entities`/`tak4_budget_used`, and log `4TAK story surface:`/`4TAK story
  spots:`/`4TAK story gameplay:` plus balance placed fields; the legacy
  per-mezzanine storey reward shortcut is skipped for storey plates
  (non-storey mezzanines keep legacy behavior). Story secret rooms require
  explicit `is_secret`/`set_secret` (no automatic hidden gallery access).
  The B/D surface follow-up landed too: story floor and ceiling chunks emit
  guard-free perimeter trim/sink inlays in the story theme trim material, an
  optional floor content prefab (budgeted as one dressing slot and recorded
  in `_tak4_surface_rects`), and flush ceiling fixtures/lights chosen by the
  shared bounded `TAK4_LIGHT` helper (also used by base layout/render; 4TAK
  light -> `TAK4_Ceiling_Twin`, headroom/fixture fit, theme `light_group`/
  `ceil_light_prob`, budgeted by cells/units/role) through story material
  skins in isolated `tak4-story-surface:*` streams with explicit context and
  no global `SEEDS`. Larger story prop kits (size classes 128/64/32 with
  actual fab bbox validation) are placed where footprint/height allow,
  avoiding 28-unit wall insets, door/arch/stair/return-stair/bridge-mouth
  guards, solids, motion and reserved spans, cell-center headroom probes and
  existing surface/dressing footprints, with a 26% area cap and safe skip
  when no footprint fits; reserved footprints keep story-local spots clear.
  Story door links now emit real shared `kind="door"` prefabs with linked
  `func_door` leaf entities (192-wide passage, story floor/skin/lintel,
  explicit-secret-ready prefab selection). Diagonal story-cell window support
  landed: diagonal seed halves (`1/3/7/9` including `.top`) classify their two
  cardinal outer borders plus the diagonal split side from the sibling half
  (explicit story context/grid lookup; sealed internal/occupied/missing
  splits), populate diagonal edge descriptors, and plan existing
  `where="diagonal"` window prefabs with 45-degree rotated transforms,
  jambs/lintels cut from diagonal wall runs, and normal edge windows on
  exposed cardinal outer borders. Sealed splits and internal diagonal edges
  stay opaque; no global `SEEDS` lookups. Production storey tower sites remain
  rectangular (`mez_seed_usable` rejects diagonal cells), so diagonal support
  is exercised by synthetic story cells/tests rather than emitted towers.
  Remaining gaps: automatic story secret assignment/hidden access and
  below-ground stories (stage C remains deferred).

### 2. Variable-pitch upper plates - landed

- Upper-room candidates consider 192/256/320-unit floor pitches when the
  measured ceiling clearance allows them, retaining the adaptive fallback for
  shorter rooms.
- Mezzanine plates consider larger 4x3, 3x4, 4x4 and 2x5/5x2 footprints.
- Taller, broad plates receive sparse perimeter support posts.
- The storey graph gives upper rooms distinct identities. Setbacks and atrium
  openings remain future work.

### 3. Vertical circulation and elevated connections - towers, galleries and bridges landed

- Mezzanine stair geometry and nav-node chains share the selected rise and
  step count; the 320-unit case is part of the compiled smoke checks.
- Storey towers, galleries, stairs and stepped bridges connect named storeys
  with explicit elevations.
- Attach bridge and balcony endpoints to actual floor regions at their own
  elevations; aligned spans are preferred, with stair bridges for mismatches
  up to one pitch.
- Remaining: below-ground stories (stage C), diagonal story-cell support in
  production storey site eligibility (still rectangular; story
  context/renderer support landed for synthetic/present diagonal cells), and
  generalized stair/elevator cores not tied to the legacy mezzanine path;
  story-room gameplay parity landed through stage D2 (remaining D2 gaps noted
  above).

### 4. Navigation, gameplay and quality validation - in progress

- Project every walkable floor and connector into the 4TAK nav graph.
- Storey and gallery rooms are first-class for budgets, exposure, arc roles
  and quest/room/link iteration (stage D1 landed); stage D2 plus the B/D
  surface follow-up place normal prefab dressing (mixed larger kits),
  floor/ceiling trim, floor content prefabs, flush ceiling lighting,
  items, monsters/encounters and explicit secret slots on the correct floor
  identity using story-local spots; story door links emit shared door
  prefabs/`func_door` leaves as well (remaining gaps: automatic hidden
  secrets, and stage C below-ground stories).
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
