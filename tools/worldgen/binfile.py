"""binfile.py — writer and reference reader for overworld.bin (format NMWB 1, Step 10).

Byte layout: docs/schemas/world_bin.md (little-endian; one zlib stream per 32×32 chunk holding all layers).
"""
from __future__ import annotations

import struct
import zlib
from pathlib import Path

import numpy as np

MAGIC = b"NMWB"
FORMAT_VERSION = 1
CHUNK = 32
ZLIB_LEVEL = 6
# fixed layer table of format 1: (name, bytes per tile, numpy dtype)
LAYERS: list[tuple[str, int, str]] = [
    ("terrain", 1, "<u1"), ("object", 2, "<u2"), ("above", 2, "<u2"),
    ("variant", 1, "<u1"), ("region", 1, "<u1"), ("height", 1, "<u1"),
]
FIXED = 72
LAYER_ENTRY = 16
INDEX_ENTRY = 12
FLAG_TERRAIN = 1
FLAG_FEATURES = 2
FLAG_OVERRIDES = 4


class WorldFileError(Exception):
    pass


def layer_offsets() -> list[int]:
    offs, o = [], 0
    for _, bpt, _ in LAYERS:
        offs.append(o)
        o += bpt * CHUNK * CHUNK
    return offs


def chunk_raw_bytes() -> int:
    return sum(b for _, b, _ in LAYERS) * CHUNK * CHUNK


def header_bytes() -> int:
    return FIXED + LAYER_ENTRY * len(LAYERS)


def write_world(path: Path, layers: dict[str, np.ndarray], seed: int, generator_version: int,
                blueprint_sha: bytes, flags: int) -> bytes:
    """Write the file; returns its bytes (caller hashes them). layers: name -> (H, W) array."""
    h, w = layers["terrain"].shape
    if h % CHUNK or w % CHUNK:
        raise WorldFileError(f"size {w}x{h} is not a multiple of {CHUNK}")
    cx_n, cy_n = w // CHUNK, h // CHUNK
    arrs = []
    for name, bpt, dt in LAYERS:
        a = layers.get(name)
        if a is None:
            a = np.zeros((h, w), dtype=dt)
        if a.shape != (h, w):
            raise WorldFileError(f"layer {name} has shape {a.shape}, expected {(h, w)}")
        a = np.ascontiguousarray(a.astype(dt))
        # (cy, ly, cx, lx) -> (cy, cx, ly, lx): chunk-major blocks, row-major inside
        arrs.append(a.reshape(cy_n, CHUNK, cx_n, CHUNK).transpose(0, 2, 1, 3))
    raw_n = chunk_raw_bytes()
    hb = header_bytes()
    head = bytearray()
    head += MAGIC
    head += struct.pack("<HHIIHHHH", FORMAT_VERSION, hb, w, h, CHUNK, cx_n, cy_n, len(LAYERS))
    head += struct.pack("<II", generator_version & 0xFFFFFFFF, seed & 0xFFFFFFFF)
    if len(blueprint_sha) != 32:
        raise WorldFileError("blueprint sha must be 32 bytes")
    head += blueprint_sha
    head += struct.pack("<II", flags, raw_n)
    for (name, bpt, _), off in zip(LAYERS, layer_offsets()):
        head += name.encode("ascii").ljust(12, b"\0") + struct.pack("<BBH", bpt, 0, off)
    assert len(head) == hb
    streams = []
    for cy in range(cy_n):
        for cx in range(cx_n):
            raw = b"".join(a[cy, cx].tobytes() for a in arrs)
            streams.append(zlib.compress(raw, ZLIB_LEVEL))
    index = bytearray()
    pos = hb + INDEX_ENTRY * len(streams)
    for s in streams:
        index += struct.pack("<III", pos, len(s), raw_n)
        pos += len(s)
    data = bytes(head) + bytes(index) + b"".join(streams)
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(path.suffix + ".tmp")
    tmp.write_bytes(data)
    tmp.replace(path)
    return data


class WorldFile:
    """Reference reader. `WorldFile(path)` validates the header and index; `chunk(cx, cy)` decompresses one chunk."""

    def __init__(self, path: Path | None = None, data: bytes | None = None) -> None:
        self.data = data if data is not None else Path(path).read_bytes()
        d = self.data
        if len(d) < FIXED:
            raise WorldFileError(f"file too short for a header ({len(d)} bytes)")
        if d[0:4] != MAGIC:
            raise WorldFileError(f"bad magic {d[0:4]!r} (expected {MAGIC!r})")
        (self.format_version, self.header_bytes, self.width, self.height, self.chunk_size, self.chunks_x,
         self.chunks_y, self.layer_count) = struct.unpack_from("<HHIIHHHH", d, 4)
        if self.format_version != FORMAT_VERSION:
            raise WorldFileError(f"format_version {self.format_version} not supported (expected {FORMAT_VERSION})")
        self.generator_version, self.seed = struct.unpack_from("<II", d, 24)
        self.blueprint_sha = d[32:64].hex()
        self.flags, self.chunk_raw_bytes = struct.unpack_from("<II", d, 64)
        if self.chunk_size != CHUNK or self.width != self.chunks_x * CHUNK or self.height != self.chunks_y * CHUNK:
            raise WorldFileError("header sizes inconsistent (chunk_size / chunks_x / chunks_y)")
        if self.layer_count != len(LAYERS) or self.header_bytes != header_bytes():
            raise WorldFileError(f"layer_count {self.layer_count} / header_bytes {self.header_bytes} differ from format 1")
        if len(d) < self.header_bytes:
            raise WorldFileError("file truncated inside the layer table")
        self.layers = []
        for i, (name, bpt, dt) in enumerate(LAYERS):
            o = FIXED + i * LAYER_ENTRY
            nm = d[o:o + 12].rstrip(b"\0").decode("ascii", "replace")
            b, _, off = struct.unpack_from("<BBH", d, o + 12)
            if nm != name or b != bpt or off != layer_offsets()[i]:
                raise WorldFileError(f"layer table entry {i} = ({nm}, {b}, {off}) differs from format 1 ({name})")
            self.layers.append((name, bpt, dt, off))
        if self.chunk_raw_bytes != chunk_raw_bytes():
            raise WorldFileError(f"chunk_raw_bytes {self.chunk_raw_bytes} != {chunk_raw_bytes()}")
        n = self.chunks_x * self.chunks_y
        end_index = self.header_bytes + INDEX_ENTRY * n
        if len(d) < end_index:
            raise WorldFileError(f"file truncated inside the chunk index ({len(d)} < {end_index} bytes)")
        self.index = np.frombuffer(d, dtype="<u4", count=3 * n, offset=self.header_bytes).reshape(n, 3)
        bad = np.flatnonzero((self.index[:, 0].astype(np.int64) + self.index[:, 1] > len(d))
                             | (self.index[:, 0] < end_index) | (self.index[:, 2] != self.chunk_raw_bytes))
        if bad.size:
            ci = int(bad[0])
            raise WorldFileError(f"chunk ({ci % self.chunks_x}, {ci // self.chunks_x}) index entry "
                                 f"{self.index[ci].tolist()} points outside the file ({len(d)} bytes) or is malformed")

    def chunk(self, cx: int, cy: int) -> dict[str, np.ndarray]:
        if not (0 <= cx < self.chunks_x and 0 <= cy < self.chunks_y):
            raise WorldFileError(f"chunk ({cx}, {cy}) outside 0..{self.chunks_x - 1} x 0..{self.chunks_y - 1}")
        off, ln, raw_n = (int(v) for v in self.index[cy * self.chunks_x + cx])
        try:
            raw = zlib.decompress(self.data[off:off + ln])
        except zlib.error as ex:
            raise WorldFileError(f"chunk ({cx}, {cy}): zlib error {ex}") from ex
        if len(raw) != raw_n:
            raise WorldFileError(f"chunk ({cx}, {cy}): {len(raw)} bytes after decompress, expected {raw_n}")
        out = {}
        for name, bpt, dt, o in self.layers:
            out[name] = np.frombuffer(raw, dtype=dt, count=CHUNK * CHUNK, offset=o).reshape(CHUNK, CHUNK)
        return out

    def full_layers(self) -> dict[str, np.ndarray]:
        out = {name: np.zeros((self.height, self.width), dtype=dt) for name, _, dt, _ in self.layers}
        for cy in range(self.chunks_y):
            for cx in range(self.chunks_x):
                c = self.chunk(cx, cy)
                for name in out:
                    out[name][cy * CHUNK:(cy + 1) * CHUNK, cx * CHUNK:(cx + 1) * CHUNK] = c[name]
        return out
