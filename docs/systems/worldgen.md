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
Part A < 2 min, full build ≤ 5 min (mid-range PC). Measured timings are in each `world_report.md`.

## Part A results (2026-12-04, seed 1337)
- `overworld.bin` SHA-256 `fc49e082d37288e70e10e5d2a631b318b53927463ec9e98cc5f6f5ec03b9802e` (2,301,066 B); identical on
  a second run; seed 1338 → different hash and map. Python 3.15.2, NumPy 2.5.5, Pillow 13.0.0. ≈ 14 s per build.
- 17 regions in the bible's positions, sea on the E/SE coasts, 14–15 lakes, 16 rivers (≈ 288 fords; the main trunks
  reach the sea, the rest end in lakes or join), 24-tile border band, connectivity PASS (0 tiles breached).
- Preview iterations: (1) 103 lakes, rivers all ending in lakes → added `drain_rise` (land rises away from the sea),
  stronger `lakes.min_depth`, `max_area`, `max_count`; rivers drawn as polylines on the preview. (2) Ironvein all snow
  after the drain slope → snow/rock thresholds raised; straight coast → `coast_warp` 100; straight region edges →
  `macro_warp` (3 octaves). (3) Brookfen too wet → pond rule narrowed.

## Tools
`generate.py --seed N --part a [--out DIR] [--big]` · `validate.py [--fast | --file X | --truncate-demo]` ·
`read_world.py [--chunk CX CY [--layer L] | --write-test | --check-test]` · `selftest.py [--fast]` (8 tests; 5 fast).
`check_all` runs `world` (validate --fast) and `world-selftest` (--fast, slow group).

## Part B — what is left (TODO(step-10b))
1. Settlements (35; Solenne, Halvern, Mournvale first): site scoring (flat, `buildable`, near water/roads, in region),
   blue-noise spacing per tier, reserved footprint radius, placeholder plot plan (`reserved_rect`, gates, square, road
   entries); objects stay out of footprints.
2. Roads: coarse A* (4× cost grid) + corridor refinement, junction merging (road ×0.3), cobble between tier ≥ 3,
   fords (shallow ×4), graph export (nodes, edges with polyline/length/class/ford flags); write `road_*` terrain.
3. POIs/zones: camps ~12, dungeons ~60, shrines ~40 (≥ 1/region, ≥ 150 apart), ruins, resource zones, nests/dens/
   graveyards, ~400 spawn zones (level by distance from region entrance + noise, levels 1–100 each ≥ 3 zones, none in
   a reserved radius). Optionally props (trees/boulders/cairns) into `object`/`above` with ids from `common.prop_ids`.
4. Start-area guarantees from the blueprint `start` block (Gallows Hill, Hollow Crypt, Halvern road distance, first
   zones) with a PASS/FAIL table in the report.
5. Overrides (`world_overrides.json`) applied last; constraints + connectivity re-run; failures exit 1 naming the
   override (acceptance tests 6 and 10).
6. Meta lists filled + `world_meta.md` fields; report sections (level histogram, start table); overview markers
   (`overview.FEATURE_STYLE`); selftest: tier counts, roads connect all settlements, start constraints, overrides;
   `--part b|all` (currently exit 1 with TODO(step-10b)); `flags` bit 1 (+ bit 2 with overrides).
