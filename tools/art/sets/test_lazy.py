"""Art set `test_lazy` (Step 05): one 256x256 page, preload false, exercises lazy group loading.

- fx/test_sigil/spin_0..15  rotating rune circle, 48x48, loop @8 fps (centre origin)
"""
from __future__ import annotations

import math

import numpy as np

from atlas import Anim, Frame
from canvas import Canvas, ellipse_mask, line, outline, shade_by_normal
from palette import Palette

SET = {"name": "test_lazy", "group": "test_lazy", "preload": False, "version": 1, "tint_slots": []}

DEFINITIONS = [
    {"id": "fx/test_sigil", "kind": "sigil", "frames": 16, "fps": 8, "size": 48, "spokes": 6},
]


def generate(d: dict, rng: np.random.Generator, pal: Palette) -> tuple[list[Frame], list[Anim]]:
    s = d["size"]
    c = s / 2
    void = pal.ramp("void_purple")
    ghost = pal.ramp("ghost_blue")
    necro = pal.ramp("necro_green")
    jitter = [float(rng.random()) * 0.25 for _ in range(d["spokes"])]   # seeded rune lengths
    frames, keys = [], []
    for k in range(d["frames"]):
        cv = Canvas.new(s, s)
        ring = ellipse_mask(s, s, c, c, 21, 21) & ~ellipse_mask(s, s, c, c, 17, 17)
        shade_by_normal(cv, ring, void, highlight=0.92)
        a0 = 2 * math.pi * k / d["frames"]
        for i in range(d["spokes"]):
            a = a0 + 2 * math.pi * i / d["spokes"]
            r1, r2 = 7.0, 14.0 + 2.0 * jitter[i]
            x1, y1 = int(round(c + r1 * math.cos(a) - 0.5)), int(round(c + r1 * math.sin(a) - 0.5))
            x2, y2 = int(round(c + r2 * math.cos(a) - 0.5)), int(round(c + r2 * math.sin(a) - 0.5))
            line(cv, x1, y1, x2, y2, ghost[2])
            cv.set(x2, y2, ghost[3])
            # rune tick on the ring
            xr, yr = int(round(c + 19 * math.cos(a + 0.26) - 0.5)), int(round(c + 19 * math.sin(a + 0.26) - 0.5))
            cv.set(xr, yr, ghost[1])
        core = ellipse_mask(s, s, c, c, 4.5, 4.5)
        shade_by_normal(cv, core, necro, highlight=0.9)
        outline(cv, pal, pal.idx("outline"))
        key = f"{d['id']}/spin_{k}"
        keys.append(key)
        frames.append(Frame(key, cv, s // 2, s // 2))
    return frames, [Anim(f"{d['id']}/spin", keys, d["fps"], loop=True)]
