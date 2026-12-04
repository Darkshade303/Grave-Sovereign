# Schema: `design/world_dressing.json` (offline, Python only)

**Owner:** Step 11 (`tools/worldgen/dressing.py`) · **Read by:** the world generator (dressing stage, after the Part B
features, before the overrides) · **Hash:** `world_meta.dressing_sha256` (a change makes a different world: rebuild
with `python tools/worldgen/generate.py` and commit the outputs) · **Schema:** 1

| Section | Fields | Meaning |
|---|---|---|
| `names` | `pool_of_region` {region id → pool}, pools {pool → [names]} | generic settlements (empty `name` from Part B) draw a unique name from their region's pool (stage RNG `names`); written to `world_meta.settlements[].name` and `en_world.json` `world.settlement.<id>` |
| `buildings` | `inner_margin`, `spacing`, `attempts_per_building`, `min_fraction`, `tiers` {tier → {count, defs: [[structure id, weight, max?]]}} | settlement buildings placed within `radius − inner_margin` of the settlement centre, `spacing` tiles apart, never on roads; fewer than `min_fraction` × `count` placed → a generator warning. Stamped into the bin with the Step 09 rules (`tools/structure_defs.py`); meta row `{id, x, y, mirror, source: "settlement:<id>", baked: true}` |
| `walls` | `inset`, `gate_clear`, `culture` {palisade/stone → culture} | wall ring at `radius − inset`, with gaps where roads cross (roads widened by `gate_clear`), over water and on cliffs; wall pieces of the culture; `settlements[].wall_tiles` counts them |
| `portals` | `ring` [min, max], `spacing` | search ring (tiles from the settlement centre) and spacing for `maps.json` overworld `placements` |
| `scatter` | `block`, `road_clear`, `poi_clear`, `terrains` {terrain → {density, props: [[prop, weight]]}} | nature props: one candidate per `block`×`block` block, anchors only in the block's first rows/columns (lanes stay free), none within `road_clear` of a road, inside a settlement's reserved area or within `poi_clear` of a POI; deterministic by `rng_hash_v` of the tile |

Rules: prop and structure ids must exist in the art manifests / `structures.json` (the stage raises `WorldGenError`
with file and field otherwise). Connectivity and the start-area table are re-checked after dressing (`final_checks`).

## Changelog
| Schema | Step | Change |
|---|---|---|
| 1 | 11 | created |
