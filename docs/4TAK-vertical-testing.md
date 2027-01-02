# 4TAK vertical testing

Commands, fixtures and log conventions for vertical layout, navigation and
gameplay verification. Durable rules are in
[vertical design](4TAK-vertical-design.md); captured output is in
[vertical results](4TAK-vertical-results.md).

## Requirements

- **Node.js 22+** for `tools/4TAKbrush/*.js` (plain CommonJS, no npm install).
- **Lua 5.4** for standalone unit tests, run from the repository root.
- **q2tool / q2tools-220** for BSP compile and leak checks. `seed_sweep.ps1`
  reads `TAK4TOOL`, `TAK4TOOL_FLAGS`, `TAK4_BASEDIR` and `TAK4_GAMEDIR`.
- **VS 2022 x64, 4TAK-dll headers and a 4TAKded installation** for the Pmove
  replay in `tools/traversal/test.ps1` (see below for overrides).
- A **scratch runner copy** of the generator (`obsidian-headless.exe`, scripts
  and games) for seed sweeps and fixtures. The default used by
  `tools/seed_sweep.ps1` is `%TEMP%\opencode\4TAKchecks-single`. Do not test
  fixture overrides against the working tree.

## 1. Standalone Lua unit tests

Run from the repository root:

```powershell
lua tools/4TAKbrush/test_vertical.lua
lua tools/4TAKbrush/test_bridges.lua
lua tools/4TAKbrush/test_city.lua
```

| Test | Covers |
| --- | --- |
| `test_vertical.lua` | Base vs `area_at(z)` ownership, `space_at`, `spaces_in`, diagonal seed `.top`, explicit span-area precedence, edge window elevation and legacy edge fallback. |
| `test_bridges.lua` | Tower bridge planning on both axes, equal-level and stair-bridge rises (16/128/192), gallery-edge expanded bounds, and rejection of locked/blocked/overlapping/obstructed/low spans. |
| `test_city.lua` | City structural wall texture (`e3u1/window4_1`) face-content override for solid brushes only. |

These tests stub `gui`/`GAME` and use synthetic seeds; they do not run a real
generation or emit geometry.

## 2. Generation and compile

`tools/seed_sweep.ps1` rewrites the scratch runner's seed override, runs
headless generation, classifies failures, and optionally compiles BSPs:

```powershell
.\tools\seed_sweep.ps1 -Seeds Deanship -Compile
.\tools\seed_sweep.ps1 -Count 12 -Compile -OutFile sweep.csv
.\tools\seed_sweep.ps1 -Seeds Deanship -Determinism
```

Without `-Compile`, q2tool is pointed at a nonexistent path: generation and
internal checks run, but BSP compilation/leaks are not detected and those
compile errors are ignored in classification. Use `-Compile` for true
pass/fail. `-VisualReview` runs `review.js` against map 4 when a run completes.

Outputs in the scratch runner:

- `LOGS.txt`: full generation log. Only the final attempt after the last
  `RETRYING MAP` marker is relevant to the exported map.
- `leakcheck.status.txt`: phase, check errors, elapsed time and properties.
- `leakcheck_build/maps/4TAK_01.map` and `.bsp`: exported map and compiled BSP
  for a single-map run.
- `leakcheck_build/maps/*.pts`: q2tool leak path when a leak occurs.

Never patch an exported `.map` to fix a failure; fix the generator and rerun.

### Fixture injection (current workflow)

Fixtures are Lua fragments appended to the scratch runner's
`scripts/mezzanine.lua` before running `seed_sweep.ps1` with `-Seeds Deanship`.
They do not belong in the working tree's scripts or game data.

```powershell
$r = "$env:TEMP\opencode\4TAKchecks-single"
Add-Content "$r\scripts\mezzanine.lua" -Value ("`n" + (Get-Content tools/4TAKbrush\bridge_fixture.lua -Raw)) -Encoding ascii
.\tools\seed_sweep.ps1 -Runner $r -Seeds Deanship -Compile
```

Use a fresh runner copy for each fixture so appended fragments do not stack.
The same pattern applies to `tools/4TAKbrush/stair_bridge_fixture.lua`.

### Fixture catalog

| Fixture / test input | Purpose | Expected markers / assertions |
| --- | --- | --- |
| `bridge_fixture.lua` | Adds a second, west-facing two-floor tower in ROOM_8's high bay and requires the normal planner to produce an aligned tower bridge. | `4TAK bridge:` line; use `check_storeys.js --bridge --key --crossing`. |
| `stair_bridge_fixture.lua` | Adds a west ROOM_8 tower and supplies a stair-bridge plan from its first upper floor (160) to the east tower's second upper floor (352). | `4TAK bridge: ... stair=1`; use `check_storeys.js --bridge --key`. |
| Base `Deanship` normal settings | Base/vertical smoke and regression run. | 0 errors; normally a tower/gallery (e.g. ROOM_40 annex `STOREY_ROOM_15`), an upstairs key, and a crossing; validate with the flags matching the final log. |
| Industrial `Deanship` | Verify themed generation and navigation after vertical changes. | 0 errors; optional `check_balance.js`/storey checks as applicable. |
| City theme sweep | Forced City theme in scratch runner (not stock config); checks structural sealing, terrain navigation, upper nodes and keys. | See results doc; `check_storeys.js`, `check_balance.js` and `mixed.js` as relevant. |
| `test_vertical.lua`, `test_bridges.lua`, `test_city.lua` | Fast no-engine regressions; run on every ownership/planner/brush change. | Prints its pass line and exits 0. |

## 3. Export and log checkers

Run from the repository root against the final exported map and matching
`LOGS.txt` (use the log from the same run that produced the map):

```powershell
$map = "$r\leakcheck_build\maps\4TAK_01"
node tools/4TAKbrush\check_storeys.js "$map.map" "$r\LOGS.txt" --key "--route=$r\route.txt"
node tools/4TAKbrush\check_balance.js "$map.map" --check
node tools/4TAKbrush\check_portals.js "$map.map" "$r\LOGS.txt"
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
  tower id and entry/wing room chain.
- `4TAK annex:` upper gallery footprint, core bounds, floor/roof and doorway
  count.
- `4TAK bridge:` tower bridge id, endpoints, elevations, axis, bounds and
  `stair=` flag.
- `4TAK crossing:` elevated room crossing rooms, location, direction and
  floors.
- `4TAK upstairs key:` relocated key entity, target storey and XYZ.
- `NAV: <STOREY_ROOM_N> reachable ... direct, ... final, entities=N` per-storey
  reachability.
- `NAV: tower bridge withheld=... exit_reachable=...` withheld-key flood.
- `4TAK CHECK:` final summary/errors, `NAV REACHABILITY:` exit summary and
  `navdiag`/`skydiag` diagnostics.
- `NAV WARNING:` / `NAVBRIDGE` failures with room names and sample coordinates.

## 4. Dedicated-server Pmove replay

`check_storeys.js` writes route waypoints when given `--route=FILE`; replay
them against the compiled BSP from the same export:

```powershell
node tools/4TAKbrush\check_storeys.js "$map.map" "$r\LOGS.txt" --key "--route=$r\route.txt"
.\tools\traversal\test.ps1 -Bsp "$map.bsp" -Route "$r\route.txt"
```

`test.ps1` copies the BSP to a temporary dedicated-server directory, builds a
small Pmove adapter against the real 4TAK DLL, spawns the scene, and walks each
waypoint route upward and back down without jump commands. A pass ends with
`PASS <waypoint-count>`. Override `-GameDir`, `-Headers` or `-VS` as needed.

Limits: this tests movement collision and stair/bridge continuity only. It
does not run combat, collect items, activate triggers, teleport, or test two
clients. Those remain separate engine/integration checks.

## 5. Suggested validation order for a vertical change

1. Run the three standalone Lua unit tests.
2. Generate a quick Base seed without compile; inspect `4TAK CHECK:` and
   `NAV WARNING:`/`ERROR MESSAGE`.
3. Generate with `-Compile`; run `check_storeys.js` with flags matching the
   final log (add `--key`, `--crossing`, `--bridge` when present) and
   `check_balance.js --check` where pickup/encounter code changed.
4. Run Pmove replay on the generated route.
5. For placement/gameplay or theme changes, repeat on at least one themed seed
   and compare against the results/balance docs.
