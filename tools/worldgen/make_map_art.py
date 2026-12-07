"""make_map_art.py — the shipped world map picture (Step 36).

Reads datafiles/world/overworld.bin + world_meta.json and the summer terrain art (tile colours), and writes
datafiles/world/world_map.png: 512x512 px (1 px = 4x4 tiles), snapped to the ART_BIBLE master palette, with hill
shading, a dark coastline, rivers and roads. A 2x preview goes to tools/out/world_map_preview.png.
Deterministic: no random numbers. The Step 10 overview PNG is only a preview and is not shipped.

Usage (PowerShell, any folder):
    python tools\\worldgen\\make_map_art.py            write the map + preview
    python tools\\worldgen\\make_map_art.py --check    fail if the committed PNG differs from a fresh render
"""
from __future__ import annotations

import argparse
import json
import platform
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
sys.path.insert(0, str(HERE.parent / "art"))

import numpy as np  # noqa: E402
import PIL  # noqa: E402
from PIL import Image, ImageDraw  # noqa: E402

import binfile  # noqa: E402
from common import BIN_PATH, ROOT, TerrainTable, WorldGenError  # noqa: E402
from palette import load_palette  # noqa: E402

OUT_PATH = ROOT / "datafiles" / "world" / "world_map.png"
PREVIEW_PATH = ROOT / "tools" / "out" / "world_map_preview.png"
META_PATH = ROOT / "datafiles" / "world" / "world_meta.json"
SCALE = 4                      # tiles per map pixel


def _blocks(a: np.ndarray) -> np.ndarray:
    """(H, W, ...) -> mean over SCALE x SCALE blocks."""
    h, w = a.shape[0] // SCALE, a.shape[1] // SCALE
    return a.reshape((h, SCALE, w, SCALE) + a.shape[2:]).mean(axis=(1, 3))


def _snap(rgb: np.ndarray, pal_rgb: np.ndarray) -> np.ndarray:
    """Nearest master-palette colour per pixel (weighted RGB distance), done on the unique colours only."""
    flat = np.clip(np.rint(rgb), 0, 255).astype(np.int64).reshape(-1, 3)
    uniq, inv = np.unique(flat, axis=0, return_inverse=True)
    weights = np.array([3, 4, 2], dtype=np.int64)
    dist = (((uniq[:, None, :] - pal_rgb[None, :, :].astype(np.int64)) ** 2) * weights).sum(axis=2)
    return pal_rgb[np.argmin(dist, axis=1)][inv.reshape(-1)].reshape(rgb.shape).astype(np.uint8)


def render() -> Image.Image:
    wf = binfile.WorldFile(BIN_PATH)
    L = wf.full_layers()
    meta = json.loads(META_PATH.read_text(encoding="utf-8-sig"))
    table = TerrainTable()
    names = meta.get("terrain_ids") or table.names
    colours = np.zeros((256, 3), dtype=np.float32)
    water_t = np.zeros(256, dtype=bool)
    for i, name in enumerate(names):
        j = table.index.get(name)
        if j is not None:
            colours[i] = table.colours[j]
            water_t[i] = table.water_depth[j] > 0
    terrain = L["terrain"]
    water_frac = _blocks(water_t[terrain].astype(np.float32))
    water = water_frac >= 0.5
    rgb = _blocks(colours[terrain])
    h = _blocks(L["height"].astype(np.float32))
    slope = np.zeros_like(h)
    slope[1:-1, 1:-1] = h[:-2, :-2] - h[2:, 2:]                   # light from the top-left
    shade = np.clip(1.0 + slope / 40.0, 0.7, 1.3)
    shade[water] = 1.0
    rgb *= shade[:, :, None]
    pal = load_palette()
    pal_rgb = np.array(sorted(pal.rgb_set()), dtype=np.uint8)
    out = _snap(rgb, pal_rgb)
    # coastline: land pixels that touch water are darkened one step
    pad = np.pad(water, 1, mode="edge")
    near = pad[:-2, 1:-1] | pad[2:, 1:-1] | pad[1:-1, :-2] | pad[1:-1, 2:]
    coast = near & ~water
    out[coast] = _snap(out[coast].astype(np.float32).reshape(-1, 1, 3) * 0.45, pal_rgb).reshape(-1, 3)
    img = Image.fromarray(out)
    draw = ImageDraw.Draw(img)

    def pick(c: tuple[int, int, int]) -> tuple[int, ...]:
        return tuple(int(v) for v in _snap(np.array([[c]], dtype=np.float32), pal_rgb)[0, 0])

    river = pick((83, 140, 179))
    for r in meta.get("rivers", []):
        pts = [(x / SCALE, y / SCALE) for x, y in r["points"]]
        if len(pts) >= 2:
            draw.line(pts, fill=river, width=2 if r.get("width_max", 1) >= 3 else 1)
    road_col = {"cobble": pick((230, 223, 203)), "dirt": pick((187, 143, 85))}
    edges = meta.get("roads", {}).get("edges", [])
    for e in sorted(edges, key=lambda e: (e.get("class") == "cobble", e.get("id", ""))):
        pts = [(x / SCALE, y / SCALE) for x, y in e.get("polyline", [])]
        if len(pts) >= 2:
            draw.line(pts, fill=road_col.get(e.get("class"), road_col["dirt"]), width=1)
    return img


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description="render datafiles/world/world_map.png (Step 36)")
    ap.add_argument("--check", action="store_true", help="compare the committed PNG with a fresh render")
    args = ap.parse_args(argv)
    try:
        img = render()
    except (WorldGenError, binfile.WorldFileError, OSError, ValueError) as ex:
        print(f"FAIL {ex}")
        return 1
    if args.check:
        if not OUT_PATH.exists():
            print(f"FAIL {OUT_PATH.name} missing: run python tools\\worldgen\\make_map_art.py")
            return 1
        same = np.array_equal(np.asarray(Image.open(OUT_PATH).convert("RGB")), np.asarray(img))
        print("world_map.png OK" if same else "FAIL world_map.png is out of date: run python tools\\worldgen\\make_map_art.py")
        return 0 if same else 1
    OUT_PATH.parent.mkdir(parents=True, exist_ok=True)
    img.save(OUT_PATH, optimize=False)
    PREVIEW_PATH.parent.mkdir(parents=True, exist_ok=True)
    img.resize((img.width * 2, img.height * 2), Image.Resampling.NEAREST).save(PREVIEW_PATH)
    print(f"wrote {OUT_PATH.relative_to(ROOT)} {img.width}x{img.height} (1 px = {SCALE}x{SCALE} tiles)")
    print(f"preview {PREVIEW_PATH.relative_to(ROOT)}")
    print(f"python {platform.python_version()}, numpy {np.__version__}, pillow {PIL.__version__}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
