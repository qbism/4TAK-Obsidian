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
  `Fabricate` with story material skins. 192-wide story door links now select
  shared `kind="door"` prefabs (frame + linked `func_door` leaf brush entity)
  emitted through the same `Fab_pick`/`Fabricate` pipeline at the story floor
  elevation, centered on the link, with story material skins and ceiling
  lintel; non-blocking arch frames remain only as fallback. Door link spans/
  records stay untouched (`width=192`, `center`/`dir`/`line`), explicit
  `is_secret`/`secret` flags select the secret prefab without auto-marking
  rooms/links, and navigation ignores the closed movable leaf in its static
  story-door passage check. Story prefab picks run in an isolated
  deterministic RNG stream so base-room output/RNG is unaffected.
- B2 story prefab parity was architectural-only at B2; stage D2 later added
  gameplay prop dressing and normal budgets, the B/D surface follow-up landed
  story floor/ceiling trim/sink inlays, floor content prefabs, shared
  `TAK4_LIGHT` flush ceiling fixtures/lighting and mixed larger prop kits
  (see D2 follow-up below), and story door prefabs/`func_door` leaves landed
  after that. Diagonal story-cell windows landed as the remaining B2 gap:
  diagonal seed halves (`1/3/7/9` and `.top`) expose only their two cardinal
  outer borders plus a split-side classification from the sibling half
  (explicit context/grid lookup; sealed internal/occupied/missing splits),
  story edges carry diagonal geometry, `plan_shell` selects shared
  `where="diagonal"` window prefabs and cuts rotated diagonal jambs/lintels,
  and cardinal outer borders of diagonal halves keep the normal edge-window
  path. Production storey tower site eligibility remains rectangular
  (`mez_seed_usable` rejects diagonal cells); no diagonal tower sites were
  enabled. Still not covered: automatic story secret assignment/hidden
  access and below-ground stories (stage C deferred). Base rooms keep their
  existing window/prefab path and RNG unchanged.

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
- B2 originally left architectural-only prefabs/no floor-ceiling content or
  diagonal story windows; the later surface follow-up adds floor/ceiling trim
  and content/lighting through the shared context/pipeline, and diagonal
  story-cell window support is now landed in the story context/renderer
  (production tower sites remain rectangular). Below-ground generation
  remains open (stage C).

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
- Remaining D2 work at D1: execute the prepared budgets on story rooms with
  story-local spots and remove/replace the legacy per-mezzanine storey reward
  shortcut. Grid alignment/geometry, nav progression and withheld-key
  behavior stayed unchanged. Below-ground stories (stage C) remain deferred.

#### D2 landed: story-local spots, normal budgets, dressing and encounters

- `scripts/story_gameplay_4TAK.lua` (`TAK4_STORY_GAMEPLAY`, imported after
  `story_context_4TAK`) runs from `Render_determine_spots` after base rooms
  in an isolated deterministic stream: original D2 placed small non-blocking
  story prop dressing (`Fab_pick`/`Fabricate` point decor `size<=32`, one per
  cell, guard/trace checked); this was later replaced by the mixed larger
  prop-kit placement in the B/D surface follow-up below. It generates
  story-local placement spots from each room's cells/floor/ceiling geometry.
  The engine uses the shared `gui.spots_*` grid over story cell polygons at
  the story `floor_h`, reserving door/arch thresholds, stair cuts/landings
  (including `departure` return-flight mouths), bridge mouths, solids,
  dressing footprints, motion and non-room reserved spans; a geometric
  fallback (and minimum-spot synthesis) handles standalone tests/missing
  engine grids. Spots carry `_story_spot`/`story_room` metadata and populate
  `item_spots`, `mon_spots`, `big_spots` (through normal
  `Monster_collect_big_spots`), `entry_spots`/`entry_coord` and
  `important_spots`. No base 2D spots or global `SEEDS` are used by the
  story placement context.
- Normal pickup planning includes story rooms in `Item_distribute_stats`,
  spot splitting and per-class `Item_pickups_for_class` (isolated
  `tak4-story-pickups:*` pass after base rooms). Each story room gets a
  normal important reward plus health/ammo/normal pickups up to
  `tak4_budget.items`, capped once; explicit `is_secret` rooms add
  `tak4_budget.secrets` extra secret-slot pickups and use the normal secret
  bonus path. Placement uses normal `Trans.entity`/`LEVEL.item_stats`.
- Normal encounters include story rooms in `Monster_make_battles` through
  `TAK4_STORY_GAMEPLAY.run_encounters` (isolated `tak4-story-encounters:*`
  pass after base rooms) with normal `Player_give_room_stuff`/
  `Monster_collect_big_spots`/`Monster_visibility`/`Monster_fill_room`/
  `Item_simulate_battle`. `Monster_fill_room` uses `tak4_budget.monsters` as
  the story room target, reusing zone/theme/arc/pressure/weapon/size gates
  and spot placement, and fills any remaining budget slots from the allowed
  palette. `R.entities`/`tak4_budget_used`/`LEVEL.mon_stats`/
  `LEVEL.item_stats`/`LEVEL.mon_count` update once per emitted entity;
  story entry/central-distance/angle/furthest-distance paths use story cells
  and entry coords rather than global `SEEDS`.
- The legacy `Mezzanine_place_gameplay_all` shortcut skips storey plates
  (`kind=="storey"`/`entry`) so story rooms are not double-placed; legacy
  non-storey mezzanines keep existing one-reward/small-encounter behavior.
  Storey plate `occupants` are populated from story placement for key
  relocation.
- Logs/reports add `4TAK story spots:`, `4TAK story gameplay:` and
  `Balance: story ... placed_*` / `LEVEL.tak4_supply.story_placed_*`.
  Base rooms run first with their original RNG stream; story passes are
  isolated so base placement/output stays stable.
- Story B/D surface follow-up landed: story floor/ceiling chunks now run
  through `TAK4_STORY_CONTEXT.plan_surface`/`render_surface` in isolated
  `tak4-story-surface:*` streams, adding guard/window/door/stair-cut-free
  perimeter trim/sink inlays in the story trim material, one budgeted floor
  content prefab per room (reserved in `_tak4_surface_rects`, dressing slot),
  and flush ceiling fixtures/light points via the bounded shared
  `TAK4_LIGHT` helper (`Fab_pick` light selection with theme `light_group`/
  `ceil_light_prob`/role budget, 4TAK light -> `TAK4_Ceiling_Twin`, fixture
  top fit/128 headroom, dynamic-light path, `Fabricate` skinning; base
  layout/render call the same helper with unchanged RNG order). Story fixture
  records are marked `story=true` and skipped by base fan placement.
  Story prop dressing now places mixed larger/smaller prefab kits (size
  classes 128/64/32 with actual fab bbox/height validation from
  `Fab_load_map` or test fallback) using shared `Fab_pick`/`Fabricate`/story
  skinning, with 28 wall inset, door/arch/stair/return-stair/bridge/solid/
  motion/span guards, cell-center keep-outs, surface/dressing footprint
  avoidance, 26% area cap and safe skip when no footprint fits; footprints
  reserve spots in `TAK4_STORY_GAMEPLAY.guard_rects`. Logs add
  `4TAK story surface: rooms=... trim_boxes=... content=... lights=...` and
  `4TAK story kits: props=... sizes=128:...,64:...,32:...,other:...`.
- Story door leaves/`func_door` entities landed after the surface follow-up:
  192-wide story door links (entry/wing divider and annex doors) emit shared
  `kind="door"` prefabs through `Fab_pick`/`Fabricate` in the isolated story
  render stream, producing real linked `func_door` brush-model leaves inside
  the existing arch/frame footprint with story floor elevation, orientation,
  material skins and ceiling lintel. Explicit `is_secret`/`secret` door/link
  flags select the secret prefab (no automatic roll yet), door bucket entries
  preserve flags, emission is idempotent and counts/logs
  `4TAK story doors: doors=... secret=... arch_frames=...`. Navigation treats
  planned story doorways as open 192-wide static passages, preserving
  reachability/room counts and check_storeys probes.
- Remaining gaps: automatic hidden-secret access (secret rooms require
  explicit `set_secret`; non-secret gallery/annex leave
  `tak4_budget.secrets` unspent) and below-ground stories (stage C deferred).
  Diagonal story-cell windows landed; production storey tower site
  eligibility remains rectangular (diagonal cells are rejected by
  `mez_seed_usable` and supported only by the story context/renderer/tests).

## Current next step: stage C / remaining vertical gaps

Stages A, B1, B2, D1, D2, the B/D surface/content/lighting/larger-kit
follow-up, story door prefabs/`func_door` leaves and diagonal story-cell
window support are landed. Story rooms execute normal budgets, items,
monsters/encounters, explicit secrets, mixed-size prefab dressing,
floor/ceiling trim, floor content prefabs, flush ceiling lighting and real
story doors on story-local spots/links; normal links, reports and nav cover
stair/gallery/bridge/door connections without legacy storey double-placement.
Remaining vertical work is stage C below-ground stories (explicitly deferred)
and optional automatic hidden-secret access.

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
