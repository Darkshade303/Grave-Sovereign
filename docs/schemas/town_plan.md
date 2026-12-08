# Schema: `town_plan`
`datafiles/world/town_plans/<town_id>.json` + `index.json` (written by `town_planner.py`). Tiles are overworld tiles.
- `id`, `art_culture`, `rect` [x, y, w, h], `centre`, `gates`, `neighbours [{id, dist}]`
- `roads[] {id, min_tier, surface_by_tier[5], runs [[x, y, length]]}`
- `walls[] {min_tier, style_by_tier {"3": "frontier", ...}, runs, gates}`
- `plots[] {id, type, pos, w, h, facing, door [x, y] (tile in front; null for lamps), district, min_tier, pinned,
  chain [{tier, dx, dy, structure | paint + w, h, props}]}`
- `anchors[] {id, kind gate_post|patrol_post|well|stall|field|dock|shelter|bench|lamp, pos, facing, min_tier}`
- `index.json`: `{schema, world_meta_sha256, towns [{id, sha256, plots_by_tier}]}`
