# 4TAK developer and agent guide

Working map for this repository. Read this first, then the relevant focused
doc before editing.

## Read first

- [4TAK overview](4TAK.md) - output features, UI, building/running, prefabs,
  validation and known gaps.
- [Vertical design](docs/4TAK-vertical-design.md) - ownership model, occupancy
  contract and implemented storey/gallery/bridge/crossing rules.
- [Vertical migration](docs/4TAK-vertical-migration.md) - current vertical
  migration status, target model and next work.
- [Vertical testing](docs/4TAK-vertical-testing.md) - commands, fixture catalog,
  log markers and checkers.
- [Vertical results](docs/4TAK-vertical-results.md) - historical verification
  snapshots.
- [Organization status](docs/4TAK-organization-status.md) - organization
  work-item status, line-ending policy and deferred refactor triggers.
- [Data contracts](docs/4TAK-data-contracts.md) - current SEED/AREA/ROOM/
  STOREY_ROOM/MEZZANINE/TAK4_VERTICAL/TAK4_FACILITY/TAK4_ROOMS schemas,
  ownership/lifecycle phases, base-vs-story rules and naming/import hygiene.
  LuaCATS/EmmyLua annotations live in `scripts/types_4TAK.lua` (comment-only,
  not imported by `scripts/obsidian.lua`).
- [Gameplay balance](docs/4TAK-gameplay-balance.md),
  [city fixes](docs/4TAK-city-fixes.md) and other `docs/4TAK-*.md` topic notes.
- [4TAKbrush tools](tools/4TAKbrush/README.md) - map parser and Node checkers.
- `HANDOFF.md` is a local-only scratch handoff file (`.git/info/exclude`); do
  not rely on it as the canonical project map.

## Repository map

| Path | Contents |
| --- | --- |
| `scripts/obsidian.lua` | Import manifest and generator startup. Scripts are loaded with `gui.import` in order into one shared global environment; there is no `require`. |
| `scripts/seed.lua`, `area.lua`, `room.lua`, `connect.lua` | Seed grid, areas/chunks/edges, base room class, connections, floor/ceiling heights and room layout. |
| `scripts/grower.lua`, `shapes.lua`, `cave.lua`, `layout.lua`, `render.lua` | Horizontal growth, cave/terrain generation, decoration/placement, geometry rendering and streets. |
| `scripts/vertical_4TAK.lua` | `TAK4_VERTICAL` z-space index, `base_area()`/`area_at(z)`/`space_at(z)`/`storey_at(z)` ownership queries, and the `TAK4_ROOMS` unified `LEVEL.story_rooms` collection, playable/base/storey iteration, normal story-link views/semantics, story metadata/budgets and exposure facade. |
| `scripts/types_4TAK.lua` | Documentation-only LuaCATS/EmmyLua record annotations mirroring `docs/4TAK-data-contracts.md`; comments only, not imported at runtime. |
| `scripts/mezzanine.lua`, `storeys_4TAK.lua` | Legacy mezzanine pass, storey towers, galleries, stairs, bridges and crossings. |
| `scripts/nav_4TAK.lua`, `machinery_4TAK.lua`, `facility_4TAK.lua` | Navigation/flood/progression, freight and machinery, facility themes/props/routes. |
| `scripts/quest.lua`, `monster.lua`, `item.lua`, `arc_4TAK.lua`, `ambience_4TAK.lua` | Quests/reachability/layout metrics, encounter and pickup placement, encounter arc/interest, ambience. |
| `scripts/level.lua` | Level lifecycle, `Level_build_it` stage order, retries, balance report. |
| `scripts/geometry_4TAK.lua`, `prefab_4TAK.lua`, `prefab.lua` | Brush/geometry helpers and prefab definitions/selection. |
| `scripts/story_context_4TAK.lua` | Stage B1/B2 story-local renderer/prefab context (`TAK4_STORY_CONTEXT`, `TAK4_ROOMS.render_context`), story chunk/edge population (including diagonal half split-side descriptors), shared shell wall/trim rendering, exposed-edge window prefabs including diagonal-half edge and 45-degree diagonal windows/jambs/lintels via shared prefab/material/slab paths, and 192-wide story door prefabs (`kind="door"` frames + `func_door` leaf entities via `Fabricate`, fallback arch frames); shared story clearance/footprint helpers and floor/ceiling surface content (trim/sink inlays, floor content prefab, flush ceiling lighting via `TAK4_LIGHT`). |
| `scripts/story_gameplay_4TAK.lua` | Stage D2 story gameplay execution (`TAK4_STORY_GAMEPLAY`): story-local placement spots/guards, mixed-size larger prefab prop kits through shared `Fab_pick`/`Fabricate`/story skins with footprint/center/guard validation, budget bookkeeping and isolated encounter pass. |
| `games/4TAK/` | Game data: themes/materials, monsters/weapons/pickups, params, levels, prefabs/fabs, showcase. |
| `source/` | C++ generator/export code (including `4TAK_map.cc`, checker headers). |
| `tools/4TAKbrush/` | Node map checkers, Lua unit tests, map inspection helpers; durable fixtures live in `tools/4TAKbrush/fixtures/`. |
| `tools/4TAK-check.ps1` | Official isolated single-run/smoke runner; writes artifacts and `report.json`. |
| `tools/traversal/` | Dedicated-server Pmove route replay. |
| `tools/seed_sweep.ps1` | Multi-seed sweep/compile harness over a scratch runner template. |
| `tools/gen*.ps1`, `tools/genfabs.cjs`, etc. | Asset/prefab/gallery generators. Do not hand-edit generated outputs when a generator exists. |

## Generation pipeline

`Level_make_level` initializes a level and retries `Level_build_it` as needed.
For 4TAK, stages are wrapped in `tak4_stage(name, fn)` deterministic RNG
streams. Main order in `scripts/level.lua` and `scripts/room.lua`:

1. **level-init** - `Level_init`.
2. **topology** - `Area_create_rooms` (horizontal room graph, base areas).
3. **quests** - `Quest_make_quests`; then `Quest_validate_reachability` and
   `Quest_layout_metrics` gate hard failures (`runt` retry) and soft warnings.
4. **rooms-and-architecture** - `Room_build_all`:
   1. facades, important placement, indoor lighting, autodetail volume;
   2. traps and `Layout_decorate_rooms` pass 1;
   3. `TAK4_FACILITY.plan`, door textures/skies/doors/hallways;
   4. `Room_floor_ceil_heights` (calls `Mezzanine_plan_height` for 4TAK before
      ceilings/skies finalize) and `Room_set_sky_heights`;
   5. `TAK4_FACILITY.connect`, `TAK4_FACILITY.plan_routes`;
   6. `Mezzanine_build_all` (plans upper growth and bridges, constructs towers,
      builds bridges, then legacy mezzanines), `TAK4_STOREYS.cross`,
      `TAK4_VERTICAL.index` (which normalizes story links, prepares story
      metadata/`tak4_budget` and syncs arc roles when present);
   7. decoration pass 2, scenic vistas, room borders, plain walls, cage rails,
      corners and `level_layout_finished` hook;
   8. render properties/chunks/sky regions/areas (including story chunks
     through `Render_chunk` + story context: shell slab/walls/windows/story
     door prefabs with `func_door` leaves (arch fallback) plus floor/ceiling
     trim, floor content prefab and flush ceiling fixtures/lights through
     `TAK4_LIGHT` in isolated `tak4-story-surface:*` streams);
   9. `TAK4_FACILITY.install`, `Seed_validate_z_spans`, triggers and
      `Render_determine_spots` (populates base placement spots, then
      `TAK4_STORY_GAMEPLAY` mixed larger prop-kit dressing + story-local
      spots, with surface/dressing footprints reserved).
5. **encounters** - `Monster_make_battles` (base room battles, then story
   rooms via `TAK4_STORY_GAMEPLAY.run_encounters` in an isolated stream).
6. **pickups** - `Item_add_pickups` (base rooms, then story rooms in isolated
   per-class streams with `tak4_budget` caps).
7. **upper-floor-gameplay** - `Mezzanine_place_gameplay_all` (legacy
   non-storey mezzanine rewards/encounters; storey plates are skipped because
   story rooms execute through the normal pipeline).
8. `Level_balance_report`, `Level_interest_report`, `TAK4_patch_floors`,
   **navigation** - `NavTAK4_build`, then progression error check/reroll.

All geometry and entities must be emitted before navigation; ownership queries
before `TAK4_VERTICAL.index` use span lookup/fallback in `vertical_4TAK.lua`.

## Data model and contracts

- **SEED** - one 128x128 XY planning cell, optionally `.top` for diagonal
  halves. `S:base_area()` / `S:set_base_area(A)` own the ground/base area;
  `S.area` is a legacy compatibility alias being removed. `S.z_spans` is the
  sorted non-overlapping `[z1,z2)` occupancy list (`add_z_span`, `z_span_free`,
  `z_span_at`, `z_span_validate`).
- **Elevation queries** - `S:area_at(z)` returns area ownership with base
  fallback in gaps; it is not a clearance proof. `S:space_at(z)` /
  `TAK4_VERTICAL.space_at(LEVEL,S,z)` returns an indexed interval; use
  `space.room` for room identity because upper rooms share the host area.
  `S:storey_at(z)` returns a story cell.
- **AREA** - room-local floor/ceiling region with seeds, chunks, edges,
  neighbors, `floor_h`/`ceil_h`, materials and room pointer. `E.area`,
  `chunk.area` and `edge.area` are real area objects.
- **ROOM** - base room record in `LEVEL.rooms`, created by `ROOM_CLASS.new`
  using shared `ROOM_CLASS.new_record()` shape with
  areas/seeds/conns/goals/stairs/spots/items/monsters/etc. Base rooms are also
  the same objects in canonical `LEVEL.story_rooms` with `story_index = 0`,
  derived `floor_h`/`ceil_h`, `ground_datum`, self `slab_owner`/`roof_owner`
  and empty `story_chunks`/`story_edges`. `ROOM_CLASS` methods (`get_env`,
  `total_conns`, ...) operate on base rooms.
- **LEVEL.story_rooms** - canonical unified story collection populated
  idempotently by `TAK4_ROOMS.sync_story_collection(LEVEL)` (base rooms first
  as same refs, then upper story rooms). Upper records are ordinary
  `ROOM_CLASS`-compatible story rooms created by
  `ROOM_CLASS.new_story_record` / `TAK4_STOREYS.new_story_room`, not in
  `LEVEL.rooms`. Each story has signed `story_index` (0 surface, positive
  upper; negatives allowed for future basement stories, not generated yet),
  separate `ground_datum` (tower/surface Z, never inferred from
  `story_index`), `floor_h`/`ceil_h`, explicit `slab_owner`/`roof_owner`,
  story-local `story_chunks`/`story_edges` containers populated during storey
  construction from cells/walls/openings/doors (base rooms stay empty; no
  global SEEDS reads), refreshed `exposure`, and upper `cells`.
- **STOREY_ROOM_N** - upper/gallery room record in canonical
  `LEVEL.story_rooms`, mirrored as the same refs in deprecated
  `LEVEL.storeys.rooms`; keeps stable `STOREY_ROOM_N` name/id
  (`id = #graph.rooms + 1`), `level` (1-based compat), `story_index`, `cells`
  (`sx,sy,sz,room,floor_h,ceil_h,slab_owner,roof_owner,area,seed`), `host`,
  `tower`; role flags `story_role`/`room_role` (`entry`/`wing`/`annex`/
  `gallery`), gallery annexes (`annex=true`), inherited theme/zone/quest/
  main_tex/materials (host never mutated), own extent/secret support, arc
  role/pressure, normal `tak4_budget` ceilings and `tak4_budget_used`
  execution counters. Stage D2 executes items/monsters/dressing/secret slots
  with story-local spots; `R.entities` counts placed story gameplay entities.
  They share the ROOM_CLASS record shape/metatable but are not in
  `LEVEL.rooms`; unified gameplay/report/quest loops use
  `TAK4_ROOMS.each_playable`/`playable_rooms` when storeys exist.
- **LEVEL.storeys** - `rooms` (deprecated upper-only compatibility view),
  `links` (stair, door, bridge, crossing) and `towers`. Link records keep
  existing fields and gain normal connection semantics (`R1`/`R2`,
  `other_room`, kinds, lock/eligibility flags); they attach to story-room
  `conns` only (base conns/ownership and pre-build graph never rewritten; base
  hosts see incidents via `TAK4_ROOMS.room_links`). `LEVEL.mezzanines` is the
  legacy single-room platform list. `LEVEL.tak4_crossings` holds raised room
  crossings.
- **TAK4_STORY_CONTEXT** (in `story_context_4TAK.lua`, also
  `TAK4_ROOMS.render_context`) - explicit story/base renderer-prefab context:
  grid lookup, cells, signed story index/ground datum, materials, area view,
  chunks/edges and per-cell exposure (`exposure.cell_dirs`);
  `TAK4_STOREYS.build` publishes structural slots, stair cuts and plate cells,
  and `Render_chunk` consumes story chunks through shared
  `TAK4_GEOMETRY.slab`/`build_walls` plus exposed-edge window prefabs and
  192-wide story door prefabs (`kind="door"` frames + linked `func_door`
  brush-model leaves; arch frame fallback) via shared `Fab_pick`/`Fabricate`
  (stage B2 + story doors). Base rooms keep their existing window/prefab path
  and RNG stream. Stage D1 landed the story-room gameplay/quest graph
  foundation (unified playable iteration, ordinary story metadata/roles/
  secrets, `tak4_budget` ceilings, normal link semantics and report
  integration). Stage D2 landed story-local spots and actual items/monsters/
  encounters/prefab dressing/explicit secret slots through shared normal
  helpers (`TAK4_STORY_GAMEPLAY` in `scripts/story_gameplay_4TAK.lua`) and
  skips legacy storey plates. Surface
  content logs `4TAK story surface:`/`4TAK story kits:` alongside
  `4TAK story spots:`/`4TAK story gameplay:`; story door emission adds
  `4TAK story doors: doors=<n> secret=<n> arch_frames=<n>`. The
  B/D surface follow-up landed story floor/ceiling trim/sink inlays, floor
  content prefabs, flush ceiling fixtures/lights via the shared bounded
  `TAK4_LIGHT` helper (also used by base layout/render with unchanged RNG
  order), and mixed larger prop kits with actual-bbox height/footprint/
  guard/center validation and spot footprint reservations. Story door links
  now emit real centered 192-passage door prefabs (frame + `func_door` leaf)
  explicitly flagged with `is_secret`/`secret` use the secret prefab (no
  automatic secret assignment yet) and nav treats planned story doorways as
  open static passages. Diagonal story-cell window support landed: diagonal
  seed halves (`1/3/7/9` and `.top`) classify their two cardinal outer
  borders plus the diagonal split side from the sibling half with explicit
  context/grid lookup (sealed missing/occupied/internal splits), populate
  diagonal edge/wall descriptors, and plan/render diagonal `where="diagonal"`
  window prefabs with 45-degree transforms and rotated jamb/lintel wall
  pieces; exposed cardinal outer borders keep the normal edge-window path.
  Production storey tower site eligibility remains rectangular (`mez_seed_usable`
  rejects diagonal cells) - no diagonal tower sites were enabled. Below-ground
  stories (stage C) and automatic hidden-secret access remain deferred.
- **TAK4_FACILITY** - room profiles/fixtures/movers/routes; recorded fixtures
  and movers include `z1..z2` bounds plus XY extents. Story-rendered fixtures
  are marked `story=true` and ignored by base fan placement; `TAK4_LIGHT`
  in `prefab_4TAK.lua` is the bounded shared base/story ceiling-light helper.
- **TAK4_ROOMS** (in `vertical_4TAK.lua`) - canonical story collection sync
  (`sync_story_collection`, `story_collection`), upper-story view
  (`upper_story_rooms`), unified playable/base/story room iteration
  (`each_playable`/`playable_rooms`), normal story-link views and semantics
  (`story_links`/`all_links`/`room_links`/`register_link`/`queue_links`),
  ownership/story-field helpers, story metadata/budget preparation
  (`prepare_story_room`/`prepare_level`), exposure refresh and
  window-eligibility facade.

Ownership rules:

- Never convert base-only callers to `area_at()` arbitrarily; base shell,
  sealing, roads, ground fixtures/routes and horizontal growth use
  `:base_area()`.
- Upper geometry uses explicit elevations/spans; do not infer elevation from
  room number, `story_index` or "first story" special cases. Ground datum is
  stored separately from signed `story_index` (surface story is 0).
- Growing upper wings must not modify the host room or ground-level graph.
- Bridges are planned as a separate pass after upper growth; upper growth must
  not require a bridge.
- Respect locked/unlocked components, z-spans, chunks, diagonals, movers and
  host ownership when placing/expanding.

## Where to change what

| Task | Start here |
| --- | --- |
| Stage order, retries, balance report | `scripts/level.lua` (`Level_build_it`, `Room_build_all` callers) |
| Base room building/heights/skies/conns | `scripts/room.lua` (`ROOM_CLASS`, `Room_build_all`) |
| Seed ownership/spans | `scripts/seed.lua`, `scripts/vertical_4TAK.lua` |
| Storey towers/galleries/bridges/crossings | `scripts/storeys_4TAK.lua`, `scripts/mezzanine.lua` |
| Vertical navigation/key relocation | `scripts/nav_4TAK.lua` (`NavTAK4_build`, `V.place_key`) |
| Facility profiles, fixtures, routes, machinery | `scripts/facility_4TAK.lua`, `scripts/machinery_4TAK.lua` |
| Walls/floors/ceilings/streets/lighting render | `scripts/render.lua`, `scripts/geometry_4TAK.lua` |
| Themes/materials/prefabs | `games/4TAK/themes.lua`, `materials.lua`, `games/4TAK/fabs/`, `scripts/prefab*.lua` |
| Monsters/items/encounter arc | `scripts/monster.lua`, `scripts/item.lua`, `scripts/arc_4TAK.lua`, `games/4TAK/{monsters,pickups,weapons}.lua`; story execution/spots/dressing in `scripts/story_gameplay_4TAK.lua` |
| Quests/reachability/layout metrics | `scripts/quest.lua` |
| Validation/checkers | `tools/4TAKbrush/*.js`, `source/4TAK_checks.h`, `scripts/nav_4TAK.lua` |
| Exporter/map geometry | `source/4TAK_map.cc`, `source/4TAK_checks.h` |

## Common commands

From the repository root unless noted. See
[vertical testing](docs/4TAK-vertical-testing.md) for fixture setup and
checker flags.

```powershell
# Smoke: Lua unit tests + quick Deanship generation + report.json
.\tools\4TAK-check.ps1 -Smoke

# Single isolated run: generation-only or real q2tool compile + checks
.\tools\4TAK-check.ps1 -Seed Deanship -Quick -OutDir out\quick
.\tools\4TAK-check.ps1 -Seed Deanship -Compile -Checks -OutDir out\deanship
.\tools\4TAK-check.ps1 -Seed Deanship -Fixture bridge_fixture -Compile -Tag bridge

# Standalone Lua unit tests (Lua 5.4)
lua tools/4TAKbrush/test_vertical.lua
lua tools/4TAKbrush/test_bridges.lua
lua tools/4TAKbrush/test_city.lua
lua tools/4TAKbrush/test_story_context.lua
lua tools/4TAKbrush/test_story_gameplay.lua

# Multi-seed sweep / compile in the template scratch runner
.\tools\seed_sweep.ps1 -Seeds Deanship -Compile

# Export checks against an artifact directory (map/log from the same run)
$o = "out\deanship"
$map = "$o\maps\4TAK_01"
node tools/4TAKbrush/check_storeys.js "$map.map" "$o\LOGS.txt" --key "--route=$o\route.txt"
node tools/4TAKbrush/check_balance.js "$map.map" --check
node tools/4TAKbrush/check_portals.js "$map.map" "$o\LOGS.txt"

# Dedicated-server movement replay of routes emitted by check_storeys.js
.\tools\traversal\test.ps1 -Bsp "$map.bsp" -Route "$o\route.txt"

# Regenerate storey prefab kit assets
node tools/genfabs.cjs --storeys-only
node tools/gen_4TAK_showcase.cjs
```

Check `leakcheck.status.txt` (`phase`, `check_errors`), the final attempt in
`LOGS.txt` after the last `RETRYING MAP`, q2tool logs and `NAV WARNING:` /
`4TAK CHECK:` lines when diagnosing failures.

## Conventions and gotchas

- **Shared global Lua environment**: add new scripts to `scripts/obsidian.lua`
  imports (one `gui.import` per line, dependency order). Most module APIs are
  global tables/functions (`TAK4_STOREYS`, `TAK4_VERTICAL`, `TAK4_ROOMS`,
  `TAK4_FACILITY`, `ROOM_CLASS`, ...); keep helpers `local` and prefer
  module-prefixed names over generic globals. Record/naming rules live in
  [data contracts](docs/4TAK-data-contracts.md); mass renames and file splits
  are deferred until the migration lands.
- **Line endings**: repo files have mixed CRLF/LF, notably `render.lua`.
  Preserve existing bytes/EOLs when editing; check with
  `git -c core.whitespace=cr-at-eol diff --check`.
- **Test fixtures stay out of production scripts**: put durable fixtures in
  `tools/4TAKbrush/fixtures/` and inject them with
  `tools/4TAK-check.ps1 -Fixture <name>` into the isolated runner; never patch
  working-tree scripts or game data.
- **Logs are contracts**: `check_storeys.js` and other checkers parse stable
  prefixes (`4TAK storeys:`, `4TAK annex:`, `4TAK bridge:`, `4TAK crossing:`,
  `4TAK upstairs key:`). Keep formatting compatible or update checkers/tests.
- **Do not patch exported maps**: fix generator source/data/prefab assets and
  re-export. Never hide progression failures; they are packaging-blocking.
- **Generated/content assets**: prefabs/fabs, showcase catalog, geometry kit
  and some Lua definitions have generator scripts in `tools/`. Edit the
  source/generator, not generated outputs, unless the file is explicitly
  authored source.
- **4TAK-specific branches**: prefer `*_4TAK.lua` modules or hooks over
  scattering new `GAME.format == "4TAK"` branches through generic legacy
  code; migrate existing branches carefully when touching them.
- **No npm install**: `tools/4TAKbrush` scripts use Node built-ins only.
- **Determinism**: `seed_sweep.ps1 -Determinism` canonicalizes map line order
  because Lua hash iteration can vary brush emission order while content must
  not.
