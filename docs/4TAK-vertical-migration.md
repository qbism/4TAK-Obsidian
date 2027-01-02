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

## Target model

Today the generator has two notions of a room:

- **Base rooms** are built by the horizontal grower, own `Area`, chunks, edges
  and junctions on the global 2D seed grid, and render through
  `Render_chunk`, wall/window prefabs and the normal room pipeline.
- **Tower/gallery rooms** are created after layout in `LEVEL.storeys.rooms`,
  reuse the base seed grid through z-spans, are built by dedicated geometry,
  and have only limited gameplay/navigation treatment. They are not normal
  room records for budgets, prefab dressing, windows or quest iteration.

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

### A. Story-room data model (next foundation)

- Unify room iteration and identity across `LEVEL.rooms` and
  `LEVEL.storeys.rooms`, preserving stable `STOREY_ROOM_N` names and tower IDs.
- Give every story explicit signed story index, elevations, roof/slab
  ownership, cells and connection links.
- Add common room-facing fields (`svolume`, theme/env, role, exposure,
  budgets, entity counts) so consumers do not special-case story rooms.
- Keep base room ownership and the ground-level graph unchanged when growing
  upper wings.

### B. Story-local renderer and prefab context

- Parameterize room render/prefab appearance by story context instead of
  reading global 2D `SEEDS` directly.
- Route tower, gallery and future basement floors through the same
  prefab/material/skinning pipeline.
- Keep only vertical infrastructure (slots, openings, stair cuts, slabs,
  shafts) in the tower builder.
- Use per-story exposure metadata for window/overlook selection.

### C. Below-ground stories

- Excavate basement story volumes beneath the host without altering the
  surface room graph.
- Provide downward stair/lift access with slab openings and sealing.
- Enforce map bottom/foundation limits and suppress windows unless an edge is
  exposed to a yard/shaft/atrium.

### D. Gameplay and quest parity

- Apply normal room budgets to every story for items, monsters, arc roles,
  secrets and prefab dressing.
- Count gallery/entry/wing rooms distinctly without double-counting the host
  base room.
- Make bridge, gallery and stair links use the same room/link vocabulary in
  quest iteration and reachability validation as base-room connections.

## Current next step: story/gallery gameplay parity (item 3)

The immediate goal is to make storey and gallery rooms first-class for gameplay
budgets and quest/room iteration:

- unified room iteration for gameplay budgets, interest/quality reports, quest
  metrics and key/goal reachability;
- one budget unit per story/gallery room based on its own extent and role,
  rather than the legacy per-mezzanine "one pickup, small encounter" shortcut;
- room ownership resolved through `space_at(z)` / `area_at(z)` or explicit
  room cells, never the seed's base area;
- distinct gallery/entry/wing rooms without double-counting the host;
- story/gallery links validated with the same room/connection vocabulary as
  base rooms;
- per-edge exposure metadata for open air/yard/sky so windows can be offered
  on any story without a "first story" check.

Until this exists, gameplay and quest loops see `LEVEL.rooms` but not the
story rooms, so removing `S.area` would not yet give true story parity.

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
