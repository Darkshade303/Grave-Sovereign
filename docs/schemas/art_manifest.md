# Schema: art manifest + art index

**Files:** `datafiles/art/<set>_manifest.json` (one per art set), `datafiles/art/index.json` (list of manifests) · **Written by:** `tools/art/build.py` (never by hand) · **Read by:** `asset_init` / `asset_reload` in `scr_asset` through `data_load_json` · **Owner step:** 05 · **Schema version:** 1

Generated outputs are committed and are the source of truth. Hand-made art may replace a set later if it writes the same manifest shape. Determinism: keys sorted, no timestamps, page PNGs saved with fixed settings (`optimize=False`, `compress_level=9`, no metadata); the Pillow/NumPy/zlib versions are recorded in `tools/out/art_build_report.md`, not in the manifest.

## index.json
```json
{ "schema": "art_index", "version": 1,
  "sets": [ { "set": "test", "manifest": "art/test_manifest.json", "group": "test", "preload": true,
              "pages": ["art/test_atlas_0.png"], "mib": 0.0313 } ] }
```
| Field | Type | Meaning |
|---|---|---|
| `set` | string | set name (= `tools/art/sets/<set>.py`) |
| `manifest` | string | path relative to `datafiles/` |
| `group` | string | load group (default: the set name); several sets may share a group |
| `preload` | bool | `true`: loaded at boot; `false`: loaded on `asset_group_request(group)` |
| `pages` | string[] | page PNG paths relative to `datafiles/` |
| `mib` | number | resident page memory, Σ w·h·4 / 2²⁰, rounded to 4 decimals |

**`rigs`** (Step 14, optional): `["art/rig_humanoid.json", ...]` — rig files (paths relative to `datafiles/`, schema `art_rig`). Every layer's `set` must be listed in `sets`. Read by `anim_init`.

## <set>_manifest.json
```json
{
 "schema": "art_manifest", "version": 1, "set": "test", "set_version": 1, "group": "test", "preload": true, "seed": 1009,
 "pages": [ { "file": "art/test_atlas_0.png", "w": 128, "h": 64 } ],
 "frames": [
  { "key": "fx/test_arrow/right", "page": 0, "x": 18, "y": 1, "w": 16, "h": 16, "ox": 8, "oy": 8, "flip": false,
    "anchors": { "cast_point": [7, 1] } },
  { "key": "fx/test_arrow/left", "page": 0, "x": 18, "y": 1, "w": 16, "h": 16, "ox": 8, "oy": 8, "flip": true,
    "mirror_of": "fx/test_arrow/right", "anchors": { "cast_point": [-7, 1] } },
  { "key": "humanoid/test_cloak/idle_down_0", "...": "...", "tint": "cloth_primary" },
  { "key": "tile/test_grass/base", "...": "...", "variant_group": "season", "variant": "spring" }
 ],
 "animations": [ { "key": "fx/test_orb/bounce", "frames": ["fx/test_orb/bounce_0", "..."], "fps": 10, "loop": true,
                   "hit_frames": [0], "events": [ { "frame": 0, "name": "land" } ] } ],
 "tint_slots": ["cloth_primary"],
 "variant_groups": { "season": ["spring", "summer", "autumn", "winter"] },
 "tiles": {}
}
```

### Top level
| Field | Type | Rule |
|---|---|---|
| `schema`, `version` | `"art_manifest"`, 1 | other values: the whole manifest is skipped (ERROR) |
| `set`, `set_version` | string, int | set name; bump `set_version` when a set's keys change meaning |
| `group`, `preload` | string, bool | must equal the index entry |
| `seed` | int | global art seed the set was built with (default 1009) |
| `pages[]` | `{file, w, h}` | 1 ≤ w, h ≤ 2048; page index = position |
| `tint_slots` | string[] | slots a frame's `tint` may name |
| `variant_groups` | `{group: [variant…]}` | first variant = default active variant |
| `tiles` | object | tile / prop metadata: `{}` for plain sets; `kind: "terrain"` or `"nature"` for the Step 07 sets (below) |

### Tiles slot (`tiles`, Step 07)
Full contract and meaning: `docs/systems/terrain_art.md`. Checked by `tools/art/tile_checks.py`.

**`kind: "terrain"`** (sets `terrain_<season>`)
| Field | Type | Rule |
|---|---|---|
| `kind`, `version` | `"terrain"`, 1 | |
| `season`, `seasons` | string, string[] | this atlas's season; all four in order (spring, summer, autumn, winter) |
| `tile_size` | int | 16 |
| `bits` | `{N:1, NE:2, E:4, SE:8, S:16, SW:32, W:64, NW:128}` | neighbour bit values |
| `mask_to_tile` | int[256] | raw 8-bit mask → overlay tile 0..46 (corner bits need both edge bits) |
| `tile_masks` | int[47] | reduced mask of each tile, ascending (tile 0 = 0 = empty) |
| `blend_priority` | string[] | terrain ids low → high; higher terrains overlay lower ones |
| `keys` | `{base, base_anim, edge, edge_anim, foam}` | key templates (`{id}`, `{v}`, `{t}`, `{f}`) |
| `foam` | `{on, neighbours[], frames, fps}` | shoreline foam drawn on `on` next to `neighbours` |
| `terrains.<id>` | object | `terrain_id`, `solid`, `move_cost`, `flammable`, `footstep`, `harvestable`, `water_depth`, `buildable` (the 8 contract fields) + `priority`, `variants`, `weights[]` (sum 1), `frames` (1 or 4), `fps`, `edge_style`, `seasonal`, `snow_cover` |

**`kind: "nature"`** (sets `nature_<season>`)
| Field | Type | Rule |
|---|---|---|
| `kind`, `version`, `season`, `seasons` | as above | |
| `origin` | string | documentation: base point = bottom centre of the footprint |
| `props.<id>` | object | `family`, `footprint` [w,h] tiles, `solid`, `sway`, `harvestable`, `flammable`, `season` (remap table), `states` (`base`, `depleted`, `burnt`), `above` (bool), `above_offset` [dx,dy] (only when `above`), `frames`, `fps` |

Season atlases of one kind must have identical keys, rects, page sizes and `tiles` (except `season`); every frame is
`variant_group: "season"`. The Step 05 GML loader does not read `tiles` yet (the Step 08 terrain renderer will).

### Frame table (`frames[]`, sorted by key, then variant)
| Field | Type | Rule |
|---|---|---|
| `key` | string | `category/name/anim_dir` (+ `_n` frame index), lowercase `[a-z0-9_]`; unique per variant |
| `page`, `x`, `y`, `w`, `h` | int | rect inside the page; size must follow the category rule (ART_BIBLE §4) |
| `ox`, `oy` | int | origin in the *displayed* frame (feet centre for characters, top-left for tiles, centre for fx, base point = bottom centre of the footprint for props) |
| `flip` | bool | `true` = this frame displays its rect mirrored (left = mirror of right) |
| `mirror_of` | string | with `flip`: the source key (same variant); rect must equal the source's |
| `anchors` | `{name: [dx, dy]}` | offsets from the origin; must lie inside the frame; mirrored frames store `-dx` |
| `tint` | string | tint slot; the pixels are tint-grey (ART_BIBLE §7) |
| `variant_group`, `variant` | string, string | both or neither; the variant must be listed in `variant_groups` |

### Animation table (`animations[]`, sorted by key)
| Field | Type | Rule |
|---|---|---|
| `key` | string | `category/name/anim_dir` (unique) |
| `frames` | string[] | frame keys, in play order (variants resolve at runtime) |
| `fps` | number | 0 < fps ≤ 60 (ART_BIBLE §6 timings) |
| `loop` | bool | `false` = plays once and holds the last frame |
| `hit_frames` | int[] | frame indices that fire the `hit` event exactly once per pass |
| `events` | `{frame, name}[]` | named frame events, fired once per pass |

### Rig slot (`rig`, Step 14)
Sets built by the rig renderer (`hero_<layer>`) carry one layer each:
```json
"rig": { "kind": "humanoid_layer", "version": 1, "rig": "humanoid", "rig_file": "art/rig_humanoid.json",
         "layer": "body", "slot": "body", "sub": 0, "tint": "skin", "clips": ["idle", "..."], "hides": [],
         "clip_to": null, "native_left": false, "outline": true, "timeline": true }
```
Only the timeline layer (`timeline: true`, the body) carries `animations[]` (events, hit-frames) and frame `anchors` (`hand_r`, `hand_l`, `head`, `feet`, `cast_origin`). Every layer has a frame per supported clip × direction × frame: `humanoid/<layer>/<clip>_<dir>_<n>`; `left` frames are `flip: true` mirrors of `right`.

## rig_<rig>.json (schema `art_rig`, version 1)
Written by `tools/art/gen_hero.py` / `build.py --set hero`. The runtime reads only this file plus the layer manifests.
| Field | Type | Meaning |
|---|---|---|
| `rig`, `category` | string | rig id, key category (`humanoid`) |
| `frame`, `origin` | `[w, h]`, `[x, y]` | frame size, feet point |
| `directions`, `mirror` | string[], `{left: "right"}` | direction order (index = `anim_dir`), mirrored directions |
| `slots` | string[] | slot ids |
| `order` | `{dir: slot[]}` | draw order per direction (back to front) |
| `z_slots`, `frame_z` | string[], `{slot: {"<clip>_<dir>": int[]}}` | per-frame z of a slot: 0 slot order, 1 behind (just before the body slot), 2 front (after everything) |
| `timeline_layer`, `anchors` | string, string[] | layer with animations / anchors; anchor names |
| `clips` | `{name: {frames, fps, loop, hold, hit_frames[], events[{frame, name, ...}]}}` | events may carry extra fields (`foot`) |
| `layers` | `{id: {set, slot, sub, tint, clips[], hides[], native_left}}` | `hides` apply only in clips the hiding layer is drawn in |
| `tint_slots`, `key_format` | string[], string | `"humanoid/{layer}/{clip}_{dir}_{frame}"` |

## Failure modes (runtime, never a crash)
| Problem | Result |
|---|---|
| `index.json` missing or invalid | WARN, no art: every key draws the magenta placeholder |
| manifest listed but missing/invalid/wrong schema | ERROR (file name), that set's keys are missing |
| bad frame or animation row (validator) | ERROR `file :: key :: message`, row skipped, valid rows load |
| page PNG missing or `sprite_add` fails | WARN once for the page; its frames draw the placeholder, one log line per key on first draw |
| page size differs from the manifest | WARN, the page is used anyway (frames outside it are skipped) |
| duplicate key (same variant) across sets | ERROR, the first set to load wins |
| `mirror_of` missing / not the same rect | ERROR, frame skipped |
| key asked for but not in any manifest | magenta 16×16 placeholder, one log line per key |
| key in a lazy group that is not loaded yet | **pending**: draws nothing, logs nothing, counted (`asset_pending`) |

Offline, `tools/art/validate.py` reports the same problems before the game sees them (plus palette adherence and the ART_BIBLE palette sync).

## Changelog
| Version | Step | Change |
|---|---|---|
| 1 | 05 | created |
| 1 | 07 | `tiles` slot filled for `kind` terrain / nature (sets `terrain_*`, `nature_*`); category `prop`; prop origin rule |
| 1 | 09 | `tiles.kind` `structures` (sets `structures_<culture>`, `furniture`, `props_outdoor`): `tiles.props` (+ `family`, `culture`, `state`, `base_of`), `tiles.floors` (floor terrains, appended after the base terrains, flag interior, no overlays), `tiles.roofs`, `tiles.doors`; category `structure` (`structure/<id>/roof[_m]`, `structure/<c>_door/<face|h|v>_<0|1|2|locked>`); wall pieces 16×16 origin (8, 16); see `docs/systems/structures.md` |
| 1 | 14 | index `rigs`; manifest `rig` slot (`kind: humanoid_layer`); rig file schema `art_rig` v1 (`rig_humanoid.json`); one set per hero layer (`hero_<layer>`) |

**Step 17 slots:** `font` (font set: glyph metrics) and `ui` (ui set: 9-slices, slots, bars, cursors, icons) — `docs/schemas/font_manifest.md`.
