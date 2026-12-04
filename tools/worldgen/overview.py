"""overview.py — world_overview.png (Step 10): terrain colours (mean of each terrain's summer base tile, i.e. the
ART_BIBLE ramps), hill shading, region borders and labels. Part B adds roads, settlements, POIs and shrines.
"""
from __future__ import annotations

from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw, ImageFont

FEATURE_STYLE = {   # Part B marker styles: kind -> (fill, radius)
    "settlement": ((250, 236, 200), 3), "shrine": ((120, 230, 160), 2), "poi": ((230, 120, 90), 2),
    "camp": ((220, 60, 60), 2), "start": ((255, 255, 255), 3),
}


def _font(size: int):
    try:
        return ImageFont.load_default(size=size)
    except TypeError:       # very old Pillow
        return ImageFont.load_default()


def render(W, path: Path, scale_div: int = 2, labels: bool = True, features: dict | None = None) -> Path:
    t = W.terrain[::scale_div, ::scale_div]
    h = W.h[::scale_div, ::scale_div].astype(np.float32)
    reg = W.region[::scale_div, ::scale_div]
    rgb = W.T.colours[t].astype(np.float32)
    # hill shading (light from the top-left), land only
    sh = np.zeros_like(h)
    sh[1:-1, 1:-1] = (h[:-2, :-2] - h[2:, 2:])
    shade = np.clip(1.0 + sh * 18.0 * scale_div, 0.6, 1.35)
    water = W.T.water_depth[t] > 0
    shade[water] = 1.0
    rgb *= shade[:, :, None]
    # region borders
    b = np.zeros(reg.shape, dtype=bool)
    b[:, :-1] |= reg[:, 1:] != reg[:, :-1]
    b[:-1, :] |= reg[1:, :] != reg[:-1, :]
    rgb[b] = rgb[b] * 0.35 + np.array([20, 16, 24], dtype=np.float32) * 0.65
    img = Image.fromarray(np.clip(rgb, 0, 255).astype(np.uint8))
    dr = ImageDraw.Draw(img)
    # rivers are 1-3 tiles wide: draw their polylines so they stay visible at 1 px = 2 tiles
    rc = tuple(int(v) for v in W.T.colours[W.T.index["deep_water"]])
    for r in getattr(W, "rivers", []):
        pts = [(x / scale_div, y / scale_div) for x, y in r["points"]]
        if len(pts) >= 2:
            dr.line(pts, fill=rc, width=max(1, (r["width_max"] + scale_div - 1) // scale_div))
    if features:
        rcol = {"cobble": (236, 228, 210), "dirt": (226, 190, 120)}
        for e in sorted(features.get("_roads", []), key=lambda e: e["class"] == "cobble"):
            pts = [(x / scale_div, y / scale_div) for x, y in e["polyline"]]
            if len(pts) >= 2:
                dr.line(pts, fill=rcol[e["class"]], width=2 if e["class"] == "cobble" else 1)
        for kind in ("poi", "camp", "shrine", "settlement", "start"):
            col, rad = FEATURE_STYLE.get(kind, ((255, 0, 255), 2))
            for pt in features.get(kind, []):
                x, y = pt[0], pt[1]
                rr = rad + (pt[2] - 1 if len(pt) > 2 else 0)
                px, py = x / scale_div, y / scale_div
                if kind == "shrine":
                    dr.polygon([(px, py - rr - 1), (px + rr + 1, py), (px, py + rr + 1), (px - rr - 1, py)],
                               fill=col, outline=(13, 10, 17))
                elif kind == "start":
                    dr.rectangle([px - rr, py - rr, px + rr, py + rr], outline=col)
                else:
                    dr.ellipse([px - rr, py - rr, px + rr, py + rr], fill=col, outline=(13, 10, 17))
    if labels:
        font = _font(max(10, 26 // scale_div + 4))
        S = W.size
        for i, r in enumerate(W.regions):
            ys, xs = np.nonzero(W.region[::8, ::8] == i + 1)
            if ys.size == 0:
                continue
            cx, cy = float(np.median(xs)) * 8 / scale_div, float(np.median(ys)) * 8 / scale_div
            text = f"{r['name']} ({r['levels'][0]}-{r['levels'][1]})"
            bb = dr.textbbox((0, 0), text, font=font)
            tw, th = bb[2] - bb[0], bb[3] - bb[1]
            x0 = min(max(4, cx - tw / 2), S / scale_div - tw - 4)
            y0 = min(max(4, cy - th / 2), S / scale_div - th - 4)
            dr.text((x0, y0), text, font=font, fill=(240, 236, 228), stroke_width=2, stroke_fill=(13, 10, 17))
        if getattr(W, "start_xy", None):
            sx, sy = W.start_xy
            dr.rectangle([sx / scale_div - 3, sy / scale_div - 3, sx / scale_div + 3, sy / scale_div + 3],
                         outline=(255, 255, 255))
    path.parent.mkdir(parents=True, exist_ok=True)
    img.save(path, optimize=False)
    return path
