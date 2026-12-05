"""atlas.py — frame/animation model, shelf atlas packer, page composer, manifest writer (Step 05).

Manifest schema: docs/schemas/art_manifest.md. Output is deterministic: inputs are sorted before packing, JSON is
written with sorted keys, PNGs use fixed save settings and carry no metadata or timestamps.
"""
from __future__ import annotations

import hashlib
import json
from dataclasses import dataclass, field
from pathlib import Path

import numpy as np
from PIL import Image

from canvas import Canvas
from palette import Palette

MANIFEST_SCHEMA = "art_manifest"
MANIFEST_VERSION = 1
MAX_PAGE = 2048
GUTTER = 1
PNG_SAVE = {"format": "PNG", "optimize": False, "compress_level": 9}   # fixed: same Pillow/zlib -> same bytes


@dataclass
class Frame:
    key: str                                   # category/name/anim_dir[_n]
    canvas: Canvas | None                      # None for mirror frames
    ox: int                                    # origin (feet centre for characters, top-left for tiles)
    oy: int
    anchors: dict[str, tuple[int, int]] = field(default_factory=dict)   # name -> (dx, dy) from the origin
    tint: str | None = None                    # tint slot name; canvas must be a tint canvas
    variant_group: str | None = None
    variant: str | None = None
    mirror_of: str | None = None               # source key (same variant); left = mirror of right

    @property
    def sort_key(self) -> tuple[str, str]:
        return self.key, self.variant or ""


@dataclass
class Anim:
    key: str
    frames: list[str]
    fps: float
    loop: bool = True
    hit_frames: list[int] = field(default_factory=list)
    events: list[tuple[int, str]] = field(default_factory=list)


@dataclass
class Placed:
    frame: Frame
    page: int
    x: int
    y: int
    w: int
    h: int


class PackError(Exception):
    pass


def _pow2(n: int) -> int:
    p = 16
    while p < n:
        p *= 2
    return p


def shelf_pack(sizes: list[tuple[int, int]], page_w: int, page_h: int) -> list[tuple[int, int, int]] | None:
    """Packs rectangles (in the given order) into ONE page with shelves. Returns [(x, y, page=0)] or None."""
    out = []
    x, y, shelf_h = GUTTER, GUTTER, 0
    for w, h in sizes:
        if w + 2 * GUTTER > page_w or h + 2 * GUTTER > page_h:
            return None
        if x + w + GUTTER > page_w:
            x, y = GUTTER, y + shelf_h + GUTTER
            shelf_h = 0
        if y + h + GUTTER > page_h:
            return None
        out.append((x, y, 0))
        x += w + GUTTER
        shelf_h = max(shelf_h, h)
    return out


def pack(frames: list[Frame], max_page: int = MAX_PAGE) -> tuple[list[Placed], list[tuple[int, int]]]:
    """Deterministic shelf packing. Sorted by (-h, -w, key, variant). Single page: the smallest power-of-two size
    that fits (area first, then wider). Otherwise max_page pages filled in order. Returns placements + page sizes."""
    real = sorted(  # tallest first (shelves), ties broken by key so the result never depends on input order
(f for f in frames if f.mirror_of is None), key=lambda f: (-f.canvas.h, -f.canvas.w, f.sort_key))
    if not real:
        return [], []
    sizes = [(f.canvas.w, f.canvas.h) for f in real]
    for w, h in sizes:
        if w + 2 * GUTTER > max_page or h + 2 * GUTTER > max_page:
            raise PackError(f"frame {w}x{h} does not fit a {max_page}x{max_page} page")
    cands = sorted({(a, b) for a in (16, 32, 64, 128, 256, 512, 1024, 2048) for b in (16, 32, 64, 128, 256, 512, 1024, 2048)
                    if a <= max_page and b <= max_page and a >= b // 2 and b >= a // 4},
                   key=lambda s: (s[0] * s[1], max(s) // min(s), -s[0]))     # smallest, then squarest, then wider
    for pw, ph in cands:
        res = shelf_pack(sizes, pw, ph)
        if res is not None:
            return [Placed(f, 0, x, y, f.canvas.w, f.canvas.h) for f, (x, y, _) in zip(real, res)], [(pw, ph)]
    # multi-page: fill max_page pages greedily (shelves), then shrink the last page to a power of two
    placed: list[Placed] = []
    pages: list[tuple[int, int]] = []
    page = 0
    x, y, shelf_h = GUTTER, GUTTER, 0
    used_w = used_h = 0
    for f in real:
        w, h = f.canvas.w, f.canvas.h
        if x + w + GUTTER > max_page:
            x, y = GUTTER, y + shelf_h + GUTTER
            shelf_h = 0
        if y + h + GUTTER > max_page:
            pages.append((max_page, max_page))
            page += 1
            x, y, shelf_h = GUTTER, GUTTER, 0
            used_w = used_h = 0
        placed.append(Placed(f, page, x, y, w, h))
        used_w = max(used_w, x + w + GUTTER)
        used_h = max(used_h, y + h + GUTTER)
        x += w + GUTTER
        shelf_h = max(shelf_h, h)
    pages.append((_pow2(used_w), _pow2(used_h)))
    return placed, pages


def compose_pages(placed: list[Placed], pages: list[tuple[int, int]], pal: Palette) -> list[np.ndarray]:
    arrs = [np.zeros((ph, pw, 4), dtype=np.uint8) for pw, ph in pages]
    for p in placed:
        arrs[p.page][p.y:p.y + p.h, p.x:p.x + p.w] = p.frame.canvas.to_rgba(pal)
    return arrs


def manifest_dict(set_name: str, group: str, preload: bool, seed: int, page_files: list[str],
                  pages: list[tuple[int, int]], placed: list[Placed], frames: list[Frame], anims: list[Anim],
                  tint_slots: list[str], set_version: int, tiles: dict | None = None,
                  declared_vgroups: dict[str, list[str]] | None = None, extra: dict | None = None) -> dict:
    """declared_vgroups: full variant lists for sets that hold only some variants of a group (e.g. one season per
    atlas): the runtime takes the first list it reads, so every season set must declare all four."""
    by_key = {p.frame.sort_key: p for p in placed}
    out_frames = []
    for f in sorted(frames, key=lambda f: f.sort_key):
        rec: dict = {"key": f.key}
        if f.mirror_of is not None:
            src_k = (f.mirror_of, f.variant or "")
            if src_k not in by_key:
                raise PackError(f"{f.key}: mirror_of '{f.mirror_of}' is not a packed frame")
            p = by_key[src_k]
            src = p.frame
            rec.update(page=p.page, x=p.x, y=p.y, w=p.w, h=p.h, flip=True, mirror_of=f.mirror_of,
                       ox=p.w - src.ox, oy=src.oy,
                       anchors={k: [-dx, dy] for k, (dx, dy) in sorted(src.anchors.items())},
                       tint=src.tint)
        else:
            p = by_key[f.sort_key]
            rec.update(page=p.page, x=p.x, y=p.y, w=p.w, h=p.h, flip=False, ox=f.ox, oy=f.oy,
                       anchors={k: [dx, dy] for k, (dx, dy) in sorted(f.anchors.items())}, tint=f.tint)
        if not rec["anchors"]:
            del rec["anchors"]
        if rec.get("tint") is None:
            rec.pop("tint", None)
        if f.variant_group is not None:
            rec["variant_group"] = f.variant_group
            rec["variant"] = f.variant
        out_frames.append(rec)
    out_anims = []
    for a in sorted(anims, key=lambda a: a.key):
        rec = {"key": a.key, "frames": list(a.frames), "fps": a.fps, "loop": a.loop,
               "hit_frames": sorted(a.hit_frames),
               "events": [{"frame": fr, "name": nm} for fr, nm in sorted(a.events)]}
        out_anims.append(rec)
    vgroups: dict[str, list[str]] = {}
    for f in frames:
        if f.variant_group is not None:
            vgroups.setdefault(f.variant_group, [])
            if f.variant not in vgroups[f.variant_group]:
                vgroups[f.variant_group].append(f.variant)
    for g, full in (declared_vgroups or {}).items():
        missing = [v for v in vgroups.get(g, []) if v not in full]
        if missing:
            raise PackError(f"variant group '{g}': variants {missing} not in the declared list {full}")
        vgroups[g] = list(full)
    doc = {
        "schema": MANIFEST_SCHEMA,
        "version": MANIFEST_VERSION,
        "set": set_name,
        "set_version": set_version,
        "group": group,
        "preload": preload,
        "seed": seed,
        "pages": [{"file": fn, "w": w, "h": h} for fn, (w, h) in zip(page_files, pages)],
        "frames": out_frames,
        "animations": out_anims,
        "tint_slots": sorted(tint_slots),
        "variant_groups": {k: v for k, v in sorted(vgroups.items())},   # first variant = default
        "tiles": tiles if tiles is not None else {},     # tile / prop metadata (Step 07: terrain_art.md)
    }
    for k, v in sorted((extra or {}).items()):          # Step 14: optional slots such as `rig` (humanoid layers)
        if k in doc:
            raise PackError(f"extra manifest slot '{k}' would overwrite a standard field")
        doc[k] = v
    return doc


def json_bytes(doc: dict) -> bytes:
    return (json.dumps(doc, indent=1, sort_keys=True, ensure_ascii=False) + "\n").encode("utf-8")


def png_bytes(arr: np.ndarray) -> bytes:
    import io
    buf = io.BytesIO()
    Image.fromarray(arr).save(buf, **PNG_SAVE)
    return buf.getvalue()


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def write_bytes(path: Path, data: bytes) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(data)
