"""Art sets `terrain_spring|summer|autumn|winter` (Step 07): the terrain kit, one atlas per season.

Built with `python tools/art/build.py --set terrain`. Every frame carries variant_group "season" + its season, so all
four atlases have identical keys and layout and the runtime swaps them with asset_set_variant("season", s).
Keys (docs/systems/terrain_art.md):
  tile/<id>/base_<v>            base fill variant v (0..7), 16x16 opaque
  tile/<id>/base_<v>_f<k>       animated terrains (deep_water, shallow_water, lava), frame k (0..3)
  tile/<id>/edge_<t>            blob-47 overlay tile t (0..46; 0 is empty and never drawn)
  tile/<id>/edge_<t>_f<k>       animated overlays
  tile/foam/edge_<t>_f<k>       shoreline foam on shallow_water
The manifest `tiles` slot carries mask_to_tile, blend_priority and the 8 metadata fields per terrain.
"""
from __future__ import annotations

import blob47
import gen_terrain
import terrain_defs as TD
from atlas import Frame

SETS = [{"name": f"terrain_{s}", "group": "terrain", "preload": True, "version": 1, "tint_slots": []}
        for s in TD.SEASONS]
TILES_VERSION = 1

KEYS = {"base": "tile/{id}/base_{v}", "base_anim": "tile/{id}/base_{v}_f{f}", "edge": "tile/{id}/edge_{t}",
        "edge_anim": "tile/{id}/edge_{t}_f{f}", "foam": "tile/foam/edge_{t}_f{f}"}


def tiles_doc(season: str, terrain_ids: list[str] | None = None) -> dict:
    """The manifest `tiles` slot. terrain_ids = subset (selftests only): priorities are re-indexed over the subset."""
    use = [t for t in TD.TERRAINS if terrain_ids is None or t["id"] in terrain_ids]
    terrains = {}
    for i, t in enumerate(use):
        tid = t["id"]
        terrains[tid] = {
            "terrain_id": tid, "priority": i,
            "solid": bool(t["solid"]), "move_cost": float(t["move_cost"]), "flammable": float(t["flammable"]),
            "footstep": t["footstep"], "harvestable": t["harvestable"], "water_depth": int(t["water_depth"]),
            "buildable": bool(t["buildable"]),
            "variants": TD.VARIANTS, "weights": list(TD.VARIANT_WEIGHTS),
            "frames": TD.ANIM_FRAMES if tid in TD.ANIM_FPS else 1, "fps": TD.ANIM_FPS.get(tid, 0),
            "edge_style": t["edge"], "seasonal": t["season"] is not None,
            "snow_cover": bool(t["snow"]),
        }
    return {
        "kind": "terrain", "version": TILES_VERSION, "season": season, "seasons": list(TD.SEASONS),
        "tile_size": 16, "bits": dict(blob47.BITS),
        "mask_to_tile": blob47.mask_to_tile(), "tile_masks": blob47.tile_masks(),
        "blend_priority": [t["id"] for t in use], "keys": dict(KEYS),
        "foam": {"on": TD.FOAM["on"], "neighbours": [n for n in TD.FOAM["neighbours"] if n in terrains],
                 "frames": TD.FOAM["frames"],
                 "fps": TD.FOAM["fps"]},
        "terrains": terrains,
    }


def season_frames(kit: gen_terrain.KitArt, season: str, pal) -> list[Frame]:
    frames: list[Frame] = []
    for t in TD.TERRAINS:
        if t["id"] not in kit.terrains:
            continue
        art = kit.terrains[t["id"]]
        lut = gen_terrain.season_lut(pal, t, season)
        anim = art.frames > 1
        for v, fr in enumerate(art.bases):
            for k, cv in enumerate(fr):
                key = f"tile/{t['id']}/base_{v}" + (f"_f{k}" if anim else "")
                frames.append(Frame(key, gen_terrain.remap(cv, lut), 0, 0, variant_group="season", variant=season))
        for i, fr in enumerate(art.edges):
            for k, cv in enumerate(fr):
                key = f"tile/{t['id']}/edge_{i}" + (f"_f{k}" if anim else "")
                frames.append(Frame(key, gen_terrain.remap(cv, lut), 0, 0, variant_group="season", variant=season))
    for i, fr in enumerate(kit.foam):
        for k, cv in enumerate(fr):
            frames.append(Frame(f"tile/foam/edge_{i}_f{k}", cv, 0, 0, variant_group="season", variant=season))
    return frames


def build_sets(global_seed: int, pal, seed_fn, terrain_ids: list[str] | None = None) -> list[dict]:
    kit = gen_terrain.build_kit(pal, seed_fn, terrain_ids)
    out = []
    for s, meta in zip(TD.SEASONS, SETS):
        out.append({"set": meta, "frames": season_frames(kit, s, pal), "anims": [], "tiles": tiles_doc(s, terrain_ids),
                    "variant_groups": {"season": list(TD.SEASONS)}})
    return out


def previews(built: list, pal, out_dir) -> None:
    import terrain_preview
    terrain_preview.write_terrain_previews(built, pal, out_dir)


def preview_frames(pal, seed_fn, season: str, terrain_ids: list[str]) -> dict:
    """RGBA terrain frames {key: (arr, (0, 0))} for other modules' previews (built in memory, never packed)."""
    kit = gen_terrain.build_kit(pal, seed_fn, terrain_ids)
    return {f.key: (f.canvas.to_rgba(pal), (0, 0)) for f in season_frames(kit, season, pal)}
