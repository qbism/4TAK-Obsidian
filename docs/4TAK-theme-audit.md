# 4TAK theme material audit — 2027-01-01

**Review only.** The Base, Industrial and City palettes all resolve. The main defect is in prefab substitution: **10 themed prefabs have horizontal faces that can silently receive Base textures**. This occurred in the Industrial test map. No palette, weight, prefab or texture was changed.

## Coverage

| Theme | Room palettes | Material references | Distinct keys | Missing keys / invalid palette paths | Exported faces / distinct textures |
| --- | ---: | ---: | ---: | ---: | ---: |
| Base | 13 | 162 | 50 | 0 / 0 | 69,255 / 49 |
| Industrial | 13 | 161 | 48 | 0 / 0 | 65,981 / 57 |
| City | 15 | 176 | 49 | 0 / 0 | 96,514 / 62 |

Counts come from evaluating `games/4TAK/materials.lua` and `themes.lua` with their legacy imports and post-processing. Each reference is one selection entry, independent of weight. This includes facades, fences, cages, scenic rails, steps, liquids, all four finish lists, room walls, floors, ceilings, naturals and porch floors. Separately checked the dynamically constructed `wall1`, `wall2`, `trim` and `light` keys in `scripts/geometry_4TAK.lua:219–289`.

Checked both `t` and `f` (using `t` when `f` is absent) against the exact `textures/<path>.wal` names in installed `baseq2/pak0.pak` through `pak2.pak` (2,188 distinct WAL paths). All three sky WALs (`e1u1/sky1`, `e2u1/sky1`, `e3u1/sky1`) and corresponding `unit1_`, `unit2_`, `unit3_` environments are present. The three generated maps used their requested skies. Every exported texture name matched a stock WAL.

## Findings, in review order

### 1. Confirmed: `WALL` and `TRIM` miss the flat substitution path

Across 262 prefab maps, 43 of 45 distinct face names are stock WAL paths. The remaining names are placeholders. These are the horizontal faces in the source assets, counted once per file:

| Files under `games/4TAK/fabs/` | `WALL` | `TRIM` |
| --- | ---: | ---: |
| `wall/4TAK_wall_{brick,office,pipe,storage}.map` | 8 | 0 |
| `wall/4TAK_wall_{hangar,tech}.map` | 4 | 8 |
| `window/4TAK_window_{barred,city,grate,tall}.map` | 16 | 32 |

The matching Lua definitions supply `tex_WALL` and, where applicable, `tex_TRIM`, both bound to `?wall`. They omit `flat_WALL` and `flat_TRIM`. `scripts/prefab.lua:2342–2382,2577–2592` dispatches sides to `tex_` and caps to `flat_`. Industrial logged `LACKING MATERIAL : WALL` and `LACKING MATERIAL : TRIM` despite passing the final generator checks.

`Mat_lookup_flat` (`scripts/brush.lua:770–799`) caches the unresolved name as the flat. `FaceTexture` (`source/4TAK_map.cc:51–94`) replaces uppercase, unpathed names with the face default. Consequently, scanning only exported names or q2tool output misses this defect. The 68 source faces are potential substitutions; placement, clipping and visibility determine the in-game impact.

**Suggested first patch:** mirror the existing `?wall` bindings for caps in `tools/gen_4TAK_fabs_themed.ps1` and the ten definitions. Test all ten directly and repeat the Industrial run. Keep the choice of a contrasting trim material for a separate visual review.

### 2. Confirmed: themed walls fall back to ungrouped edge prefabs

`scripts/render.lua:233–236` requests `edge` or `diagonal`. The nine named theme wall definitions in `games/4TAK/fabs/wall/4TAK_wall_*.lua` specify `where = "seeds"`. `scripts/prefab.lua:2990,3182` matches placement type and selects by placement bucket. The edge and diagonal definitions have no theme group. The renderer retries without the requested group at `scripts/render.lua:406–410`.

Instrumenting that retry in one run per theme gave these counts for named theme groups:

| Base | Industrial | City |
| --- | --- | --- |
| `BASE` 588, `BASE_TECH` 7 | `INDUSTRIAL` 377, `IND_STORAGE` 182 | `CITY` 277, `CITY_BRICK` 15 |

These are retry events, not counts of visible, incorrectly textured walls. The plain-wall override can also clear a selection, and procedural wall dressing can still apply theme finishes. This mismatch affects edge selection; seed-based placement remains a separate path. Review edge-compatible variants independently of the cap fix. Check depth, orientation, clearance and sealing before enabling them.

### 3. Dormant: two legacy keys point to one missing texture

`games/4TAK/legacy_materials.lua:1240–1241` maps both `O_CARVE` and `O_BOLT` to `o_carve`. This name is absent from the stock archives and local loose WALs. These are the only two unresolved entries among 1,251 merged material records. Neither key occurs in the audited theme selections or prefab faces. The lowercase name also bypasses the writer's uppercase fallback. Verify whether these Oblige-specific aliases are still needed before removing or redirecting them.

### 4. Other group choices to review

* All three themes weight `square` windows (Base 50, Industrial 40, City 40). No window definition declares `group = "square"`; wildcard `any` definitions qualify (`scripts/prefab.lua:2961–2964`). This permits a generic window. Verify whether the label promises a particular shape.
* The shared `wall_stair_1` group (`games/4TAK/themes.lua:79–82`) lacks a matching 4TAK wall definition. There were 7 ungrouped retries for this group in Base and 18 in Industrial.

### Expected defaults and overrides

* `scripts/ambience_4TAK.lua:58–66` replaces the legacy `_SKY` at level start. The Base fallback is valid for Base. All three registered theme names have finish lists.
* `materials.lua:124` selects the legacy liquids. Active slime is `L_SLIME` → `e1u1/sewer1`, even though the unused starter `tak4_slime` points at lava. Shared liquids and intentionally shared legacy textures are valid.
* Traced `_DEFAULT` lookups to sealing brushes, roof fill and curved stair bases (`scripts/render.lua:1895–2002,3407`). A Base texture in an Industrial or City map alone does not establish a failed lookup.

## Repair follow-up

The ten manifests now mirror `?wall` for horizontal faces. A source-face
scan found bindings for all 68 caps, and the themed generator reproduced
all ten manifests after line-ending normalization. Removed `O_CARVE` and
`O_BOLT`. No palette weights changed.

The nine wall groups have edge variants alongside their seed prefabs.
The renderer keeps the continuous backing, fits relief within the room's
decoration budget and uses the room finish on the existing diagonal hull.
Instrumented Base and Industrial `Deanship` runs recorded no named theme
group retries. Generic `PLAIN`, `natural_walls` and `wall_stair_1` choices
can still use the ungrouped path.

## Original runtime verification and limits

Used isolated single-map runners with `Deanship`, pinning `theme_name` in the runner's `games/4TAK/levels.lua` for each theme. Checked `Theme for level`, sky, first missing material lookups before caching, ungrouped wall retries, exported face paths and q2tool BSP/QBSP/fast VIS. The Industrial missing-flat trace went through `straddle_door` (the shared window/door renderer). No missing material lookup appeared in the Base or City samples. One seed cannot exercise every prefab or show whether an affected face is visible in play.

Base and Industrial passed generation and compilation. **City failed strict navigation** (blue key and exit unreachable; avoidable fraction 0.62). The pre-migration control reproduced the failure and identical `.map` bytes. The City map compiled separately with q2tool. Track the navigation failure independently of palette work.
