"""core_ref.py - Python reference for the GML core hashes and RNG (Step 02).

Bit-exact mirror of scr_core_rng.gml:
  rng_mul32, rng_fmix32, rng_hash(x, y, salt), rng_string_hash(str),
  xoshiro128** (rng_next) and stream seeding (rng_stream_seed).
Later tools (Step 08 chunk variants, Step 10 world generator) import this module so Python
and GameMaker agree on every deterministic variant. Algorithms are documented in
docs/systems/core.md ("RNG and hashes"). Changing anything here or in GML breaks pinned selftests.

Run directly to print the pinned test vectors used by scr_core_selftests:
    python tools/core_ref.py
"""
from __future__ import annotations

import sys

M32 = 0xFFFFFFFF
GOLDEN = 0x9E3779B9          # splitmix32 increment / hash salt mixer
HASH_Y_ADD = 0x85EBCA6B      # added before mixing y in rng_hash
FNV_OFFSET = 0x811C9DC5      # 2166136261
FNV_PRIME = 0x01000193       # 16777619
STREAM_NAMES = ("world", "loot", "combat", "ai", "sim", "quest", "cosmetic", "raise")


def mul32(a: int, b: int) -> int:
    """32-bit wrapping multiply (GML builds it from 16-bit limbs; the result is identical)."""
    return (a * b) & M32


def fmix32(h: int) -> int:
    """MurmurHash3 32-bit finaliser."""
    h &= M32
    h ^= h >> 16
    h = mul32(h, 0x85EBCA6B)
    h ^= h >> 13
    h = mul32(h, 0xC2B2AE35)
    h ^= h >> 16
    return h


def rng_hash(x: int, y: int, salt: int) -> int:
    """Stateless 32-bit hash of integer (x, y, salt). Negative ints use two's complement low 32 bits."""
    h = fmix32((salt & M32) ^ GOLDEN)
    h = fmix32(h ^ (x & M32))
    h = fmix32(((h + HASH_Y_ADD) & M32) ^ (y & M32))
    return h


def string_hash(s: str) -> int:
    """FNV-1a 32-bit over the UTF-8 bytes of s."""
    h = FNV_OFFSET
    for b in s.encode("utf-8"):
        h ^= b
        h = mul32(h, FNV_PRIME)
    return h


def rotl(v: int, k: int) -> int:
    return ((v << k) | (v >> (32 - k))) & M32


class Xoshiro128ss:
    """xoshiro128** 1.1 (Blackman & Vigna), 32-bit state words."""

    def __init__(self, s0: int, s1: int, s2: int, s3: int) -> None:
        self.s = [s0 & M32, s1 & M32, s2 & M32, s3 & M32]

    def next(self) -> int:
        s = self.s
        result = mul32(rotl(mul32(s[1], 5), 7), 9)
        t = (s[1] << 9) & M32
        s[2] ^= s[0]
        s[3] ^= s[1]
        s[1] ^= s[2]
        s[0] ^= s[3]
        s[2] ^= t
        s[3] = rotl(s[3], 11)
        return result


def stream_state(master: int, name: str) -> list[int]:
    """Initial xoshiro state of a named stream: splitmix32 over (master ^ fnv1a(name))."""
    sm = (master & M32) ^ string_hash(name)
    out = []
    for _ in range(4):
        sm = (sm + GOLDEN) & M32
        out.append(fmix32(sm))
    if out == [0, 0, 0, 0]:
        out[0] = 1
    return out


def stream(master: int, name: str) -> Xoshiro128ss:
    return Xoshiro128ss(*stream_state(master, name))


HASH_TRIPLES = (
    (0, 0, 0), (1, 0, 0), (0, 1, 0), (0, 0, 1),
    (-1, -1, 7), (2047, 2047, 12345), (-33, 64, 99), (100000, -100000, 4294967295),
)
STRING_SAMPLES = ("", "a", "world", "town_halvern", "Grave Sovereign")


def main() -> int:
    print("mul32(0xFFFFFFFF, 0xFFFFFFFF) =", mul32(M32, M32))
    print("mul32(123456789, 987654321) =", mul32(123456789, 987654321))
    print("fmix32(1) =", fmix32(1))
    x = Xoshiro128ss(1, 2, 3, 4)
    print("xoshiro128** state [1,2,3,4] first 6:", [x.next() for _ in range(6)])
    print("rng_hash pinned:")
    for t in HASH_TRIPLES:
        print("  ", t, rng_hash(*t))
    print("string_hash pinned:")
    for s in STRING_SAMPLES:
        print("  ", repr(s), string_hash(s))
    for name in STREAM_NAMES:
        st = stream(12345, name)
        print(f"stream {name} seed 12345 state={stream_state(12345, name)} first5={[st.next() for _ in range(5)]}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
