# 4TAK encounter and pickup regression

The Doom and 4TAK paths share room visitation order, simulated battles,
weapon gates, minimum skill selection and supply distribution. 4TAK now
keeps its native monster tiers and theme names. Two additional legacy bosses
have explicit late-game tiers. Ordinary monsters receive no credit for drops:
the DLL requires an assigned item for a monster to drop one. Upper encounters
repeat eligible species from the host room. The starting tuning values are
0.65 for monster quantity, 0.8 for health and 1.0 for ammunition.

The renderer places planned weapons and rewards at the item prefab's spot.
Rocket ammunition and the launcher have distinct lookup keys. Storage ammo
uses the DLL's actual quantities. Skill exclusions follow the shared minimum
skill, and co-op additions inherit them.

## Single-map Base, Deanship, normal settings

Run `node tools/4TAKbrush/check_balance.js <map>` on the exported source.
Use `--check` for the updated normal-size fixture only. Counts include
prefab entities, so they can differ from the generator's internal totals.

| Exported entities | Before | Prior regression | Stage D2 | B/D surface |
| --- | ---: | ---: | ---: | ---: |
| Solo Easy / Normal / Hard | 379 / 380 / 24 | 172 / 217 / 263 | 165 / 209 / 251 | 175 / 214 / 251 |
| Co-op only, all skills combined | 164 | 104 | 94 | 94 |
| Health | 262 | 31 | 39 | 39 |
| Armor | 291 | 21 | 19 | 19 |
| Ammo | 229 | 174 | 170 | 169 |
| Weapons / distinct types | 4 / 2 | 10 / 9 | 10 / 9 | 10 / 9 |

Stage D2 plus the B/D surface follow-up keeps `check_balance.js --check`
passing on the normal-size Deanship compile (`-Compile -Checks`). Story
tower/gallery rooms (24 upper rooms over 13 storey plates in that run)
execute their own normal room budgets through the shared item/encounter/
dressing pipeline after base rooms in isolated deterministic streams,
replacing the legacy per-mezzanine storey reward shortcut (which now only
runs for non-storey mezzanines). The surface run reported `4TAK story
surface: rooms=24 trim_boxes=52 content=24 lights=19`, `4TAK story kits:
props=28 sizes=128:4,64:20,32:4,other:0` (24 rendered floor-content
prefabs + 28 gameplay prop kits = 52/52 dressing budget), `4TAK story spots:
rooms=24 item_spots=62 mon_spots=72 big_spots=24 entry_spots=24
important_spots=24`, and `4TAK story gameplay: rooms=24 items=25/25
monsters=26/26 secrets=0/2 dressing=52/52 entities=103`; generator balance
`245 monsters, 15140 HP | 3890 ammo, 1329 health, 10 weapons`. Story
local spot footprints shrank slightly where larger props/trim are reserved,
which can change story monster/ammo composition; base rooms still run first
with their original RNG stream and layout metrics/storey/NAV counts stay
stable (`5273/5285` vs `5270/5282` baseline nodes from the extra story
surface/nav samples). Explicit secret rooms can spend the remaining
`secrets` ceiling; unassigned gallery/annex rooms leave it unspent (no
automatic hidden-access role yet).

The old Hard count reflects inverted exclusions. The baseline also
included invalid `monster_beserk` entities and land-based flippers. These
are source counts, not live enemies or measured player damage. The ten
new weapon origins match the plan and tested clear of world solids with
floor support below. Doom's inherited reward table also leaked `saw` and
`berserk`; `saw` remapped to `weapon_bfg`, producing an unplanned extra BFG.
`TAK4.NICE_ITEMS` now lists native 4TAK rewards (armor, powerups and the
equipment pack), so map reward entities and the generator's statistics
agree.

The generator still warns about low health and ammo under its global
monster-HP ratios. Those ratios combine unlike ammo types; playtesting
should check actual supplies through key fights before further tuning.
