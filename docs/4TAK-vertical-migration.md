# 4TAK vertical migration

Status and work plan for moving from one implicit area per XY seed to
elevation-aware spaces and first-class story rooms. Durable design rules are
in [vertical design](4TAK-vertical-design.md); commands are in
[vertical testing](4TAK-vertical-testing.md).

## Ownership compatibility today

`S:base_area()` / `S:set_base_area(A)` own the ground/base area during
horizontal growth, area assignment and room collection. The backing `S.area`
field is a compatibility alias kept only for unmigrated callers. New or
migrated code should not read `S.area` directly.

Elevation-aware code uses:

- `S:area_at(z)` for area ownership at an elevation;
- `S:space_at(z)` / `TAK4_VERTICAL.space_at(LEVEL, S, z)` for the indexed
  vertical interval (`space.room` is room identity);
- `S:storey_at(z)` for a walkable story cell;
- explicit spans and geometry for new upper surfaces.

`E.area`, `chunk.area`, `edge.area` and other real area-object fields are not
part of the compatibility alias and remain valid.

Base-shell, sealing, outdoor-road, junction and ground fixture/route planning
are explicitly ground/base operations. They call `:base_area()` and must not
be converted to `area_at()` arbitrarily.

## Completed waves

### 1. Index and ownership queries

`scripts/vertical_4TAK.lua` records z-span, area, room, kind and owner spaces
per seed. It exposes `space_at`, `area_at`, `spaces_in` and seed-facing
aliases. The index is built with `TAK4_VERTICAL.index(LEVEL, SEEDS)` after
towers, crossings and bridges are constructed.

- Ranges use `[z1,z2)` and are validated for non-overlap.
- The index covers both halves of diagonal seeds.
- Explicit span areas take precedence over cell areas and base ownership,
  including during planning before indexing.
- Windows pass their opening elevation through both edge constructors;
  connections retain the resulting edge areas.
- Edge storage is still one slot per direction.

### 2. Base-space audit: renderer, facilities and machinery

Remaining seed `.area` reads in `render.lua`, `facility_4TAK.lua` and
`machinery_4TAK.lua` were audited. Base-shell, sealing, outdoor-road, junction
and ground fixture/route planning now call `:base_area()` explicitly; they
intentionally describe the ground room shell, not an upper storey. Upper
surfaces and walls use elevation-explicit geometry (`TAK4_GEOMETRY`,
`storeys_4TAK.build`, tower spans).

The temporary probe-table `.area` shim in the street dead-end distance helper
was removed. Recorded `TAK4_FACILITY` fixtures and movers now carry `z1..z2`
bounds as well as XY extents so later upper-storey placement can test overlap
in 3D. Prefab and room-level placement at arbitrary elevation remains the next
placement stage.

### 3. Story-room data model (stage A, landed)

- Canonical unified collection `LEVEL.story_rooms` holds every story: base
  `LEVEL.rooms` records by reference (`story_index = 0`) plus upper
  story/gallery rooms created through the shared `ROOM_CLASS`-compatible
  record factory. Stable `STOREY_ROOM_N` ids/names and tower IDs are unchanged;
  upper rooms are not inserted into `LEVEL.rooms`.
- Every story record has signed integer `story_index` (surface `0`; negative
  values representable by schema/helpers, basement generation still deferred),
  separate `ground_datum` (surface/tower base Z, never inferred from
  `story_index`), `floor_h`/`ceil_h`, explicit `slab_owner`/`roof_owner` and
  story-local `story_chunks`/`story_edges` containers (empty until stage B; no
  global `SEEDS` reads). Story cells carry per-cell `slab_owner`/`roof_owner`.
- `LEVEL.storeys.rooms` remains as a deprecated upper-only compatibility view
  with the same object references; storeys/nav/vertical code reads the
  canonical collection. No geometry or z-spans changed.

### 4. Story-local renderer/prefab context (stage B1, landed)

- `scripts/story_context_4TAK.lua` adds `TAK4_STORY_CONTEXT` and
  `TAK4_ROOMS.render_context(LEVEL,R,opts)` with explicit seed-grid/cell
  lookup, signed `story_index`, separate `ground_datum`, story materials,
  area view, chunks/edges and exposure metadata; no global `SEEDS` reads.
  Base rooms use the behavior-compatible base adapter.
- `TAK4_STOREYS.build` populates each story room's `story_chunks` and
  `story_edges` from cells/walls/openings/doors and publishes structural
  slab/roof/wall-shell slots; it no longer emits bespoke room-shell walls,
  floors or ceilings. `Render_all_chunks` consumes story chunks through
  `Render_chunk`, sharing `TAK4_GEOMETRY.slab`/`build_walls` material and
  skinning with the story area view. Structural slots remain in the builder;
  stairs, spans, claims, door links, logs and room/gallery records are
  unchanged.
- Story exposure (`exposure`/`has_*_edges`, cell counts) is refreshed during
  construction and at the end of `TAK4_VERTICAL.index` with explicit context
  semantics; `TAK4_ROOMS.window_eligible` / `TAK4_STORY_CONTEXT.window_eligible`
  expose window eligibility for any story edge. Base rooms keep their
  existing behavior and empty story containers.
### 5. Story prefab/window/door-frame parity (stage B2, landed)

- Story shell wall runs now flow through the shared `TAK4_GEOMETRY.build_walls`
  prefab/material/bay/trim path with the story area view and story materials
  (lintels above openings stay plain); structural slabs/roofs continue via
  shared `TAK4_GEOMETRY.slab`/`TAK4_Kit_Slab`.
- `TAK4_ROOMS.exposure` now records per-cell border metadata
  (`exposure.cell_dirs`) and exposes `classify_exposure` for explicit
  context/grid lookups. `TAK4_STORY_CONTEXT.edge_window_eligible` uses this
  metadata so windows/overlooks are offered only on exposed story boundary
  cells (`open`/`sky`/`yard`); sealed edges, interior dividers, stair cuts and
  bridge mouths remain opaque.
- `TAK4_STORY_CONTEXT.plan_shell` + `render_openings` select existing window
  prefabs through shared `Fab_pick` (theme window group, edge width/fit,
  opening/stairs/door exclusions), cut matching full-height wall segments
  (keeping a top lintel on taller stories), and emit them through shared
  `Fabricate` with story material skins. 192-wide story door links get
  non-blocking arch frames; no door entities are added and door link
  spans/records are untouched. Story prefab picks run in an isolated
  deterministic RNG stream so base-room output/RNG is unaffected.
- Story prefab parity is intentionally architectural-only. Not yet covered:
  gameplay prefabs/budgets, room roles/objectives, floor/ceiling content
  prefabs, door-leaf/func_door entities, diagonal story-cell windows, and
  below-ground stories (stage C deferred). Base rooms keep their existing
  window/prefab path unchanged.

## Target model

Today the generator has two notions of a room:

- **Base rooms** are built by the horizontal grower, own `Area`, chunks, edges
  and junctions on the global 2D seed grid, and render through
  `Render_chunk`, wall/window prefabs and the normal room pipeline. They are
  also the surface story records (`story_index = 0`) in `LEVEL.story_rooms`.
- **Tower/gallery rooms** are created after layout as ordinary
  `ROOM_CLASS`-compatible story records in canonical `LEVEL.story_rooms`
  (mirrored in deprecated `LEVEL.storeys.rooms`), reuse the base seed grid
  through z-spans, are built by vertical geometry infrastructure and now share
  the story renderer/prefab path for slabs, walls, exposed-edge windows and
  door arch frames. They are not in `LEVEL.rooms` yet for gameplay budgets,
  gameplay prefab dressing or quest iteration.

Target model:

1. Each story gets its own room record with explicit story index, floor/ceil
   elevation, roof/slab ownership, cells and story-local edges.
2. The surface story is simply story `0`; underground stories are negative,
   upper stories positive. Ground datum is a map/surface property, not a room
   condition.
3. Room construction, prefab selection, windows/doors, lighting, decoration,
   item/monster budgets, quest hooks and room iteration run through the same
   pipeline for every story.
4. Towers are stacks of ordinary stories plus vertical infrastructure (stair
   openings, slabs, shafts, rails, vertical links). Stairs can ascend or
   descend with the same mechanism, including from `-1` to `0`.
5. Exposure is computed per story edge: open to sky, adjacent outdoor yard/open
   volume, adjacent atrium/shaft, or sealed underground. Windows are available
   on any story edge with suitable open-space adjacency; sealed underground
   walls stay opaque.
6. Stairs, elevators, bridges and galleries are normal room-to-room links, not
   gameplay exceptions.

## Staged migration

### A. Story-room data model (landed foundation)

- Unified canonical room collection/identity in `LEVEL.story_rooms` across
  base rooms and upper story rooms, preserving stable `STOREY_ROOM_N` names
  and tower IDs (deprecated upper-only `LEVEL.storeys.rooms` alias retained).
- Every story has explicit signed `story_index`, separate ground datum,
  `floor_h`/`ceil_h`, roof/slab ownership, cells and story-local
  chunks/edges containers.
- Remaining common room-facing parity fields (`theme`/env role, exposure,
  budgets, entity counts) are still deferred to stage D; base room ownership
  and the ground-level graph remain unchanged when growing upper wings.

### B. Story-local renderer and prefab context (B1/B2 landed)

- Parameterize room render/prefab appearance by story context instead of
  reading global 2D `SEEDS` directly.
- Route tower, gallery and future basement floors through the same
  prefab/material/skinning pipeline.
- Keep only vertical infrastructure (slots, openings, stair cuts, slabs,
  shafts) in the tower builder.
- Use per-story exposure metadata for window/overlook selection.
- Remaining B2 gaps: architectural-only prefabs (no gameplay/room prefabs or
  floor/ceiling content prefabs), no floor/ceiling trim sinks, no diagonal
  story windows; below-ground generation remains stage C.

### C. Below-ground stories

- Excavate basement story volumes beneath the host without altering the
  surface room graph.
- Provide downward stair/lift access with slab openings and sealing.
- Enforce map bottom/foundation limits and suppress windows unless an edge is
  exposed to a yard/shaft/atrium.

### D. Gameplay and quest parity

#### D1 landed: story-room gameplay/quest graph, budgets and normal links

- Unified playable-room iteration (`TAK4_ROOMS.each_playable`/`playable_rooms`)
  returns base + upper story rooms once, never double-counting the host;
  base-only (`each_base`) and story-only (`each_story`/`upper_story_rooms`)
  views remain, and pre-storey behavior is unchanged.
- Every upper story/gallery room receives ordinary room-facing metadata
  without touching host base areas: role flags
  (`story_role`/`room_role`, `is_entry`/`is_wing`/`is_annex`/`is_gallery`),
  inherited `theme`/`zone`/`quest`/`main_tex`/materials/`light_level`, own
  `cell_count`/`svolume`, `is_secret`/`secret` support (`set_secret`),
  copied `tak4_flow` + `tak4_role`, arc role/phase/pressure and a normal
  `tak4_budget` derived from its own cells and role (`items`, `monsters`,
  `secrets`, `dressing`; formulas in the data contracts). Base budgets and
  placement stats are unchanged in D1.
- Stair/door/bridge/crossing links keep their existing fields and gain normal
  connection semantics (`R1`/`R2`, `other_room`, `link_kind` via `kind`,
  `is_secret`/`is_locked`/`enabled`). They are attached to story-room `conns`
  only; base `LEVEL.rooms`/`conns`/ownership and the pre-build graph are never
  rewritten. Base↔story connectivity is exposed non-destructively through
  `TAK4_ROOMS.room_links`, `story_links`, `all_links` and `queue_links`
  (locked/secret/disabled links excluded unless opted in).
- Quest reachability/layout metrics and arc/interest/balance reports use the
  unified rooms/links when storeys exist (pre-build stays base-only); story
  rooms get arc roles/pressure and distinct report counts. Bridges, gallery
  doors and stairs are ordinary link kinds in diagnostics/reports, not special
  graph paths.
- Remaining D2 work: execute the prepared budgets on story rooms with
  story-local prefab/placement spots (actual items, monsters, encounters,
  secrets, prefab dressing, door-leaf entities; remove/replace the legacy
  per-mezzanine storey reward shortcut when parity is complete). Grid
  alignment/geometry, nav progression and withheld-key behavior stay
  unchanged. Below-ground stories (stage C) remain deferred.

## Current next step: stage D2 story-local placement/dressing/encounters

Stages A, B1, B2 and D1 are landed. D1 established unified playable room/
link iteration, ordinary story metadata/roles/secrets, normal arc/pressure
budgets (`tak4_budget`) and normal link semantics without changing base room
graphs or generated geometry. Stage D2 will execute those budgets using
story-local placement spots (items, monsters/encounters, secrets, prefab
dressing/door leaves), removing the legacy per-mezzanine storey reward
shortcut once parity is complete. Stage C (below-ground stories) remains
deferred, as do diagonal story-cell window candidates and any prefab/floor/
ceiling content prefabs that need story-local spot generation.

## Removing the S.area compatibility path

No serialized map or navigation format depends on `S.area`; it is an in-memory
compatibility field. After story/gallery gameplay parity and the remaining
placement migration are complete:

1. Move the backing field behind `SEED_CLASS.base_area()` /
   `set_base_area()` so internal seed code owns it.
2. Migrate every remaining raw seed-area read/write, including test fixtures
   and helper scripts. Remaining uses are concentrated in storeys/mezzanine,
   nav, monster/cave and diagonal-half helpers, plus the accessor itself.
3. Keep per-elevation lookup exclusively on `area_at(z)` / `space_at(z)` and
   story-room records.
4. Remove the `S.area` alias.
5. Re-run the full generation/compile pipeline, storey checker, movement
   replay, balance checks and standalone Lua tests.

## Validation per wave

Every ownership/placement wave should be checked with generated maps (Base and
at least one themed seed), q2tool BSP compile, `check_storeys.js`, Pmove route
replay, and the standalone Lua tests. See
[vertical testing](4TAK-vertical-testing.md) for the exact commands and fixture
catalog.
