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
  `TAK4_GEOMETRY`, `TAK4_MACHINERY`, `ROOM_CLASS`, `AREA_CLASS`,
  `SEED_CLASS`, etc. Class tables end in `_CLASS`; 4TAK-specific modules use
  the `TAK4_` or `_4TAK` prefix.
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
   placement spots (`Render_determine_spots`).

Base rooms and areas exist from `topology`. Heights, materials and vertical
spans appear later in `rooms-and-architecture`. Story rooms, bridges, crossings
and the vertical index exist only after substep 6. All geometry and entities
must be emitted before `navigation` (`NavTAK4_build`).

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

Base rooms only. Created by `ROOM_CLASS.new(LEVEL)` in `scripts/room.lua`
during `topology` (`Grower_create_rooms`), inserted into `LEVEL.rooms` and
tagged with metatable `ROOM_CLASS`.

Required constructor fields (see `ROOM_CLASS.new`):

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
  operate on **base rooms**. Base rooms own their `Area`/chunk/edge graph and
  are in `LEVEL.rooms`; quests, monsters, items, facility plans, layout
  metrics and arc reports iterate `LEVEL.rooms`.
- Story/gallery rooms are **not** in `LEVEL.rooms` and are not full
  `ROOM_CLASS` records yet; see below. Do not mix them into base-room loops
  until the item-3 gameplay parity migration.
- Base rooms are created in `topology`; their heights/materials are final in
  `rooms-and-architecture`; entity/pickup stats are placed in `encounters` and
  `pickups`; navigation reads the finished graph. Never modify the base room
  graph while growing upper wings.

---

## STOREY_ROOM and STOREY_CELL (`LEVEL.storeys.rooms`)

Created by `TAK4_STOREYS.build` (`scripts/storeys_4TAK.lua`) during
`rooms-and-architecture` substep 6. Names are stable global
`STOREY_ROOM_<id>` values, with `id = #graph.rooms + 1`. They live in
`LEVEL.storeys.rooms` (not `LEVEL.rooms`) and are created per tower level:
`entry` always; `wing` when planned; `annex_room` for a gallery annex.

Required baseline fields (initialized in `new_room()`):

| Field | Meaning |
| --- | --- |
| `id`, `name` | `STOREY_ROOM_N` (stable identity/logging). |
| `level` | Story level number within the tower (`plan.level`, 1-based). |
| `cells` | Array of `STOREY_CELL` records owned by this room. |
| `floor_h`, `ceil_h` | Story floor elevation (`upper`) and roof/ceiling (`roof`). |
| `host` | Host base `ROOM` (`A.room`). |
| `tower` | Owning `STOREY_TOWER` (present through `construct`). |
| `is_story_room` | `true`; checked by `TAK4_ROOMS.is_story_room`. |
| `svolume` | Starts `0`; refreshed later by `TAK4_ROOMS.refresh_room` to cell count. |
| `areas`, `conns`, `goals`, `stairs`, `mon_spots`, `item_spots`, `big_spots`, `entry_spots`, `important_spots` | Empty room-facing arrays so shared consumers never special-case missing tables. They are placeholders for parity, not populated gameplay records yet. |

Optional/later fields:

- `annex = true` on gallery annex rooms (set after `new_room()`).
- `exposure` (`TAK4_EXPOSURE`), `cell_count`, `has_open_edges`,
  `has_yard_edges`, `has_sky_edges` are written by
  `TAK4_ROOMS.refresh_room` / `exposure`; the default build does not call
  refresh automatically yet.
- `entities` is incremented by `Mezzanine_place_gameplay_all` through
  `room_at` for placement reporting; navigation reads `room.entities or 0`.

`STOREY_CELL` fields (created in `TAK4_STOREYS.build`'s local `register`):

| Field | Required | Meaning |
| --- | --- | --- |
| `sx`, `sy`, `sz` | yes | Seed coordinates and story cell level (`sz` is the cell's `sz` level argument; `0` is used for the host-level base cell described below). |
| `room` | yes | Owning room record (`STOREY_ROOM` for story cells; base `ROOM` for the level-1 host base cell). |
| `floor_h`, `ceil_h` | yes | Cell floor/ceiling Z. For story cells `floor = upper + (sz - level) * pitch` and `ceil_h = roof` (ceiling). |
| `area` | yes | Host base `AREA` (`A`), shared by all cells in the tower. |
| `seed` | yes | Base `SEED` (`SEEDS[sx][sy]`, or a diagonal half if ever added). |
| `space` | optional | Assigned by `TAK4_VERTICAL.index` (`span.cell.space`). |

Construction details:

- For every footprint seed the builder adds spans via `S:add_z_span`:
  - a level-1 **base host cell** (`register(S, 0, A.room, plate.slab_bottom)`)
    when `level == 1 and S.area == A`; this records a span for the host base
    room but is not added to `room.cells`;
  - a slab span (`kind="slab"`, owner = story room);
  - the story room cell span (`kind="room"`, owner = story room,
    `cell = cell`, `floor_h = floor`), inserted into `room.cells`;
  - `S.must_walk = true` on footprint seeds.
- Stairs/bridge/crossing spans are added separately (see below).
- `TAK4_ROOMS.exposure` and navigation identify a cell at elevation `z` via
  `S:storey_at(z)` / `space.room`; never use `S:base_area().room` for story
  identity.
- Lifecycle: created only after base heights/doors/facility routes, before
  `TAK4_VERTICAL.index`. Upper wings must not alter host room arrays or the
  ground-level graph. Storey rooms are not yet `ROOM_CLASS` records; ROOM_CLASS
  methods and gameplay budget/quest loops are deferred to item 3.

---

## LEVEL.storeys: links and towers

`LEVEL.storeys` is created lazily by `TAK4_STOREYS.build`/`construct` as
`{rooms={}, links={}, towers={}}`; it may be nil if no storey was built.
`bridges` is added lazily by `build_bridges` only when at least one bridge is
built. `LEVEL.tak4_crossings` is the crossing list (see below).

### Links (`LEVEL.storeys.links`)

Links are appended in build order. All link records carry `kind`, `from`, `to`
(room records) and kind-specific fields; navigation may add `route`,
`top_node`, `bottom_node` later.

| Kind | Producer | Fields |
| --- | --- | --- |
| `stair` | `TAK4_STOREYS.build` (also `plate.connector`) | `from` (`plan.previous` or host base room), `to` = entry story room, `width`, `dir`, `center`, `seeds` (exit seed set), `base_h`, `floor_h`, `steps`; optional `departure` and `path` (`{x,y,z}` chain from `switchback` when `plan.previous`); navigation adds `top_node`/`bottom_node` via `plate.connector`. |
| `door` | `TAK4_STOREYS.build` (`add_door`) | `from`, `to`, `width=192`, `center`, `line`, `dir`, `floor_h=upper`. One for wing divider (`plate.door`), two for annex doors. |
| `bridge` | `TAK4_STOREYS.build_bridges` | Planned fields: `axis`, `d1`, `d2`, `boundary`, `u`, `cells`, `z`, `z2`, `stair` (bool), `from_level`, `to_level`, `from_plan`, `to_plan`, `from_host`, `to_host`, `from_exit`, `to_exit`, `from_cell`, `to_cell`, `areaA`, `areaB`, `width`, `clear`. Built fields: `id = #graph.bridges+1`, `from`, `to` (story rooms), `path` (world points), `ax/ay/bx/by`, `az/bz`; navigation adds `route`. Also inserted into `graph.bridges`. |
| `crossing` | `TAK4_STOREYS.cross` | `id`, `from`, `to` (base rooms), `dir`, `sides` (each `{area,sign,steps,cells,path}`), `top`, `lo`, `roof`, `x`, `y`, `width`. Inserted into `LEVEL.tak4_crossings` and, if `LEVEL.storeys` exists, `LEVEL.storeys.links`; navigation adds `route`. |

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
`upper-floor-gameplay` and iterates `LEVEL.mezzanines` (including storey
plates), setting `occupants` and incrementing `MEZ.room.entities` through
`room_at`. Base vs story: the record is a builder/navigation plate; the
actual story room identities are the `STOREY_ROOM` records in
`LEVEL.storeys.rooms`.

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
`TAK4_FACILITY.record(LEVEL, fab)` is called from `prefab.lua`'s fabrication
path whenever `GAME.format == "4TAK"` and `LEVEL.tak4_motion` exists.

### Fixture records (`LEVEL.tak4_fixtures`)

Appended by `TAK4_FACILITY.record` for fabricated prefabs whose
`fab.kind == "light"` or `"fixture"`:

- for each brush in `fab.brushes`: `{x, y, X, Y, z1, z2}` where XY is
  `brushlib.bbox(B)` and `z1`/`z2` are `brushlib.get_bottom_h(B)` /
  `get_top_h(B)` (numeric when the brush declares bounds; bounds fields are
  read from the brush's bottom/top faces);
- for each entity `E.id == "light"`: point record
  `{x=E.x, y=E.y, X=E.x, Y=E.y, z1=E.z, z2=E.z}`.

No owner/kind/room fields are stored. Consumers currently use the XY extent
(e.g. fan placement clearance in `TAK4_FACILITY.install`); `z1..z2` are
recorded so later upper-storey overlap checks can use 3D intervals as well as
XY.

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
gameplay parity. It does **not** make `STOREY_ROOM` a `ROOM_CLASS` record and
does not modify `LEVEL.rooms` or base room graphs.

| Function | Contract |
| --- | --- |
| `each_base(LEVEL, callback)` | Calls `callback(R, "base")` for each `LEVEL.rooms` entry. Nil-safe when `LEVEL`/callback is invalid. |
| `each_story(LEVEL, callback)` | Calls `callback(R, "storey")` for each `LEVEL.storeys.rooms` entry. Nil-safe. |
| `each(LEVEL, callback)` | Base entries first, then story entries (existing callback contract preserved). |
| `all(LEVEL)` | New array of base rooms then story rooms. |
| `story_rooms(LEVEL)` | Live `LEVEL.storeys.rooms` list or `{}` when missing. |
| `links(LEVEL)` | Live `LEVEL.storeys.links` list or `{}` when missing; read-only view. |
| `is_story_room(R)` | `R.is_story_room == true` (story rooms created by `TAK4_STOREYS.build` set this). |
| `floor_of(R)` | `R.floor_h` (or nil). |
| `exposure(LEVEL, R)` | Computes and stores `R.exposure` plus edge flags; see below. |
| `refresh_room(LEVEL, R)` | For story rooms only: recompute exposure, `cell_count = #(R.cells or {})`, `svolume = cell_count`. |
| `refresh_all(LEVEL)` | `refresh_room` for every `story_rooms(LEVEL)` entry. |
| `queue_links(LEVEL, reach, changed_ref)` | Fixed-point (max 16 passes) reachability propagation over `LEVEL.storeys.links` using `L.from`/`L.to`; if either endpoint is in `reach`, marks the other; sets `changed_ref.changed = true` when any change occurs. Links are treated as unlocked room-to-room edges (no lock filtering). Nil-safe when level/storeys/links/reach is missing. |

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
  split sides are not reported as sky).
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
- Writes `R.exposure = {dirs=..., has_open=..., has_yard=..., has_sky=...}`,
  and mirrors to `R.has_open_edges`, `R.has_yard_edges`, `R.has_sky_edges`.
- Lifecycle: call after spans/story rooms and `TAK4_VERTICAL.index` exist.
  The generator does not automatically call `refresh_all` today; facade
  consumers may call `exposure`/`refresh_room` during migration.

Deferred: full story/gallery gameplay parity (unified budget units, room
roles/env/theme on story records, prefab/window placement on story edges,
quest/reachability integration, seeded `areas`/`conns`/`goals` population) is
item 3 of the vertical migration and is intentionally **not** performed here.
Where exposure semantics remain conservative (occupied-neighbour sealing,
sealed missing data), follow up with targeted tests before enabling new
gameplay.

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
| Room record | `ROOM_CLASS` in `LEVEL.rooms` | `STOREY_ROOM` in `LEVEL.storeys.rooms` |
| Area ownership | Owns `AREA`s in `R.areas` / `LEVEL.areas` | Shares host `AREA` via `cell.area`; no own AREA yet |
| Seed pointer | `S:base_area()` / `S:set_base_area(A)` (legacy `S.area` alias) | `S.z_spans` + `S:storey_at(z)` / `TAK4_VERTICAL.space_at(...)` |
| Elevation queries | Ground only | Explicit `z`; use `space.room` / `cell.room` for identity |
| Room iteration | `LEVEL.rooms` (`TAK4_ROOMS.each_base`) | `LEVEL.storeys.rooms` (`TAK4_ROOMS.each_story`) |
| Gameplay/quest loop | Full parity today | Not yet `ROOM_CLASS`; parity migration deferred |

When changing any of these records, update this document,
`scripts/types_4TAK.lua` and the relevant standalone tests together.
