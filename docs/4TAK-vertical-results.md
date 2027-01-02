# 4TAK vertical regression results

Historical verification snapshots for vertical layout, galleries, bridges,
crossings, navigation and gameplay placement. Counts depend on seed, options,
map size, tower count and final-attempt rerolls; rerun the commands in
[vertical testing](4TAK-vertical-testing.md) rather than assuming a snapshot
still matches a changed generator. Current single runs use
`tools/4TAK-check.ps1` (isolated runner, artifacts and `report.json` under
`-OutDir`; `-Smoke` runs the Lua unit tests plus a quick Deanship).

## Current fixture baselines

### Base Deanship full compile

Normal Base settings, single map, four storeys, normal gameplay:

- `4TAK CHECK: 0 errors, 0 warnings`; BSP compiled.
- Exit reachable: 5,859 / 5,871 nodes, 33 / 33 rooms, 928 / 928 upper nodes.
- ROOM_40 upper gallery: `STOREY_ROOM_15`, 512x512 plate, two doorways.
- `check_storeys.js`: 659 floor/headroom probes passed.
- Pmove traversal: `PASS 72`.
- No tower bridge qualified on this layout; bridge coverage is fixture/unit
  tested below.

### Gameplay balance

Single-map Base Deanship counts and regression details are in
[4TAK gameplay balance](4TAK-gameplay-balance.md). The exported fixture uses
`node tools/4TAKbrush/check_balance.js <map> --check`.

## Tower bridge regression

Normal selection takes one candidate per room. The `Deanship` test adds a
second candidate within ROOM_8's high bay. Both towers are built by the
generator; the test supplies no geometry, NAV links or key locations. This
exercises same-hall traversal without relying on a rare alignment of separate
rooms. `tools/4TAKbrush/test_bridges.lua` covers separate rooms on both axes
and rejects locked, offset, obstructed, low and uneven spans.

With current scripts and game data, use single map, Base, auto size, four
storeys, normal gameplay and seed `Deanship`. From the repository root, let
`4TAK-check.ps1` inject the fixture into an isolated runner and write the
artifacts (`report.json`, logs and map):

```powershell
.\tools\4TAK-check.ps1 -Seed Deanship -Fixture bridge_fixture -Compile -OutDir "$env:TEMP\opencode\4TAK-check\bridge"
$o = "$env:TEMP\opencode\4TAK-check\bridge"
$map = "$o\maps\4TAK_01"
node tools/4TAKbrush/check_storeys.js "$map.map" "$o\LOGS.txt" --bridge --key --crossing "--route=$o\route.txt"
.\tools\traversal\test.ps1 -Bsp "$map.bsp" -Route "$o\route.txt"
```

The single-tower control uses a fresh isolated runner/template copy with
`local selected = {tower_candidates[1]}` in `Mezzanine_build_all`, omits the
fixture and replaces `--bridge` with `--floors=4`. For the unmodified
selection, omit both floor and bridge flags. `--bridge` checks distinct
landings, three lanes, headroom, NAV3 index limits, the reachable exit and each
withheld-key flood. The movement route travels both ways across the deck and
replays each tower's stairs separately.

| Deanship selection | Reachable upper nodes | Geometry probes | Pmove waypoints |
| --- | ---: | ---: | ---: |
| First tower only | 354/354 | 286 | 30 |
| Normal four towers | 844/844 | 645 | 61 |
| Five towers with bridge | 892/892 | 794 | 69 |

All three compiled. The bridge linked STOREY_ROOM_17 and STOREY_ROOM_8
at z=160, with four NAV links. Aggregate usage was 5,760 nodes and 26,042
directed links. Withholding blue, red or yellow separately blocked the exit.

## Upper gallery regression

On Base `Deanship`, ROOM_40 level 1 expands from a 256x256 core to a 512x512
plate with a third room (`STOREY_ROOM_15`) and two doorways. The normal
geometry and movement replay traverse its interior loop; the extension raises
the movement route to 72 waypoints and the geometry check to 659 probes.
Hosts whose footprint is irregular or too narrow stay on their core plate.

## Stair bridge fixture

`tools/4TAKbrush/test_bridges.lua` covers planning for one-step, half-storey
and full-storey rises plus rejections, and verifies that an expanded gallery
edge enables a bridge that cannot fit the core plates alone on both axes.

The fixture `tools/4TAKbrush/fixtures/stair_bridge_fixture.lua` (inject with
`.\tools\4TAK-check.ps1 -Seed Deanship -Fixture stair_bridge_fixture -Compile -Tag stair-bridge`)
attaches a west ROOM_8 tower and supplies the stair bridge record from the
west tower's first upper floor (160) to the east tower's second upper floor
(352), driving the normal construction and NAV paths. The Deanship fixture
compiled cleanly; the
bridge validated with 15 NAV links, `check_storeys.js` passed 835
floor/headroom probes, and the traversal replay passed 82 waypoints including
both crossing directions.

## Dedicated-server regression results

All five fixtures passed q2tool BSP leak checks, fixed-solid overlap checks
and round-trip movement. The key detour walks within five units of the
exported pickup XY on the expected floor. The crossing has its own start.

| Seed | Floors | Geometry probes | Movement waypoints | Coverage |
| --- | ---: | ---: | ---: | --- |
| Deanship | 4 | 286 | 30 | Blue key detour and ROOM_25 -> ROOM_30 |
| Dandruff Foxhole | 4 | 237 | 21 | Stairs and dividers |
| Highbay | 5 | 326 | 29 | Stairs and dividers; red key checked in export |
| Freight | 6 | 414 | 41 | Yellow key detour |
| Freight | 16 | 1294 | 121 | Yellow key detour; 460/460 upper nodes reachable |

The original `Deanship` crossing is conditional: a coverage reroll can replace
it with a four-floor tower and no crossing. Use the final attempt's log to
select the checks. The 16-floor run uses sparse navigation with explicit stair
landing nodes.

The navigation-root-cause checkpoint rechecked the compiled pad-free fixtures:
`Dandruff Foxhole` passed 238 probes and 25 movement waypoints (blue key on
the fourth floor), `VerticalStageOne` passed 62 probes and 9 waypoints, and
the `Deanship` map 1 control compiled cleanly on its reroll after the first
attempt failed progression on an unreachable yellow key (its separate map 3
still has a pre-existing leak outside any changed geometry). `check_portals.js`
passed all three Dandruff trunk connections, each with a matched pad and
landing. Both Freight runs flagged a buried infantry spawn outside the tower
and an avoidable fraction of 0.66. Highbay also reported a layout metric
warning.

## Earlier three-storey regression results

`Deanship` (ROOM_8) and `Dandruff Foxhole` (ROOM_33) each generated a third
floor, passed 149 geometry probes and reached all four upper rooms directly.
Each stack has 197 nav nodes including stairs and landing.
`Dandruff Foxhole rEmS`, `Foundry` and `VerticalStageOne` retained two storeys
and passed 61 probes apiece. `VerticalStageOne` still needed a ROOM_54 access
pad to reach the upper rooms. All five passed q2tool BSP without rerolls,
fixed-solid overlaps or sky mismatches. In-engine stair and co-op movement
remain untested.

## Earlier two-storey regression results

The initial five-seed q2tool BSP sweep passed with zero errors and no rerolls.
Each map generated two upper rooms, passed 61 exported geometry probes and
reached all 96 stack nodes (84 room nodes and 12 stair nodes) after access
repairs. The sweep covered all four stair orientations.

| Seed | Host | Stair direction | Upper rooms reachable before access repairs |
| --- | --- | --- | --- |
| Dandruff Foxhole rEmS | ROOM_20 | 6 | 2/2 |
| Dandruff Foxhole | ROOM_25 | 4 | 0/2 |
| Foundry | ROOM_58 | 4 | 2/2 |
| Deanship | ROOM_40 | 8 | 2/2 |
| VerticalStageOne | ROOM_25 | 2 | 0/2 |

The two indirect routes used access pads to ROOM_10 and ROOM_54,
respectively. Both stair endpoints connected in each case. These checks do not
establish in-engine traversal.

## Earlier mezzanine verification

The four-seed compile sweep completed 4/4 with zero final check errors (one
seed used one reroll). The targeted 320-unit upper-floor case compiled with
zero warnings, validated 12 spans on 6 seeds, and had 48/48 upper nav nodes
reachable. The exported map check found 1 single-player and 4 co-op starts.
This confirms generator/compiler behavior only; it is not an in-game movement
or visual acceptance test.

## City and terrain navigation verification

All runs used isolated copies of the stock configuration with City themes
forced in the scratch runner only.

| Map | Result | Navigation |
| --- | --- | --- |
| City Deanship | 0 errors, 1 layout warning | 7552 nodes, 12241 links; exit, all keys, 420/420 upper nodes and 29/29 rooms reachable (previously exit and blue key unreachable) |
| City Steel | 0 errors | 6836 nodes, 29722 directed links; 22/22 rooms, 240/240 upper nodes |
| City Highbay | 0 errors, 1 layout warning | 6927/7163 nodes reachable, exit and 482/482 upper nodes reachable; 34/35 rooms (one optional room remains unreachable; link cap 32000) |
| City Dandruff Foxhole | 0 errors, 1 layout warning | 6849/6853 nodes; 37/37 rooms, 290/290 upper nodes |
| City Freight | 0 errors, 1 layout warning | 6206/6268 nodes; 38/38 rooms, 658/658 upper nodes |
| City Foundry | 0 errors, 1 layout warning | 6897/6955 nodes; 34/34 rooms, 934/934 upper nodes |
| Base Deanship | 0 errors | 5724/5758 nodes, 33/33 rooms, 844/844 upper nodes |
| Industrial Deanship | 0 errors | 5563/5633 nodes, 32/32 rooms, 238/238 upper nodes |

`check_storeys.js` on compiled City Deanship passed 288 floor and headroom
probes and the movement replay passed 28 Pmove waypoints along the four-floor
tower. `mixed.js` reported zero mixed-content brushes, and base/industrial
controls retained their previous reachability. The City fixes and details are
in [4TAK city fixes](4TAK-city-fixes.md).
