# System: terrain and nature art (Step 07)

Contract between the Python generators (`tools/art/`) and the GML terrain renderer (Step 08) / world gen (Step 10) /
props (Steps 11+). Everything here is data in the manifests (`tiles` slot, `docs/schemas/art_manifest.md`); GML never
hard-codes terrain ids, priorities or masks. Python mirror of the draw rules: `tools/art/tile_render.py`.

## Sets and files
| Set (one per season) | Group | Content | Page |
|---|---|---|---|
| `terrain_spring` / `_summer` / `_autumn` / `_winter` | `terrain` (preload) | 23 terrains × 8 base variants (animated: × 4 frames) + 47 overlay tiles each + foam 47 × 4 | 1 × 1024² (4 MiB) each |
| `nature_spring` / `_summer` / `_autumn` / `_winter` | `nature` (preload) | 59 props: base / above / depleted / burnt (+ 2 animated ripples) | 1 × 512×256 (0.5 MiB) each |

- All four atlases of a kind have **identical keys, rects and metadata** (only `tiles.season` differs); every frame is
  `variant_group: "season"`, `variant: <season>`; every manifest declares `variant_groups.season = [spring, summer, autumn, winter]`.
  Runtime: `asset_set_variant("season", "winter")` swaps both kinds; the chunk renderer re-bakes progressively (Step 08).
- Build: `python tools\art\build.py --set terrain` (≈ 7 s) and `--set nature` (≈ 2 s); both deterministic
  (same seed → same SHA-256). Generators: `blob47.py`, `terrain_defs.py` (config), `gen_terrain.py`, `gen_nature.py`,
  `sets/terrain.py`, `sets/nature.py`; checks `tile_checks.py`; previews `terrain_preview.py`, `nature_preview.py`.
- Previews (`tools/out/`, git-ignored): `terrain_tiles.png`, `terrain_edges.png`, `terrain_transitions.png` (4×, every
  pair), `terrain_seamless.png`, `terrain_seasons.png`, `terrain_{deep_water,shallow_water,lava}.gif`, `nature_props.png`,
  `nature_seasons.png`, `nature_ripples.gif`.

## Keys
| Key | Meaning |
|---|---|
| `tile/<id>/base_<v>` | base fill variant v (0..7), 16×16, opaque, origin (0,0) |
| `tile/<id>/base_<v>_f<k>` | animated terrains (deep_water, shallow_water, lava): frame k (0..3) |
| `tile/<id>/edge_<t>` (`_f<k>`) | overlay tile t (0..46) of terrain id drawn **over a lower terrain**; binary alpha; t = `mask_to_tile[mask]` |
| `tile/foam/edge_<t>_f<k>` | shoreline foam on shallow_water, 47 × 4 frames, 3 fps |
| `prop/<id>/base` | prop body (tree trunk); origin = base point = bottom centre of the footprint; y-sorted with entities |
| `prop/<id>/above` | canopy / mushroom cap: draw after entities at (x, y + `above_offset[1]`); origin = its bottom edge on the trunk column |
| `prop/<id>/depleted`, `prop/<id>/burnt` | harvested / charred state (generator operations on the base drawing, never hand-drawn) |
| `prop/fishing_ripple_<n>/base_<k>` + animation `prop/fishing_ripple_<n>/base` | 4 frames, 6 fps, loop; the animation is declared in `nature_summer` only (animation keys are global in the runtime, frame keys are per season; its frames resolve to the active season) |

## Blob-47 bitmask
Neighbour bits of a cell: **N=1, NE=2, E=4, SE=8, S=16, SW=32, W=64, NW=128** (bit set = that neighbour is the higher
terrain H being drawn). A corner bit counts **only when both edge bits beside it are set** (`blob47.reduce`), so 256 raw
masks fall into 47 shapes. Examples: E+S = 4+16 = **20**; E+S+SE = **28**; S+SE without E → SE dropped → **16**.
`tiles.mask_to_tile` (256 ints) maps a raw mask straight to the tile index; `tiles.tile_masks` lists the 47 reduced masks
in tile order (ascending; tile 0 = mask 0 = empty frame, draw nothing). Every shape is assembled from **one** NE-quadrant
definition by mirroring into NW/SE/SW, so the 47 tiles are consistent by construction.

## Draw rules (Step 08 implements these in GML; `tile_render.render` is the reference)
Per cell, in order:
1. **Base**: variant picked by a stable position hash with `weights` (any stable pick is valid; the preview uses
   `rng_hash(x, y, salt)`). Animated terrains: frame = floor(time × fps) mod 4.
2. **Foam** (cell is `foam.on` = shallow_water): mask of neighbours whose terrain is in `foam.neighbours` → foam tile, frame by phase.
3. **Overlays**: for every distinct terrain H among the 8 neighbours with **higher priority** than the cell, in
   **ascending priority**: mask = neighbours whose priority is **≥ H** → `tile/H/edge_<mask_to_tile[mask]>` (tile 0 skipped).
   (Step 08 changed this from "exactly H": H's edge now continues under the higher overlays drawn after it, so no gap
   opens where three terrains meet. `tile_render.py` and the GML renderer (`MAP_OVERLAY_GE`) both use ≥.)
   Lower-priority neighbours draw nothing (the higher terrain always owns the transition).
4. Props: `base` at the base point; `above` in the ABOVE pass. Step 08 bakes `base` into the chunk surface (ground part;
   animated props drawn per frame) and draws `above` over entities; y-sorting trunks against actors is a later
   decision (Step 15/16) if trunks must hide actors.

**Blend order** (`tiles.blend_priority`, low → high; index = `priority`): void_abyss, deep_water, shallow_water, lava,
mud_swamp, sand, dirt, ash, scorched, cursed_ground, graveyard, farmland, forest_floor, grass_dry, moor_heather,
grass_lush, meadow, snow, ice, rock, cliff, road_dirt, road_cobble.

## Terrain metadata (manifest `tiles.terrains.<id>`; the 8 contract fields + art fields)
Contract fields: `terrain_id` (str), `solid` (bool), `move_cost` (float > 0, multiplier), `flammable` (0..1),
`footstep` (stone|water|ash|mud|sand|dirt|bone|grass|snow|gravel), `harvestable` ("" or wood|herb|bone|ore_*),
`water_depth` (0 none, 1 shallow, 2 deep), `buildable` (bool). Art fields: `priority`, `variants`, `weights`
(sum 1: 0.30 0.20 0.15 0.12 0.08 0.07 0.05 0.03), `frames`, `fps`, `edge_style`, `seasonal`, `snow_cover`.

| # | terrain_id | solid | move_cost | flammable | footstep | harvestable | water_depth | buildable | edge | season | snow | frames/fps |
|---|---|---|---|---|---|---|---|---|---|---|---|---|
| 0 | `void_abyss` | true | 1 | 0 | stone | — | 0 | false | chips | — | — | 1 |
| 1 | `deep_water` | true | 1 | 0 | water | — | 2 | false | ripples | — | — | 4 / 3 |
| 2 | `shallow_water` | false | 1.5 | 0 | water | — | 1 | false | ripples | — | — | 4 / 3 |
| 3 | `lava` | true | 1 | 0 | ash | — | 0 | false | chips | — | — | 4 / 4 |
| 4 | `mud_swamp` | false | 1.6 | 0 | mud | — | 0 | false | ripples | — | yes | 1 |
| 5 | `sand` | false | 1.25 | 0 | sand | — | 0 | true | ripples | — | yes | 1 |
| 6 | `dirt` | false | 1 | 0 | dirt | — | 0 | true | ripples | — | yes | 1 |
| 7 | `ash` | false | 1.1 | 0 | ash | — | 0 | true | ripples | — | yes | 1 |
| 8 | `scorched` | false | 1 | 0 | ash | — | 0 | true | chips | — | yes | 1 |
| 9 | `cursed_ground` | false | 1 | 0 | bone | — | 0 | false | chips | — | yes | 1 |
| 10 | `graveyard` | false | 1 | 0 | dirt | bone | 0 | false | tufts | — | yes | 1 |
| 11 | `farmland` | false | 1 | 0.5 | dirt | — | 0 | true | tufts | grass | yes | 1 |
| 12 | `forest_floor` | false | 1 | 0.6 | grass | — | 0 | true | tufts | grass | yes | 1 |
| 13 | `grass_dry` | false | 1 | 0.8 | grass | — | 0 | true | tufts | grass | yes | 1 |
| 14 | `moor_heather` | false | 1 | 0.7 | grass | — | 0 | true | tufts | grass | yes | 1 |
| 15 | `grass_lush` | false | 1 | 0 | grass | — | 0 | true | tufts | grass | yes | 1 |
| 16 | `meadow` | false | 1 | 0.5 | grass | — | 0 | true | tufts | grass | yes | 1 |
| 17 | `snow` | false | 1.3 | 0 | snow | — | 0 | true | drifts | — | — | 1 |
| 18 | `ice` | false | 1 | 0 | snow | — | 0 | false | drifts | — | — | 1 |
| 19 | `rock` | false | 1 | 0 | gravel | — | 0 | false | chips | — | yes | 1 |
| 20 | `cliff` | true | 1 | 0 | stone | — | 0 | false | chips | — | yes | 1 |
| 21 | `road_dirt` | false | 0.8 | 0 | dirt | — | 0 | false | ripples | — | yes | 1 |
| 22 | `road_cobble` | false | 0.8 | 0 | stone | — | 0 | false | chips | — | yes | 1 |

Edge character per style: **tufts** (grass blades and scatter beyond the band, dark rim), **ripples** (smooth wet band,
dark rim), **drifts** (soft smooth band, shadow rim), **chips** (broken stone chips, outline rim). Overlay texture = the
higher terrain's base_0 at the same pixels, so an overlay blends into the H cell next to it.

## Seamless bases
All variants of a terrain frame share one **border ring** (outer 2 px, faded in over rings 0–2) generated from a
toroidal field; details sit only at ring ≥ 1 (anchors ≥ 2). Checks: rings identical across variants; wrap test = the
step across the wrap seam ≤ 1.25 × the worst interior step of any variant + 4 (luminance). Any variant beside any
variant (or itself) tiles without a seam.

## Seasons (remap only; tables in `terrain_defs.SEASON_REMAP`)
Seasonal terrains (grass_lush, grass_dry, meadow, forest_floor, moor_heather, farmland) use the `grass` table. Every
other terrain with `snow_cover` uses the `snow` table in winter only (never both). Water, lava, void, snow, ice: no
remap. Props use their own table (`foliage`, `evergreen`, `grass` or none). Summer = canonical (no remap).
- `grass` / spring: green_1→green_2, green_2→green_3, green_3→green_4, green_4→green_5, gold_1→green_2, gold_2→green_4
- `grass` / autumn: green_0→brown_0, green_2→gold_1, green_3→gold_2, green_4→gold_3, green_5→gold_4, void_2→red_1, void_3→red_2
- `grass` / winter: green_0→shade_1, green_1→shade_2, green_2→frost_moss, green_3→cool_5, green_4→cool_6, green_5→cool_6, gold_1→frost_moss, gold_2→cool_5, gold_3→cool_6, red_3→cool_4, cool_4→cool_5, void_2→shade_3, void_3→shade_4, rust→brown_1, brown_3→cool_5, brown_4→cool_6
- `foliage` / spring: green_1→green_2, green_2→green_3, green_3→green_4, green_4→green_5
- `foliage` / autumn: green_0→brown_0, green_1→brown_1, green_2→rust, green_3→fire_2, green_4→gold_3, green_5→gold_4
- `foliage` / winter: green_0→shade_2, green_1→shade_3, green_2→frost_moss, green_3→shade_4, green_4→cool_5, green_5→cool_6
- `evergreen` / winter: green_2→frost_moss, green_3→cool_5, green_4→cool_6, green_5→cool_6
- `snow` / winter: brown_3→cool_5, brown_4→cool_6, sand_0→cool_5, sand_1→cool_6, linen_1→cool_4, linen_2→cool_5, linen_3→cool_6, shade_4→cool_5, shade_5→cool_6, gold_2→cool_5, gold_3→cool_6, frost_moss→cool_4, green_2→frost_moss, green_3→cool_5, green_4→cool_6

## Nature props (manifest `tiles.props.<id>`)
Fields: `family`, `footprint` [w, h] tiles (base point = bottom centre), `solid`, `sway` (flag only:
`TODO(step-12)` wind sway shader/offset), `harvestable`, `flammable`, `season` (table), `states`, `above`,
`above_offset` [dx, dy] (dy < 0), `frames`, `fps`.

| family | ids | size (px) | footprint | solid | sway | harvestable | flammable | season table | above |
|---|---|---|---|---|---|---|---|---|---|
| tree (tree) | `oak_1`, `oak_2`, `oak_3`, `birch_1`, `birch_2` | 32×52, 36×58, 40×54, 44×60, 48×64 | 1×1 | true | true | wood | 0.6 | foliage | yes |
| tree (pine) | `pine_1`, `pine_2`, `pine_3` | 28×48, 32×56, 36×62 | 1×1 | true | true | wood | 0.7 | evergreen | yes |
| tree (dead) | `dead_tree_1`, `dead_tree_2` | 32×48, 40×52 | 1×1 | true | false | wood | 0.8 | none | — |
| tree (willow) | `swamp_willow_1`, `swamp_willow_2` | 44×52, 48×56 | 1×1 | true | true | wood | 0.4 | foliage | yes |
| tree (mushroom) | `giant_mushroom_1`, `giant_mushroom_2` | 32×40, 36×48 | 1×1 | true | false | herb | 0.2 | none | yes |
| bush (bush) | `bush_1`, `bush_2`, `berry_bush` | 20×16, 20×18, 28×20 | 1×1 | false | false | herb, — | 0.6 | foliage | — |
| boulder (boulder) | `boulder_small`, `boulder_medium`, `boulder_large` | 16×16, 32×32, 48×48 | 1×1, 2×2, 3×3 | true | false | — | 0 | none | — |
| flowers (plants) | `flowers_red`, `flowers_yellow`, `flowers_white`, `flowers_blue`, `flowers_purple`, `flowers_orange` | 16×16 | 1×1 | false | true | — | 0.3 | foliage | — |
| reeds (plants) | `reeds_1`, `reeds_2` | 16×24 | 1×1 | false | true | — | 0.4 | grass | — |
| tall_grass (plants) | `tall_grass_1`, `tall_grass_2` | 16×20 | 1×1 | false | true | — | 0.8 | grass | — |
| thorn_plant (thorn) | `thorn_plant_1`, `thorn_plant_2` | 16×24, 20×28 | 1×1 | true | false | — | 0.3 | none | — |
| log (log) | `log_1`, `log_2` | 24×14, 32×16 | 2×1 | true | false | wood | 0.5 | none | — |
| stump (stump) | `stump_1` | 16×16 | 1×1 | true | false | wood | 0.5 | none | — |
| ore (ore) | `ore_copper_1`, `ore_copper_2`, `ore_iron_1`, `ore_iron_2`, `ore_silver_1`, `ore_silver_2`, `ore_gold_1`, `ore_gold_2`, `ore_mythril_1`, `ore_mythril_2`, `ore_ash_iron_1`, `ore_ash_iron_2` | 16×16, 20×18 | 1×1 | true | false | ore_ash_iron, ore_copper, ore_gold, ore_iron, ore_mythril, ore_silver | 0 | none | — |
| herb (plants) | `herb_patch_1`, `herb_patch_2`, `herb_patch_3` | 16×16 | 1×1 | false | false | herb | 0.4 | foliage | — |
| bones (bones) | `bones_1`, `bones_2` | 16×16, 20×16 | 1×1 | false | false | bone | 0 | none | — |
| bones (skull) | `skull_1` | 16×16 | 1×1 | false | false | bone | 0 | none | — |
| gravestone (grave) | `gravestone_1`, `gravestone_2`, `gravestone_3`, `gravestone_4` | 16×24 | 1×1 | true | false | — | 0 | none | — |
| ripple (ripple) | `fishing_ripple_1`, `fishing_ripple_2` | 16×16 | 1×1 | false | false | — | 0 | none | — |

States by family (operations in `sets/nature.py`): trees depleted = canopy dropped + cut to a 6-px stump; burnt = canopy
dropped + char (tone rank → outline/shade_1–3 + embers) + erode. Bushes depleted = berries → leaf + erode; boulders
depleted = erode + cut (broken); ore depleted = crystals → dull stone; plants depleted = heads cleared + cut; graves
depleted = cut (toppled). Plants have no outline (1-px stems would turn black); herbs get an outlined leaf rosette.

## Budgets
Build < 60 s (terrain ≈ 7 s, nature ≈ 2 s, all 10 sets ≈ 9 s). Preload: 4 × 4 MiB terrain + 4 × 0.5 MiB nature = 18 MiB of
96. Pages ≤ 2048² (terrain 1024², nature 512×256). Runtime draw cost is Step 08's (chunk baking).

## Validators (`tile_checks.py`; run by `build.py` before writing, `validate.py`, `check_all` `art-tiles`)
Palette + 16×16 + atlas size (validate.py); the 8 fields typed; weights; mask_to_tile = blob47; blend_priority; every
base/edge/foam frame present; bases opaque; blob-47 completeness (47 distinct shapes); border consistency between every
compatible mask pair; ring identity + wrap test; animated overlays share one shape; foam frames; props typed + states +
above/offset; season sets: same keys/rects/metadata/page sizes/variant fields. Selftests (`selftest.py`, 9 Step 07 cases):
blob examples, subset build clean + deterministic + seed changes pixels not metadata, planted off-palette pixel,
missing/mistyped field, broken seam (ring + shared-seam wrap), missing overlay + border notch, season-set mismatch,
season scope, nature props (origin, canopy, ripple anim, missing state/field).

## Review / fix log (preview iterations)
| # | Defect seen in the previews | Fix |
|---|---|---|
| 1 | chips/tufts: corner bit did not change the shape (blob tiles identical) | corner fill = uncovered pixels nearest the corner (minus scatter) |
| 2 | wrap test false positives (winter forest_floor, ice) | per-axis seam vs worst interior step across all variants of the frame |
| 3 | lava ring broke when the blended field was rolled | roll the shared and variant fields separately, then blend |
| 4 | checkerboard dither | sharpened Bayer dither |
| 5 | water: crossing-sine square artefacts | single streak wave + noise breaks |
| 6 | lava: Voronoi bands, "boat" shapes | flowing noise + crust detail |
| 7 | cliff dashes too harsh | shade_1 dashes |
| 8 | visible 16-px lattice from a noisy shared ring; then too flat | featureless ring field; raised amplitude and grain |
| 9 | diamond artefacts (gcell 4 experiment) | reverted |
| 10 | winter: grass washed ice-blue (two tables composed), dirt grey | one table per terrain; revised tables |
| 11 | props: tree branches a single stray stick (visible when burnt) | alternating forked branches |
| 12 | ore types hard to tell apart | 5 / 8 vein crystals |
| 13 | winter willow near-black | winter foliage table lifted one step |
| 14 | tall grass / reeds black and season-blind (outline swallowed 1-px stems) | no outline on plants |
| 15 | herb patches invisible | outlined leaf rosette under the stems |
| 16 | F5: `art list` showed `nature_spring/summer/winter` with 2 errors each (duplicate animation key; the loader keys animations globally) | animations only in the canonical set; `validate.cross_set_errors` (build gate + `art` check + selftest) mirrors the loader's cross-set key rules |

## Known limitations
- Faint repetition of variants 0/1 on forest_floor at large scale.
- `edge_0` is an empty frame (kept so tile index = position); `void_abyss` overlays are never drawn (lowest priority).
- Winter dirt/road keep partial snow (tracks stay readable). Props without a season table look the same all year.
- GML side unverified in this step: `reload art` with 8 new sets, `asset_set_variant("season", …)` across 3 season groups.
