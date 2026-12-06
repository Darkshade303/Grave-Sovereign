"""Art set `death` (Step 29): the Grave Shrine, its "activated" glow, the Remains mound + light beam and the HUD icons
of Taint, Disguise and Soul Fractures.

Keys (animations `<frame key without _n>`, frames `<anim key>_<n>`):
  prop/grave_shrine/base          24x32 weathered stone marker with a brazier bowl (origin: bottom centre 12,30)
  fx/shrine_glow/loop             4 frames, 24x40, origin 12,38 (same feet point as the shrine, which sits 8 rows lower
                                  inside the frame): green flame in the bowl + glowing glyph lines (activated shrines)
  fx/remains_mound/play           4 frames, 16x16 loop, origin 8,14: a burial mound, a bone and a rising wisp
  fx/remains_beam/loop            2 frames, 8x96, origin 4,95: a dithered light column (drawn with alpha 0.55; the
                                  pipeline allows only opaque pixels, so the see-through look comes from the dither)
  status/icon/{taint,disguise_lit,disguise_dim,fracture_whole,fracture_cracked}   12x12 HUD icons
                                  (taint + mask use light ramps so the HUD can tint them by band / state)
Deterministic: analytic masks + declarative pixel maps; no random numbers at all. Contract: docs/systems/death_and_rules.md.
"""
from __future__ import annotations

import numpy as np

from atlas import Anim, Frame
from canvas import Canvas, ellipse_mask, line, outline, rect
from palette import Palette

SET = {"name": "death", "group": "death", "preload": True, "version": 1, "tint_slots": []}

ICON_IDS = ["taint", "disguise_lit", "disguise_dim", "fracture_whole", "fracture_cracked"]

DEFINITIONS = [
    {"id": "prop/grave_shrine", "kind": "shrine"},
    {"id": "fx/shrine_glow", "kind": "glow"},
    {"id": "fx/remains_mound", "kind": "mound"},
    {"id": "fx/remains_beam", "kind": "beam"},
] + [{"id": f"status/icon/{n}", "kind": "icon", "icon": n} for n in ICON_IDS]


def generate(d: dict, rng: np.random.Generator, pal: Palette) -> tuple[list[Frame], list[Anim]]:
    k = d["kind"]
    if k == "shrine":
        return [Frame(f"{d['id']}/base", shrine(pal), 12, 30)], []
    if k == "glow":
        return glow(d, pal)
    if k == "mound":
        return mound(d, pal)
    if k == "beam":
        return beam(d, pal)
    if k == "icon":
        return [Frame(d["id"], icon(d["icon"], pal), 0, 0)], []
    raise ValueError(f"unknown kind {k}")


# ------------------------------------------------------------------------------------------- the shrine

def shrine(pal: Palette) -> Canvas:
    """A two-step plinth, a tapering obelisk with a carved skull niche, a brazier bowl on top. Light from the top-left:
    left faces light, right faces dark, a bright edge on the left step corners."""
    st = pal.ramp("stone")                       # dark, mid, light, highlight
    bone = pal.ramp("bone")
    cv = Canvas.new(24, 32)
    # plinth steps
    rect(cv, 3, 27, 18, 4, st[1])
    rect(cv, 3, 27, 18, 1, st[2])
    rect(cv, 3, 27, 1, 4, st[2])
    rect(cv, 14, 28, 7, 3, st[0])
    rect(cv, 5, 24, 14, 3, st[1])
    rect(cv, 5, 24, 14, 1, st[3])
    rect(cv, 5, 25, 1, 2, st[2])
    rect(cv, 13, 25, 6, 2, st[0])
    # obelisk: tapers from 10 px (rows 22-23) to 8 px (row 9), a pyramid cap above it
    for y in range(9, 24):
        half = 4 + (y - 9) * 1.0 / 15.0 * 1.0     # 4 .. 5
        x0 = int(round(12 - half))
        x1 = int(round(12 + half))
        for x in range(x0, x1):
            cv.set(x, y, st[2] if x < 12 else st[1])
        cv.set(x0, y, st[3])                      # lit left edge
        cv.set(x1 - 1, y, st[0])                  # shaded right edge
    for i, y in enumerate(range(5, 9)):           # cap
        w = 2 + i * 2
        for x in range(12 - w // 2 - 1, 12 + w // 2 + 1):
            cv.set(x, y, st[2] if x < 12 else st[1])
        cv.set(12 - w // 2 - 1, y, st[3])
        cv.set(12 + w // 2, y, st[0])
    # brazier bowl on the cap
    rect(cv, 8, 3, 8, 2, st[1])
    rect(cv, 8, 3, 8, 1, st[3])
    rect(cv, 9, 5, 6, 1, st[0])
    # skull niche (dark recess with a small bone skull)
    rect(cv, 9, 12, 6, 7, st[0])
    rect(cv, 10, 13, 4, 4, bone[2])
    rect(cv, 10, 13, 4, 1, bone[3])
    cv.set(10, 14, pal.idx("outline")); cv.set(13, 14, pal.idx("outline"))      # eye sockets
    rect(cv, 11, 17, 2, 1, bone[1])                                            # jaw
    cv.set(11, 16, pal.idx("outline"))
    # weathering: cracks and moss-free chips
    line(cv, 15, 20, 14, 23, st[0])
    cv.set(9, 21, st[1]); cv.set(10, 22, st[1]); cv.set(8, 10, st[1])
    outline(cv, pal, pal.idx("outline"))
    return cv


def glow(d: dict, pal: Palette) -> tuple[list[Frame], list[Anim]]:
    """Activated shrine overlay (24x40, the shrine sits 8 rows lower): a tall green flame that flickers over 4 frames,
    glowing eye sockets in the skull niche and a rune cluster under it that pulses."""
    g = pal.ramp("necro_green")
    bone = pal.ramp("bone")
    frames, keys = [], []
    flame_h = [8, 10, 9, 11]
    sway = [0, 1, 0, -1]
    for f in range(4):
        cv = Canvas.new(24, 40)
        h = flame_h[f]
        by = 8 + 3                                   # bowl rim row in glow coordinates (shrine row 3 + 8)
        for r in range(h):                           # a teardrop: wide base, pointed tip that leans with `sway`
            y = by - 1 - r
            t = r / max(1.0, h - 1.0)
            half = 3 if r < 2 else (2 if t < 0.55 else (1 if t < 0.85 else 0))
            xs = 12 + (sway[f] if t > 0.5 else 0)
            for x in range(xs - half, xs + half + 1):
                c = g[1]
                if abs(x - xs) < half or half == 0:
                    c = g[2]
                if t < 0.45 and abs(x - xs) <= max(0, half - 2):
                    c = g[3]
                cv.set(x, y, c)
        cv.set(12 + sway[f], by - h, bone[3])         # spark at the tip
        lit = g[3] if f % 2 == 0 else g[2]
        cv.set(10, 22, lit)                          # eye sockets of the skull niche (shrine row 14 + 8)
        cv.set(13, 22, lit)
        for x in range(10, 14):                      # rune cluster under the niche (shrine rows 20-22 + 8)
            cv.set(x, 29, g[2])
        cv.set(10, 30, lit); cv.set(13, 30, lit); cv.set(11, 31, g[2]); cv.set(12, 28, g[2])
        outline(cv, pal, pal.idx("outline"))
        key = f"{d['id']}/loop_{f}"
        frames.append(Frame(key, cv, 12, 38))
        keys.append(key)
    return frames, [Anim(f"{d['id']}/loop", keys, 8, loop=True)]


# ------------------------------------------------------------------------------------------- remains

def mound(d: dict, pal: Palette) -> tuple[list[Frame], list[Anim]]:
    """A low burial mound with a bone and a cross of two planks' worth of stick; a ghost-blue wisp rises and fades over
    the 4 loop frames."""
    dirt = pal.ramp("dirt")
    bone = pal.ramp("bone")
    gb = pal.ramp("ghost_blue")
    frames, keys = [], []
    wisp = [(8, 6, 3), (9, 4, 3), (8, 2, 2), (7, 1, 1)]          # x, top y, height
    for f in range(4):
        cv = Canvas.new(16, 16)
        m = ellipse_mask(16, 16, 8, 13, 7, 4)
        cv.px[m] = dirt[1]
        cv.px[m & (np.mgrid[0:16, 0:16][0] < 11)] = dirt[2]
        hl = ellipse_mask(16, 16, 6.5, 11.5, 3, 1.5)
        cv.px[hl & m] = dirt[3]
        for (x, y) in [(5, 14), (10, 14), (12, 13), (3, 13)]:
            cv.set(x, y, dirt[0])
        # a rib-bone sticking out of the mound
        line(cv, 9, 12, 11, 9, bone[2])
        cv.set(11, 9, bone[3]); cv.set(10, 10, bone[3])
        # a small leaning stake
        line(cv, 5, 12, 4, 8, pal.ramp("wood")[2])
        outline(cv, pal, pal.idx("outline"))
        wx, wy, wh = wisp[f]
        for k in range(wh):
            cv.set(wx + (k % 2 if f % 2 else 0), wy + k, gb[3] if k == 0 else gb[2])
        key = f"{d['id']}/play_{f}"
        frames.append(Frame(key, cv, 8, 14))
        keys.append(key)
    return frames, [Anim(f"{d['id']}/play", keys, 6, loop=True)]


def beam(d: dict, pal: Palette) -> tuple[list[Frame], list[Anim]]:
    """A column of light 8 x 96, brightest at the bottom: a 2-px core, dithered shoulders that thin out towards the top.
    Two frames shift the dither by one row (a slow shimmer)."""
    g = pal.ramp("necro_green")
    bone = pal.ramp("bone")
    bayer = np.array([[0, 8, 2, 10], [12, 4, 14, 6], [3, 11, 1, 9], [15, 7, 13, 5]]) / 16.0
    frames, keys = [], []
    H = 96
    for f in range(2):
        cv = Canvas.new(8, H)
        for y in range(H):
            fall = y / (H - 1.0)                      # 0 at the top, 1 at the foot (origin)
            fall = fall ** 0.8
            for x in range(8):
                dx = min(abs(x - 3), abs(x - 4))      # 0 for the two core columns
                if dx == 0:
                    need = fall * 1.1
                    c = bone[3] if fall > 0.7 else g[3]
                elif dx == 1:
                    need = fall * 0.9
                    c = g[3] if fall > 0.5 else g[2]
                elif dx == 2:
                    need = fall * 0.6
                    c = g[2]
                else:
                    need = fall * 0.3
                    c = g[1]
                if bayer[(y + f) % 4][x % 4] < need - 0.12:
                    cv.set(x, y, c)
        key = f"{d['id']}/loop_{f}"
        frames.append(Frame(key, cv, 4, H - 1))
        keys.append(key)
    return frames, [Anim(f"{d['id']}/loop", keys, 3, loop=True)]


# ------------------------------------------------------------------------------------------- 12x12 HUD icons
# '.' transparent, 'o' outline, '1'..'4' = ramp shades dark -> light, 'w' = bone highlight.

ICONS = {
    "taint": ("bone", [
        ".....oo.....", "....o44o....", "...o4433o...", "..o4433322o.", ".o44o33o22o.", ".o443333221o",
        ".o433333221o", ".o433332221o", "..o3333221o.", "...o32221o..", "....oooooo..", "............"]),
    "disguise_lit": ("bone", [
        "............", "..oooooooo..", ".o44444443o.", ".o43333333o.", ".o3oo33oo2o.", ".o3oo33oo2o.",
        ".o33333332o.", "..o3333322o.", "..o3o33o22o.", "...o2oo2oo..", "....oooo....", "............"]),
    "disguise_dim": ("stone", [
        "............", "..oooooooo..", ".o44444443o.", ".o43333333o.", ".o3oo33oo2o.", ".o3oo33oo2o.",
        ".o33333332o.", "..o3333322o.", "..o3o33o22o.", "...o2oo2oo..", "....oooo....", "............"]),
    "fracture_whole": ("ghost_blue", [
        "............", "....oooo....", "...o4443o...", "..o444333o..", ".o44433322o.", ".o43333222o.",
        ".o33332221o.", "..o333221o..", "...o3221o...", "....o21o....", ".....oo.....", "............"]),
    "fracture_cracked": ("ghost_blue", [
        "............", "....oooo....", "...o444o3o..", "..o444o33o..", ".o444o3322o.", ".o43oo33222o",
        ".o33o32221o.", "..o3o3221o..", "...o3o21o...", "....o2o1o...", ".....ooo....", "............"]),
}


def icon(name: str, pal: Palette) -> Canvas:
    ramp_name, rows = ICONS[name]
    ramp = pal.ramp(ramp_name)
    if len(rows) != 12 or any(len(r) != 12 for r in rows):
        raise ValueError(f"icon {name}: map must be 12x12")
    cv = Canvas.new(12, 12)
    for y, row in enumerate(rows):
        for x, ch in enumerate(row):
            if ch == ".":
                continue
            if ch == "o":
                cv.set(x, y, pal.idx("outline"))
            elif ch == "w":
                cv.set(x, y, pal.ramp("bone")[3])
            else:
                cv.set(x, y, ramp[int(ch) - 1])
    return cv


# ------------------------------------------------------------------------------------------- checks (gen_death)

EXPECTED = {"fx/shrine_glow/loop": 4, "fx/remains_mound/play": 4, "fx/remains_beam/loop": 2}


def check_death_doc(doc: dict) -> list[str]:
    """Frame counts per animation, the shrine frame (24x32), the beam (8x96), the 12x12 icons, no empty frame."""
    errs = []
    frames = {f["key"]: f for f in doc.get("frames", [])}
    anims = {a["key"]: a for a in doc.get("animations", [])}
    for key, n in sorted(EXPECTED.items()):
        a = anims.get(key)
        if a is None:
            errs.append(f"animation {key} missing")
            continue
        if len(a["frames"]) != n:
            errs.append(f"animation {key}: {len(a['frames'])} frames, expected {n}")
        for fk in a["frames"]:
            f = frames.get(fk)
            if f is None:
                errs.append(f"{key}: frame {fk} missing")
            elif f["w"] <= 0 or f["h"] <= 0:
                errs.append(f"{fk}: empty frame")
    f = frames.get("prop/grave_shrine/base")
    if f is None or (f["w"], f["h"]) != (24, 32):
        errs.append("prop/grave_shrine/base missing or not 24x32")
    for k, size in (("fx/remains_beam/loop_0", (8, 96)), ("fx/remains_mound/play_0", (16, 16)), ("fx/shrine_glow/loop_0", (24, 40))):
        f = frames.get(k)
        if f is None or (f["w"], f["h"]) != size:
            errs.append(f"{k} missing or not {size[0]}x{size[1]}")
    for n in ICON_IDS:
        f = frames.get(f"status/icon/{n}")
        if f is None or (f["w"], f["h"]) != (12, 12):
            errs.append(f"status/icon/{n} missing or not 12x12")
    return errs
