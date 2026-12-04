# System: world generator (Step 10, Python, offline)

Tools: `tools/worldgen/` (`generate.py`, `validate.py`, `read_world.py`, `selftest.py` + modules). Inputs:
`design/world_blueprint.json` (`docs/schemas/world_blueprint.md`), `design/world_overrides.json`. Outputs:
`datafiles/world/overworld.bin` (`docs/schemas/world_bin.md`), `datafiles/world/world_meta.json`
(`docs/schemas/world_meta.md`), `tools/out/world_overview.png`, `tools/out/world_report.md`. The game (Step 11) only loads
the outputs; they are committed and are the source of truth (do not regenerate casually after a NumPy/zlib upgrade).

## Design (≤ 20 lines, written before the code)
1. **Stages (data flow, each a function of the previous arrays + its own RNG):** load + validate blueprint/overrides →
   `regions` (polygons rasterised with Pillow, unpainted tiles → weighted nearest seed point, then the whole map is
   resampled through a noise displacement of ≈ `regions.border_warp` tiles) → `fields` (height, moisture, patch, detail:
   separable value-noise fBm, domain-warped; per-region elevation/relief/moisture blurred across borders) → `sea`
   (warped sea polygons pull the height under `sea.level`) → `hydro` on a 4× coarse grid (priority-flood depression fill
   with ε, D8 flow, accumulation) → `lakes` (filled-minus-height upsampled bilinearly, thresholded) → `rivers` (sources
   by height × moisture, steepest descent on the filled grid to sea/lake/another river, Chaikin-smoothed polyline drawn
   at full resolution, width 1→3 by upstream length, 4-connected, shallow fords every ≤ `rivers.ford_spacing`) →
   `biomes` (each region's ordered rules over h/m/patch/detail) → `coast` (beach terrain per region) → `cliffs`
   (terrace contours where slope > threshold; ramps where a noise-warped 24-tile lattice crosses them) → `border`
   (24-tile solid band: deep water / cliff / void_abyss) → `connect` (4-connected labelling, breach cliffs between land
   pockets and the main component) → Part B features → overrides → final checks → write bin, meta, PNG, report.
2. **Determinism:** every stage uses `numpy.random.Generator(PCG64(s))`, `s` = first 8 bytes (LE) of
   SHA-256(`"<seed>:<stage>"`); no `hash()`, no unseeded `random`, dicts/sets sorted before use; region order = blueprint
   order. Same seed + blueprint + NumPy + zlib → byte-identical `overworld.bin`. zlib level is fixed (6); another zlib
   build may compress differently (layers equal, file hash not), so the report records Python/NumPy/Pillow/zlib.
3. **Memory:** 2048² float32 = 16 MiB per field; peak ≈ 8 live fields + int32 labels ≈ 150 MiB; output layers 8 B/tile
   = 32 MiB; hydrology on 512² (1 MiB per field). Nothing per-tile goes through Python loops except cliff/river lists.
4. **A\* (Part B):** coarse A* (heapq, octile heuristic) on the 4× downsampled cost grid (`move_cost`, deep water
   impassable, shallow ×4, existing road ×0.3), then full-resolution A* restricted to a ±8-tile corridor around it.
5. **Failure modes (exit 1, message names file/region/field):** blueprint field missing or out of range; polygon
   outside the map; region with no tiles or below `regions.min_area`; region whose land is < `connect.min_reachable`
   reachable after cliff breaching (disconnected region); start seed not on the main component; an override that
   breaks connectivity or constraints (re-checked after overrides, names the override index); unknown terrain id.

## Stage notes
- Regions: id = 1-based index in the blueprint `regions` list (u8 `region` layer); every tile has a region (sea too).
- Heights `h`: sea level = 0, land ≈ 0..1; `height` layer = `clip((h + 0.35) / 1.35, 0, 1) · 255` (minimap shading).
- Coarse hydrology factor 4 (512² grid): the priority flood runs ≈ 262 k heap operations in Python (≈ 1–2 s).
- Variant layer = a per-4×4-block byte from `rng_hash(x>>2, y>>2, seed)` (any byte is valid; Step 08 hashes it again).

## Budgets
Part A < 2 min (≈ 14 s), full build ≤ 5 min (≈ 32 s) on a mid-range PC. Measured timings are in each `world_report.md`.

## Part A results (2026-12-04, seed 1337)
- `overworld.bin` SHA-256 `fc49e082d37288e70e10e5d2a631b318b53927463ec9e98cc5f6f5ec03b9802e` (2,301,066 B); identical on
  a second run; seed 1338 → different hash and map. Python 3.15.2, NumPy 2.5.5, Pillow 13.0.0. ≈ 14 s per build.
- 17 regions in the bible's positions, sea on the E/SE coasts, 14–15 lakes, 16 rivers (≈ 288 fords; the main trunks
  reach the sea, the rest end in lakes or join), 24-tile border band, connectivity PASS (0 tiles breached).
- Preview iterations: (1) 103 lakes, rivers all ending in lakes → added `drain_rise` (land rises away from the sea),
  stronger `lakes.min_depth`, `max_area`, `max_count`; rivers drawn as polylines on the preview. (2) Ironvein all snow
  after the drain slope → snow/rock thresholds raised; straight coast → `coast_warp` 100; straight region edges →
  `macro_warp` (3 octaves). (3) Brookfen too wet → pond rule narrowed.

## Part B results (2026-12-04, seed 1337)
- `overworld.bin` SHA-256 `d10e88ac3bdf60d3f1b316725ca10a3fe01854e2d8c99e9649d899b9fc86b469` (2,313,334 B, flags 3);
  identical on a second run; seed 1338 builds and passes every check. ≈ 32 s per full build (settlements 4 s, roads
  6 s, POIs + zones 8 s).
- 35 settlements (1/5/9/12/8); roads 83 nodes (48 junctions), 143 edges, 12,729 tiles (cobble 3,710), 28 fords, one
  network; POIs: 60 dungeons, 12 camps, 34 ruins, 88 nests (dens, graveyards, nests), 40 shrines (≥ 151 apart);
  131 resource zones (ore 49, herbs 51, fishing 31), 682 resource props; 394 spawn zones, every level 1–100 in ≥ 3.
- Start area: Gallows Hill 10.4 tiles from Mournvale on a local height maximum; Hollow Crypt 153.7; Halvern 687 road
  tiles / 549 straight; 8 first zones (levels ≤ 3) all 60–150 from Mournvale; 0 unreachable tiles.
- Warnings (non-fatal, in the report): Heartlands spacing relaxed ×0.85 for 3 settlements; camps in Saltcoast,
  Heartlands and Bonefields placed without the road-distance rule; ore 2/3 in Brookfen and Sunken Marsh; fishing 1/2
  Ashen Wastes, 0/2 Drowned Coast (too little shallow water within reach).

## Part B stage notes
- Settlements: coarse-grid site scoring; a site needs ≥ `site_buildable_min` dry passable land and ≥ 92 % inside the
  region (dry passable, not `buildable`: Ironvein is rock); score = flatness + water bonus + buildable share + noise,
  + `near` bias for named ones. Blue-noise per tier; relaxes spacing ×0.85 (warning) before failing. Halvern must also
  pass a road-length probe. Footprint = `reserved_rect` (no objects/POIs/zones); square = road terrain.
- Roads: edge plan = MST + k nearest + capital↔cities + Mournvale–Halvern; cobble first. Coarse A* (4×; cells > 80 %
  blocked are impassable) then refinement in a ±8 corridor (×4, ×16 on failure); existing road ×0.3, ford ×4, slope
  cost. Junctions from per-tile owner arrays; routes split into graph edges.
- Levels: region entrance = its tile nearest Mournvale (Greymoor: Mournvale); POI and zone levels are stratified by
  distance rank from the entrance across the region band. Zones span ±`zone_level_spread`; Greymoor's first zones in
  the 60–150 ring.
- Gallows Hill = highest passable tile at a true distance 8–20, then a cone raises `h` (height/minimap layer only) so
  it is a strict local maximum on any slope (seed 1338 needed this).
- Overrides apply after features, then `final_checks` re-runs on the final world; a failing check writes the PNG and
  report but no bin/meta and exits 1.

## Tools
`generate.py [--seed N] [--part a|b|all] [--out DIR] [--big] [--overrides FILE]` · `validate.py [--fast | --file X |
--truncate-demo]` · `read_world.py [--chunk CX CY [--layer L] | --write-test | --check-test]` · `selftest.py [--fast]`
(10 tests; 5 fast: incl. tier counts, start rows, one road network, levels ≥ 3, no props on roads, override lava rect
applied, unknown terrain names file/index/field, walling Mournvale fails). `check_all` runs `world` (validate --fast)
and `world-selftest` (--fast, slow group).

## Step 11: dressing stage (`dressing.py`, after the Part B features, before the overrides)
Config `design/world_dressing.json` (`docs/schemas/world_dressing.md`, hash in `world_meta.dressing_sha256`). Closes the
three Step 10 `TODO(step-11)` items:
- **Names**: every generic settlement gets a name from its region's pool (35/35 named); `en_world.json` carries
  `world.region.<id>` and `world.settlement.<id>` for the runtime.
- **Buildings and walls baked into the bin** with the Step 09 stamp rules (`tools/structure_defs.py`, same as
  `scr_bld`): 394 buildings (hamlets 4 each), 7,426 wall pieces (palisade / stone, gaps at roads, water, cliffs),
  plus the `maps.json` placements near Mournvale (test house with a door portal to `test_interior`, two cave stairs to
  `test_dungeon`); meta `structures[].baked`, `portals`, `entrances`.
- **Nature scatter**: ~51,700 trees / bushes / boulders / flowers / reeds / gravestones by terrain, one candidate per
  3×3 block (lanes stay free; connectivity and the start-area table re-checked). 67,066 objects in total.
- Meta also gains `object_names` (id → prop name, the runtime remaps by name) and `hashes.overworld_bin_sha1` (whole
  file check at load).
- Seed 1337 build 38.2 s (dressing 4.8 s); `overworld.bin` 2,489,059 B, SHA-256 `43a3d8aa…`.

