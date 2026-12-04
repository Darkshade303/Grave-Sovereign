"""common.py — shared helpers for the world generator (Step 10): paths, versions, per-stage RNG, terrain table,
vectorised rng_hash (bit-exact with tools/core_ref.py and scr_core_rng), errors and timing.

Docs: docs/systems/worldgen.md. Dependencies: numpy only (+ stdlib).
"""
from __future__ import annotations

import hashlib
import json
import sys
import time
from pathlib import Path

import numpy as np

TOOLS = Path(__file__).resolve().parent.parent
ROOT = TOOLS.parent
sys.path.insert(0, str(TOOLS))
import core_ref  # noqa: E402  (bit-exact Python mirror of the GML hashes)

GENERATOR_VERSION = 1
BLUEPRINT_PATH = ROOT / "design" / "world_blueprint.json"
OVERRIDES_PATH = ROOT / "design" / "world_overrides.json"
WORLD_DIR = ROOT / "datafiles" / "world"
BIN_PATH = WORLD_DIR / "overworld.bin"
META_PATH = WORLD_DIR / "world_meta.json"
TEST_BIN_PATH = WORLD_DIR / "world_test.bin"
OUT_DIR = TOOLS / "out"
TERRAIN_MANIFEST = ROOT / "datafiles" / "art" / "terrain_summer_manifest.json"
NATURE_MANIFEST = ROOT / "datafiles" / "art" / "nature_summer_manifest.json"
CHUNK = 32


class WorldGenError(Exception):
    """A build failure with a clear, user-facing message (file / region / field)."""


def stage_rng(seed: int, stage: str) -> np.random.Generator:
    """Independent PCG64 stream per stage: seed = first 8 bytes (LE) of SHA-256("<seed>:<stage>")."""
    digest = hashlib.sha256(f"{int(seed)}:{stage}".encode("utf-8")).digest()
    return np.random.Generator(np.random.PCG64(int.from_bytes(digest[:8], "little")))


def sha256_file(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def read_json(path: Path):
    with open(path, "r", encoding="utf-8-sig") as fh:
        return json.load(fh)


def write_json(path: Path, doc) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    text = json.dumps(doc, indent=1, sort_keys=True, ensure_ascii=False)
    with open(path, "w", encoding="utf-8", newline="\n") as fh:
        fh.write(text + "\n")


def write_text(path: Path, text: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with open(path, "w", encoding="utf-8", newline="\n") as fh:
        fh.write(text)


# ------------------------------------------------------------------------------------------- terrain table

ART_INDEX = ROOT / "datafiles" / "art" / "index.json"
FLOOR_COLOUR = (132, 104, 78)


def structure_tiles() -> list[tuple[str, dict]]:
    """`tiles` of every art manifest whose tiles.kind == "structures", in set-name order — the order the runtime
    registry (scr_map_defs map__defs_read_all) appends their floors and props. [(set, tiles), …]."""
    if not ART_INDEX.exists():
        return []
    sets = []
    for e in read_json(ART_INDEX).get("sets", []):
        if not isinstance(e, dict) or not isinstance(e.get("set"), str) or not isinstance(e.get("manifest"), str):
            continue
        p = ROOT / "datafiles" / e["manifest"]
        if p.exists():
            sets.append((e["set"], p))
    out = []
    for name, p in sorted(sets):
        t = read_json(p).get("tiles")
        if isinstance(t, dict) and t.get("kind") == "structures":
            out.append((name, t))
    return out


def runtime_tables() -> tuple[list[str], list[str], dict, dict]:
    """Step 11: the id tables of the runtime tile-def registry (Step 08/09), so the generator can write structure
    pieces into the bin with the ids the game uses (the game still remaps by name: world_meta terrain_ids /
    object_names). Returns (terrain names, object names with "" at 0, floor rows by name, prop rows by name).
    Terrains = manifest blend_priority, then each structure set's sorted floors (first wins); props = sorted nature
    props, then each structure set's sorted props (first wins)."""
    terr = list(read_json(TERRAIN_MANIFEST).get("tiles", {}).get("blend_priority", [])) if TERRAIN_MANIFEST.exists() else []
    nat = read_json(NATURE_MANIFEST).get("tiles", {}).get("props", {}) if NATURE_MANIFEST.exists() else {}
    props: dict = {}
    objs = [""]
    for n in sorted(nat):
        props[n] = nat[n]
        objs.append(n)
    floors: dict = {}
    for _set, t in structure_tiles():
        for n in sorted((t.get("floors") or {})):
            if n not in floors and n not in terr:
                floors[n] = t["floors"][n]
        for n in sorted((t.get("props") or {})):
            if n not in props:
                props[n] = t["props"][n]
                objs.append(n)
    terr = terr + [n for n in floors]
    return terr, objs, floors, props


class TerrainTable:
    """Terrain ids and contract metadata from the summer terrain manifest (ids = blend_priority index). Step 11:
    structure floors follow (runtime order, see runtime_tables), so generated buildings can be baked into the bin."""

    def __init__(self, manifest_path: Path = TERRAIN_MANIFEST, floors: bool = True) -> None:
        if not manifest_path.exists():
            raise WorldGenError(f"{manifest_path.name} missing: build the terrain art first (Step 07)")
        doc = read_json(manifest_path)
        tiles = doc.get("tiles", {})
        self.names: list[str] = list(tiles.get("blend_priority", []))
        if not self.names:
            raise WorldGenError(f"{manifest_path.name} :: tiles.blend_priority missing")
        self.base_count = len(self.names)
        fl = runtime_tables()[2] if floors else {}
        self.names += list(fl)
        self.index = {n: i for i, n in enumerate(self.names)}
        meta = dict(tiles.get("terrains", {}))
        meta.update(fl)
        n = len(self.names)
        self.solid = np.zeros(n, dtype=bool)
        self.move_cost = np.ones(n, dtype=np.float32)
        self.buildable = np.zeros(n, dtype=bool)
        self.water_depth = np.zeros(n, dtype=np.uint8)
        for i, name in enumerate(self.names):
            m = meta.get(name, {})
            self.solid[i] = bool(m.get("solid", False))
            self.move_cost[i] = float(m.get("move_cost", 1.0))
            self.buildable[i] = bool(m.get("buildable", False)) and i < self.base_count
            self.water_depth[i] = int(m.get("water_depth", 0))
        self.colours = self._colours(doc, manifest_path)
        self.colours[self.base_count:] = FLOOR_COLOUR

    def id(self, name: str, where: str = "") -> int:
        if name not in self.index:
            raise WorldGenError(f"{where} :: unknown terrain id '{name}' (known: {', '.join(self.names)})")
        return self.index[name]

    def _colours(self, doc: dict, manifest_path: Path) -> np.ndarray:
        """Mean RGB of each terrain's base_0 (frame 0) in the summer atlas: overview colours from the art ramps."""
        from PIL import Image
        out = np.zeros((len(self.names), 3), dtype=np.uint8)
        pages = doc.get("pages", [])
        imgs = []
        for p in pages:
            path = ROOT / "datafiles" / p["file"]
            imgs.append(np.asarray(Image.open(path).convert("RGBA")) if path.exists() else None)
        frames = {f["key"]: f for f in doc.get("frames", [])}
        for i, name in enumerate(self.names):
            f = frames.get(f"tile/{name}/base_0") or frames.get(f"tile/{name}/base_0_f0")
            if f is None or f["page"] >= len(imgs) or imgs[f["page"]] is None:
                out[i] = (255, 0, 255)
                continue
            px = imgs[f["page"]][f["y"]:f["y"] + f["h"], f["x"]:f["x"] + f["w"], :3].reshape(-1, 3)
            out[i] = np.round(px.astype(np.float64).mean(axis=0)).astype(np.uint8)
        return out


def prop_ids(manifest_path: Path = NATURE_MANIFEST) -> dict[str, int]:
    """Runtime prop id = 1 + index in the sorted `tiles.props` names (Step 08 registry); 0 = none."""
    if not manifest_path.exists():
        return {}
    names = sorted(read_json(manifest_path).get("tiles", {}).get("props", {}).keys())
    return {n: i + 1 for i, n in enumerate(names)}


# ------------------------------------------------------------------------------------------- vectorised hashes

_M = np.uint64(0xFFFFFFFF)


def _fmix32_v(h: np.ndarray) -> np.ndarray:
    h = h & _M
    h ^= h >> np.uint64(16)
    h = (h * np.uint64(0x85EBCA6B)) & _M
    h ^= h >> np.uint64(13)
    h = (h * np.uint64(0xC2B2AE35)) & _M
    h ^= h >> np.uint64(16)
    return h


def rng_hash_v(x: np.ndarray, y: np.ndarray, salt: int) -> np.ndarray:
    """Vectorised core_ref.rng_hash (uint64 arrays holding u32 values). x, y may be negative ints."""
    xs = np.asarray(x, dtype=np.int64).astype(np.uint64) & _M
    ys = np.asarray(y, dtype=np.int64).astype(np.uint64) & _M
    h0 = np.uint64(core_ref.fmix32((int(salt) & 0xFFFFFFFF) ^ core_ref.GOLDEN))
    h = _fmix32_v(h0 ^ xs)
    h = _fmix32_v(((h + np.uint64(core_ref.HASH_Y_ADD)) & _M) ^ ys)
    return h


# ------------------------------------------------------------------------------------------- timing / log

class Timer:
    def __init__(self, quiet: bool = False) -> None:
        self.t0 = time.perf_counter()
        self.last = self.t0
        self.rows: list[tuple[str, float]] = []
        self.quiet = quiet

    def lap(self, name: str) -> None:
        now = time.perf_counter()
        self.rows.append((name, now - self.last))
        if not self.quiet:
            print(f"  {name:<14} {now - self.last:6.2f} s", flush=True)
        self.last = now

    def total(self) -> float:
        return time.perf_counter() - self.t0


def versions() -> dict[str, str]:
    import zlib
    import PIL
    return {"python": sys.version.split()[0], "numpy": np.__version__, "pillow": PIL.__version__,
            "zlib": zlib.ZLIB_RUNTIME_VERSION}
