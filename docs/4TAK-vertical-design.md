# 4TAK vertical level design

## Goal

Generate maps that read and play as connected multi-storey places: towers with
distinct floor plates, open atria and overlooks, bridges and balconies at
different elevations, and routes that make those spaces useful rather than
decorative.

## Existing foundation and constraint

4TAK exports true 3D brush geometry. The generator already has:

- A layout seed grid and rooms with floor/ceiling heights.
- A procedural mezzanine that can place a second walkable surface, opening,
  railing and stair inside a tall room.
- Per-seed `z_spans` used by mezzanine/elevator reservations.
- Specialized mezzanine navigation, plus a parametrically built multi-stop
  freight elevator.

This is not yet a general multi-floor layout. Most layout, room growth and
render code still treats each XY seed as having one `S.area`. Mezzanines are
special structures inside that 2D area; independently stacked rooms are not
yet represented by the main topology.

## Design model

Keep three related but distinct structures:

1. **Plan topology** — the current horizontal room and corridor graph.
2. **Vertical spaces** — walkable floor regions with XY footprint, floor
   elevation, ceiling/headroom, owning room/building, and floor identity.
3. **Traversal graph** — stairs, lifts, ramps, bridges and balcony links
   between vertical spaces, with explicit entry/exit footprints.

Do not treat a seed's occupied volume as a walkable surface, or a visual bridge
as a route until its endpoints connect to floor regions. Preserve the current
2D `S.area` behavior while introducing the vertical model; migrate call sites
to z-aware queries incrementally instead of changing hundreds of assumptions
in one pass.

### Occupancy contract

- A seed may contain multiple non-overlapping occupied ranges, sorted by
  elevation.
- Ranges use `[z1,z2)` semantics: touching boundaries are permitted, but
  queries at a shared boundary resolve consistently.
- A range may name a `floor_h` walk surface inside its volume. Machinery and
  solid-only reservations need not have one.
- Every range has an owner and kind for diagnostics. A failed overlap reports
  the seed and both owners/ranges.
- Reserved shafts exclude unrelated floors, props and encounters without
  suppressing valid spaces elsewhere in the same XY column.

Stage 1 currently applies and validates this contract for registered
mezzanine and machinery spans. The base room graph is still the legacy
single-area representation; this is a guardrail, not the completed 3D index.

## Stages

### 1. Vertical occupancy guardrails — foundation landed

- Centralize span validation and ordering on the seed API.
- Record walk-surface elevations for the existing lower room and mezzanine.
- Validate all registered spans after vertical construction, with one summary
  line in the generation log.
- Preserve the existing geometry and horizontal topology.

### 2. Variable-pitch upper plates — first increment landed

- Upper-room candidates now consider 192/256/320-unit floor pitches when the
  measured ceiling clearance allows them, retaining the adaptive fallback for
  shorter rooms.
- Mezzanine plates now consider larger 4x3, 3x4, 4x4 and 2x5/5x2 footprints.
- Taller, broad plates receive sparse perimeter support posts, helping the
  raised geometry read as a structure instead of a floating slab.
- A general tower record, independent stacked room identities, setbacks and
  atrium openings are still future work; the current seed map is still 2D.

### 3. Vertical circulation and elevated connections — existing integration, next increment

- The current mezzanine stair geometry and nav-node chain share the selected
  rise and step count; the 320-unit case is included in the compiled smoke
  check below.
- Generalize this into stair/elevator cores linking named storeys, rather than
  relying on the single mezzanine-specialized path.
- Attach bridge and balcony endpoints to actual floor regions at their own
  elevations. Support aligned links first, then deliberate changes in height.
- Reserve landings, headroom and co-op widths before room decoration.
- Use the traversal graph to require a valid route to every gameplay-bearing
  upper space and to prevent bridges from terminating over void.

### 4. Navigation, gameplay and quality validation

- Project every walkable floor and connector into the 4TAK nav graph.
- Place starts, items, monsters and encounters on the correct floor identity.
- Check route reachability, vertical bypasses, falls/void edges, ceiling
  clearance, elevator access, and two-player landing/bridge widths.
- Test repeated seeds, compile BSP/VIS/RAD, then inspect representative maps
  with the target DLL and multiple clients. Keep visual variation subordinate
  to readable circulation and landmarks.

## Initial geometry targets

- Use a **64-unit module-dimension quantum**, while retaining 16-unit internal
  geometry alignment for slab thickness, stair details and centered openings.
  The quantum is a composition/alignment rule, not a requirement that every
  brush vertex sit on a 64-unit grid.
- For the first WFC prototype, use **128×128×192 as the logical cell**:
  preserve the existing XY planner/prefab granularity and use one 192-unit
  storey pitch vertically. A 192-unit passage spans two horizontal cells where
  necessary; larger 256/384-unit modules compose naturally from the same
  lattice. Double/triple-height modules occupy two/three vertical layers.
- Keep the current 128-unit planning grid and 16-unit alignment discipline
  during the migration; do not resize legacy seeds before the WFC prototype
  demonstrates a benefit.
- Use **192 units floor-to-floor as the starting pitch**: it accommodates the
  current 48-unit slab with roughly 144 units clear below it. Lower pitches
  require a separate headroom/slab study rather than silently shrinking
  clearance.
- Retain at least 128 units of clear walkable headroom as the first-pass
  generator minimum; treat the target runtime's collision hull as authoritative.
- Use 192 units as the initial clear width for shared player routes. A railing,
  stair, door frame or lift opening must not reduce the actual clear width
  below that target.
- Expose one readable vertical landmark (atrium, exterior tower face, shaft or
  framed vista) for each major multi-storey cluster; avoid repeating identical
  floor plates as an unbroken stack.

These are generator starting constraints, not proof of runtime fit. BSP
compilation and in-engine two-player traversal remain required.

## 64-unit quantum / seed-size study

Run `node tools/wfc-grid-study.js` to reproduce the alignment and tiling
comparison against the current 128-unit seeds, 192-unit floor pitch, 192-unit
shared-route target, and 4TAK map sizes. For a standard 4096-unit map, the
candidate grids are:

| Horizontal cell | Cells/side | Padding/edge | Legacy 128-grid alignment | 192-wide route occupancy |
|---:|---:|---:|---|---:|
| 64 | 64 | 0 | Exact; four cells per old seed | 3 cells |
| 128 | 32 | 0 | Exact; current planner resolution | 1.5 cells |
| 192 | 22 | 64 | Mixed; common boundary every 384 | 1 cell, no side margin |
| 256 | 16 | 0 | Exact; 2×2 old seeds | 0.75 cell |
| 384 | 11 | 64 | Exact; 3×3 old seeds | 0.5 cell |

The study favors **128×128×192 as the base logical cell**, not because 192
horizontal cells are impossible, but because 128 preserves the existing planner
and prefab grid while allowing the required passage to be composed across
cells. 192×192 is still a valid larger module size; for most map sizes it needs
edge padding and it leaves no horizontal room for wall/railing margin if the
whole cell is the clear route. 256×256 is a useful macro-module footprint but
too coarse as the only base cell. All tested dimensions and map sizes are
multiples of 64; internal brush details still need the existing 16-unit grid.

This is a deterministic spatial-alignment test, **not yet a WFC solve-time or
success-rate benchmark**. Finalize only after a prototype compares tile-state
count, backtracking rate, connected routes, and generated-map quality.

## Latest verification

The four-seed compile sweep completed 4/4 with zero final check errors (one
seed used one reroll). The targeted 320-unit upper-floor case compiled with
zero warnings, validated 12 spans on 6 seeds, and had 48/48 upper nav nodes
reachable. The exported map check found 1 single-player and 4 co-op starts.
This confirms generator/compiler behavior only; it is not an in-game movement
or visual acceptance test.
