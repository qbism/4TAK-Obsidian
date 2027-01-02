# 4TAK vertical testing

Commands, fixtures and log conventions for vertical layout, navigation and
gameplay verification. Durable rules are in
[vertical design](4TAK-vertical-design.md); captured output is in
[vertical results](4TAK-vertical-results.md).

## Requirements

- **Node.js 22+** for `tools/4TAKbrush/*.js` (plain CommonJS, no npm install).
- **Lua 5.4** for standalone unit tests, run from the repository root.
- **q2tool / q2tools-220** for BSP compile and leak checks. For `-Compile`,
  `tools/4TAK-check.ps1` uses `TAK4TOOL` (if set and present), then
  `C:\Users\PC\quake2\q2tool.exe`; `TAK4TOOL_FLAGS`, `TAK4_BASEDIR` and
  `TAK4_GAMEDIR` can override the defaults.
- **VS 2022 x64, 4TAK-dll headers and a 4TAKded installation** for the Pmove
  replay in `tools/traversal/test.ps1` (see below for overrides).
- A **scratch runner template** (`obsidian-headless.exe`, scripts and games).
  Default: `%TEMP%\opencode\4TAKchecks-single`. For single runs and fixtures,
  `tools/4TAK-check.ps1` copies the template to a fresh isolated
  `%TEMP%\opencode\4TAK-run-*`, refreshes working-tree scripts/games/data
  (and language/misc/ports/presets/theme/addons/modules), and removes it
  afterwards unless `-KeepRunner`. It never modifies the working tree.
  `tools/seed_sweep.ps1` runs directly in the template runner.

## 1. Standalone Lua unit tests

Run from the repository root:

```powershell
lua tools/4TAKbrush/test_vertical.lua
lua tools/4TAKbrush/test_bridges.lua
lua tools/4TAKbrush/test_city.lua
lua tools/4TAKbrush/test_story_context.lua
lua tools/4TAKbrush/test_story_gameplay.lua
```

| Test | Covers |
| --- | --- |
| `test_vertical.lua` | Base vs `area_at(z)` ownership, `space_at`, `spaces_in`, diagonal seed `.top`, explicit span-area precedence, edge window elevation and legacy edge fallback; story-room data model: canonical `LEVEL.story_rooms` base+story refs/no duplicates, signed `story_index` including negative helper/datum, surface story 0, floor/ceil/ownership fields, story-local `story_chunks`/`story_edges`, deprecated `LEVEL.storeys.rooms` alias refs; diagonal-half exposure (two cardinal outer borders, split-side open/yard/sealed/occupied classification via explicit grid, `.top` split resolution). |
| `test_bridges.lua` | Tower bridge planning on both axes, equal-level and stair-bridge rises (16/128/192), gallery-edge expanded bounds, and rejection of locked/blocked/overlapping/obstructed/low spans. |
| `test_city.lua` | City structural wall texture (`e3u1/window4_1`) face-content override for solid brushes only. |
| `test_story_context.lua` | Stages B1/B2/D1 + surface-content + story-door integration: base-adapter vs story context lookup with global `SEEDS=nil` (including signed negative `story_index`/explicit datum), `story_chunks`/`story_edges` population from cells/walls/openings/doors/stair cuts, per-cell exposure metadata (`exposure.cell_dirs`) + window eligibility, `TAK4_STOREYS.build` structural slots/shell cells without direct shell emission and normal story links/metadata without base-host conn mutation, shared story render consumption, and B2 prefab parity: exposed story boundary windows only (never sealed/dividers/excluded openings or stair cuts), theme/material `Fab_pick`/`Fabricate` skins through the shared pipeline, wall cuts/lintels, non-blocking arch-frame fallback without mutating door links, no global `SEEDS/SEED_W/SEED_H` reads, and base rooms unaffected. Story door leaves: normal and explicit-`is_secret` links pick shared `kind="door"` prefabs (edge/seed_w=2/144-clear), `Fabricate` centered 256x32 transforms on floor Z with base edge-door orientation (`10-dir`) and ceiling lintel, skin/trim materials, link records/`width=192` preserved, edge buckets preserve secret flags without auto-marking rooms, idempotent repeat render, `door_stats`/`summarize_doors` (`4TAK story doors:`), base adapter untouched, and real `TAK4_Door_1` prefab parse verifies one linked `func_door` entity, wait/speed/angle, 192-wide leaf brush and 256-wide frame with 192 clear between jambs. Diagonal story cells: both diagonal directions/halves (`.top` included) expose only their two cardinal outer borders plus split-side classification (open/sky/yard vs sealed/missing/occupied/internal), populate diagonal edge descriptors and synthesize fallback boundary/wall geometry for present diagonal cells, select shared `where="diagonal"` window prefabs (`seed_w=seed_h=1`, theme group, 144+ height), emit 45-degree rotated window strip transforms facing the half interior with 16-unit inset width, cut rotated diagonal jambs and taller-story lintels through `render_diagonal_walls`, block candidates on diagonal openings/doors/stair cuts, keep diagonal wall runs out of cardinal `build_walls`, keep cardinal outer-border windows on the edge path, assert no global `SEEDS/SEED_W/SEED_H` reads and unchanged square-cell edge requests/diagonal-free plans. Surface content: shared `room_guards`, floor/ceiling perimeter trim/sink bands in story trim material clear of doors/stairs/guards and windows, one floor content prefab with actual footprint/center/guard validation and dressing-budget reservation (`_tak4_surface_rects`), shared `TAK4_LIGHT` ceiling fixture selection/emission (rejects low hanging lights, resolves 4TAK light to flush `TAK4_Ceiling_Twin`, 128 headroom/fixture top fit, tint/throw, ceiling skin, guard-clear placement), isolated `tak4-story-surface:*` deterministic stream, idempotent chunk render, and height/oversize/center-covering footprint rejection. |
| `test_story_gameplay.lua` | Stage D1: unified playable iteration (base+story, no duplicates/host double count, pre-storey base-only), story metadata/role flags/inherited env-theme-zone-main_tex/secret support, per-role budgets per entry/wing/annex-gallery, normal link semantics (`R1`/`R2`, `other_room`, kinds, stair/door/bridge/crossing, base↔story view) with locked/disabled/unlocked reachability, base room graph unchanged, pre-storey quest helper compatibility, post-build quest reachability/layout metrics with story links, and distinct story counts in interest/quality/balance reports. Stage D2: story-local spot guards/reservations (stair/door mouths, dressing, reserved spans), isolated deterministic spot/dressing/encounter streams, geometric fallback and engine `gui.spots_*` path with story cell polygons/floor Z, prefab dressing via shared `Fab_pick`/`Fabricate`/story material skin within budget and non-overlapping/guard-free/idempotent, entry/important spots, exact item/monster/dressing budget execution bookkeeping (`tak4_budget_used`/`entities`/`summarize`/`Level_balance_report` placed fields), explicit secret-slot targets without host mutation, normal encounter helper dispatch once per story room, and legacy `Mezzanine_place_gameplay_all` skipping storey plates while retaining non-storey mezzanine occupants behavior. Larger prop kits: mixed 128/64/32 size-class placement where footprint allows, actual bbox/height validation, wall-inset/door/stair/bridge/surface/center clearance, pairwise non-overlap, 26% area cap/mix assertion, surface+dressing footprints reserved in `guard_rects` and avoided by item/monster spots, safe skip when no safe footprint exists, and tall-kit rejection. |

These tests stub `gui`/`GAME` and use synthetic seeds; they do not run a real
generation or emit geometry.

`tools/4TAK-check.ps1 -Smoke` runs all five tests plus one quick Deanship
generation, reports pass/fail, and writes `report.json` + `lua-tests.log`.
Lua is auto-detected from `lua` on PATH or `%TEMP%\opencode\wave_lua.exe`;
override with `-Lua <path>`.

## 2. Generation and compile

### Single runs and smoke (`4TAK-check.ps1`)

`tools/4TAK-check.ps1` is the standard single-run entry point. It syncs the
working tree into a fresh isolated scratch runner, injects the seed (and
optional fixture) only there, writes artifacts and a compact `report.json`
under `-OutDir`, and exits nonzero on failure:

```powershell
.\tools\4TAK-check.ps1 -Smoke                  # Lua tests + quick Deanship
.\tools\4TAK-check.ps1 -Seed Deanship -Quick   # generation-only (default)
.\tools\4TAK-check.ps1 -Seed Deanship -Compile # real q2tool BSP/leak compile
.\tools\4TAK-check.ps1 -Seed Deanship -Compile -Checks -OutDir out\deanship
.\tools\4TAK-check.ps1 -Seed Deanship -Fixture bridge_fixture -Compile -Tag bridge
```

- `-Quick` (default) points q2tool at a nonexistent path: generation and
  internal checks run, but BSP compile/leaks are not tested and the expected
  `compilation failed` check error is excluded from `effectiveErrors` and
  failure classification. `-Compile` uses real q2tool for true pass/fail.
- `-Fixture` resolves a name from `tools/4TAKbrush/fixtures/` or a file path;
  see [Fixture injection](#fixture-injection).
- `-Checks` runs `check_storeys.js` when storeys are present (writing
  `route.txt`) and `check_balance.js` (`--check` for unmodified Deanship)
  against the map, recording both in `report.json`.
- `-OutDir` defaults to `%TEMP%\opencode\4TAK-check\<tag>`. Optional: `-Tag`,
  `-Runner` (template), `-NoMaps`, `-KeepRunner`, `-Lua`,
  `-TimeoutSeconds`.

Artifacts: `LOGS.txt`, `leakcheck.status.txt`, `stdout.log`, `stderr.log`,
`maps\4TAK_01.map`/`.bsp` (unless `-NoMaps`), `route.txt` (when written),
checker logs, and `report.json`. The report records schema/version, seed,
tag, quick/compile mode, fixture, phase, raw `errors`, `effectiveErrors`,
warnings, failure class, rerolls, layout metrics, final `4TAK CHECK`
lines/summary, nav summary, counts and lines for storeys/annexes/bridges/
crossings/upstairs keys, check results and artifact paths.

### Seed sweeps (`seed_sweep.ps1`)

`tools/seed_sweep.ps1` runs many seeds directly in the template scratch
runner, classifies failures, and optionally writes a CSV/determinism check:

```powershell
.\tools\seed_sweep.ps1 -Seeds Deanship -Compile
.\tools\seed_sweep.ps1 -Count 12 -Compile -OutFile sweep.csv
.\tools\seed_sweep.ps1 -Seeds Deanship -Determinism
```

Without `-Compile`, q2tool is pointed at a nonexistent path: generation and
internal checks run, but BSP compilation/leaks are not detected and those
compile errors are ignored in classification. Use `-Compile` for true
pass/fail. `-VisualReview` runs `review.js` against map 4 when a run completes.
Outputs are in the template scratch runner (`%TEMP%\opencode\4TAKchecks-single`
by default):

- `LOGS.txt`: full generation log. Only the final attempt after the last
  `RETRYING MAP` marker is relevant to the exported map.
- `leakcheck.status.txt`: phase, check errors, elapsed time and properties.
- `leakcheck_build/maps/4TAK_01.map` and `.bsp`: exported map and compiled BSP
  for a single-map run.
- `leakcheck_build/maps/*.pts`: q2tool leak path when a leak occurs.

Never patch an exported `.map` to fix a failure; fix the generator and rerun.

### Fixture injection

Fixtures live in `tools/4TAKbrush/fixtures/` and are injected with `-Fixture`:

```powershell
.\tools\4TAK-check.ps1 -Seed Deanship -Fixture bridge_fixture -Compile -Tag bridge
```

The name resolves in `tools/4TAKbrush/fixtures/` (a file path is also
accepted). The Lua fragment is appended only to the isolated scratch
runner's `scripts/mezzanine.lua`, restored in `finally`, and the runner copy
is removed afterwards unless `-KeepRunner`. Every run gets a fresh copy, so
fixtures cannot stack. Do not patch the working tree's scripts or game data.
For manual `seed_sweep.ps1` fixture work, use a fresh runner copy, append the
fixture to its `scripts/mezzanine.lua`, and delete the copy afterwards.

### Fixture catalog

| Fixture / test input | Purpose | Expected markers / assertions |
| --- | --- | --- |
| `fixtures/bridge_fixture.lua` | Adds a second, west-facing two-floor tower in ROOM_8's high bay and requires the normal planner to produce an aligned tower bridge. | `4TAK bridge:` line; use `check_storeys.js --bridge --key --crossing`. |
| `fixtures/stair_bridge_fixture.lua` | Adds a west ROOM_8 tower and supplies a stair-bridge plan from its first upper floor (160) to the east tower's second upper floor (352). | `4TAK bridge: ... stair=1`; use `check_storeys.js --bridge --key`. |
| Base `Deanship` normal settings | Base/vertical smoke and regression run. | 0 errors; normally a tower/gallery (e.g. ROOM_40 annex `STOREY_ROOM_15`), an upstairs key, and a crossing; validate with the flags matching the final log. |
| Industrial `Deanship` | Verify themed generation and navigation after vertical changes. | 0 errors; optional `check_balance.js`/storey checks as applicable. |
| City theme sweep | Forced City theme in scratch runner (not stock config); checks structural sealing, terrain navigation, upper nodes and keys. | See results doc; `check_storeys.js`, `check_balance.js` and `mixed.js` as relevant. |
| `test_vertical.lua`, `test_bridges.lua`, `test_city.lua`, `test_story_context.lua`, `test_story_gameplay.lua` | Fast no-engine regressions; run on every ownership/planner/renderer-context/story-door/gameplay-graph/surface-content/lighting/prop-kit/placement-dressing/brush change. | Prints its pass line and exits 0. |

## 3. Export and log checkers

Run from the repository root against the `4TAK-check.ps1` artifacts (the map
and log from the same run). With `-Checks` already run, `route.txt` exists;
otherwise `check_storeys.js --route` writes it:

```powershell
# after: .\tools\4TAK-check.ps1 -Seed Deanship -Compile -OutDir out\deanship
$o = "out\deanship"
$map = "$o\maps\4TAK_01"
node tools/4TAKbrush\check_storeys.js "$map.map" "$o\LOGS.txt" --key "--route=$o\route.txt"
node tools/4TAKbrush\check_balance.js "$map.map" --check
node tools/4TAKbrush\check_portals.js "$map.map" "$o\LOGS.txt"
```

`check_storeys.js` samples exported world solids, not just logged plans:

- validates each tower stack's plates, slabs, headroom, stairs, dividers and
  landing routes;
- validates upper-gallery cells, two doorways, outer walls and roofs from
  `4TAK annex:` records;
- validates tower/stair bridge decks, landings, lanes and key-detour routes;
- validates raised crossings and upstairs key placement;
- checks per-room navigation reachability.

Flags are assertions tied to the final layout: `--floors=N`, `--three`, `--key`,
`--crossing`, `--bridge`, `--route=FILE`. Omit a flag when the final layout
does not contain that feature; inspect the final-attempt log first.

Other checkers (see [tools/4TAKbrush/README.md](../tools/4TAKbrush/README.md)
for details):

| Script | Checks |
| --- | --- |
| `check_storeys.js` | Vertical plates, galleries, stairs, bridges, crossings, keys, routes and room NAV reachability. |
| `check_balance.js` | Exported weapon/item/monster counts and skill exclusions; `--check` asserts the Deanship normal-fixture regression. |
| `check_portals.js` | Planned `4TAK portal:` endpoints against exported pad/destination entities, flooring, hull clearance and separation. |
| `check_sky.js` | Sealed 16-unit sky slabs and shared-edge height mismatches. |
| `check_overlap.js` | Fixed-solid brush intersections/coplanar overlap. |
| `check_density.js` | Face UV axis orthonormality and 1x texture scale. |
| `mixed.js` / `wal.js` | Effective face contents and WAL flag inspection. |
| `check_lighting.js` | Compiled BSP light origins and baked samples. |
| `check_merge.js` | Before/after writer-merge equivalence. |
| `topdown.js`, `probe_region.js`, `probe_class.js` | ASCII map occupancy and leak/brush region investigation. |

### Useful log markers

Generation logs use stable prefixes. Grep the portion after the last
`RETRYING MAP`:

- `4TAK storeys:` storey plates, floor heights, clearance, stair direction,
  tower id and entry/wing room chain. (Story windows and story door
  prefabs/`func_door` leaves are emitted through the normal prefab pipeline
  and checked by exported entities/solids plus the Lua story-context tests;
  `4TAK story doors: doors=<n> secret=<n> arch_frames=<n>` summarizes the
  story door pass, normally `arch_frames=0`.)
- `4TAK annex:` upper gallery footprint, core bounds, floor/roof and doorway
  count.
- `4TAK bridge:` tower bridge id, endpoints, elevations, axis, bounds and
  `stair=` flag.
- `4TAK crossing:` elevated room crossing rooms, location, direction and
  floors.
- `4TAK upstairs key:` relocated key entity, target storey and XYZ.
- `4TAK story surface: rooms=... trim_boxes=... content=... lights=...`
  emitted story floor/ceiling trim bands, floor content prefabs and ceiling
  fixtures/lights; `4TAK story kits: props=... sizes=128:...,64:...,32:...,
  other:...` gameplay prop-kit size-class mix; `4TAK story spots:` per-run
  story-local spot counts
  (`rooms=... item_spots=... mon_spots=... big_spots=... entry_spots=...
  important_spots=...`) and `4TAK story gameplay:` budget execution summary
  (`items=placed/budget monsters=... secrets=... dressing=... entities=...`);
  `Balance: story ... placed_items=... placed_monsters=... placed_secrets=...
  placed_dressing=...` mirrors the balance fields.
- `NAV: <STOREY_ROOM_N> reachable ... direct, ... final, entities=N` per-storey
  reachability (entities now counts actual story gameplay entities).
- `NAV: tower bridge withheld=... exit_reachable=...` withheld-key flood.
- `4TAK CHECK:` final summary/errors, `NAV REACHABILITY:` exit summary and
  `navdiag`/`skydiag` diagnostics.
- `NAV WARNING:` / `NAVBRIDGE` failures with room names and sample coordinates.

## 4. Dedicated-server Pmove replay

`check_storeys.js` writes route waypoints when given `--route=FILE`; replay
them against the compiled BSP from the same export:

```powershell
node tools/4TAKbrush\check_storeys.js "$map.map" "$o\LOGS.txt" --key "--route=$o\route.txt"
.\tools\traversal\test.ps1 -Bsp "$map.bsp" -Route "$o\route.txt"
```

`test.ps1` copies the BSP to a temporary dedicated-server directory, builds a
small Pmove adapter against the real 4TAK DLL, spawns the scene, and walks each
waypoint route upward and back down without jump commands. A pass ends with
`PASS <waypoint-count>`. Override `-GameDir`, `-Headers` or `-VS` as needed.

Limits: this tests movement collision and stair/bridge continuity only. It
does not run combat, collect items, activate triggers, teleport, or test two
clients. Those remain separate engine/integration checks.

## 5. Suggested validation order for a vertical change

1. Run `.\tools\4TAK-check.ps1 -Smoke` (Lua unit tests + quick Deanship, with `report.json`).
2. Generate a quick Base seed without compile:
   `.\tools\4TAK-check.ps1 -Seed Deanship -Quick`, then inspect `report.json`
   for `4TAK CHECK:`, `NAV WARNING:` and failure class.
3. Generate with `-Compile -Checks`; run `check_storeys.js` manually with
   flags matching the final log (add `--key`, `--crossing`, `--bridge` when
   present) and `check_balance.js --check` where pickup/encounter code changed.
4. Run Pmove replay on the generated route (`$o\route.txt`).
5. For placement/gameplay or theme changes, repeat on at least one themed seed
   and compare against the results/balance docs.
