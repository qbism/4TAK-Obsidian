# Project handoff — Quake 2 / 4TAK

Updated 2026-12-31 (wall-corner geometry follow-up) · `C:\Users\PC\Documents\4TAK Obsidian` · Windows, PowerShell

**Preserve existing uncommitted and untracked work.** Do not clean or revert the workspace. Keep generator changes 4TAK-specific. See `4TAK.md` and `tools/4TAKbrush/README.md` for current paths and checks.

## 2026-12-31 — wall-corner geometry follow-up

**Latest state:** 4TAK wall backing runs now receive complementary 45° miter cuts at connected endpoints, including joins whose wall spans were collected in separate areas. Short relief shoulders avoid leaving an uncut square end at a miter. The corner filler still checks occupied area sectors before emitting a bevel. Removed the obsolete plain-opening floor-seam strips (curbs) and the exposed whole-chunk seed cap/wall pass that could create mezzanine-like geometry outside the map. Retained the separate void-area seals and 8-unit exterior wall-backing overlap; removing that overlap reintroduced leaks.

- **Verification:** compile-mode sweep passed 5/5 with zero check errors or leaks: `Dandruff Foxhole rEmS`, Deanship, Freight, Terminal and Foundry. `git diff --check` passed. This is compiler/leak validation, not visual confirmation of the reported corner.
- **Next:** restart Obsidian and generate a fresh `Dandruff Foxhole rEmS` map to load the Lua changes, then visually confirm the corner. No `obsidian.exe` rebuild is required. If the notch remains, capture the new corner with its map location; it may be prefab geometry outside the generated wall-run path.

## 2026-12-30 — vertical-layout follow-up

**Latest state:** the Stage 1 vertical-occupancy checks remain in place. The next increment in `scripts/mezzanine.lua` adds 192/256/320-unit upper-floor pitches (only when measured headroom permits), broader 4×3/3×4/4×4 and 2×5/5×2 platform candidates, and sparse perimeter pilotis under broad platforms with pitches of 256 units or more. `tools/wfc-grid-study.js` compares 64-unit composition quanta and candidate horizontal cell sizes; the provisional WFC base is 128×128×192, with 256/384-unit macro modules and 2/3-layer tall spaces. The existing fitted mezzanine slab, railings, procedural stairs and specialized nav remain the implementation path; there are already many generic bridge/stair/pillar assets in the prefab library, so this pass did not add duplicate prefab maps.

- **Verification:** synchronized current `seed.lua`, `room.lua` and `mezzanine.lua` into the scratch runner `%TEMP%\opencode\vertical-stage1-smoke`. Four compile-mode seeds completed 4/4 with zero check errors; one used one reroll. The `VerticalStageOne` BSP compile has a 320-unit floor pitch, six perimeter supports, 12 validated occupancy spans across six seeds, and 48/48 upper nav nodes reachable. `tools/check_4TAK_map.ps1` found 1 SP / 4 co-op starts and the expected key items. A static review bundle was generated. These are generator/BSP checks, not an in-game playtest.
- **Grid study:** `node tools/wfc-grid-study.js` confirms all target map dimensions, the 128 legacy seed, the 192 floor pitch and the 192 shared-route width are 64-unit aligned. On a 4096 map, 128 cells tile 32×32 without padding; 192 cells need 22×22 plus 64 units of edge padding and only align with legacy boundaries every 384 units. 256 cells tile 16×16 and match 2×2 legacy seeds. The recommendation is provisional until an actual WFC prototype measures solve rate and output quality.
- **Exploratory caveat:** the separate no-compile `Scapewheel` probe ended with a rotor-sweep obstruction check and two rerolls; its log also shows an early failed candidate before retry. Do not count it as a pass. Existing scratch artifacts were left untouched.
- **Limits / next:** this still stacks an upper plate inside a legacy room; it does not create independent whole-room storeys or replace single-valued `S.area`. The vertical topology, cross-room elevated bridge graph, and floor-specific entity-placement model remain the next architectural stages. See `docs/4TAK-vertical-design.md`. Validate with additional compiled seeds, inspect upper plates/support placement, then do an in-engine two-client stair/bridge traversal before calling this gameplay-complete.

## 2026-12-30 — deterministic review, geometry, lighting and build diagnostics

**Latest state:** implementation commit `ee9f7af39` on `v21-content-unstable`. The 4TAK generation stages now use isolated deterministic random streams; generated brushes retain source labels in map comments, and `tools/4TAKbrush/review.js` produces map review bundles. Supplemental pickups are limited to one relevant item per room, and multi-door prefabs can declare explicit key assignments. The native build console now displays live generator/q2tool output. Corner fillers are placed into the detected gap and bounded by local floor/ceiling heights. Redundant point lights were removed only from the emissive ceiling-twin, sconce and yard-post fixtures; outdoor sun metadata uses a named source/target pair and the reference `_sun` setup.

- **Build verification:** both Release targets built successfully: `build-console` (headless) and `build` (GUI). Compiler output included existing third-party MSVC warnings. `tools/4TAKbrush/test_solids.cpp` was not run because `cl` is not available in the current shell; use a Visual Studio Developer PowerShell.
- **Generation verification:** the `ProvenanceMap4` smoke run completed generation and static checks (including zero fixed-solid overlaps on the inspected export and a reachable exit), but q2tool compilation still failed on all five fixture maps. See `%TEMP%\opencode\review-runner\leakcheck.status.txt` and the corresponding `leakcheck_build\maps\4TAK_*.q2tool.log` files. No in-game visual confirmation was available.
- **Runner state:** scratch runners are copies; sync current scripts/assets and the rebuilt headless executable before treating another run as current. The recent smoke runner did not establish the rendered chamfers or final baked lighting visually.
- **Next:** diagnose the fixture q2tool failures, sync and rerun determinism plus compile-mode seed coverage, then inspect the chamfers and lighting in-game. Keep broad room-fill lighting as a separate review; the current edits do not add redundant point lights to emissive fixtures.

## 2026-12-29 — Step 0: clean brushwork and exterior inspection

**Status at the 2026-12-29 wrap-up:** Step 0 was complete before the newer work summarized above. This section records its scope and baseline. Branch `v21-content-unstable`, geometry commit `9ff34e6f1`.

- **Scope agreed with user:** visible fixed solids, including stationary machinery. No positive-volume intersections or same-facing coplanar overlap. Opposing shared faces and touching edges are valid. Moving parts may overlap. Exclude triggers, clips, liquids and fully nodraw brushes. The exterior should be straightforward to inspect from above, below and the sides.
- **Implementation:** `source/4TAK_solids.h` and `4TAK_map.cc` partition final snapped world brushes and rejoin compatible fragments. `4TAK_checks.h` checks exported solids, including static `func_wall` models (no spawnflags or `movewith`); entity brushes are checked without rewriting. `scripts/geometry_4TAK.lua` limits batching and wall spans. Edge beams and fences share `wall/4TAK_edge_panel.map`.
- **Exterior:** `scripts/render.lua` replaces the grid-wide sky sheet and global perimeter heights with local roof fills and stepped edge seals. Fitted ceilings take priority over fills. Removed floating Z=1024 pillars and redundant `func_wall` duplicates; grouped trap depots beyond the occupied footprint. Keep the immediate-neighbour void columns: removing them allowed placements outside walls. Removing roof fills exposed leaks on all six fixtures.
- **Verified:** Deanship single and stronghead five-map pack passed BSP, fast VIS, strict navigation and texture-density checks. Independent `check_overlap.js` found **zero** overlaps on all six exports (22,415 pairs in the old fixtures). Pack had one reroll and the existing `4TAK_01` ROOM_5 access-pad warning. Layouts can change between runs. The final pass rejoined 877 fragments, with maximum horizontal brush span 1024. Standalone `tools/4TAKbrush/test_solids.cpp` assertions passed. GUI and headless Release builds installed and hash-verified; backups in `%TEMP%\opencode\before-exterior-20261229-185221`. No pending GUI rename.
- **Remaining:** 69 world brushes under four units thick, including 12 structural pieces. Inspect irregular terrain, underside fragmentation and deep pool walls (max vertical span 1424 on pack map 4); preserve authored liquid depths and sealing. Review in-engine for visual or gameplay intrusions, lighting, depot behavior and machinery clearance. Local inspection sheets `build/exterior-before.png` and `build/exterior-after.png` are ignored build artifacts. Rows: pack 1–5, then Deanship; columns: roof, underside, front. Blue = sky, orange = non-sky height over 512.

**Reproduce from `4TAK-Obsidian/`** (PowerShell). These scratch runners contain the tested scripts, prefabs and headless build. Sync changed files and executable before rerunning. The default `q2checks-*` runners predate Step 0.

```powershell
$s = "$env:TEMP\opencode\cleanworld-single"
$p = "$env:TEMP\opencode\cleanworld-pack"
.\tools\seed_sweep.ps1 -Runner $s -Seeds Deanship -Compile -Determinism
.\tools\seed_sweep.ps1 -Runner $p -Seeds stronghead -Compile
$maps = (Get-ChildItem "$p\leakcheck_build\maps\*.map","$s\leakcheck_build\maps\*.map").FullName
node tools/4TAKbrush/check_overlap.js $maps
$env:SHEET = 'build/exterior-after.png'
node tools/4TAKbrush/exterior.js $maps
```

**Next at that wrap-up:** repeat the original 12-seed compile baseline; investigate Canteens cave seams and Acauline navigation divergence if still reproducible. Then complete two-client freight and bent-train verification before making machinery mandatory. The wider sweep and live engine tests had not been run on that build.

## Earlier session notes (historical)

**2026-12-28 addendum — workspace layout & riding elevator panel.** All work now lives in the `qbism/4TAK-Obsidian` clone (`4TAK-Obsidian/`, branch `v21-content-unstable`, 3-way merged with the old Carthage fork; diverged files were `modules/*`, `scripts/{layout,monster,prefab,quest,render,room}.lua`, `source/main.cc`). Sibling clones sit beside it in `C:\Users\PC\Documents\4TAK Obsidian\`: `4TAK/` (engine, `rerelease-game`), `4TAK-dll/` (game DLL, `main`), `4TAKproto/` (protocol, `main`), `q2tools/` (qbism/q2tools-220, `master`). The old parent workspace was removed; only the clones remain there.

Freight buttons are now **touch-pushable** (no `health`, cannot be shot) and the single destination panel **rides with the car** via `movewith=<train>`. That needs the patched 4TAK-dll (`g_spawn.cpp`: register `FIELD_AUTO(movewith)` in `entity_fields`; `g_func.cpp`: fix `movewith_init` search-start infinite loop, and queue `trigger_elevator` calls made while moving via a retry think). Build the DLL with meson inside the VS2022 dev environment (`meson setup` needs a `python3` shim that echoes `r1~movewith` for `version.py`; fmt/jsoncpp come from wrap downloads). Verified in-engine: panel press at bottom rides to top, panel present at top (screenshot), bottom-button press at top returns to bottom. Two-client listen test: a call made while the car is moving is now queued/served instead of stranding it mid-shaft; a player physically blocking the shaft can still stall the car, after which the queued call recovers it to a stop. Dedicated-server clients still never prime (use listen-host + remote). Generator check `q2_checks.h` enforces the riding-panel wiring at build time. Still open: clean walk-off-return choreography, deliberate-obstruction pass criteria, generalising the fixed 3-stop prefab to 2/3/4+ floors.

**2026-12-29 wrap-up (latest state — read this first).** All repos clean and committed. `4TAK-Obsidian` (branch `v21-content-unstable`) session commits: `65ee7e9c5` prefab library ~3x (260 maps/333 defs, generated by `tools/genfabs.cjs`; seed fabs must be enclosed floor+ceil+walls or they leak; bent hall/joiner variants dropped — placement only rotates straights), `b25ab07f3` layout quality gate + reroll + seed sweep (`tools/seed_sweep.ps1`), `63aeeab9b` doorway-blockage/dead-end/loopiness metrics, C++ geometry/machinery metrics, buried-entity audit, `topdown.js` probe tools, `f196a09a4` buried-spot repair (`EntityFree` now tests raw brush list incl. rail/trigger kinds; plane-accurate audit) + key-lock kind restriction (locks only on edge/joiner conns — terminator locks consumed no key) + reroll demotion to warning after 3 attempts, `469daf65e` canonical world-brush ordering (byte-identical maps for same seed). Earlier this session: pack leak fixed (`a3d1df952` chunk-notch caps + offset wall slabs + bridge bucket), seal trim min-32 (`e7ba7cedf`), trains/conveyors/rotating doors/levers (`47ed7ab51`), cross-room bent train/conveyor routes with reserved corridor openings (`983c96b70`), Lazarus glean `func_trainbutton`/`func_rotating_dh`/`trigger_mass` (`b15e3b664` generator side; DLL `69709d6` in 4TAK-dll, mirrored `64387d6` in `4TAK/subprojects/rerelease-game`, pointers `fc9d425`/`0b14e89` in 4TAK).
**Verification state:** single-map Deanship run passes (exit 0, elevator checks, 0 warnings); pack maps 1/2/4 compile sealed incl. a 6-stop route train passing machinery checks; pack map 3 and occasional map 4 layouts still fail (exit-unreachable at BSP level despite graph metrics passing, plus a leak on some reshuffles — pre-existing generator fragility, layouts reshuffle with any RNG-affecting change). Baseline 12-seed compile sweep (pre-fix code): 8/12 pass (quest×2, nav×1, leak×1; one pass via reroll), CSV at `%TEMP%\opencode\sweep-baseline.csv`. Bent route train ride is **not yet verified in-engine** (scripted noclip flight reached the car deck; panel touch didn't converge) — geometry/checks verified statically. Conveyor routes rarely qualify in the planner on tested layouts (builder exists).
**Layout gate:** `Quest_layout_metrics` (quest.lua) + reroll in `Level_build_it` (level.lua): unreachable exit, any bypassable lock, or avoidable fraction >0.45 (shortest-path share, svolume-weighted) → `runt` → existing retry (reseed, ≤3 rerolls, then accept with `tak4_check_layout_warn`). Sweep: `tools/seed_sweep.ps1 -Count N [-Compile] [-Determinism]` against `%TEMP%\opencode\q2checks-single` (pack runner: `q2checks-pack`); failures preserved under `tools/sweep-failures/` (gitignored).
**Build/run (current):** generator `cmake --build build-console --config Release --target obsidian -- /p:PostBuildEventUseInBuild=false`, copy exe to runner as `obsidian-headless.exe`. DLL: meson in VS2022 env (`%TEMP%\opencode\dllbuild-mw`, shim at `%TEMP%\opencode\shim\python3.bat`), install `game_x64.dll` to `%TEMP%\opencode\freightplay\baseq2\` (previous patched build backed up as `game_x64-mw1.dll`). Headless runs via `Start-Process ... -b leakcheck.pk3 -v` with `TAK4TOOL/TAK4TOOL_FLAGS=-bsp -qbsp -vis -fast/TAK4_BASEDIR/TAK4_GAMEDIR/TAK4_STRICT_NAV=1` (see sweep script for exact env). Knightmare survey clone kept at `%TEMP%\opencode\kmq2`.
**Next pass (broaden items 3/4, per user request):** corridor clear-width distribution, ammo/health economy vs monster hp along progression, per-room dark-room list, key-detour/backtrack distances, promote buried audit to error once placements trusted, in-generator leak localization (pts → nearest room), BSP-nav vs graph divergence root cause (map3/4 exit-unreachable class).

**2026-12-29 final addendum (`128e822f7` denser nav + seals + fab fixes).** Nav: up to 2 nodes/seed (multi-point probing, wider terrain window), denser `link_ok` sampling, intra-room nearby links + room-component bridging, exit-isolation reroll (demoted after 3 attempts) — pack exits now reachable on current layouts. Sealing: world plug columns alongside `func_wall` void seals, sky slabs over every seed, full-height perimeter strips on void-facing edges — pack maps 1/2/4 compile sealed again. Fab bugs found+fixed: five door variants had no door panels at all (missing `panelTex` default in genfabs — this was the Acauline missing-key-trigger root cause, not quest placement; the quest kind filter is still correct), straight stairs had end walls blocking the run axis (now side walls like the library). Remaining known issues: Scapewheel seed still fails nav (mezzanine stair bridging on a narrow dir=6 stair — pre-existing class, artifacts in `tools/sweep-failures/` when swept); pack map 3 sky-cap leak on its current layout; bent route-train ride still unverified in-engine. Baseline sweep (pre-fix) was 8/12 compile-mode; re-baseline when next touching nav/sealing.

**2026-12-29 late addendum (nav robustness + pit-fab drops, `891743d5a`).** `nav_4TAK.lua`: intra-room nearby links + room-component bridging (closest trace-valid pairs) and wider/offset node probing for nature/cave terrain (seed-adjacent 32-unit step limit fragmented wilderness rooms, isolating exit nodes even when the room graph was connected); `level.lua`: exit-isolated layouts reroll like other metric failures (demoted after 3 attempts). Below-floor pit fabs (`floor_pitgrate`, `trap_pit`, `trap_shaft`) dropped — their pits connect to neighbour terrain gaps at seed boundaries (leak channels); `trap_spikes` redesigned slab-mounted. Latest pack run: maps 1+4 compile (map4 has 20 unreachable upper nodes), maps 2+3 leak through west-edge sky-cap gaps over outdoor yards on their current layouts (pre-existing sky-sealing class; layouts reshuffle with every code change, so per-layout failures move around — use `tools/seed_sweep.ps1` pass rates, not single layouts, as the health signal). Baseline (pre-fix) compile sweep was 8/12; re-baseline after these fixes when next touching nav/sealing.

**2026-12-29 session addendum (clearances/sky/nav/writer geometry, latest — read this first).** Branch `v21-content-unstable`, pushed to `origin` at wrap-up. Session commits: `046d46a46` reroll policy (soft layout failures accept immediately; hard failures reroll within a 30s/level budget), `97c1a056f` dense-probe cap (superseded), `242e947bd` **reactive nav probing**: sparse everywhere by default (classic ≤2 nodes/seed, outdoor stride-2 kept); rooms that actually fail bridging are recorded (`warn_rooms`) and only still-split warned rooms get dense 16u re-probing of problem seeds (non-largest-component/empty seeds ±1), then re-bridged; `navdiag` reports `dense=<rooms>/<seeds>`. `52a68b8c8` densify cost bounds (≤500 seeds, 20s probe/35s link, `gui.abort()` polls — fixes 10-min GUI freeze on fragmented xlarge). `4e7017e9d` bridging futility short-circuit (rooms needing more links than the 16-iteration guard skip immediately, one diag line; was the console-build "stuck" NAVBRIDGE stream). `4376b5f0e` **sky**: thin 16u sky slabs (`plane..plane+16`) at all emission sites instead of columns to the top cap (convex sky corners), contiguous regions (≤2 seeds apart) unioned to one coplanar plane at group max, writer per-brush top caps (+16 over own highest real surface). `9a15761bc` **neighbour-aware bottom/top caps**: omitted planes terminate 16 past the lowest/highest real surface of touching neighbours (spatial hash in `WorldBrushes`), both-omitted brushes included; flat 16u footing leaked at every height step, hence neighbour-driven. `e5cc24d70` merged boxes capped at 1024u/axis (sky slabs no longer fuse into one full-map brush), neighbour search tightened to touching footprints with vertex-derived bboxes, tall (>512) seal columns excluded as cap references (contagion dragged floors to world bottom), void-seal bottoms clamped to dist-1 floors. `562d748b4` **face grid**: all top/bottom z snapped outward to 16u grid (thinnest intentional slab) in box path + `PlanePoints` (growth-only, sealing-safe; aligns ragged terrain faces, promotes span-equal merges).
**Verification:** core seeds Deanship/Scapewheel/Bramble/Quiver compile clean (4/4); 5-map pack `phase=done`, 0 errors, all sealed; Deanship probe 0 off-grid faces, max sky brush 1024². **Known blocked (pre-existing, verified unchanged with older builds):** Canteens leak — intra-area cave-cell seam between blob cells of differing heights (`Render_cells` path; identical hole with pre-cap build, do not chase via writer caps); Acauline nav divergence (locked frontier/terrain fragmentation). Demigration-class fragmentation is fixed by reactive densify (1 room/12 seeds on that seed). **Deferred:** slab carving (recess ≤32 into 48 slab, ≥16 remaining) — not yet designed/implemented. Clearance regime (192×128, pitch on 64/128 increments, limited 96 low-ceiling exceptions gated by `secondary`, stairs ≥128 wide/96 headroom) stands as committed earlier.
**Workspace at wrap-up:** tree clean except untracked `obsidian_new.exe` (current GUI build staged because the running GUI locks `obsidian.exe` — close GUI, rename it over `obsidian.exe`). Lua-only changes need no rebuild; C++ changes need both `build-console` (copy to runners as `obsidian-headless.exe`) and `build` (GUI). Runners are scratch copies — sync `scripts/` into `%TEMP%\opencode\q2checks-single` / `q2checks-pack` after edits or sweeps test stale code; restore `CONFIG.txt.bak*` after toggle tests. Headless: `tools/seed_sweep.ps1 -Seeds X -Compile` from repo root.

## Current objective

Generate believable facilities and natural spaces with readable progression, varied architecture and efficient, sealed geometry. Procedural planning controls dimensions, routes and placement. Editable Valve 220 prefabs supply architecture and physical machinery. Give moving equipment enough space to operate and let players traverse appropriate service spaces.

**Deferred milestone: two-client freight elevator verification.** The three-stop prototype serves an optional balcony and armor deck. Test passing, deliberate obstruction, simultaneous calls, recovery and the walk-off return before making elevators mandatory.

Machinery should primarily serve gameplay, with occasional atmospheric use. Follow elevators with horizontal trains (allow 3D paths), conveyors, overhead cargo, interactive fans, fluid controls and crushers. Include hazards, power and switch puzzles, and rewards in accessible service spaces. Prefer physical routes; use access pads only as a last resort with matching architectural prefabs and clear arrivals.

**Automatic checks:** see `QUAKE2.md`. Inspect `<output>.status.txt` for `phase`, `check_errors`, `check_warnings` and `check=` details. Use `Q2_STRICT_NAV=1` for regression builds. Normal generation includes the map and pack progression checks; separate fan, texture density and engine tests still apply.

## Recommended next steps

1. Trace why single-map ROOM_5 and pack `q2_03` ROOM_3 needed access pads. Check physical hallway, door and elevation continuity. Prefer a connected stair or bridge landing where possible. Extend the upper floor graph to independent rooms and high neighboring landings without crossing lock boundaries. No automatic extra arch qualified in these five exports.
2. Play the single map from its true start through blue in ROOM_5 and red in ROOM_2. Test both gates with two co-op clients and revisit `q2_03` during a continuous pack run. Check key consumption, persistent state, return combat, lighting and the historical spawn errors. No RAD or full combat run yet.
3. Reserve travel paths, landing space and control access before decoration. Extend the current checks to cross-prefab train routes, elevator stops and call buttons. Keep required routes usable. Optional service bypasses and fan shutdown puzzles are future work.
4. Expand coverage beyond the single small `q2base` seed when authorized. Include different themes, caves, slime, lava and authored pool depths. Compare navigation, compiler warnings, faces, visibility clusters and visual variety.

## Current implementation

### Room functions and machinery

- `scripts/room.lua` → `Room_build_all` calls `Q2_FACILITY.plan` before door selection and height calculation. `Q2_FACILITY.install` runs after chunk and area rendering, before spot detection.
- `scripts/grower.lua` calls `Q2_FACILITY.propose` before sizing. Parent and sibling roles influence proposals; layout settings affect size, floors, stair direction, prefab weights and ceiling height. Final progression can override the profile. `Q2_FACILITY.connect` checks for an unlocked same-quest bypass after heights. Current `Deanship`: yard, security, freight → dispatch; no eligible bypass.
- `scripts/geometry_q2.lua` applies room-specific wall feature weights, repetition limits, a preferred feature and a brush budget for ribs and inserts. Natural profiles omit kit relief. Structural backing, ceiling lights and machinery are outside the wall budget.
- `games/quake2/fabs/architecture/kit.lua` registers ten TrenchBroom-editable `.map` assets: slab, pool, rib, strip, console, conduit, vent, beamed inset and two fans. Selection and fitting draw on Doom's beamed inset, fan and computer wall sets.
- `scripts/prefab.lua` → `Fabricate` records transformed mover footprints. These guide ceiling machinery placement. Doors, rotating models, buttons and lift columns use conservative XY bounds. Train reservations cover `path_corner` markers within the same prefab. Automatic train routing and multi-stop elevator generation remain open.
- `games/quake2/fabs/stairs/q2_plat.lua` and `q2_button_lift.lua` mark freight rooms. See `games/quake2/entity_catalog.lua` for 4TAK classes including `func_plat2`, `func_train` and `trigger_elevator`.
- **Pivot fix:** `Fab_transform_Z` exempts Q2 linked brush models and `path_corner` markers from the 24-unit player origin offset. Applying it to the rotor moved its pivot above the hub.

### Physical fans

`fan_service.map` and `fan_guarded.map` have rigid 96×96 housings and a five-brush `func_rotating` with an authored pivot, start-on flag and speed of 120°/s. At most one eligible room receives a fan. The guarded version has a slatted underside. The service version requires opposite approaches and at least 160 units of room height. Players pass through the lower chase **below** the blades. No route through the spinning blades has been implemented.

### Geometry, sealing and export

- Keep planner cells for gameplay. `Q2_GEOMETRY.batch` merges compatible flat rectangles before emission. `build_walls` joins default straight spans, retaining 8 units of structural backing and up to 8 units of relief. Use `CONTENTS_DETAIL` for backed decoration. `scripts/mezzanine.lua` and `scripts/nav_q2.lua` use fitted slabs.
- `scripts/render.lua` → `Q2_GEOMETRY.surface` fits slab and pool layers to exact outlines. Seal liquid sides and beds, retain open surfaces and preserve authored depths. `modules/quake2_ui.lua` exposes `q2_liquid_depth`, default 256. Keep bed textures solid: q2tool can infer liquid contents from textures. The earlier water test reduced 459 liquid brushes to 77 with unchanged volume.
- Fix leaks at their source. No outer hull. `Render_edge` closes sky edges, continues liquid footings and starts stair walls at the lower landing. `Render_chunk` supplies curved stair bases. `Q2FAB.extend_shell` extends fitted structural prefabs. The writer caps omitted planes at map-specific heights. A thin floor alone does not establish a leak.
- `scripts/prefab_q2.lua` preserves source face textures, UVs and flags during conversion. Door lintels reach adjoining ceilings; direct windows between the same rooms can make a portal redundant. Retain the door when omitting that portal.
- Check isolated entity rooms too. `games/quake2/fabs/misc/q2_depot.map` previously lacked its south wall. Match the last `.pts` coordinate to entity origins. `tools/q2brush/leak.js` contains historical probe points.
- `source/g_quake2.cc` → `MapWriter::WorldBrushes` in `source/q2_map.cc` repeatedly joins compatible world boxes along X/Y/Z. Preserve material, UVs, contents, surface flags and values. Exclude slopes, irregular solids and brush entities. Export leaves navigation CSG untouched.
- `scripts/monster.lua` defers co-op extras until shared placement finishes. `PlaceGroundEntity` in `source/g_quake2.cc` requires supported floor within one step when relocating sideways.

## Verification record

### 2026-12-28 — freight elevator, inspection controls and quality v1

- Root Release GUI and headless rebuilt, installed and hash-checked. Pre-phase backups `%TEMP%\opencode\before-freight-20261228-204637`. New isolated runners `q2checks-single` and `q2checks-pack` under `%TEMP%\opencode` have the updated scripts and assets. Use their `verify.ps1` with `Q2_STRICT_NAV=1`. Earlier runners lack the new scripts/prefab.
- `build/Deanship-freight-single.pk3` and `build/Deanship-freight-pack.pk3` have overlapping map names; use separately. BSP, fast VIS, strict checks and 1× map checks passed, with the two known access-pad warnings. Single scored 79; pack 68/75/64/71. `QUAKE2.md` describes the uncalibrated heuristic. Get real player ratings before tuning weights.
- Only single ROOM_2 qualified. Car minimum XY 164,-460, deck center 352,-416, nominal stops 16/128/256. In `%TEMP%\opencode\freightplay`, the initial probe stalled with monsters. After adding the monster clip, `liveclip-round.log` shows eye heights 63 → 303 → 68 on descent (god mode, start moved). `liftcall-recall.log` verifies middle recall and boarding with monsters removed. No full combat or two-client run. Historical invalid monster/depot spawns persist.
- Extract `build/Deanship-freight-inspection.zip` to a separate mod. `map freight_demo` starts on the car without monsters; `map q2_01_intent` uses the ordinary start. Touch C to recall; shoot 1/2/3 to choose. 28 WALs. The standard export uses themed materials with pip markers. Edit `games/quake2/fabs/architecture/freight.map` directly; running `tools/q2brush/freight.js` overwrites it.

### 2026-12-28 — weighted flow, vertical routes and 1× mapping

- Release GUI and headless installed and hash-checked; backups under `%TEMP%\opencode\flowplay\before-flow-*.exe`. `build/Deanship-single.pk3` and `build/Deanship-flow.pk3` are separate fixtures with overlapping map names. Use one at a time. The older inspection ZIP predates these changes.
- `scripts/facility_q2.lua` weights role selection, eligible quest leaves, and unlocked same-quest loops. `scripts/quest.lua` supplies the near side of each gate. `goal.backtrack`, room degree and progression bias routes. `scripts/mezzanine.lua` draws among feasible bridge, balcony, gallery and upper room forms. Reserve the stair aprons against explosive crates. L-shaped stairs now have a floor under the open corner (fixed pack map 4 leak).
- `scripts/nav_q2.lua`: triggers are traversable in planner traces; the writer emits solid nodraw trigger models. Fallback links now use actual `misc_teleporter` pads with separate destination nodes and a fresh key flood. Single `Deanship`: 76 → 189 → 335/339 nodes, exit blocked until both keys, 5/5 rooms and 52/52 upper nodes reachable after the access pad. Guarded fan passed. 113/2,224 world brushes merged.
- Four-map runner `%TEMP%\opencode\q2flow` uses `length = few`. All four final exits reachable; nodes 286/287, 450/462, 202/243, 452/452. All 207 upper nodes reachable after repairs. `tools/check_q2_pack.ps1`, map checks and fast VIS passed. No compiler warnings on final maps. Generator could not place a gekk guard in single or a tank commander guard on pack map 3.
- `games/quake2/levels.lua` selects a return hub; `Q2FAB.hub_exit` adds an optional shootable console and repeatable main exit. In `%TEMP%\opencode\flowplay`, isolated 4TAK probes moved the start and removed monsters. Walked across the bridge, climbed to the balcony, passed through an upper room, and used the access pad. From pack map 4, walking loaded map 1; shooting loaded map 3. The engine logs a null landmark lookup on changelevel but proceeds. These tests do not establish inventory or save-state persistence.
- `scripts/brush.lua` keeps texture axes independent of fit scale; `source/q2_map.cc` produces orthonormal axes on final planes. Run `node tools/q2brush/check_density.js <map> ...`. All 45,463 exported faces and 7,932 compiled texture frames across both fixtures passed 1× checks. See `QUAKE2.md`.

### 2026-12-28 — inspection textures and key enforcement

- `build/Deanship-inspection.zip` contains 22 generic WALs, `maps/q2_01_intent.map`, its BSP and `spawn.jpg`. Extract into a separate mod directory and run `map q2_01_intent`. Recreate via `tools/q2brush/inspect_textures.js` (see `QUAKE2.md`). This is an opt-in inspection copy. The ordinary themed export remains the default. Both compiled with fast VIS; areaportal warning now references entity 74. No RAD.
- `source/g_quake2.cc` and `source/q2_map.cc` now emit `trigger_multiple` → `trigger_key` → permanently opening named door. `FaceApproach` changed the spawn from 180° to 90°. Verified the view in 4TAK. `tools/check_q2_map.ps1` passed the 901-entity export and rejected a deliberately missing pickup.
- `scripts/nav_q2.lua` floods from the start goal to the planned pickup and exit nodes. `Deanship`: 132 nodes with exit blocked → `k_blue` in ROOM_2 → 297/297 and exit reachable. Repair teleporters cannot cross quests or involve secret rooms. Node proximity is approximate. Repeated locks consuming the same key are not simulated.
- Engine probes in `%TEMP%\opencode\deanship4tak`: unkeyed player stopped at Y=75 in SP and one-client co-op (`gate-walk.log`, `coop-gate-walk.log`). In `keyed.bsp` the probe moves the pickup to `-352 12 24`. Both modes crossed to Y≥210 and returned past Y=0 after waiting (`keyed-safe.log`, `coop-keyed-safe.log`). Used god mode for the return test because the player died during the first wait. Original pickup route and separate teammate untested.
- Release GUI and headless binaries rebuilt, installed and hash-verified. Previous binaries in the scratch engine directory as `before-gate-*.exe`. Restart the open GUI to load the new build.

### Earlier 4TAK playtest — before enforcement

Current `Deanship`, small `q2base`, single `q2_01`: BSP + fast VIS completed, no leak, **areaportal entity 72 doesn't touch two areas** (reported twice). Generator could not place a grenader guard. Exit reachable, 297/297 nodes, 3/3 rooms. Map checker: 1 SP / 4 co-op starts, 71 shared / 32 co-op-only monsters. No fan selected. No RAD.

- Isolated engine and logs: `%TEMP%\opencode\deanship4tak` (`4TAK.exe` and `4TAKded.exe`, local `game_x64.dll`). Original spawn view at `-352 -864 46` faces a close metal wall. No baked lighting or full combat/pacing assessment.
- `4TAKded` with `+set deathmatch 0 +set coop 1 +set maxclients 4` loaded `q2_01`. `coop.txt`: invalid `key` and 37 invalid `color` fields; 17 `monster_beserk` and one `oblige_depot` lacked spawn functions; 10 pickups started in solid at `-704 -444 24` or `-444 -704 24`. No multiplayer clients joined.
- Local client probes used copies with only the SP start changed and monsters disabled. `gate-walk.log`: without collecting the key, player at X=-352 crossed door `*1` (Y=91..101), from Y=-8 through 75 to 188 and 304. Key was at `1696 416 72`. `lift-early.log`: platform `*5` raised eye Z through 7, 23, 44 to 54 at `-1184 1184`. Other lifts and return travel untested.
- Rebuilt the earlier service fixture from a copy of `q2guarded` scripts with `through` restored. `check_fan.js` passed. `fan-walk.log`: walked beneath the rotor at X=992 from Y=-416 through -299 to -124. `quake003.png` and `quake004.png` show different blade angles. Blade contact untested.
- To repeat, copy the new BSP to the isolated `baseq2\maps\q2_01.bsp`, verify door coordinates and adjust `probe.cjs` if needed. From that scratch directory run `node probe.cjs`, then `.\play.ps1 gate walk`. The script also expects the preserved `service_build` BSP.

| Checkpoint | Compiled brushes | Faces | Portal clusters |
|---|---:|---:|---:|
| Original baseline | 3,568 | 5,479 | 1,257 |
| Continuous walls | 1,066 | 5,050 | 735 |
| Prefab kit and final merge | 1,052 | 4,939 | 769 |
| Room profiles and service fan | 1,041 | 4,771 | 744 |
| Provisional growth roles | 2,901 | 10,949 | 1,713 |
| Native keyed door | 2,902 | 10,949 | 1,713 |
| Inspection textures | 2,902 | 10,923 | 1,713 |
| Weighted growth, bridge and balcony | 2,127 | 8,835 | 1,116 |

- Compiled counts also include brush entities. Layout changed between checkpoints.
- Earlier paired kit exports passed `node tools/q2brush/check_merge.js before.map after.map`: 1,069 → 1,050 world brushes with equivalent geometry and face attributes. For a new comparison use identical scripts, assets and logged seed, changing only the writer merge. The old `q2beforekit` export and current `q2verify` output are different scenes.
- Service fan: BSP model `*4`, pivot `992 -288 136`, 36.67-unit swept radius, 80×112 clear opening. The guarded variant passed separately with service selection disabled in the scratch copy only. Both passed BSP, fast VIS and `check_fan.js`.

## Reproduce the fixture

Use the existing isolated `%TEMP%\opencode\q2verify` runner. Leave repository `CONFIG.txt` and `LOGS.txt` untouched. `verify.ps1` refreshes only `render.lua`, `prefab_q2.lua` and `prefab.lua`. Sync other changed scripts and the headless executable manually. Keep the scratch `obsidian.lua` overrides for `ob_get_random_words()` and `ob_get_password()` returning `Deanship`. The original batch run ignored `seed = leakcheck1`; always confirm the logged seed.

```powershell
$d = "$env:TEMP\opencode\q2verify"
& "$d\verify.ps1"
$map = "$d\leakcheck_build\maps\q2_01.map"
& .\tools\check_q2_map.ps1 -Map $map
node tools/q2brush/check_density.js $map
node tools/q2brush/check_fan.js $map guarded
node tools/q2brush/check_fan.js "$env:TEMP\opencode\deanship4tak\service_build\maps\q2_01.map" service
```

The last check uses the earlier service fixture. For the forced guarded export use `node tools/q2brush/check_fan.js "$env:TEMP\opencode\q2guarded\leakcheck_build\maps\q2_01.map" guarded`. Preserve the scratch-only override in that runner. Inspect `run.log`, `q2_01.q2tool.log` and any `.pts` leak trace.

## Build and compiler notes

Both root Release executables were installed and hash-verified. Restart an existing GUI session to load binary changes. For C++ changes:

```powershell
cmake --build build-console --config Release --target obsidian -- /p:PostBuildEventUseInBuild=false
cmake --build build --config Release --target obsidian -- /p:PostBuildEventUseInBuild=false
```

Both default post-build steps target the root GUI filename. Install `build-console\Release\obsidian.exe` as `obsidian-headless.exe` and `build\Release\obsidian.exe` as `obsidian.exe`. Preserve backups and avoid interrupting a running GUI.

The runner sets `Q2TOOL` to the repository's `build\q2tool_bigstack.exe`, `Q2_BASEDIR=C:\Users\PC\quake2\baseq2`, `Q2_GAMEDIR=C:\Users\PC\quake2`, and `Q2TOOL_FLAGS=-bsp -qbsp -vis -fast`. Environment flags take precedence. `CompileMap` enforces `-qbsp`; RAD is opt-in. Keep routine verification on fast VIS. For compiler diagnostics see `BrushContents` in `build\q2tools-src\src\map.c` and `FloodEntities` in `build\q2tools-src\src\bsp.c`.
