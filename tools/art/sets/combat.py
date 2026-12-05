"""Art set `combat` (Step 19): hit effects, the test bolt and the 12x12 status icons.

Keys (animations `fx/<name>/<anim>`, frames `<anim key>_<n>`):
  fx/combat_slash_{s,m,l}/{down,up,right,left}   bone-white slash arcs (4 frames) matching the 3 combo swings
                                                  (90 / 120 / 100 degrees); origin = the swinger's body centre
  fx/combat_spark/play                            impact sparks (4 frames, 16x16, origin centre)
  fx/combat_puff_{ooze,bone,ichor}/play           hit puffs by species ramp (green ooze, bone dust, dark ichor;
                                                  never blood), 4 frames 16x16
  fx/combat_death_puff/play                       death puff, 5 frames 24x24
  fx/combat_bolt/fly                              test bolt, 4 frames 8x8 (loop), origin centre
  status/icon/<id>                                12x12 status icons (bleed burn poison regen slow stun fear
                                                  weakness vulnerability shield curse), origin top-left
Deterministic: shapes are analytic (polar masks) or declarative pixel maps; puffs place their blobs from the
per-asset seeded generator. Contract: docs/systems/combat.md §12, docs/ART_BIBLE.md.
"""
from __future__ import annotations

import math

import numpy as np

from atlas import Anim, Frame
from canvas import Canvas, ellipse_mask, outline
from palette import Palette

SET = {"name": "combat", "group": "combat", "preload": True, "version": 1, "tint_slots": []}

DIRS = {"right": 0.0, "up": 90.0, "left": 180.0, "down": 270.0}
SLASHES = {"s": {"r": 14, "w": 3, "arc": 90}, "m": {"r": 16, "w": 3, "arc": 120}, "l": {"r": 18, "w": 4, "arc": 100}}
STATUS_IDS = ["bleed", "burn", "poison", "regen", "slow", "stun", "fear", "weakness", "vulnerability", "shield", "curse"]

DEFINITIONS = (
    [{"id": f"fx/combat_slash_{k}", "kind": "slash", "size": k} for k in SLASHES]
    + [{"id": "fx/combat_spark", "kind": "spark"},
       {"id": "fx/combat_puff_ooze", "kind": "puff", "ramp": "poison"},
       {"id": "fx/combat_puff_bone", "kind": "puff", "ramp": "bone"},
       {"id": "fx/combat_puff_ichor", "kind": "puff", "ramp": "void_purple"},
       {"id": "fx/combat_death_puff", "kind": "death"},
       {"id": "fx/combat_bolt", "kind": "bolt"}]
    + [{"id": f"status/icon/{s}", "kind": "icon", "icon": s} for s in STATUS_IDS]
)


def generate(d: dict, rng: np.random.Generator, pal: Palette) -> tuple[list[Frame], list[Anim]]:
    k = d["kind"]
    if k == "slash":
        return slash(d, pal)
    if k == "spark":
        return spark(d, pal)
    if k == "puff":
        return puff(d, rng, pal)
    if k == "death":
        return death(d, rng, pal)
    if k == "bolt":
        return bolt(d, pal)
    if k == "icon":
        return [Frame(d["id"], icon(d["icon"], pal), 0, 0)], []
    raise ValueError(f"unknown kind {k}")


# ------------------------------------------------------------------------------------------- slashes

def slash(d: dict, pal: Palette) -> tuple[list[Frame], list[Anim]]:
    """A crescent swept clockwise (screen) across the swing arc: frames 0-2 grow from the start edge with a bright
    leading tip, frame 3 is the thinned trail. Polar mask around the origin (the swinger's body centre)."""
    cfg = SLASHES[d["size"]]
    R, W, A = cfg["r"], cfg["w"], cfg["arc"]
    size = 2 * (R + 3)
    o = size // 2
    bone = pal.ramp("bone")
    frames, anims = [], []
    ys, xs = np.mgrid[0:size, 0:size].astype(np.float64)
    dx, dy = xs + 0.5 - o, ys + 0.5 - o
    rr = np.sqrt(dx * dx + dy * dy)
    ang = np.degrees(np.arctan2(-dy, dx))                 # GameMaker angles: 0 = right, 90 = up
    for dname, centre in DIRS.items():
        keys = []
        rel = (ang - centre + 540.0) % 360.0 - 180.0      # -180..180 around the swing direction
        # clockwise on screen = decreasing angle: start at +A/2, sweep to -A/2
        t = (A / 2 - rel) / A                             # 0 at the start edge, 1 at the end edge
        for f in range(4):
            cv = Canvas.new(size, size)
            if f < 3:
                head = (f + 1) / 3.0
                tail = max(0.0, head - 0.75)
                band = (rr >= R - W) & (rr <= R) & (t >= tail) & (t <= head)
                # taper: thinner toward the tail
                taper = (t - tail) / max(0.001, head - tail)
                inner = R - W * np.clip(0.35 + 0.65 * taper, 0, 1)
                band &= rr >= inner
                cv.px[band] = bone[2]
                cv.px[band & (rr >= R - 1.2)] = bone[3]
                cv.px[band & (t >= head - 0.12)] = bone[3]
                cv.px[band & (rr < inner + 1.0) & (t < head - 0.12)] = bone[1]
            else:
                band = (rr >= R - 1.6) & (rr <= R) & (t >= 0.45) & (t <= 1.0)
                cv.px[band] = bone[1]
                cv.px[band & (t >= 0.85)] = bone[2]
            key = f"{d['id']}/{dname}_{f}"
            frames.append(Frame(key, cv, o, o))
            keys.append(key)
        anims.append(Anim(f"{d['id']}/{dname}", keys, 16, loop=False))
    return frames, anims


# ------------------------------------------------------------------------------------------- sparks / puffs / bolt

def spark(d: dict, pal: Palette) -> tuple[list[Frame], list[Anim]]:
    gold, bone = pal.ramp("holy_gold"), pal.ramp("bone")
    rays = [(1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (-1, -1), (1, -1), (-1, 1)]
    lens = [(1, 2), (2, 4), (4, 6), (5, 6)]
    frames, keys = [], []
    for f, (l0, l1) in enumerate(lens):
        cv = Canvas.new(16, 16)
        for i, (rx, ry) in enumerate(rays):
            diag = rx != 0 and ry != 0
            a, b = (l0 - (1 if diag else 0)), (l1 - (2 if diag else 0))
            for s in range(max(0, a), max(0, b) + 1):
                c = gold[3] if s <= a + 1 else gold[2]
                if f == 3:
                    if s < b - 1:
                        continue
                    c = gold[1]
                cv.set(8 + rx * s, 8 + ry * s, c)
        if f < 2:
            cv.set(8, 8, bone[3])
            cv.set(7, 8, gold[3]); cv.set(9, 8, gold[3]); cv.set(8, 7, gold[3]); cv.set(8, 9, gold[3])
        key = f"{d['id']}/play_{f}"
        frames.append(Frame(key, cv, 8, 8))
        keys.append(key)
    return frames, [Anim(f"{d['id']}/play", keys, 20, loop=False)]


def _blob(cv: Canvas, pal: Palette, cx: float, cy: float, r: float, ramp: list[int], lit: bool = True) -> None:
    m = ellipse_mask(cv.w, cv.h, cx, cy, r, r)
    cv.px[m] = ramp[1]
    if r >= 1.5:
        core = ellipse_mask(cv.w, cv.h, cx - 0.4, cy - 0.4, r * 0.55, r * 0.55)
        cv.px[core & m] = ramp[2]
        if lit:
            cv.set(int(cx - r * 0.45), int(cy - r * 0.45), ramp[3])


def puff(d: dict, rng: np.random.Generator, pal: Palette) -> tuple[list[Frame], list[Anim]]:
    """Five droplets / motes burst outward from the hit point and shrink (no blood: ooze, bone dust, ichor)."""
    ramp = pal.ramp(d["ramp"])
    n = 5
    angs = sorted(float(a) for a in rng.uniform(0, 360, n))
    speeds = [float(s) for s in rng.uniform(1.6, 2.4, n)]
    frames, keys = [], []
    for f in range(4):
        cv = Canvas.new(16, 16)
        for i in range(n):
            dist = speeds[i] * (f + 0.6)
            cx = 8 + math.cos(math.radians(angs[i])) * dist
            cy = 8 - math.sin(math.radians(angs[i])) * dist * 0.8 + f * 0.6     # a little gravity
            r = max(0.6, 2.2 - f * 0.55)
            _blob(cv, pal, cx, cy, r, ramp, lit=f < 2)
        if f == 0:
            _blob(cv, pal, 8, 8, 2.6, ramp)
        outline(cv, pal, pal.idx("outline"))
        key = f"{d['id']}/play_{f}"
        frames.append(Frame(key, cv, 8, 8))
        keys.append(key)
    return frames, [Anim(f"{d['id']}/play", keys, 14, loop=False)]


def death(d: dict, rng: np.random.Generator, pal: Palette) -> tuple[list[Frame], list[Anim]]:
    """Grey-violet soul smoke: a ring of puffs rises and dissolves over 5 frames."""
    smoke = [pal.idx("shade_2"), pal.idx("shade_3"), pal.idx("shade_4"), pal.idx("void_3")]
    n = 7
    angs = [i * 360.0 / n + float(rng.uniform(-12, 12)) for i in range(n)]
    frames, keys = [], []
    for f in range(5):
        cv = Canvas.new(24, 24)
        for i in range(n):
            dist = 4.5 + f * 1.6
            cx = 12 + math.cos(math.radians(angs[i])) * dist
            cy = 15 - math.sin(math.radians(angs[i])) * dist * 0.55 - f * 1.4
            r = max(0.7, [1.9, 2.2, 1.9, 1.4, 1.0][f])
            if f >= 3 and (i + f) % 2 == 0:
                continue                                   # dissolving
            _blob(cv, pal, cx, cy, r, smoke, lit=f <= 1)
        if f <= 1:                                         # the soul wisp rising from the centre
            for k in range(3 + f * 2):
                cv.set(12, 15 - f * 2 - k, smoke[3] if k < 2 else smoke[2])
        outline(cv, pal, pal.idx("outline"))
        key = f"{d['id']}/play_{f}"
        frames.append(Frame(key, cv, 12, 18))
        keys.append(key)
    return frames, [Anim(f"{d['id']}/play", keys, 12, loop=False)]


def bolt(d: dict, pal: Palette) -> tuple[list[Frame], list[Anim]]:
    g = pal.ramp("necro_green")
    frames, keys = [], []
    for f in range(4):
        cv = Canvas.new(8, 8)
        r = 2.4 if f % 2 == 0 else 2.0
        m = ellipse_mask(8, 8, 4, 4, r, r)
        cv.px[m] = g[2]
        cv.px[ellipse_mask(8, 8, 3.6, 3.6, 1.1, 1.1) & m] = g[3]
        tail = [(1, 4), (0, 4)] if f % 2 == 0 else [(1, 3), (0, 5)]
        for (x, y) in tail:
            cv.set(x, y, g[1])
        outline(cv, pal, pal.idx("outline"))
        key = f"{d['id']}/fly_{f}"
        frames.append(Frame(key, cv, 4, 4))
        keys.append(key)
    return frames, [Anim(f"{d['id']}/fly", keys, 12, loop=True)]


# ------------------------------------------------------------------------------------------- 12x12 status icons
# '.' transparent, 'o' outline, '1'..'4' = ramp shades dark -> light of the icon's ramp, 'w' = bone highlight.

ICONS = {
    "bleed": ("cloth_red", [
        ".....o......", "....o4o.....", "....o43o....", "...o443o....", "...o4333o...", "..o443332o..",
        "..o433332o..", "..o433322o..", "..o333222o..", "...o3322o...", "....oooo....", "............"]),
    "burn": ("fire", [
        ".....o......", "....o4o.....", "....o43o..o.", "...o433o.o4o", "..o43333o43o", "..o4322333o.",
        ".o432112233o", ".o321111233o", ".o321111123o", "..o3211113o.", "...oo2222o..", ".....oooo..."]),
    "poison": ("poison", [
        "............", "....oooo....", "...o4433o...", "..o433322o..", "..o4o33o2o..", "..o32oo22o..",
        "...o3223o...", "....o22o....", "...o3oo2o...", "..o3o..o2o..", "...o....o...", "............"]),
    "regen": ("necro_green", [
        "............", "....oooo....", "....o44o....", "....o43o....", ".oooo43oooo.", ".o44443333o.",
        ".o33332222o.", ".oooo32oooo.", "....o32o....", "....o21o....", "....oooo....", "............"]),
    "slow": ("ghost_blue", [
        "............", "..oooooooo..", "..o444444o..", "...o4334o...", "....o33o....", ".....oo.....",
        ".....oo.....", "....o22o....", "...o2112o...", "..o211112o..", "..oooooooo..", "............"]),
    "stun": ("holy_gold", [
        "............", ".o....o.....", "o4o..o4o..o.", ".o..o434o.o4", "....oo4oo..o", "......o.....",
        "..o.........", ".o4o....o...", "o434o..o4o..", ".o4o....o...", "..o.........", "............"]),
    "fear": ("void_purple", [
        "............", "............", "...oooooo...", "..o443333o..", ".o43ooo332o.", "o43o44o332o.",
        "o43o41o322o.", ".o32ooo22o..", "..o32222o...", "...oooooo...", ".o..o..o..o.", "............"]),
    "weakness": ("metal", [
        "........ooo.", ".......o44o.", "......o43o..", ".....o43o...", "....o32o....", "...o..o.....",
        "..o2o.......", ".o21o.......", "o21o..oo....", "o1o..o..o...", ".oo.........", "............"]),
    "vulnerability": ("cloth_red", [
        "............", ".oooooooooo.", ".o44434444o.", ".o433o3333o.", ".o3332o332o.", ".o33322o32o.",
        "..o322o222o.", "..o22o222o..", "...o2o12o...", "....o11o....", ".....oo.....", "............"]),
    "shield": ("ghost_blue", [
        "............", ".oooooooooo.", ".o44444443o.", ".o44333332o.", ".o43333322o.", ".o43333222o.",
        "..o3332222o.", "..o332221o..", "...o32221o..", "....o221o...", ".....oo.....", "............"]),
    "curse": ("void_purple", [
        "............", "...oooooo...", "..o444443o..", ".o43333332o.", ".o3oo33oo2o.", ".o3oo32oo2o.",
        ".o33332222o.", "..o32oo21o..", "..o3o22o1o..", "...o2o1oo...", "....ooo.....", "............"]),
}


def icon(name: str, pal: Palette) -> Canvas:
    ramp_name, rows = ICONS[name]
    ramp = pal.ramp(ramp_name)
    if len(rows) != 12 or any(len(r) != 12 for r in rows):
        raise ValueError(f"status icon {name}: map must be 12x12")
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


# ------------------------------------------------------------------------------------------- checks (gen_combat)

EXPECTED = {f"fx/combat_slash_{k}/{dn}": 4 for k in SLASHES for dn in DIRS}
EXPECTED.update({"fx/combat_spark/play": 4, "fx/combat_puff_ooze/play": 4, "fx/combat_puff_bone/play": 4,
                 "fx/combat_puff_ichor/play": 4, "fx/combat_death_puff/play": 5, "fx/combat_bolt/fly": 4})


def check_combat_doc(doc: dict) -> list[str]:
    """Frame counts per animation, sizes (16-40 px effects, 8 px bolt, 12x12 icons), every status icon present,
    no empty frame (w/h > 0)."""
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
            elif not (4 <= f["w"] <= 42 and 4 <= f["h"] <= 42):
                errs.append(f"{fk}: {f['w']}x{f['h']} outside 4..42 px")
    for s in STATUS_IDS:
        f = frames.get(f"status/icon/{s}")
        if f is None or (f["w"], f["h"]) != (12, 12):
            errs.append(f"status/icon/{s} missing or not 12x12")
    return errs
