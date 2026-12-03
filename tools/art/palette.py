"""palette.py — master palette loader + ART_BIBLE table sync (Step 05).

The palette lives in tools/art/palette.json (machine-readable) and in docs/ART_BIBLE.md section 2 (human-readable).
`python tools/art/palette.py --bible` prints the two Markdown tables to paste between the Bible's markers;
tools/art/validate.py fails when they drift apart.
"""
from __future__ import annotations

import argparse
import json
import re
import sys
from dataclasses import dataclass, field
from pathlib import Path

import numpy as np

ART_DIR = Path(__file__).resolve().parent
ROOT = ART_DIR.parent.parent
PALETTE_PATH = ART_DIR / "palette.json"
BIBLE_PATH = ROOT / "docs" / "ART_BIBLE.md"
MAX_COLOURS = 72                     # ART_BIBLE: say so instead of growing past this silently

TABLE_BEGIN = "<!-- palette:begin -->"
TABLE_END = "<!-- palette:end -->"
RAMPS_BEGIN = "<!-- ramps:begin -->"
RAMPS_END = "<!-- ramps:end -->"


def hex_to_rgb(h: str) -> tuple[int, int, int]:
    h = h.strip().lstrip("#")
    if not re.fullmatch(r"[0-9a-fA-F]{6}", h):
        raise ValueError(f"bad colour '{h}' (expected #rrggbb)")
    return int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16)


@dataclass
class Palette:
    names: list[str]
    hexes: list[str]
    rgb: np.ndarray                      # (N, 3) uint8
    ramps: dict[str, list[int]]
    tint_grey: np.ndarray                # (T, 3) uint8, index 0 = darkest (outline), last = white (full tint)
    ui_roles: dict[str, str] = field(default_factory=dict)
    by_name: dict[str, int] = field(default_factory=dict)

    def idx(self, name: str) -> int:
        return self.by_name[name]

    def ramp(self, name: str) -> list[int]:
        """[dark, mid, light, highlight] palette indices."""
        if name not in self.ramps:
            raise KeyError(f"unknown ramp '{name}' (known: {', '.join(sorted(self.ramps))})")
        return list(self.ramps[name])

    @property
    def size(self) -> int:
        return len(self.names)

    def rgb_set(self) -> set[tuple[int, int, int]]:
        return {tuple(int(v) for v in c) for c in self.rgb}

    def tint_set(self) -> set[tuple[int, int, int]]:
        return {tuple(int(v) for v in c) for c in self.tint_grey}

    def darker(self, i: int) -> int:
        """A darker palette colour for selective outlines: the darkest tone of the first ramp (sorted by name)
        holding `i`, or the global outline colour when `i` already is that darkest tone."""
        for rname in sorted(self.ramps):
            r = self.ramps[rname]
            if i in r and r[0] != i:
                return r[0]
        return 0


def load_palette(path: Path = PALETTE_PATH) -> Palette:
    doc = json.loads(path.read_text(encoding="utf-8-sig"))
    if doc.get("schema") != "art_palette":
        raise ValueError(f"{path.name}: schema must be 'art_palette'")
    cols = doc.get("colors") or []
    names = [c["name"] for c in cols]
    hexes = [c["hex"].lower() for c in cols]
    if len(set(names)) != len(names):
        raise ValueError(f"{path.name}: duplicate colour names")
    if len(set(hexes)) != len(hexes):
        raise ValueError(f"{path.name}: duplicate colour values")
    rgb = np.array([hex_to_rgb(h) for h in hexes], dtype=np.uint8).reshape(-1, 3)
    ramps = {k: [int(i) for i in v] for k, v in (doc.get("ramps") or {}).items()}
    for k, v in ramps.items():
        if len(v) != 4:
            raise ValueError(f"{path.name}: ramp '{k}' needs 4 indices (dark, mid, light, highlight)")
        for i in v:
            if not 0 <= i < len(names):
                raise ValueError(f"{path.name}: ramp '{k}' index {i} out of range")
    tint = np.array([hex_to_rgb(h) for h in doc.get("tint_grey") or []], dtype=np.uint8).reshape(-1, 3)
    for c in tint:
        if not (c[0] == c[1] == c[2]):
            raise ValueError(f"{path.name}: tint_grey colours must be neutral grey")
    if len(tint) == 0 or tuple(int(v) for v in tint[-1]) != (255, 255, 255):
        raise ValueError(f"{path.name}: tint_grey must end with #ffffff (white = tint at full strength)")
    return Palette(names=names, hexes=hexes, rgb=rgb, ramps=ramps, tint_grey=tint,
                   ui_roles=dict(doc.get("ui_roles") or {}), by_name={n: i for i, n in enumerate(names)})


# ------------------------------------------------------------------------------------------- Bible tables

def bible_tables(pal: Palette) -> tuple[str, str]:
    rows = ["| # | Name | Hex |", "|---|---|---|"]
    rows += [f"| {i} | {n} | `{h}` |" for i, (n, h) in enumerate(zip(pal.names, pal.hexes))]
    ramps = ["| Ramp | Indices (dark, mid, light, highlight) | Colours |", "|---|---|---|"]
    for k in sorted(pal.ramps):
        v = pal.ramps[k]
        ramps.append(f"| {k} | {', '.join(str(i) for i in v)} | {', '.join(pal.names[i] for i in v)} |")
    return "\n".join(rows), "\n".join(ramps)


def _between(text: str, begin: str, end: str) -> str | None:
    a = text.find(begin)
    b = text.find(end)
    if a < 0 or b < 0 or b < a:
        return None
    return text[a + len(begin):b]


def parse_bible(text: str) -> tuple[list[tuple[int, str, str]] | None, dict[str, list[int]] | None]:
    colours = None
    block = _between(text, TABLE_BEGIN, TABLE_END)
    if block is not None:
        colours = []
        for m in re.finditer(r"^\|\s*(\d+)\s*\|\s*([a-z0-9_]+)\s*\|\s*`?(#[0-9a-fA-F]{6})`?\s*\|", block, re.M):
            colours.append((int(m.group(1)), m.group(2), m.group(3).lower()))
    ramps = None
    block = _between(text, RAMPS_BEGIN, RAMPS_END)
    if block is not None:
        ramps = {}
        for m in re.finditer(r"^\|\s*([a-z0-9_]+)\s*\|\s*([0-9,\s]+)\|", block, re.M):
            ramps[m.group(1)] = [int(s) for s in m.group(2).split(",") if s.strip()]
    return colours, ramps


def check_bible_sync(pal: Palette, bible_text: str) -> list[str]:
    """Errors when ART_BIBLE section 2 and palette.json disagree (empty list = in sync)."""
    errs: list[str] = []
    colours, ramps = parse_bible(bible_text)
    if colours is None:
        return [f"palette-mismatch: ART_BIBLE has no {TABLE_BEGIN} ... {TABLE_END} table"]
    want = [(i, n, h) for i, (n, h) in enumerate(zip(pal.names, pal.hexes))]
    got = {i: (n, h) for i, n, h in colours}
    for i, n, h in want:
        if i not in got:
            errs.append(f"palette-mismatch: colour {i} '{n}' {h} is in palette.json but not in ART_BIBLE")
        elif got[i] != (n, h):
            errs.append(f"palette-mismatch: colour {i}: palette.json '{n}' {h} != ART_BIBLE '{got[i][0]}' {got[i][1]}")
    for i in sorted(set(got) - {w[0] for w in want}):
        errs.append(f"palette-mismatch: colour {i} '{got[i][0]}' is in ART_BIBLE but not in palette.json")
    if ramps is None:
        errs.append(f"palette-mismatch: ART_BIBLE has no {RAMPS_BEGIN} ... {RAMPS_END} table")
    else:
        for k in sorted(set(pal.ramps) | set(ramps)):
            if pal.ramps.get(k) != ramps.get(k):
                errs.append(f"palette-mismatch: ramp '{k}': palette.json {pal.ramps.get(k)} != ART_BIBLE {ramps.get(k)}")
    if pal.size > MAX_COLOURS:
        errs.append(f"palette has {pal.size} colours (> {MAX_COLOURS}): agree a palette change in ART_BIBLE first")
    return errs


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description="Print or check the ART_BIBLE palette tables")
    ap.add_argument("--bible", action="store_true", help="print the Markdown tables for ART_BIBLE section 2")
    args = ap.parse_args(argv)
    pal = load_palette()
    if args.bible:
        t, r = bible_tables(pal)
        print(TABLE_BEGIN)
        print(t)
        print(TABLE_END)
        print()
        print(RAMPS_BEGIN)
        print(r)
        print(RAMPS_END)
        return 0
    errs = check_bible_sync(pal, BIBLE_PATH.read_text(encoding="utf-8-sig") if BIBLE_PATH.exists() else "")
    for e in errs:
        print(f"ERROR {e}")
    print(f"palette: {pal.size} colours, {len(pal.ramps)} ramps, {len(errs)} sync errors")
    return 1 if errs else 0


if __name__ == "__main__":
    sys.exit(main())
