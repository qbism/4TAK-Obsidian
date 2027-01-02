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

| Exported entities | Before | After |
| --- | ---: | ---: |
| Solo Easy / Normal / Hard | 379 / 380 / 24 | 172 / 217 / 263 |
| Co-op only, all skills combined | 164 | 104 |
| Health | 262 | 31 |
| Armor | 291 | 21 |
| Ammo | 229 | 174 |
| Weapons / distinct types | 4 / 2 | 10 / 9 |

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
