# 4TAK data contracts

This file records the **currently implemented** in-memory record schemas,
owners and lifecycle phases for 4TAK's vertical and placement data. It is a
working contract for incremental migration, not a description of the target
model (see [vertical design](4TAK-vertical-design.md) and
[vertical migration](4TAK-vertical-migration.md) for the target).

Compact LuaCATS/EmmyLua annotations mirroring this document live in
`scripts/types_4TAK.lua`. That file is **annotation-only**: it contains only
comments, is not imported by `scripts/obsidian.lua`, and has no runtime
behavior. Keep the doc, the annotations and the code in sync when a record
changes.

Required means "created by the constructor/producer before consumers rely on
it". Fields marked optional may be absent; consumers must tolerate nil unless
the phase table says otherwise.

## Naming, exports and import rules

- `scripts/obsidian.lua` is the import manifest: one `gui.import(...)` per
  line, in dependency order, into one shared global Lua environment (there is
  no `require`). Keep the order unless a dependency actually changes.
- Public module APIs are **module-prefixed global tables/functions**:
  `TAK4_VERTICAL`, `TAK4_ROOMS`, `TAK4_STOREYS`, `TAK4_FACILITY`,
  `TAK4_GEOMETRY`, `TAK4_MACHINERY`, `TAK4_STORY_CONTEXT`,
  `TAK4_STORY_GAMEPLAY`, `ROOM_CLASS`,
  `AREA_CLASS`, `SEED_CLASS`, etc. Class tables end in `_CLASS`; 4TAK-specific
  modules use the `TAK4_` or `_4TAK` prefix.
- File-local helpers stay `local`. Prefer local functions/tables over adding
  new generic globals; do not introduce new bare names such as `SEEDS`-style
  ad-hoc globals in new code (use the explicit data passed on `LEVEL`).
- Existing generic/legacy globals are tolerated for compatibility. **Mass
  renames and file splits are deliberately deferred** until the data-model
  migration is complete; do not move or rename functions just for style. The
  section-order headers in `vertical_4TAK.lua` and `storeys_4TAK.lua` document
  their current order; they do not authorize reordering.

## Phase map

Level generation runs `Level_build_it` stages in this order (see `AGENTS.md`):
`level-init` -> `topology` -> `quests` -> `rooms-and-architecture` ->
`encounters` -> `pickups` -> `upper-floor-gameplay` -> `navigation`.
Inside `rooms-and-architecture` (`Room_build_all` in `scripts/room.lua`):

1. facades, important placement, lighting, autodetail volume;
2. traps and decoration pass 1;
3. `TAK4_FACILITY.plan` (creates `LEVEL.tak4_motion`,
   `LEVEL.tak4_fixtures`, `LEVEL.tak4_lamps` and room facility plans), doors;
4. floor/ceiling heights and sky heights;
5. `TAK4_FACILITY.connect` and `TAK4_FACILITY.plan_routes`;
6. `Mezzanine_build_all` (towers, galleries, bridges, legacy mezzanines),
   `TAK4_STOREYS.cross`, then `TAK4_VERTICAL.index(LEVEL, SEEDS)`;
7. decoration pass 2, vistas, borders, autodetail, cage rails, corners;
8. render properties/chunks/skies/areas;
9. `TAK4_FACILITY.install`, `Seed_validate_z_spans`, triggers and
   placement spots (`Render_determine_spots`: base rooms first, then the
   `TAK4_STORY_GAMEPLAY` dressing + story-local spot pass).

Base rooms and areas exist from `topology`. Heights, materials and vertical
spans appear later in `rooms-and-architecture`. The canonical
`LEVEL.story_rooms` collection is synchronized during vertical construction
(`TAK4_STOREYS.build`/`construct`) and again by `TAK4_VERTICAL.index`; base
rooms are registered as surface story records (`story_index = 0`) and upper
story rooms append as they are built. Story rooms, bridges, crossings and the
vertical index exist only after substep 6. `TAK4_STOREYS.build` publishes
structural shell slots and populates `story_chunks`/`story_edges` per story
room; `Render_all_chunks` consumes them through `Render_chunk` and the story
context during render (substep 8), and `TAK4_VERTICAL.index` refreshes story
exposure, normalizes story links and prepares ordinary story metadata/
`tak4_budget` (`TAK4_ROOMS.prepare_level`; `ArcTAK4_sync_story_rooms` when the
arc module is loaded). All geometry and entities must be emitted before
`navigation` (`NavTAK4_build`). Stage D1 prepared the story metadata/budget
ceilings; stage D2 executes them in `encounters`/`pickups` (story rooms run
after base rooms in isolated deterministic streams) and in the
`Render_determine_spots` story pass. Story floor/ceiling chunks also render
surface content during `Render_all_chunks`: guard-free perimeter trim/sink
inlays, floor content prefabs (budgeted as one dressing slot and reserved as
`_tak4_surface_rects`) and flush ceiling fixtures/lights selected through the
shared bounded `TAK4_LIGHT` helper, all in isolated `tak4-story-surface:*`
streams. Story door links emit shared `kind="door"` prefabs through the same
`Fab_pick`/`Fabricate` path (frame + linked `func_door` leaf brush model,
story skin/ceiling lintel, isolated RNG); the `4TAK story doors: doors=...
secret=... arch_frames=...` summary is logged with the story summaries. The
legacy `upper-floor-gameplay` pass keeps only non-storey mezzanines; storey
plates are skipped.

---

## SEED

Owner/class: `SEED_CLASS` in `scripts/seed.lua`; the live grid is the `SEEDS`
table (`SEED_W x SEED_H` of seeds) created by `Seed_init(LEVEL)` and passed
explicitly through generator functions. `TAK4_VERTICAL.index` also stores the
active grid as `LEVEL.tak4_seeds` for facade queries.

Created by `Seed_create` / `Seed_init`:

| Field | Required | Meaning |
| --- | --- | --- |
| `sx`, `sy` | yes | Seed coordinates in the planning grid. |
| `x1`, `y1`, `x2`, `y2` | yes | World XY square (128 units at the current `SEED_SIZE`). |
| `mid_x`, `mid_y` | yes after `calc_mid_point` | Midpoint used by geometry. |
| `name` | yes | Debug name (`SEED [x,y]`, `B`/`T` for diagonal halves). |
| `edge`, `m_cell` | yes (tables) | Edge/geometry caches. |
| `z_spans` | yes (table) | Sorted occupancy intervals; may be empty. |
| `diagonal` | optional | `1/3` on the stored bottom half, `10-n` on `.top`; `"dead"` for killed halves. |
| `top`, `bottom` | optional | Diagonal split link; `.bottom` only on `.top`. |
| `area` | optional | **Legacy base-area compatibility alias** backing `base_area()`. |
| `room` | optional | Base room convenience pointer set during seed collection. |
| `edge[dir]`, `chunk`, `floor_h`, `ceil_h`, `floor_mat`, `ceil_mat` | optional | Per-seed layout/override fields (base pipeline). |
| `spaces` | optional | List of `TAK4_VERTICAL` spaces for this seed after indexing. |
| `is_dead`, `must_walk`, `tak4_crossing`, `tak4_route_open`, `tak4_...` | optional | Lifecycle/planner marks. |

Ownership and compatibility:

- `S:base_area()` / `S:set_base_area(A)` are the ownership contract. They read
  and write the backing `S.area` field; `S.area` is a compatibility alias being
  removed and new/migrated code must not read or write it directly.
- `base_area()` is ground/base ownership only. Horizontal growth, area
  assignment, base shell/sealing, roads, ground fixtures/routes and
  `basic_area` queries use it explicitly. Do not convert those callers to
  `area_at(z)`.
- `S.room` is assigned by `ROOM_CLASS.try_collect_seed` during
  `Area_analyse_areas` (topology) for base-room bookkeeping. It is not an
  elevation-aware owner pointer.
- `S:set_base_area(nil)` is used when killing seeds/areas; dead diagonal halves
  are marked `is_dead` and cleared.

### Diagonal seeds

`SEED_CLASS.split(S, diagonal)` (asserts diagonal `1` or `3`) turns `S` into
the bottom half and creates `S.top` (`diagonal = 10 - diagonal`, `top.bottom =
S`, names `SEED [x,y,B]` / `[x,y,T]`). Only the stored square `SEEDS[sx][sy]`
is in the grid; the top half is reached through `.top`. `join_halves(S)`
restores the square, kills the top half (`is_dead`, `diagonal="dead"`) and
clears its base area/room/edge/z_spans. Both halves own separate area,
heights and `z_spans`; the vertical index visits both. Use
`S:neighbor(dir, nodir, SEEDS)` (not raw grid offsets) when diagonals matter;
it resolves the appropriate half and returns nil at map edges.

### `z_spans` (`Z_SPAN`)

`S:add_z_span(span)` appends and sorts non-overlapping `[z1, z2)` intervals.
Its assertions are part of the contract:

- required: finite numeric `z1`, `z2` with `z2 - z1 > 0.01` (swapped if
  reversed), non-nil `owner`, non-empty string `kind`;
- optional: numeric `floor_h` (walk surface) must satisfy
  `z1 <= floor_h < z2`; `name` (debug), `area` (explicit area override),
  `cell` (story cell);
- overlaps are rejected with an error naming both spans/owners.
- `z_span_free(z1,z2)` / `z_span_at(z)` / `z_span_count()` / `z_span_validate()`
  / `z_span_list_str()` are the query/validation API. `z_span_at` uses
  half-open `[z1,z2)`.
- `Seed_validate_z_spans(SEEDS)` runs near the end of
  `rooms-and-architecture` (after `TAK4_FACILITY.install`) and logs the
  summary line.
- Writers: legacy mezzanines (`kind="mezzanine"`, `kind="room"`),
  `TAK4_STOREYS.build` (`kind="room"`, `kind="slab"`), `TAK4_STOREYS.cross`
  (`kind="crossing"`), `TAK4_STOREYS.build_bridges` (`kind="bridge"`),
  machinery/facility routes/spans (`kind="machinery"`). `TAK4_VERTICAL.index`
  only reads spans (or synthesizes a base span when none exist).

### Elevation queries

| Query | Returns | Notes |
| --- | --- | --- |
| `S:base_area()` | `AREA` or nil | Ground/base owner; no z semantics. |
| `S:area_at(z)` | `AREA` or nil | Indexed space area if indexed; else explicit span area/cell area; else base area fallback in gaps. **Not a clearance proof.** |
| `TAK4_VERTICAL.area_at(LEVEL,S,z)` | `AREA` or nil | Same resolution using the level index when present. |
| `S:space_at(z)` / `TAK4_VERTICAL.space_at(LEVEL,S,z)` | `TAK4_SPACE` or nil | Indexed interval containing z (`z1 <= z < z2`). Use `space.room` for room identity (upper rooms share the host area). |
| `S:storey_at(z)` | `STOREY_CELL` or nil | Defined in `storeys_4TAK.lua`: returns `z_span_at(z).cell` (walkable story cell), independent of the index. |

`S:spaces_in(z1,z2)` and `TAK4_VERTICAL.spaces_in(LEVEL,area)` are list
helpers. Before `TAK4_VERTICAL.index`, `S:space_at(z)` has no `S.spaces` list;
use `z_spans`/`area_at`/`storey_at` until indexing exists. Do not infer
elevation from room number or "first story" special cases.

---

## AREA

Owner/class: `AREA_CLASS` in `scripts/area.lua`; every live area is in
`LEVEL.areas` and, when attached, in its room's `R.areas`.

Created by `AREA_CLASS.new(LEVEL, mode)`:

| Field | Required | Meaning |
| --- | --- | --- |
| `id`, `name` | yes | `alloc_id(LEVEL,"area")`, `AREA_n`. |
| `mode` | yes | `"floor"`, `"nature"`, `"liquid"`, `"cage"`, `"chunk"`, `"scenic"`, `"void"` (later `"DEAD"`). |
| `svolume` | yes (number) | Seed volume (`0.5` per diagonal seed), set by `calc_volume`. |
| `conns`, `seeds`, `neighbors`, `corner_neighbors`, `edges`, `inner_points`, `floor_brushes`, `side_edges` | yes (tables) | Geometry/graph collections. |
| `room`, `zone` | optional | Base `ROOM` / `ZONE`; assigned during grower/area/quest setup. |
| `is_outdoor`, `is_boundary`, `is_natural_park`, `is_porch` | optional | Flags copied/derived from the room/area layout. |
| `chunk` | optional | Set when `mode == "chunk"`. |
| `floor_h`, `ceil_h` | optional until heights | Floor/ceiling Z set by room height/area layout passes. |
| `floor_mat`, `ceil_mat`, `floor_side`, `ceil_side` | optional | Materials; `ceil_mat == "_SKY"` marks sky. |
| `lighting` | optional | Ambient lighting for the area. |
| `border_type`, `facade_group`, `peer`, `ceil_group`, `floor_group`, `openness`, ... | optional | Layout/render/facade helpers. |
| `is_dead` | optional | Set by `kill_it`, which clears `room/zone/conns/chunk` and base areas on its seeds. |

Ownership/lifecycle:

- `ROOM_CLASS.add_area(R,A)` sets `A.room = R`, `A.is_outdoor = R.is_outdoor`,
  inserts into `R.areas` and updates `R.svolume`.
- Seeds get their base pointer through `S:set_base_area(A)` during topology /
  divider passes. `A.seeds` holds the area footprint.
- `E.area`, `chunk.area` and `edge.area` are **real AREA objects**. `Edge_new`
  chooses `S:area_at(z)` when an elevation is supplied, otherwise
  `S:base_area()`. They are not the legacy `S.area` shortcut.
- Heights/materials/groups are finalized in `rooms-and-architecture` before
  vertical construction, render, facility install and navigation. Render and
  validation consume areas; do not mutate their ownership after indexing.
- Base vs story: an AREA is still a ground/base-plan region. Storey rooms do
  not create new AREA records today; a story cell's `cell.area` points at the
  host area, and `TAK4_VERTICAL.spaces_in(LEVEL, area)` maps a shared area to
  all spaces that occupy it. Room identity for upper spaces comes from
  `space.room` / `cell.room`, not `area.room`.

---

## ROOM (`ROOM_CLASS`, `LEVEL.rooms`)

Base rooms live in `LEVEL.rooms` (the same objects are included in the unified
`LEVEL.story_rooms` collection with `story_index = 0`). Created by
`ROOM_CLASS.new(LEVEL)` in `scripts/room.lua` during `topology`
(`Grower_create_rooms`), inserted into `LEVEL.rooms` and tagged with metatable
`ROOM_CLASS`. Both base and story rooms use the shared baseline record shape
from `ROOM_CLASS.new_record()`; story rooms are created by
`ROOM_CLASS.new_story_record(LEVEL, opts)`.

Required constructor fields (see `ROOM_CLASS.new_record`):

- identity: `id`, `name` (`ROOM_n`, later `HALLWAY_n` for hallways, `DEAD_...`
  when killed);
- counters: `svolume = 0`, `total_inner_points = 0`, `num_windows = 0`,
  `need_teleports = 0`, `used_chunks = 0`, `hazard_health = 0`;
- arrays: `areas`, `seeds`, `conns`, `internal_conns`, `temp_areas`, `goals`,
  `teleporters`, `weapons`, `items`, `closet_items`, `mon_spots`,
  `item_spots`, `big_spots`, `entry_spots`, `important_spots`, `floor_chunks`,
  `ceil_chunks`, `liquid_chunks`, `closets`, `stairs`, `joiners`, `pieces`,
  `cages`, `traps`, `triggers`, `aversions`, `floor_mats`, `ceil_mats`,
  `floor_groups`, `ceil_groups`, `solid_ents`, `exclusions`, `avoid_mons`,
  `locked_fences`, `scenic_fences`.

Populated during later phases (all optional until set):

- topology/growth: `is_outdoor`, `is_hallway`, `is_cave`, `is_park`,
  `is_natural_park`, `is_street`, `is_start`, `is_exit`, `is_secret`,
  `is_grown`, `is_dead`, `grow_parent`, `symmetry`, `peer`, `sx1/sy1/sx2/sy2`,
  `sw/sh`, `size_limit`, `floor_limit`, `floor_mats`/`ceil_mats`,
  `floor_chunks`/`ceil_chunks`/... and `svolume` (sum of area volumes).
- story metadata after `TAK4_ROOMS.sync_story_collection(LEVEL)`:
  `story_index = 0` (surface), `floor_h`/`ceil_h` derived from the base areas
  when not already set, `ground_datum` (the surface floor Z stored separately
  from `story_index`), `slab_owner = R`, `roof_owner = R`, and empty
  `story_chunks`/`story_edges` containers (see STOREY_ROOM below). Existing
  base `floor_chunks`/`ceil_chunks`/`liquid_chunks` and all existing base room
  fields are left untouched. Base rooms are not given story budgets/role flags
  or `tak4_budget`.
- `Area_analyse_areas` calls `R:collect_seeds(SEEDS)` (fills `R.seeds`,
  `S.room`, bounding box); `Area_calc_volumes` sets `R.svolume`.
- quests/theme/layout: `quest`, `zone`, `theme`, `main_tex`, `light_level`,
  `entry_conn`, `is_secret`, `is_zone_entry`, `openness`, `solid_ents`,
  `mezzanines`, `floor_mats`/`ceil_mats`, etc.
- 4TAK facility/machinery: `tak4_role`, `tak4_layout`, `tak4_flow`,
  `tak4_returns`, `tak4_plan` (profile/focus/used/budget/remaining),
  `tak4_spawn`, `tak4_key_pos`, `tak4_combat_point`, `solid_ents`, etc.
- render/navigation/diagnostics may add spot/marker fields
  (`exposure` only for story rooms via `TAK4_ROOMS`).

Ownership and constraints:

- `ROOM_CLASS` methods (`get_env`, `total_conns`, `usable_chunks`, ...)
  operate on base rooms; story rooms share the record shape and metatable where
  safe and receive ordinary room-facing metadata (`TAK4_ROOMS.prepare_story_room`)
  without owning host base areas. Base rooms own their `Area`/chunk/edge
  graph and are in `LEVEL.rooms`. Pre-build quest planning still iterates
  `LEVEL.rooms`; base placement loops run base rooms first, then story rooms
  execute through the normal shared helpers in isolated streams when storeys
  exist; unified gameplay/report/quest helpers use
  `TAK4_ROOMS.each_playable`/`playable_rooms` and normal room links.
- Upper story/gallery rooms use the shared `ROOM_CLASS`-compatible shape and
  are **not** in `LEVEL.rooms`; see below. Their `conns` hold normal story-link
  records, but base room `conns`/ownership/seeds are never rewritten when
  growing upper wings.
- Base rooms are created in `topology`; their heights/materials are final in
  `rooms-and-architecture`; entity/pickup stats are placed in `encounters` and
  `pickups`; navigation reads the finished graph. Never modify the base room
  graph while growing upper wings.
- Pre-build quest planning still iterates `LEVEL.rooms`. In `Render_determine_spots`,
  `encounters` (`Monster_make_battles`) and `pickups` (`Item_add_pickups`), base
  rooms run first with their original RNG stream; upper story rooms then run
  through the normal shared helpers in isolated deterministic streams
  (`tak4-story-*`) so base room placement/output/RNG stays stable. Story rooms
  never use base 2D spots or global `SEEDS` for their placement context.

---

## Unified story collection, STOREY_ROOM and STOREY_CELL (`LEVEL.story_rooms`)

`LEVEL.story_rooms` is the canonical unified story-room collection on the
level. It contains ordinary room records for every story:

- base/surface rooms (`story_index = 0`) are the **same objects** as
  `LEVEL.rooms` (never copies);
- upper story/gallery rooms (`story_index > 0`, `STOREY_ROOM<N>`) are ordinary
  `ROOM_CLASS`-compatible records created by the shared
  `ROOM_CLASS.new_story_record(LEVEL, opts)` factory on top of
  `ROOM_CLASS.new_record()`, with metatable `ROOM_CLASS` where safe (methods do
  not special-case missing arrays). They are **not** inserted into
  `LEVEL.rooms` and do not consume `ROOM_n` ids.

`TAK4_ROOMS.sync_story_collection(LEVEL)` idempotently populates and
synchronizes the collection without duplicates; it is called by
`TAK4_STOREYS.build`/`construct` and by `TAK4_VERTICAL.index`. Base rooms get
their story metadata in place (never a copy).

Upper story rooms are created by `TAK4_STOREYS.build`
(`scripts/storeys_4TAK.lua`) during `rooms-and-architecture` substep 6, per
tower level: `entry` always; `wing` when planned; `annex_room` for a gallery
annex. Names/ids stay stable: `name = STOREY_ROOM_<id>` and
`id = #graph.rooms + 1` (the upper-room sequence used by logs/checkers).

### Story fields (base and upper records)

| Field | Required | Meaning |
| --- | --- | --- |
| `story_index` | yes | Signed integer story index: `0` = surface/base, `+1` = first upper story, `+2`, ...; negative values are valid below-ground indices (no validation rejects negatives; basement generation is deferred to stage C). Never derive elevation from this number. |
| `floor_h`, `ceil_h` | yes when geometry/areas exist | Story floor and ceiling/roof Z. Base records derive from base areas/ranges when not already set, preserving existing base fields; upper records use `upper` and `roof`. |
| `ground_datum` | yes for generated records | Ground/surface datum Z of the stack, stored independently from `story_index`: base records use the surface floor Z; upper records use the tower base (`tower.base`/`plan.base`). |
| `slab_owner` | yes | Room/link record owning the floor slab/floor structure under this story's `floor_h`. Base rooms and upper story rooms own themselves; matches the `kind="slab"` z-span owner (where present). |
| `roof_owner` | yes | Room/link record owning the ceiling/roof structure at/above this story's `ceil_h`. See ownership trace below. |
| `story_chunks` | yes | Story-local chunk context container: `{floor={}, ceil={}, liquid={}}`. Empty at creation, populated during construction by `TAK4_STORY_CONTEXT.populate` from the room's cells; never global `SEEDS` lookups. Base records keep it empty. |
| `story_edges` | yes | Story-local edge context container keyed by direction then line: `{floor={}, ceil={}}` (`[dir][line] -> bucket`), populated during construction from cells/walls/openings/doors; base records keep it empty. |
| `story_materials` | optional | Resolved `{wall,floor,ceil}` materials captured by the storey builder for shared story rendering. |
| `story_shell` | optional | Entry-room structural shell record `{walls,slab,materials,openings,doors,stair_cuts,cells}` consumed once by the shared story renderer for shell walls/windows/story door prefabs (`kind="door"` frame + `func_door` leaf) and fallback arch frames. |
| `story_roof_slot` | optional | Annex roof/cap structural slot `{x1,y1,x2,y2,z1,z2,wall,floor,ceil}` attached to the annex story room. |

Helpers in `TAK4_ROOMS` (in `scripts/vertical_4TAK.lua`):
`set_story_index(R, i)` validates only integrality (signed values allowed),
`set_story_fields(R, fields)`, `story_index(R)`, `ground_datum(R)`,
`new_story_containers()`, `ensure_story_containers(R)`.

### Ownership trace (explicit, not implicit)

| Structure | Current owner recorded by builder | Story/cell fields |
| --- | --- | --- |
| Base/surface floor and host ceiling | Base room owns its ground floor and existing ceiling/roof shell. | Base record `slab_owner = R`, `roof_owner = R`. |
| Upper story floor slab (`kind="slab"`, `z1=slab_bottom, z2=upper`) | The story room whose floor sits above the slab (`owner=room`). | `room.slab_owner = room`; each cell `slab_owner = cell.room`. |
| Level-1 base host cell (`kind="room"`, owner=base room, ceiling=`plate.slab_bottom`) | Base cell span belongs to the base room; its ceiling is the first upper story's slab. | host cell `slab_owner = A.room`, `roof_owner = first story room`. |
| Intermediate story ceiling/roof | Underside of the next story's slab (`kind="slab"` owned by the next story room at the same elevation). | previous cells' `roof_owner = next story room`; room summary follows cells. |
| Top story ceiling/roof | Host base room's existing ceiling/sky shell (no new storey roof span). | `roof_owner = host base room`. |
| Gallery annex slab | Annex floor slab span `owner=annex_room`. | `annex_room.slab_owner = annex_room`; annex cells `slab_owner = annex_room`. |
| Gallery annex roof/cap (`kind="slab"`, `z1=roof, z2=roof+slab`) | Self-owned annex roof when `not is_top and not annex_above`; otherwise next level annex slab or host top ceiling. | annex cells/room `roof_owner = annex_room` (own roof), next annex room, or host base room. |
| Tower bridges (`kind="bridge"`) and raised crossings (`kind="crossing"`) | Their link record is the span/geometry owner; endpoints stay `.from`/`.to`. | link records carry `slab_owner = roof_owner = self`; they do not change story room ownership. |

Cells carry exact per-cell `slab_owner`/`roof_owner`; if a room ever has mixed
ceiling owners its summary `roof_owner` uses the first cell (cells remain
authoritative). Z-spans remain the occupancy authority; these fields describe
structure ownership.

### STOREY_ROOM required fields (upper records)

| Field | Meaning |
| --- | --- |
| `id`, `name` | `STOREY_ROOM_N` (stable identity/logging). |
| `level` | Story level number within the tower (`plan.level`, 1-based; compatibility field). |
| `story_index` | Signed story index (`= level` for upper stories today). |
| `ground_datum` | Tower base Z, independent of `story_index`. |
| `cells` | Array of `STOREY_CELL` records owned by this room. |
| `floor_h`, `ceil_h` | Story floor elevation (`upper`) and roof/ceiling (`roof`). |
| `slab_owner`, `roof_owner` | Structure ownership as above. |
| `story_chunks`, `story_edges` | Room-local renderer/prefab context containers populated from the story's cells/walls/openings/doors during construction (stage B1/B2). |
| `host` | Host base `ROOM` (`A.room`). |
| `tower` | Owning `STOREY_TOWER` (present through `construct`). |
| `is_story_room` | `true`; checked by `TAK4_ROOMS.is_story_room`. |
| `svolume` | Starts `0`; refreshed later by `TAK4_ROOMS.refresh_room` to cell count. |
| baseline `ROOM_CLASS` arrays | `areas`, `seeds`, `conns`, `goals`, `stairs`, `mon_spots`, `item_spots`, `big_spots`, `entry_spots`, `important_spots`, `floor_chunks`, `ceil_chunks`, `liquid_chunks`, etc. are fresh empty arrays from `ROOM_CLASS.new_record`. Stage D2 populates the story-local placement spots (`mon_spots`/`item_spots`/`big_spots`/`entry_spots`/`important_spots`) and placement counters; `floor_chunks`/`ceil_chunks`/`liquid_chunks` remain ROOM_CLASS placeholders and stay distinct from `story_chunks`. |

Optional/later fields:

- `annex = true` on gallery annex rooms.
- `exposure` (`TAK4_EXPOSURE`), `cell_count`, `has_open_edges`,
  `has_yard_edges`, `has_sky_edges` are written by
  `TAK4_ROOMS.refresh_room` / `exposure`. The build refreshes story rooms
  during construction with an explicit grid and again via
  `TAK4_ROOMS.refresh_all` at the end of `TAK4_VERTICAL.index`. Base rooms do
  not receive exposure metadata.
- `entities` counts placed story gameplay entities (items, monsters, dressing
  prefabs, rendered floor content prefabs and any encounter decor) through
  `TAK4_STORY_GAMEPLAY.note_placed`; navigation reads `room.entities or 0`.
  Legacy `Mezzanine_place_gameplay_all` only increments entities/occupants
  for non-storey mezzanines now; storey plates are skipped.
- `_tak4_surface_rects` holds rendered floor-content prefab footprints
  (`{x1,y1,x2,y2,def,dir,kind="floor_content",z1,z2}`); they are included in
  `TAK4_STORY_GAMEPLAY.guard_rects` (`kind="surface"`) so dressing props and
  story spots never overlap them. `_tak4_lights` records emitted ceiling
  fixtures (`{x,y,z,def,T,kind="ceiling",story_room}`). `_tak4_story_surface`
  aggregates emitted counts per room (`chunks`, `trim_boxes`, `trim_length`,
  `content`, `lights`, plus cached `floor`/`ceil` chunk summaries) for the
  `4TAK story surface:` log marker; each chunk also caches
  `_story_surface_summary`.

### Story gameplay metadata and budgets (stage D1 metadata, stage D2 execution)

`TAK4_ROOMS.prepare_story_room(LEVEL,R,opts)` (called from
`new_story_room`, story build refresh and `TAK4_VERTICAL.index` via
`prepare_level`) enriches every upper story/gallery room without mutating the
host base room:

- Role flags: `story_role`/`room_role` (`"entry"`, `"wing"`, `"annex"`,
  `"gallery"`), booleans `is_entry`, `is_wing`, `is_annex`, `is_gallery`
  (`annex=true` for annex/gallery rooms).
- Inherited gameplay metadata (values/references only; no host access
  changes): `theme`, `zone`, `quest` (references only, never inserted into
  `zone.rooms`/`quest.rooms`), `main_tex`, `floor_mat`, `ceil_mat`,
  `light_level`, shared `host_area` reference. `story_materials` wins over
  host materials when present.
- Own extent/secret/flow: `cell_count = #cells`, `svolume = cell_count`,
  `is_secret`/`secret` (default `false`; `TAK4_ROOMS.set_secret(R,on)` flips
  both), copied `tak4_flow` (never the host table) and `tak4_role`.
- Arc/pressure: `tak4_arc_role` inherits the host's role (or `"build"`),
  `tak4_arc_phase` inherits host phase, `tak4_arc_on_path = false` (optional
  vertical detours, not base critical path), `pressure` derived from the arc
  role map (`intro` low; `ambush`/`arena`/`climax`/`exit` high; otherwise host
  pressure/medium). `ArcTAK4_sync_story_rooms(LEVEL)` re-syncs roles/pressure
  when the arc module is loaded (called by `TAK4_VERTICAL.index`).
- Normal budget unit `R.tak4_budget` (idempotent metadata; **D2 executes** the
  items/monsters/secrets/prefab dressing using story-local spots):
  `cells = #cells`; `base_units = max(1, ceil(cells/4))` (one unit per 2x2
  cell extent); role weight `1.5` for `annex`/`gallery`, `1.0` otherwise;
  `units = max(1, floor(base_units*weight + 0.5))` (stored field `units`);
  `items = max(1, ceil(units*0.5))`; `monsters = max(1, units)`;
  `secrets = (annex/gallery) and max(0, units-1) or 0`;
  `dressing = max(1, units*2)`; plus `role`, `cells`, `pressure`, `arc_role`,
  `secret_room`, `eligible=true`. This replaces no legacy rules and is not the
  legacy per-mezzanine one-pickup shortcut; base room budgets/placement stats
  stay unchanged. Stage D2 executes these ceilings with story-local spots.
- Execution counters/fields (stage D2): `tak4_budget_used = {items=,
  monsters=, secrets=, dressing=, decor=?}` (items counts all placed pickups;
  secrets counts extra explicit-secret-slot pickups; decor counts optional
  encounter prop entities); `story_spot_count = {items=, monsters=}`;
  `_tak4_dress_rects` (internal list of placed gameplay dressing footprints/
  defs, including actual physical bbox `x1..y2`, `def`, `dir`, `size`,
  `kit_size` and anchor); `_tak4_surface_rects` (rendered floor content
  footprints); `_tak4_lights` (emitted story ceiling fixtures);
  `_tak4_story_surface` (per-chunk surface counts); `openness` and `lev_along`
  copied from the host when present (defaults `0.5`/`0`).
  `TAK4_ROOMS.prepare_story_room` never resets existing counters.

#### Stage D2 story-local spots, placement and dressing

- `scripts/story_gameplay_4TAK.lua` (`TAK4_STORY_GAMEPLAY`, imported after
  `story_context_4TAK`) owns the story placement pass. `determine_spots`
  runs from `Render_determine_spots` after base rooms: first small prefab
  dressing (`place_dressing`), then story-local spot generation
  (`plan_spots`). It runs in an isolated deterministic RNG stream
  `tak4-story-spots:<level>:<retry>`.
- Spot guards (`guard_rects`) derive from story cells, `story_shell`
  openings/doors/stair cuts, room-local `story_edges`, incident normal
  story links (door mouths, stair landing/return-flight cuts using
  `center`/`departure`, bridge endpoints), solid entities, dressing
  footprints, overlapping machinery/motion reservations and non-room
  reserved spans (`machinery`/`crossing`/`stair`/`bridge`). Wall/trim inset
  for geometric free space is 32 units; door/arch threshold depth 48, stair
  cut/landing 72, bridge mouth 64, with 16 beside mouths.
- Engine path: when `gui.spots_begin`/`spots_fill_poly`/`spots_fill_box`/
  `spots_apply_brushes`/`spots_get_items`/`spots_get_mons` exist, each story
  room uses the same spot grid as base rooms over its own cell polygons at
  its own `floor_h`, reserves guard boxes as `SPOT_LEDGE`, applies emitted
  story geometry/props, then keeps the returned item/monster rectangles with
  story metadata. A geometric free-space fallback (cell rects minus guards,
  16x16 item squares and 40+ monster rectangles up to 224) is used in
  standalone tests or when the engine grid returns too few spots; an item
  spot is synthesized from a free monster rectangle if needed. If no large
  monster spot qualifies for `Monster_collect_big_spots`, one guard-free
  free-space `big_item` marker is added to `big_spots` so normal important
  rewards can use the big-spot path. Spots carry `_story_spot=true`,
  `story_room=R`, `z1=floor_h`, `z2 <= ceil_h`; no base 2D spots or global
  `SEEDS` are consulted for story placement.
- `entry_spots` get 64x64 interior markers near incident stair/door/bridge
  mouths (fallback cell center) and populate `entry_coord` through
  `ROOM_CLASS.add_entry_spot`; `important_spots` copy up to two large
  (`>=128x128`) monster spot markers or the big-item marker when none
  qualify. `ROOM_CLASS.furthest_dist_from_entry`
  and `Monster` central-distance/angle helpers use story cells/entry coords
  rather than `SEEDS`/host bounds.
- Prefab dressing (`place_dressing`) uses shared `Fab_pick` with
  `kind="decor"`, `where="point"` through `TAK4_STORY_CONTEXT.pick_decor_prefab`
  (size classes 128 / 64 / 32, bounded retries for larger kits, actual
  physical fab bbox from `Fab_load_map` with logical-size fallback in tests),
  shared `Fabricate` and story material skins. Placement uses
  `TAK4_STORY_CONTEXT.find_prefab_spot`: real footprint `x1..y2`, safe height
  (`z1>=-0.5`, `z2<=clear-4`, 144+ clear), 28-unit wall inset, 8-unit prop
  pad, door/arch/stair-cut/return-stair/bridge-mouth/solid/motion/reserved-
  span guards from `room_guards`, cell-center keep-outs (check_storeys
  headroom probes), existing `_tak4_surface_rects` and `_tak4_dress_rects`,
  optional `gui.trace_ray` footprint clear check, and a 26% room-interior
  area cap. Larger kits are attempted first and smaller kits fill remaining
  budget when space is limited; rooms with no safe footprint place nothing.
  Target is `tak4_budget.dressing`; rendered floor-content prefabs consume
  one dressing slot so total dressing stays within budget. The whole pass
  remains inside the isolated `tak4-story-spots:*` stream.
- Story surface content (`Render_chunk` -> `TAK4_STORY_CONTEXT.render_chunk`
  -> `render_surface`) is planned/emitted once per chunk in an isolated
  `tak4-story-surface:<level>:<retry>:<room>:<story>:<floor>:<kind>` stream:
  guard/window/door/stair-cut-free perimeter trim/sink inlays (story theme
  trim material, 1-unit floor/ceiling bands), one floor content prefab when
  budget/space allows (max size 64; reserved in `_tak4_surface_rects`), and
  flush ceiling fixtures/light points selected via the bounded shared
  `TAK4_LIGHT.select` (`kind="light"`, theme `light_group`/override, bounded
  `ceil_light_prob` by cell/unit/role budget) and emitted via
  `TAK4_LIGHT.emit_ceiling` (4TAK light -> `TAK4_Ceiling_Twin`, fixture top
  <= clear-128 so it hangs below the ceiling, 128-unit minimum headroom,
  ceiling material skin, dynamic-light entity/list, `Fabricate`). Ceiling
  fixtures use cell centers cleared of all mouth/solid/reserved guards;
  trim uses story_edges wall runs and cuts actual window intervals, openings,
  doors, stair cuts and guard projections. Base rooms keep their existing
  layout/render light path (layout select_lamp and render build_ceiling_thang
  call the same `TAK4_LIGHT` helper in the original RNG order).
- Normal encounter pass (`TAK4_STORY_GAMEPLAY.run_encounters`) runs after
  base rooms in `Monster_make_battles` under
  `tak4-story-encounters:<level>:<retry>` with `Player_give_room_stuff`,
  `Monster_collect_big_spots`, `Monster_visibility`, `Monster_fill_room`,
  `Item_simulate_battle`. `Monster_fill_room` treats
  `R.tak4_budget.monsters` as the story monster count target, reuses normal
  palette/zone/theme/arc/pressure/size/weapon gates and spot placement, and
  fills any remaining budget slots from the same allowed palette; secret
  rooms honor `OB_CONFIG.secret_monsters` and rail/gate rules. Placement
  increments `LEVEL.mon_count`/`mon_stats` and story counters/entities once.
- Normal pickup pass includes story rooms in `Item_distribute_stats`;
  `Item_pickups_for_class` runs a story pass after base rooms in
  `tak4-story-pickups:<level>:<retry>:<class>`. Each story room gets one
  normal important reward (normal pickup tables, stored on a big spot when
  available) plus health/ammo/normal pickups until `tak4_budget.items` is
  reached (capped there; guarded placement uses normal `Trans.entity` and
  `LEVEL.item_stats`). Explicit `is_secret` story rooms add
  `tak4_budget.secrets` extra secret-slot pickups and use the normal secret
  item bonus path; non-secret gallery/annex rooms leave their secret ceiling
  unspent (D2 does not auto-hide gallery access).
- Legacy `Mezzanine_place_gameplay_all` skips storey plates
  (`MEZ.kind=="storey"` or `MEZ.entry`) so story rooms are placed exactly
  once by the normal pipeline; non-storey legacy mezzanines keep their old
  one-reward/small-encounter behavior and `occupants`.
- Logs/reports: `4TAK story surface: rooms=... trim_boxes=... content=...
  lights=...` (emitted floor/ceiling trim, floor prefabs and ceiling
  fixtures), `4TAK story kits: props=... sizes=128:...,64:...,32:...,other:...`
  (gameplay prop-kit size-class counts), `4TAK story spots: rooms=...
  item_spots=... mon_spots=... big_spots=... entry_spots=...
  important_spots=...`, `4TAK story gameplay: rooms=... items=placed/budget
  monsters=... secrets=... dressing=... entities=...`, and `Balance: story
  ... placed_*=` plus `LEVEL.tak4_supply.story_placed_*`/
  `LEVEL.tak4_story_gameplay`.
  `R.entities` counts actual placed item/monster/dressing/decor entities per
  story room and is printed in `NAV: <STOREY_ROOM> ... entities=N`.

### Compatibility view (`LEVEL.storeys.rooms`)

`LEVEL.storeys.rooms` is retained as a **deprecated upper-story-only view**
containing the same `STOREY_ROOM` object references (populated by
`TAK4_STOREYS.new_story_room`). Internal primary reads in storeys/nav/vertical
code use `LEVEL.story_rooms` / `TAK4_ROOMS.upper_story_rooms`; new code must not
write `LEVEL.storeys.rooms`. Existing logs/callers that iterate it still see
the same upper rooms.

### Story-local container invariants

- Every story record (base and upper) has `story_chunks` with `floor`, `ceil`,
  `liquid` arrays and `story_edges` with `floor`, `ceil` maps; all start empty.
- Containers are room-local only: never read global `SEEDS`/`SEED_W`/`SEED_H`
  or other global grids; `TAK4_STORY_CONTEXT.populate` fills upper/negative
  story rooms from their own cells/context during `TAK4_STOREYS.build`.
- Base `ROOM_CLASS` chunk arrays (`floor_chunks`/`ceil_chunks`/`liquid_chunks`)
  are preserved untouched; base story-local containers remain empty tables.
  Story rooms' ROOM_CLASS placeholder arrays are also left empty.
- `story_edges` keys are direction (`2/4/6/8` for cardinals, plus diagonal
  split corner directions `1/3/7/9`) then line coordinate; values are
  caller-owned edge buckets `{dir,line,kind,room,floor_h,ceil_h,cells,runs,
  openings,doors}`. Diagonal buckets also carry `diagonal=true`, `seed`, and
  chord geometry `{x1,y1,x2,y2,length}`; diagonal runs add `diagonal=true`,
  `dir`, endpoints/chord `length` and `u1/u2` distances along the chord.
  Diagonal half cells populate only valid cardinal outer borders plus their
  split side (internal same-room siblings are skipped); structural diagonal
  wall descriptors (`dir` corner, `x1..y2` or `seed`/`cell`) attach to the
  matching diagonal bucket. Door bucket entries copy the link's `center`/
  `width`/`from`/`to`/`floor_h` plus optional `kind`/`is_secret`/`secret`/
  `is_locked`/`locked`/`lock`/`enabled`/`key`/`door_key` flags without
  mutating the link.
- Populated `story_chunks` records: one `story_floor` and one `story_ceil`
  chunk per story room covering the room's cell bounds (`sx1..sy2`, `x1..y2`,
  `sw/sh`, `cells`, `story_room`, `is_story_chunk=true`, floor/ceil Z and
  materials). The primary entry room's floor chunk carries `slot="plate_slab"`
  (with the slab slot and shell walls); the annex ceiling chunk carries
  `slot="roof_cap"` when a self-owned annex roof exists. `liquid` stays empty
  in stages B1/B2. Each chunk may cache `_story_surface_plan` (see
  `STORY_SURFACE_PLAN` in `types_4TAK.lua`) and flags `_story_surface_emitted`
  / `_story_rendered`; rendered floor content is also listed on the room's
  `_tak4_surface_rects` for guard/spot reservations.
- `TAK4_STOREYS.build` no longer emits walls/slabs/roof caps directly: it
  computes structural wall runs (with openings/jambs/headers/stair cuts;
  full-height runs decorable, lintels plain), slab/roof slots, stair-cut
  intervals, plate cells and door links, then
  `Render_all_chunks` calls `Render_chunk` for each story chunk; the story
  context emits the slab/roof via shared `TAK4_GEOMETRY.slab`
  (material/skinning), walls via shared `TAK4_GEOMETRY.build_walls` with the
  story area view (full-height runs use shared prefab bays/trim), and exposed
  story windows / 192-wide story door prefabs via shared `Fab_pick`/
  `Fabricate`. Each 192-wide story door link selects a shared `kind="door"`,
  `where="edge"`, `seed_w=2`, 144-clear/192-passage prefab (rejecting
  128-wide/128-high rotating/areaportal/low-clearance fabs), emits the whole
  prefab through `C.door_transform` (256x32 frame centered on the link at the
  story floor Z, base edge-door orientation `10-dir`, story material skin,
  `tak4_ceil`/`tak4_lintel` to the story ceiling), so the exported
  `func_door` entity owns its linked 192-wide leaf brush and opens normally
  on touch/use. Only when no door prefab is available does it fall back to the
  shared non-blocking arch frame. Explicit `is_secret`/`secret` door/link
  flags (or a secret prefab flag) select the secret door prefab and are
  preserved on `story_edges` buckets/plans; rooms/links are never auto-marked
  secret. `plan_shell` caches `{windows,doors,frames,cut_walls}` on
  `shell._story_plan`; `render_openings` is idempotent and accumulates
  `LEVEL._tak4_story_doors` (`doors`, `secret`, `arch_frames`), logged once as
  `4TAK story doors: doors=<n> secret=<n> arch_frames=<n>` (via
  `TAK4_STORY_CONTEXT.summarize_doors` from the story summary).
  Window wall cuts leave lintel wall pieces on taller stories. Story geometry
  is emitted once per plate in the render phase. Planned story doorways are
  treated as open 192-wide passages by navigation's static trace checks (the
  closed `func_door` leaf brush is not a wall/jamb); base rooms keep their
  existing path and output.

`STOREY_CELL` fields (created in `TAK4_STOREYS.build`'s local `register`):

| Field | Required | Meaning |
| --- | --- | --- |
| `sx`, `sy`, `sz` | yes | Seed coordinates and story cell level (`sz` is the cell's `sz` level argument; `0` is used for the host-level base cell described below). |
| `room` | yes | Owning room record (`STOREY_ROOM` for story cells; base `ROOM` for the level-1 host base cell). |
| `floor_h`, `ceil_h` | yes | Cell floor/ceiling Z. For story cells `floor = upper + (sz - level) * pitch` and `ceil_h = roof` (ceiling). |
| `slab_owner` | yes | Owner of the slab under this cell: the cell's room for story cells, base room for the level-1 host base cell. |
| `roof_owner` | yes | Owner of the ceiling/roof over this cell: next story room, annex roof owner, or host base room; host base cell uses the first story room. |
| `area` | yes | Host base `AREA` (`A`), shared by all cells in the tower. |
| `seed` | yes | Base `SEED` (`SEEDS[sx][sy]`; diagonal halves/`.top` are supported by the story context/renderer and synthetic tests, though production storey site eligibility remains rectangular and rejects diagonal cells). |
| `space` | optional | Assigned by `TAK4_VERTICAL.index` (`span.cell.space`). |

Construction details:

- For every footprint seed the builder adds spans via `S:add_z_span`:
  - a level-1 **base host cell** (`register(S, 0, A.room, plate.slab_bottom,
    A.room, room)`) when `level == 1 and S.area == A`; this records a span for
    the host base room (not added to `room.cells`) with explicit ownership;
  - a slab span (`kind="slab"`, owner = story room);
  - the story room cell span (`kind="room"`, owner = story room,
    `cell = cell`, `floor_h = floor`), inserted into `room.cells`;
  - `S.must_walk = true` on footprint seeds.
- When a story slab is added, the previous story cell whose `ceil_h` matches
  `plate.slab_bottom` gets `roof_owner = room`. Annex self-owned roofs set
  `roof_owner = annex_room`; `construct` refreshes tower room summaries via
  `TAK4_STOREYS.refresh_story_ownership(tower)`.
- Stairs/bridge/crossing spans are added separately (see below).
- `TAK4_ROOMS.exposure` and navigation identify a cell at elevation `z` via
  `S:storey_at(z)` / `space.room`; never use `S:base_area().room` for story
  identity.
- Lifecycle: created only after base heights/doors/facility routes, before
  `TAK4_VERTICAL.index`. Upper wings must not alter host room arrays or the
  ground-level graph. Story rooms now share the ROOM_CLASS record shape and
  safe methods, but gameplay budget/quest loops remain deferred to item 3.

---

## LEVEL.storeys: links and towers

`LEVEL.storeys` is created lazily by `TAK4_STOREYS.build`/`construct` as
`{rooms={}, links={}, towers={}}`; it may be nil if no storey was built.
`rooms` is a **deprecated compatibility view** of upper story rooms only (same
object references as the upper entries of canonical `LEVEL.story_rooms`; see
above); new/internal code reads `LEVEL.story_rooms` or
`TAK4_ROOMS.upper_story_rooms`. `bridges` is added lazily by `build_bridges`
only when at least one bridge is built. `LEVEL.tak4_crossings` is the crossing
list (see below).

### Links (`LEVEL.storeys.links`)

Links are appended in build order. All link records carry `kind`, `from`, `to`
(room records) and kind-specific fields; navigation may add `route`,
`top_node`, `bottom_node` later.

| Kind | Producer | Fields |
| --- | --- | --- |
| `stair` | `TAK4_STOREYS.build` (also `plate.connector`) | `from` (`plan.previous` or host base room), `to` = entry story room, `width`, `dir`, `center`, `seeds` (exit seed set), `base_h`, `floor_h`, `steps`; optional `departure` and `path` (`{x,y,z}` chain from `switchback` when `plan.previous`); navigation adds `top_node`/`bottom_node` via `plate.connector`. |
| `door` | `TAK4_STOREYS.build` (`add_door`) | `from`, `to`, `width=192`, `center`, `line`, `dir`, `floor_h=upper`. One for wing divider (`plate.door`), two for annex doors. |
| `bridge` | `TAK4_STOREYS.build_bridges` | Planned fields: `axis`, `d1`, `d2`, `boundary`, `u`, `cells`, `z`, `z2`, `stair` (bool), `from_level`, `to_level`, `from_plan`, `to_plan`, `from_host`, `to_host`, `from_exit`, `to_exit`, `from_cell`, `to_cell`, `areaA`, `areaB`, `width`, `clear`. Built fields: `id = #graph.bridges+1`, `from`, `to` (story rooms), `slab_owner = roof_owner = self` (bridge spans own the deck/roof), `path` (world points), `ax/ay/bx/by`, `az/bz`; navigation adds `route`. Also inserted into `graph.bridges`. |
| `crossing` | `TAK4_STOREYS.cross` | `id`, `from`, `to` (base rooms), `slab_owner = roof_owner = self` (crossing spans own the raised structure), `dir`, `sides` (each `{area,sign,steps,cells,path}`), `top`, `lo`, `roof`, `x`, `y`, `width`. Inserted into `LEVEL.tak4_crossings` and, if `LEVEL.storeys` exists, `LEVEL.storeys.links`; navigation adds `route`. |

Normal link semantics (stage D1): every stair/door/bridge/crossing link
record is normalized by `TAK4_ROOMS.register_link(LEVEL,L)` (idempotent;
builders call it at creation and `prepare_level` catches up existing links).
Existing `kind`, `from`,`to` and kind-specific fields are preserved; the
record also gets `R1`/`R2` aliases of `from`/`to`, an `other_room(L,R)`
method, `is_secret` (default false), `is_locked` (derived from
`lock`/`locked`/`is_locked`) and `enabled` (default true). The link is
attached to `conns` of **story-room endpoints only**; base `LEVEL.rooms`
records, their `conns`/`areas`/`seeds` and the pre-build `LEVEL.conns` graph
are never rewritten when growing upper wings. Base↔story connectivity is
represented through the link view instead: a base host sees its stair/crossing
via `TAK4_ROOMS.room_links(LEVEL,R)` (no base `conns` mutation). Raised
crossings are included through `LEVEL.tak4_crossings` even when no tower
exists; `TAK4_ROOMS.story_links`/`each_link`/`all_links`/`room_links` expose
the unified view, and `TAK4_ROOMS.queue_links` propagates unlocked links
(excluding locked/secret/disabled unless `opts` allows them). Quest
reachability/layout helpers and arc/interest/balance reports use these
unified views when storeys exist; pre-storey behavior remains base-only.

`LEVEL.storeys.bridges` holds only built bridges (created when
`build_bridges` runs with a non-empty planned list; otherwise nil).
`LEVEL.tak4_crossings` is initialized as a list by
`TAK4_STOREYS.cross` when mezzanines are enabled; `LEVEL.tak4_crossing` points
at the first crossing (may be nil). Tower `links` (`tower.links`) contain the
stair and door records created while building that tower; bridges/crossings
are stored in the graph-level lists.

### Towers (`LEVEL.storeys.towers`)

Created by `TAK4_STOREYS.construct`:
`{id=#graph.towers+1, host=base_room, host_name=host.name, plan=plan,
floors=plan.floors, base=plan.base, top=plan.top, rooms={}, links={}}`.
`rooms` receives every `STOREY_ROOM` for that tower (`new_room`); `links`
receives its stair and door links (`build`); `exit_room` is set to the last
level's exit room after construction. A failed level-1 build removes the tower
from `graph.towers` and returns false. `plan` is mutated during planning
(openings, floors, annex_levels, exit_room, etc.) and referenced by tower and
bridge records; treat it as build-scoped.

---

## MEZZANINE records (`LEVEL.mezzanines`, `R.mezzanines`)

`MEZZANINE` (global table in `scripts/mezzanine.lua`) is the module constant
table (`height`, `rises`, `slab`, `rail_h`, `step_rise`, `step_tread`,
`stair_width`, `min_headroom`, `max_per_level`, ...). **Mezzanine
records** are per-building/platform entries created by `Mezzanine_build` and
inserted into both `LEVEL.mezzanines` and the host room's `R.mezzanines`.
They cover both legacy single-room platforms (`kind` = `"bridge"`,
`"balcony"`, `"gallery"`, `"upper_room"`) and **storey tower plates**
(`kind = "storey"`, because `TAK4_STOREYS.construct` calls `Mezzanine_build`
with the storey plan). Consumers must not assume every `LEVEL.mezzanines`
entry is a legacy platform.

Required fields at creation:

| Field | Meaning |
| --- | --- |
| `id`, `name` | `alloc_id(LEVEL,"mezzanine")`; `MEZZANINE_n` (for `kind=="storey"`, `TAK4_STOREYS.build` later renames it to `STOREY_<id>`). |
| `room`, `area` | Host base `ROOM` and its `AREA`; `room` stays the host even for storey plates. |
| `kind` | Platform/tower kind (`storey` for tower plates). |
| `seeds` | Seed list: filled by the normal footprint loop for legacy platforms; filled by `TAK4_STOREYS.build` for storey plates (`plate.seeds`). |
| `x1`, `y1`, `x2`, `y2` | World bounds of the platform/plate. |
| `floor_h`, `ceil_h`, `base_h`, `slab_bottom` | Platform floor Z, roof/ceiling Z, host base Z, underside of slab. |
| `stair_dir`, `stair_dirs`, `stair_steps`, `stair_width`, `rise` | Stair geometry metadata (`stair_dirs = {info.dir, info.second}`; `second` may be nil). |

Optional/later fields:

- legacy geometry/gameplay: `open_x1..open_y2` (vista opening, may be nil),
  `support_posts`, `freight` (and singleton `LEVEL.freight`; set only for
  non-storey platforms by `freight_site`), `occupants` (gameplay pass spot
  list), `name`/positions used by nav;
- storey-plate extras written by `TAK4_STOREYS.build` on the same record:
  `entry` (entry `STOREY_ROOM`), `door` (wing door link, optional), `doors`
  (link list), `connector` (stair link), `exit_room` (wing room or nil),
  `room_at(px,py)` (function returning the story room at a world point),
  `seeds` list; navigation later writes `connector.top_node` /
  `connector.bottom_node` and reads `entry`/`door`/`room_at`.

Lifecycle: built during `rooms-and-architecture` substep 6. Legacy-platform
gameplay/placement (`Mezzanine_place_gameplay_all`) runs in
`upper-floor-gameplay` for **non-storey** mezzanines only (it skips
`MEZ.kind=="storey"`/`MEZ.entry` plates), setting `occupants` and incrementing
`MEZ.room.entities` through `room_at`. Storey plates get their `occupants`
from `TAK4_STORY_GAMEPLAY.note_placed` (used by key relocation) and their
story rooms are placed by the normal story pipeline. Base vs story: the
record is a builder/navigation plate; the actual story room identities are
the upper `STOREY_ROOM` records in canonical `LEVEL.story_rooms` (also present
in the deprecated `LEVEL.storeys.rooms` view as the same references).

---

## TAK4_VERTICAL space index

Module: `TAK4_VERTICAL` in `scripts/vertical_4TAK.lua`. It also starts with
empty default tables (`spaces`, `by_seed`, `by_area`) but the real index is
built per level and stored on the level.

`TAK4_VERTICAL.index(LEVEL, SEEDS)` creates a fresh
`{spaces={}, by_seed={}, by_area={}}`, scans `sx = 1..SEED_W`,
`sy = 1..SEED_H` (both the stored seed and `S.top` when diagonal), and for
each seed:

- if `#S.z_spans > 0`: registers each span with source `span.kind or "span"`;
- else if the seed has a base area: registers a synthetic span
  `{z1,z2,floor_h=z1,ceil_h=z2,kind="base",owner=A.room or A,area=A}` when
  `z1 = S.floor_h or A.floor_h`, `z2 = S.ceil_h or A.ceil_h` and `z2 > z1`,
  with source `"base"`;
- `index_seed` resets `S.spaces = nil` before registration.

Stores on `LEVEL`: `LEVEL.tak4_vertical = index`, `LEVEL.spaces =
index.spaces`, `LEVEL.tak4_seeds = SEEDS`. Returns the index. Each registered
space is appended to `index.spaces`, `index.by_seed[S]` and (if its area is
non-nil) `index.by_area[area]`; also `S.spaces = index.by_seed[S]`,
`span.cell.space = space` when a cell exists, and `span.space = space`.

`TAK4_SPACE` record fields (all created by `register`):

| Field | Required | Meaning |
| --- | --- | --- |
| `id` | yes | 1-based position in `index.spaces`. |
| `seed`, `sx`, `sy`, `x1..y2` | yes | Source seed and footprint. |
| `area` | optional (may be nil) | `span.area` or `span.cell.area` or `S:base_area()`. |
| `room` | optional | `span.cell.room`, else `span.owner` when `kind=="room"` and owner has a name, else `area.room`. Use this for room identity. |
| `kind` | yes | `span.kind` or source (`"base"`, `"room"`, `"slab"`, `"stair"`, `"bridge"`, `"crossing"`, `"mezzanine"`, `"machinery"`). |
| `owner`, `source`, `span` | yes | Originating span/owner/debug source. |
| `z1`, `z2` | yes | Normalized interval (`z2 >= z1`). |
| `floor_h` | optional | Walk surface (`span.floor_h`). |
| `ceil_h` | yes | `span.ceil_h` or `span.cell.ceil_h` or `z2`. |
| `tower`, `level` | optional | From `span.cell.room.tower` / `.level` (story cells). |

Queries: `TAK4_VERTICAL.get(LEVEL)` (returns `LEVEL.tak4_vertical` or module
default), `space_at(LEVEL,S,z)` (first space with `z1 <= z < z2` from
`index.by_seed[S]`, falling back to `S.spaces`), `area_at(LEVEL,S,z)` (space
area, else span area/cell area, else base), `spaces_in(LEVEL,area)` (list
from `by_area[area]` or empty table). `SEED_CLASS.space_at/spaces_in/area_at`
aliases live here; `SEED_CLASS.storey_at` lives in `storeys_4TAK.lua`.
Lifecycle: built once during `rooms-and-architecture` substep 6, after towers,
bridges and crossings and before layout pass 2/render/facility install/nav.
Spans and spaces are read-only after indexing; re-index only if geometry/span
ownership changes (e.g. tests).

---

## TAK4_FACILITY records: fixtures, movers and routes

Module: `TAK4_FACILITY` in `scripts/facility_4TAK.lua`. `TAK4_FACILITY.plan`
runs in `rooms-and-architecture` substep 3 and initializes
`LEVEL.tak4_fixtures = {}`, `LEVEL.tak4_motion = {}`,
`LEVEL.tak4_lamps = {sconce=0, ceiling=0, post=0}`, plus room plans
(`R.tak4_plan`, `R.tak4_flow`, `R.tak4_returns`) with profiles/focus/budgets.
`TAK4_FACILITY.record(LEVEL, fab, room)` is called from `prefab.lua`'s
fabrication path whenever `GAME.format == "4TAK"` and `LEVEL.tak4_motion`
exists. `room` is optional for compatibility; story rendering marks the
active story room on `LEVEL._tak4_story_render_room` while emitting surface
content/lighting so its fixtures carry `story = true` without changing the
base prefab call signature.

### Fixture records (`LEVEL.tak4_fixtures`)

Appended by `TAK4_FACILITY.record` for fabricated prefabs whose
`fab.kind == "light"` or `"fixture"`:

- for each brush in `fab.brushes`: `{x, y, X, Y, z1, z2, story=?}` where XY is
  `brushlib.bbox(B)` and `z1`/`z2` are `brushlib.get_bottom_h(B)` /
  `get_top_h(B)` (numeric when the brush declares bounds; bounds fields are
  read from the brush's bottom/top faces);
- for each entity `E.id == "light"`: point record
  `{x=E.x, y=E.y, X=E.x, Y=E.y, z1=E.z, z2=E.z, story=?}`.

No owner/kind/room fields are stored; `story = true` marks fixtures emitted
from story rooms. Consumers use the XY extent for base fan placement
clearance in `TAK4_FACILITY.install` and ignore `story` fixtures so story
lighting never perturbs base facility placement; `z1..z2` are recorded for
future 3D overlap checks.

### Mover records (`LEVEL.tak4_motion`)

Appended by `TAK4_FACILITY.record` for mover entities (`func_door`,
`func_door_rotating`, `func_door_secret`, `func_door_secret2`, `func_plat`,
`func_plat2`, `func_train`, `func_rotating`, `func_button`) that have a
`link_id`, by unioning the bounds of brushes whose first face
`B[1].link_entity == E.link_id`:

- `x, y, X, Y` = union of linked brush XY bounds, expanded per mover kind:
  `func_train` includes `path_corner` entities (with the freight align special
  case), rotating movers expand to a square around the entity axis, and
  `func_door*` doubles the swing extent; only records with `X > x` are kept;
- `z1, z2` = min/max of linked brush bottom/top heights (optional numbers if
  a linked brush has no bounds);
- `id` = mover entity class id string (e.g. `"func_door"`), not a unique
  instance id.

Consumers: `clear()` rejects placement within the XY mover bounds expanded by
16 units; `TAK4_FACILITY.install` logs the count. Treat records as read-only
reservations; `z1..z2` exist for future 3D overlap/door checks.

### Route records (`LEVEL.tak4_routes`)

`TAK4_FACILITY.plan_routes(LEVEL, SEEDS)` runs after
`TAK4_FACILITY.connect` (substep 5), initializes `LEVEL.tak4_routes = {}` and
plans cross-room `train` and/or `conveyor` routes:

- route record: `{seeds = SEED[] (ordered adjacent path), z = floor_h of first
  seed}`; `train.stops` is an optional `table<index, boolean>` (corners, ends
  and up to six points of interest);
- reserving a route adds `kind="machinery"` z-spans on every route seed,
  `solid_ents` entries on the base rooms and `S.tak4_route_open[dir]` marks
  for junction opening; `install_machinery` consumes `LEVEL.tak4_routes`
  during `TAK4_FACILITY.install` (substep 9).

---

## TAK4_ROOMS facade

Global table `TAK4_ROOMS` in `scripts/vertical_4TAK.lua`. It is the
centralized room iteration/exposure surface for migrating story rooms toward
gameplay parity. Story rooms share the `ROOM_CLASS` record shape/metatable
where safe, but remain outside `LEVEL.rooms`; `TAK4_ROOMS` never modifies base
room graphs.

| Function | Contract |
| --- | --- |
| `SURFACE_STORY_INDEX` | Constant `0` (surface story index). |
| `new_story_containers()` / `ensure_story_containers(R)` | Create/repair the empty `story_chunks` and `story_edges` containers on a story record. |
| `set_story_index(R, i)` / `story_index(R)` | Set/read signed integer `story_index`; only integrality is validated (negative values allowed). |
| `set_story_fields(R, fields)` | Set `story_index`, `floor_h`, `ceil_h`, `ground_datum`, `slab_owner`, `roof_owner` and ensure containers. |
| `ground_datum(R)` | Story record `ground_datum` (stored separately from `story_index`). |
| `init_base_story_record(R)` | In-place base-room story metadata/containers setup (`story_index=0`, derived floor/ceil, self ownership). |
| `sync_story_collection(LEVEL)` | Idempotently populate canonical `LEVEL.story_rooms` (base room refs first, then upper story refs) without duplicates; returns the live list. |
| `story_collection(LEVEL)` / `all_story_rooms(LEVEL)` | Live canonical `LEVEL.story_rooms` list (all stories) or `{}`. |
| `upper_story_rooms(LEVEL)` | Upper story rooms from canonical `LEVEL.story_rooms` (filtered to story records); falls back to legacy `LEVEL.storeys.rooms` only if the level has not been synchronized. |
| `each_base(LEVEL, callback)` | Calls `callback(R, "base")` for each `LEVEL.rooms` entry. Nil-safe when `LEVEL`/callback is invalid. |
| `each_story(LEVEL, callback)` | Calls `callback(R, "storey")` for each `upper_story_rooms(LEVEL)` entry (canonical primary). Nil-safe. |
| `each(LEVEL, callback)` | Base entries first, then story entries (existing callback contract preserved). |
| `all(LEVEL)` | New array of base rooms then story rooms. |
| `each_playable(LEVEL, callback)` | Game/quest/report iteration: every playable room once (base `LEVEL.rooms` then upper story rooms; host base never double-counted). Same as base-only view before storeys exist. |
| `playable_rooms(LEVEL)` | New array of every playable room once (base + upper story, deduplicated). |
| `story_rooms(LEVEL)` | Compatibility upper-story view (`upper_story_rooms`), not the base rooms; use `story_collection` for all stories. |
| `links(LEVEL)` | Live `LEVEL.storeys.links` list or `{}` when missing; read-only view (unchanged compatibility contract). |
| `story_links(LEVEL)` | Unified array of story link refs: `LEVEL.storeys.links` plus `LEVEL.tak4_crossings` (deduplicated). |
| `register_link(LEVEL, L)` | Idempotently adds normal connection semantics (`R1`/`R2`, `other_room`, `is_secret`, `is_locked`, `enabled`) and attaches `L` to story endpoint `conns` only; base rooms/`LEVEL.conns` untouched. |
| `link_endpoints(L)` / `other_room(L,R)` | Read endpoint pair / other endpoint with normal room-connection semantics (`R1`/`R2` or `from`/`to`). |
| `link_locked(L)` / `link_open(L,opts)` | Locked query / unlocked-open eligibility (excludes locked, secret and disabled links unless `opts.allow_locked`/`allow_secrets`/`lock_ok`/`goal_ok` allows). |
| `each_link(LEVEL,callback)` / `all_links(LEVEL)` | Unified normal-link view: base `LEVEL.conns` (`"base"`) then story links (`"storey"`), deduplicated; pre-storey equals base-only view. |
| `room_links(LEVEL,R)` | New array of incident normal links: `R.conns` plus any story link touching R (lets base hosts participate without mutating base conns). |
| `is_story_room(R)` | `R.is_story_room == true` (upper story rooms set this; base story records use `story_index = 0`). |
| `set_secret(R, on)` | Toggle story room `is_secret`/`secret` (and `tak4_budget.secret_room`); host untouched. |
| `prepare_story_room(LEVEL,R,opts)` | Idempotently prepare story role flags, inherited host metadata (references/values only), extent/secret/flow, arc role/pressure and `tak4_budget` (see above). |
| `prepare_level(LEVEL)` | Idempotent level preparation: sync collection, register/normalize all story links, prepare every upper story room. Called by `TAK4_VERTICAL.index`. |
| `floor_of(R)` | `R.floor_h` (or nil). |
| `exposure(LEVEL, R)` | Computes and stores `R.exposure` (`dirs` + `cell_dirs`) plus edge flags; see below. |
| `classify_exposure(LEVEL, R, cell, dir, ctx_or_grid)` | Classify one story-cell border (`open`/`sky`/`yard`/nil) with explicit context/grid lookup; never global `SEEDS`/`SEED_W`/`SEED_H`. |
| `refresh_room(LEVEL, R)` | For story rooms only: recompute exposure, `cell_count = #(R.cells or {})`, `svolume = cell_count`. |
| `refresh_all(LEVEL)` | `refresh_room` for every `upper_story_rooms(LEVEL)` entry. |
| `queue_links(LEVEL, reach, changed_ref, opts)` | Fixed-point (max 16 passes) reachability propagation over `story_links(LEVEL)` using normal endpoints; if either endpoint is in `reach`, marks the other; sets `changed_ref.changed = true` when any change occurs. Unlocked/open links only by default (locked/secret/disabled excluded); `opts.allow_locked`/`allow_secrets`/`lock_ok`/`goal_ok` opt in as needed. Nil-safe when level/reach is missing or no story links exist. |

### Exposure semantics

`TAK4_ROOMS.exposure(LEVEL,R)` is the bounded, conservative implementation for
story-room boundary classification:

- Requires `R.cells` (array of `STOREY_CELL`). The elevation is `R.floor_h`
  (falling back to `cell.floor_h` per cell). It uses `LEVEL.tak4_seeds` stored
  by `TAK4_VERTICAL.index` — **not** a global `SEEDS` lookup — and resolves
  neighbours through `SEED_CLASS.neighbor`, so diagonal halves and `.top`
  seeds select the correct neighbouring half.
- For each cell it checks cardinal directions `{2,4,6,8}` that are valid
  borders for the seed (a diagonal half exposes only its two border cardinals;
  split sides are not reported as sky) plus the diagonal half's split corner
  direction `10-diagonal` (`diag 1->9, 3->7, 7->3, 9->1`), resolved from the
  sibling half via the same explicit context/grid lookup. Missing split
  siblings are sealed (never sky); internal same-room/occupied story siblings
  and sealed base areas are sealed, open/void/sky/yard sibling areas classify
  like cardinal neighbours. Invalid cardinals of a diagonal half stay unset.
- Missing/unknown input never crashes and never claims exposure: invalid `R`
  or missing `cells` returns a fresh empty result without mutation; missing
  `LEVEL.tak4_seeds`, missing seeds/cells, or missing z yields a sealed
  result (no dirs/flags). A missing `AREA.is_closed_to_sky` method is treated
  as closed.
- For a valid border with no neighbour (grid edge), the direction is `"sky"`.
- If the neighbour has an indexed/storey cell at that elevation
  (`N:storey_at(z)`), the edge is **sealed** (no tag), regardless of whether
  the cell belongs to this room or another interior story room. This is more
  conservative than the old base-area probe for adjacent occupied rooms.
- Otherwise the neighbour's `base_area()` classifies the edge:
  - missing base area, `mode == "void"`/`"scenic"`, `mode == "nature"`, or
    an area in a cave room -> `"open"`;
  - outdoor area or an outdoor/park room -> `"yard"`;
  - not closed to sky (`is_closed_to_sky() == false`) or `ceil_mat == "_SKY"`
    -> `"sky"`;
  - `mode == "floor"` with `ceil_h >= z + 128` -> `"open"` (open hall/atrium
    or airspace above the host floor);
  - otherwise sealed (no tag).
- Per direction, multiple cells resolve by priority `yard > sky > open`.
  Flags: `has_yard` is true for `"yard"`; `has_sky` is true for `"sky"`;
  `has_open` is true for either `"open"` or `"sky"` (preserving the existing
  flag meaning).
- Writes `R.exposure = {dirs=..., cell_dirs=..., has_open=..., has_yard=...,
  has_sky=...}`, where `cell_dirs[cell][dir]` preserves the per-cell border
  kind (exact segment eligibility for story windows/overlooks), and mirrors to
  `R.has_open_edges`, `R.has_yard_edges`, `R.has_sky_edges`.
- Lifecycle: computed after spans/story cells exist with an explicit grid
  during `TAK4_STOREYS.build`, and refreshed for every story room by
  `TAK4_ROOMS.refresh_all` at the end of `TAK4_VERTICAL.index` (also accepts
  an explicit context/grid via `exposure(LEVEL,R,ctx)`/`refresh_room`).
  `TAK4_ROOMS.window_eligible(LEVEL,R,dir)`,
  `TAK4_ROOMS.classify_exposure(LEVEL,R,cell,dir,ctx_or_grid)` and
  `TAK4_STORY_CONTEXT.window_eligible(ctx,dir)` expose eligibility/metadata
  using explicit context/grid lookups. Base rooms are not modified and never
  receive exposure metadata.

### Story renderer context (`TAK4_STORY_CONTEXT`, stages B1/B2)

Global module in `scripts/story_context_4TAK.lua` (imported after
`vertical_4TAK`). It supplies the explicit renderer/prefab context for both
base and story rooms without reading global `SEEDS`:

| API | Contract |
| --- | --- |
| `TAK4_STORY_CONTEXT.new(LEVEL, R, opts)` | Build a context. `opts` may carry `grid`/`grid_w`/`grid_h`, `host_area`, `materials`, `base`. Story contexts expose `story_index`, `ground_datum`, `floor_h`, `ceil_h`, `cells`, `cells_by_seed`, `area_view`, `chunks`/`edges`, `exposure`, `materials`; `IS_STORY_CONTEXT=true`. |
| `TAK4_STORY_CONTEXT.base(LEVEL, R, grid_or_opts)` / `.story(...)` | Explicit base adapter / forced story context. Base adapter keeps base behavior compatible while using the same helper contract. |
| `TAK4_STORY_CONTEXT.for_room(LEVEL, R, opts_or_grid)` / `TAK4_ROOMS.render_context(...)` | Room-facing factory: picks base adapter for base rooms and story context for story rooms. Explicit grid defaults to `LEVEL.tak4_seeds`; never global `SEEDS`. |
| `ctx:seed_at(sx,sy)`, `ctx:seed_valid`, `ctx:seed_from_coord(x,y)`, `ctx:neighbor(S,dir,nodir)`, `ctx:raw_neighbor` | Explicit grid/cell lookup honoring `grid_w/grid_h`; story neighbour resolution works without global `SEED_W/H` or `SEEDS`. |
| `ctx:cell_of_seed(S)`, `ctx:cell_at(S,z)`, `ctx:chunks(kind)`, `ctx:edges(kind)`, `ctx:exposure_flags()`, `ctx:window_eligible(dir)` | Story cell/container/exposure accessors. |
| `TAK4_STORY_CONTEXT.populate(LEVEL, R, data)` | Populate `story_chunks`/`story_edges` from cells plus structural `walls`, `openings`, `doors`, `stair_cuts`, `slab_slot`, `roof_slot`, `shell`, `primary`/materials. Idempotent reset; no-op for base rooms. |
| `TAK4_STORY_CONTEXT.edge_exposure_kind(ctx, cell, dir)` / `.edge_window_eligible(ctx, cell, dir)` | Per-cell exposed-edge lookup from `R.exposure.cell_dirs` (explicit classification fallback); sealed/missing is `(false, nil)`. |
| `TAK4_STORY_CONTEXT.plan_shell(LEVEL, ctx, shell)` | Deterministic shell plan cached on `shell._story_plan`: exposed boundary window candidates (respecting theme window group, wall boundary match, width/fit margins, openings, stair cuts, bridge mouths and door links), wall-run cuts/top lintels, diagonal wall cuts (`diagonal_walls`), and 192-wide story door specs (`doors`: shared `kind="door"` prefabs, `frames`: fallback arches only). Square cells keep `where="edge"`, `seed_w=1`; diagonal halves use their two cardinal outer borders with the edge path and their exposed split side with `where="diagonal"`, `seed_w=seed_h=1` (selecting existing diagonal window prefabs such as `TAK4_Window_1_Diagonal`), 45-degree window transforms and rotated jamb/lintel pieces (diagonal synthetic fallback wall runs are created for present/selected diagonal cells without matching shell walls). Diagonal picks go through shared `Fab_pick`; window request `height` reflects 144+ story headroom, and openings/doors/stair cuts/bridge mouths matching the diagonal dir/line/interval block the candidate. Door picks require `where="edge"`, `seed_w=2`, 144-clear; explicit `is_secret`/`secret` flags request/fallback to the secret prefab (`TAK4_Door_Secret` or prefab `secret=true`). Selection goes through shared `Fab_pick`; no global `SEEDS`/`SEED_W`/`SEED_H`. |
| `TAK4_STORY_CONTEXT.render_openings(LEVEL, ctx, shell, plan)` | Emit planned story windows, real door prefabs (`Fabricate` emits the frame + linked `func_door` leaf) and fallback arch frames with story material skins (`wall`/`outer`/`floor`/`ceil`/`trim`); sets `tak4_ceil` and `tak4_lintel=ceil_h` on doors; idempotent via plan `emitted` flag; counts `LEVEL._tak4_story_doors` (`doors`/`secret`/`arch_frames`). |
| `TAK4_STORY_CONTEXT.window_transform(win)` / `.frame_transform(fr)` / `.door_transform(dr)` | Build placements aligned to the story wall centerline (window depth 32 around the wall; 256-wide door/arch footprint keeping the 192 passage clear; `door_transform` uses base edge-door orientation `10-dir`). Cardinal windows keep `Trans.box_transform`; diagonal windows (`win.diagonal`) use `.diagonal_window_transform` with an arbitrary 45-degree `rotate`, chord endpoints/inset width, 32 thickness centered on the chord, and local +Y facing the owning half's interior. |
| `TAK4_STORY_CONTEXT.diagonal_wall_transform(piece)` / `.render_diagonal_walls(LEVEL, ctx, plan)` | Emit rotated diagonal wall jamb/lintel pieces (`plan.diagonal_walls`) through shared `TAK4_GEOMETRY.slab` with 16-unit backing centered on the chord; diagonal runs stay out of cardinal `build_walls` (`plan.cut_walls`). |
| `TAK4_STORY_CONTEXT.door_stats(LEVEL)` / `.summarize_doors(LEVEL)` | Return/copy story door counters and emit `4TAK story doors: doors=%d secret=%d arch_frames=%d`. |
| `TAK4_STORY_CONTEXT.render_chunk(LEVEL, chunk, ctx)` | Called by `Render_chunk` for story chunks once (`_story_rendered`); emits shared slab/roof, calls shared `build_walls` with the story area view and window-cut wall runs, emits story windows/doors/arch fallbacks, then calls `render_surface`. Uses isolated deterministic RNG streams so story prefab picks do not perturb base-room RNG. |
| `TAK4_STORY_CONTEXT.room_guards(LEVEL, R)` | Shared story clearance guards (shell/edge openings, 192-wide door/arch thresholds, stair cuts/return flights, bridge mouths, solid entities, moving reservations, non-room z-spans). Used by surface placement and `TAK4_STORY_GAMEPLAY.guard_rects`. |
| `TAK4_STORY_CONTEXT.center_guards(R, radius)` / `free_rects(LEVEL, R, guards, opts)` | Cell-center probe keep-outs and guard-split story interior rectangles (rectangular room union or per-cell fallback, 28-unit wall inset, optional pad). |
| `TAK4_STORY_CONTEXT.prefab_metrics(LEVEL, def)` / `find_prefab_spot(...)` / `pick_decor_prefab(...)` / `trace_rect_clear(...)` | Shared actual-bbox footprint/height lookup (`Fab_load_map`, logical fallback), height/guard/center-safe placement search, size-class `Fab_pick` decor wrapper and trace validation. |
| `TAK4_STORY_CONTEXT.plan_surface(LEVEL, ctx, chunk)` / `render_surface(...)` | Deterministic `tak4-story-surface:*` plan/emit of perimeter floor/ceiling trim bands, floor content prefab (reserved `_tak4_surface_rects`, one dressing slot) and flush ceiling fixtures (`_tak4_lights`). Idempotent per chunk; uses only explicit story context. |
| `TAK4_LIGHT` (bounded shared helper in `prefab_4TAK.lua`) | `reqs`/`select`/`resolve`/`fixture_local_top`/`emit_ceiling` shared by base layout `select_lamp*`, base render `build_ceiling_thang` and story ceiling chunks; preserves base RNG order, 4TAK light->`TAK4_Ceiling_Twin` substitution, flush top anchoring, dynamic lights and skinning. |
| `TAK4_STORY_CONTEXT.render_rooms(LEVEL)` | Upper/negative story rooms carrying story chunks for the render pass. |
| `TAK4_STORY_CONTEXT.refresh_exposure(LEVEL, R, ctx_or_grid)` | Refresh story exposure/cell counts with explicit context/grid semantics. |
| `TAK4_STORY_CONTEXT.window_eligible(ctx_or_R, dir)` / `TAK4_ROOMS.window_eligible(LEVEL, R, dir, ctx_or_grid)` | Window eligibility from exposure: `open`/`sky`/`yard` are eligible (`(true, kind)`), sealed/nil is `(false, nil)`; `dir=nil` asks whether any edge is exposed. |
| `TAK4_STORY_CONTEXT.prefab_skin(rctx, material, prefix)` | Shared story material skin (`wall`/`outer`/`floor`/`ceil`/`trim`/`panel`) used by B2 shell windows/frames, surface floor content and D2 story prop kits. |

Shared render helpers (`Render_edge`, `Render_chunk`, `Render_junction`,
`Render_floor`, `Render_ceiling`, `Render_void_area`, `Render_all_chunks`,
`Render_all_areas`) accept either the explicit 2D grid (base compatibility
path) or a context; base behavior is unchanged. Stage B2 story parity is
bounded to architectural shell dressing: full-height story wall runs now use
the shared `build_walls` prefab/bay/material/skinning path (lintels above
openings stay plain); exposed story boundary cells get existing window prefabs
via `Fab_pick`/`Fabricate` (wall segments cut for the window, with a top
lintel wall on taller stories); 192-wide story door links get non-blocking
arch frames without adding door entities or mutating link spans. Sealed edges,
interior dividers, stair cuts and bridge mouths stay opaque/solid and are never
window candidates. Base rooms keep their existing window/prefab logic and
RNG stream.

Stage B2 added architectural shell parity; stage D1 added story metadata/
budgets/normal links and stage D2 adds the `TAK4_STORY_GAMEPLAY` execution
pass described above (story-local spots, prefab dressing, normal
encounter/pickup budgets, explicit secrets, legacy storey shortcut removal).
The remaining B/D surface gap is now landed too: story floor/ceiling chunks
render perimeter trim/sink bands, an optional floor content prefab and flush
ceiling fixtures/lights through shared context/`TAK4_LIGHT` helpers, and
story prop dressing uses mixed-size prefab kits where footprint/height allow;
footprints are reserved for spots. Diagonal story-cell window support landed
(diagonal half exposure incl. split side, edge/diagonal wall descriptors,
shared diagonal prefab selection, 45-degree transforms/jambs/lintels, normal
edge windows on exposed cardinal outer borders), with production storey tower
site eligibility still rectangular (`mez_seed_usable` rejects diagonal cells;
no diagonal tower sites enabled). Still deferred: automatic hidden-secret
access and below-ground stories (stage C remains deferred). Where exposure
semantics remain conservative (occupied-neighbour sealing, sealed missing
data), follow up with targeted tests before enabling new gameplay.

---

## Test report contract (`report.json`)

`tools/4TAK-check.ps1` writes UTF-8 (no BOM) `report.json` under `-OutDir`,
including on setup/generation/check failures. It is a compact run summary, not
a copy of `LOGS.txt`.

Top-level fields:

| Field | Type | Meaning |
| --- | --- | --- |
| `schema`, `version` | string, integer | `"4tak-check-report"`, currently `1`. |
| `generatedAt` | ISO-8601 string | Run start time (UTC). |
| `seed`, `tag`, `mode`, `smoke`, `fixture`, `fixturePath` | string/bool/null | Run selection; `mode` is `"quick"` or `"compile"`. |
| `phase` | string | `leakcheck.status.txt` phase (e.g. `done`, `failed`, `level_begin`). |
| `errors`, `effectiveErrors`, `warnings` | integer/null | Raw status errors; `effectiveErrors` excludes the expected missing-q2tool `compilation failed` error in quick mode; check warnings. |
| `failureClass` | string | `ok`, `setup`, `timeout`, `lua-error`, `machinery`, `nav`, `quest`, `leak`, `check`, `incomplete`, `runner`, or `no-status`. |
| `passed`, `exitCode`, `processExitCode`, `elapsedSeconds`, `timeout` | bool/integer/number | Runner result and generation process result/timeout. |
| `rerolls` | integer | Count of `RETRYING MAP` occurrences in the generation log. |
| `layoutMetrics` | object/null | `reachable`, `bypass`, `avoidable`, `pathlen`, `deadends`, `loops`, `blockedDoors` from the final `4TAK layout metrics:` line. |
| `check` | object | `summary` (final `4TAK CHECK:` line), `errors`, `warnings`, and `lines` (all final-attempt `4TAK CHECK:` lines). |
| `nav` | object | `summary`, `exitReachable`, `nodes`, `rooms`, `upper`, `warningCount`, and `warnings` (`NAV WARNING:` lines) from the final attempt. |
| `counts`, `lines` | object | Final-attempt counts and representative lines for `storeys`, `annexes`, `bridges`, `crossings`, `upstairsKeys`. |
| `artifacts` | object | Paths to `dir`, `report`, `logs`, `status`, `map`, `bsp`, `route`, `stdout`, `stderr`, `checkStoreys`, `checkBalance`, `luaTests`, `mapsDir` (null when not produced). |
| `checks` | object | `luaTests` array (`name`, `passed`, `exitCode`, `summary`), `storeys` and `balance` results when `-Checks` ran. |
| `runner` | object | `template`, `isolated` (usually null after cleanup), `kept`. |
| `error` | string/null | Setup/runtime error message for early failures. |

Consumers must check `schema`/`version` and `passed`/`failureClass`; artifact
paths point at files under the run's `-OutDir`. The exact set of fields may
grow additively within `version = 1`; update this table and the runner when
changing existing field meanings.

---

## Quick base-vs-story checklist

| Concern | Base | Story |
| --- | --- | --- |
| Room record | `ROOM_CLASS` in `LEVEL.rooms`, also same ref in `LEVEL.story_rooms` (`story_index = 0`) | `STOREY_ROOM` shared `ROOM_CLASS` shape in `LEVEL.story_rooms`/tower (`story_index > 0`); deprecated `LEVEL.storeys.rooms` alias same ref |
| Story fields | `story_index=0`, derived `floor_h`/`ceil_h`, `ground_datum`, self `slab_owner`/`roof_owner`, empty `story_chunks`/`story_edges` | Signed `story_index`, `floor_h`/`ceil_h`, tower `ground_datum`, `slab_owner`/`roof_owner`, `cells` with per-cell ownership, populated `story_chunks`/`story_edges`, refreshed `exposure` |
| Render context | Base adapter via `TAK4_ROOMS.render_context` (explicit grid; base arrays untouched) | Story context via `TAK4_ROOMS.render_context`; story chunks route through `Render_chunk` -> shared slab/build_walls + exposed-edge `Fab_pick`/`Fabricate` windows and 192-wide door arch frames; shell slots emitted in render phase |
| Area ownership | Owns `AREA`s in `R.areas` / `LEVEL.areas` | Shares host `AREA` via `cell.area`; no own AREA yet |
| Seed pointer | `S:base_area()` / `S:set_base_area(A)` (legacy `S.area` alias) | `S.z_spans` + `S:storey_at(z)` / `TAK4_VERTICAL.space_at(...)` |
| Elevation queries | Ground only | Explicit `z`; use `space.room` / `cell.room` for identity |
| Room iteration | `LEVEL.rooms` (`TAK4_ROOMS.each_base`) | Canonical `LEVEL.story_rooms` via `upper_story_rooms` (`TAK4_ROOMS.each_story`); deprecated `LEVEL.storeys.rooms` view |
| Unified iteration | `TAK4_ROOMS.each_playable`/`playable_rooms` = base + upper story rooms once, no host double count; pre-storey equals base-only |
| Story gameplay metadata/budget | Base rooms keep existing budgets/stats/placement; story pass runs after base in isolated RNG streams | Ordinary role flags, inherited theme/zone/main_tex, secret flags, arc/pressure, `tak4_budget` ceilings and `tak4_budget_used` execution counters; story-local spots/dressing/items/monsters/secrets execute through shared normal helpers |
| Story links | Base `LEVEL.conns`/`R.conns` ownership unchanged | Normal `R1`/`R2`/`other_room`/`kind` links attached to story `conns`; base host sees incidents via `TAK4_ROOMS.room_links`; unified `all_links`/`story_links`; locked links gated; stair/door/bridge links act as normal stair/door/mouth guards for story spots |
| Gameplay/quest loop | Full parity today; pre-build stays base-only | Story rooms/links participate in post-build reachability/layout/arc/interest/balance reporting and execute normal dressing/items/monsters/encounters/secrets with story-local spots; legacy storey shortcut skipped |

When changing any of these records, update this document,
`scripts/types_4TAK.lua` and the relevant standalone tests together.
