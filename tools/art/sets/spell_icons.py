"""Art set `spell_icons` (Step 23): 24x24 spell icons `icons/spell/<id>`: nine starter spells + one dev icon (+ 36 Step 28 icons from shared motifs).
Each has a 1 px frame in its school colour, a dark ground and one big silhouette. Deterministic (no randomness).
"""
from __future__ import annotations

import math

import numpy as np

from atlas import Anim, Frame
from canvas import Canvas, ellipse_mask, line, outline, polygon, rect
from palette import Palette

SET = {"name": "spell_icons", "group": "spell_icons", "preload": True, "version": 1, "tint_slots": []}

# id -> school ramp of the frame
SCHOOL_RAMP = {
    "bone_shard": "necro_green", "life_drain": "cloth_red", "curse_of_weakness": "void_purple",
    "bone_spike": "necro_green", "corpse_explosion": "necro_green", "grave_chill": "necro_green",
    "spectral_ward": "ghost_blue", "soul_harvest": "holy_gold", "raise_dead": "holy_gold", "dev": "metal",
}
DEFINITIONS = [{"id": f"icons/spell/{k}", "name": k} for k in sorted(SCHOOL_RAMP)]


def _disc(cv: Canvas, cx, cy, rx, ry, c) -> None:
    cv.px[ellipse_mask(cv.w, cv.h, cx, cy, rx, ry)] = c


def _skull(cv: Canvas, pal: Palette, cx: int, cy: int, eyes: int) -> None:
    b, o = pal.ramp("bone"), pal.idx("outline")
    _disc(cv, cx, cy, 5, 4.5, b[2])
    _disc(cv, cx - 1, cy - 1, 3, 2.5, b[3])
    rect(cv, cx - 3, cy + 3, 6, 3, b[2])
    for x in (cx - 3, cx + 1):
        rect(cv, x, cy, 2, 2, o)
        cv.set(x, cy, eyes)
    cv.set(cx - 1, cy + 2, o)
    for x in (cx - 2, cx, cx + 2):
        cv.set(x, cy + 5, o)


def bone_shard(cv: Canvas, pal: Palette) -> None:
    b, g = pal.ramp("bone"), pal.ramp("necro_green")
    for off, c in ((0, g[2]), (4, g[1]), (-4, g[1])):                 # speed lines
        line(cv, 3 + max(0, off), 20 + min(0, off), 9 + max(0, off), 14 + min(0, off), c)
    polygon(cv, [(8, 12), (20, 3), (13, 17), (9, 16)], b[2])
    polygon(cv, [(8, 12), (20, 3), (10, 14)], b[3])
    line(cv, 13, 15, 18, 6, b[1])


def life_drain(cv: Canvas, pal: Palette) -> None:
    red = pal.ramp("cloth_red")
    _disc(cv, 8.5, 9, 4.5, 4.5, red[2])
    _disc(cv, 15.5, 9, 4.5, 4.5, red[2])
    polygon(cv, [(4, 10.5), (20, 10.5), (12, 20)], red[2])
    _disc(cv, 8, 8, 2, 2, red[3])
    line(cv, 12, 6, 10, 11, pal.idx("outline"))                       # the crack that drains
    line(cv, 10, 11, 14, 13, pal.idx("outline"))
    line(cv, 14, 13, 11, 19, pal.idx("outline"))


def curse_of_weakness(cv: Canvas, pal: Palette) -> None:
    v, w = pal.ramp("void_purple"), pal.idx("linen_3")
    polygon(cv, [(2.5, 12), (12, 5), (21.5, 12), (12, 19)], v[2])
    polygon(cv, [(6, 12), (12, 8), (18, 12), (12, 16)], w)
    _disc(cv, 12, 12, 2.6, 2.6, v[3])
    rect(cv, 11, 10, 2, 5, pal.idx("outline"))
    for x in (7, 12, 17):                                             # drips
        line(cv, x, 18 if x == 12 else 16, x, 21 if x == 12 else 19, v[3])


def bone_spike(cv: Canvas, pal: Palette) -> None:
    b, d = pal.ramp("bone"), pal.ramp("dirt")
    for x, top, half in ((6, 11, 3), (18, 9, 3), (12, 2, 4)):
        polygon(cv, [(x - half, 19), (x + 0.5, top), (x + half + 1, 19)], b[2])
        polygon(cv, [(x - half, 19), (x + 0.5, top), (x, 19)], b[3])
    rect(cv, 2, 19, 20, 3, d[1])
    for x in (3, 8, 15, 20):
        cv.set(x, 19, d[2])


def corpse_explosion(cv: Canvas, pal: Palette) -> None:
    g, v = pal.ramp("necro_green"), pal.ramp("void_purple")
    pts = []
    for i in range(16):
        a = math.radians(i * 22.5)
        r = 10.5 if i % 2 == 0 else 6.0
        pts.append((12 + math.cos(a) * r, 12 + math.sin(a) * r))
    polygon(cv, pts, g[2])
    _disc(cv, 12, 12, 6, 6, g[3])
    _skull(cv, pal, 12, 10, v[3])


def grave_chill(cv: Canvas, pal: Palette) -> None:
    s = pal.ramp("snow_ice")
    for i in range(6):
        a = math.radians(i * 60 + 90)
        ex, ey = int(round(12 + math.cos(a) * 9)), int(round(12 + math.sin(a) * 9))
        line(cv, 12, 12, ex, ey, s[3])
        mx, my = 12 + math.cos(a) * 5.5, 12 + math.sin(a) * 5.5
        for side in (-50, 50):
            b = a + math.radians(side)
            line(cv, int(round(mx)), int(round(my)), int(round(mx + math.cos(b) * 3.5)), int(round(my + math.sin(b) * 3.5)), s[2])
    _disc(cv, 12, 12, 2.5, 2.5, s[3])


def spectral_ward(cv: Canvas, pal: Palette) -> None:
    gb = pal.ramp("ghost_blue")
    polygon(cv, [(4, 4), (20, 4), (20, 12), (12, 21), (4, 12)], gb[1])
    polygon(cv, [(6, 6), (18, 6), (18, 11.5), (12, 18.5), (6, 11.5)], gb[2])
    polygon(cv, [(6, 6), (12, 6), (12, 18.5), (6, 11.5)], gb[3])
    rect(cv, 11, 8, 2, 8, pal.idx("linen_3"))
    rect(cv, 8, 10, 8, 2, pal.idx("linen_3"))


def soul_harvest(cv: Canvas, pal: Palette) -> None:
    b, gb = pal.ramp("bone"), pal.ramp("ghost_blue")
    wood = pal.ramp("wood")
    line(cv, 6, 21, 16, 5, wood[2])
    line(cv, 7, 21, 17, 5, wood[1])
    polygon(cv, [(17, 4), (9, 3), (4, 8), (3, 13), (7, 8.5), (12, 7), (16, 7)], b[3])
    _disc(cv, 17, 16, 3.5, 3.5, gb[2])
    _disc(cv, 16.5, 15.5, 1.8, 1.8, gb[3])
    line(cv, 18, 19, 16, 21, gb[2])


def raise_dead(cv: Canvas, pal: Palette) -> None:
    """A bony hand bursting out of a grave mound."""
    b, d, g = pal.ramp("bone"), pal.ramp("dirt"), pal.ramp("necro_green")
    rect(cv, 10, 14, 5, 6, b[2])
    for x0, y0, x1, y1 in ((9, 13, 4, 7), (11, 12, 9, 3), (13, 12, 15, 3), (15, 14, 19, 8)):
        line(cv, x0, y0, x1, y1, b[3])
        line(cv, x0 + 1, y0, x1 + 1, y1, b[2])
        cv.set((x0 + x1) // 2, (y0 + y1) // 2, b[1])
    _disc(cv, 12, 22, 10, 4, d[1])
    for x in (5, 9, 15, 19):
        cv.set(x, 19, d[2])
    for x, y in ((4, 10), (20, 12), (5, 4), (19, 3)):
        cv.set(x, y, g[3])
        cv.set(x, y + 1, g[2])


def dev(cv: Canvas, pal: Palette) -> None:
    m, w = pal.ramp("metal"), pal.idx("linen_3")
    rect(cv, 8, 5, 8, 3, w)
    rect(cv, 14, 7, 3, 5, w)
    rect(cv, 11, 11, 4, 3, w)
    rect(cv, 11, 13, 3, 3, m[3])
    rect(cv, 11, 18, 3, 3, w)


PAINT = {
    "bone_shard": bone_shard, "life_drain": life_drain, "curse_of_weakness": curse_of_weakness,
    "bone_spike": bone_spike, "corpse_explosion": corpse_explosion, "grave_chill": grave_chill,
    "spectral_ward": spectral_ward, "soul_harvest": soul_harvest, "raise_dead": raise_dead, "dev": dev,
}


# ---------------------------------------------------------------- Step 28: 36 more icons built from shared motifs
# Each motif is a simple silhouette drawn in the spell's own school ramp plus bone / outline accents. They are deliberately plain:
# distinct at 24x24, not hand-polished (review log in docs/systems/skill_tree.md).
S28 = {  # id -> (frame ramp, motif)
    "death_coil": ("necro_green", "bolt"), "soul_rend": ("necro_green", "claw"), "reap": ("necro_green", "scythe"),
    "bone_nova": ("necro_green", "burst"), "winters_grasp": ("snow_ice", "flake"), "bone_cage": ("necro_green", "cage"),
    "spectral_chain": ("necro_green", "chain"), "ossuary_eruption": ("necro_green", "spikes"), "deaths_reckoning": ("necro_green", "skullburst"),
    "transfusion": ("cloth_red", "drop"), "hemorrhage": ("cloth_red", "wound"), "vampiric_touch": ("cloth_red", "fangs"),
    "crimson_veil": ("cloth_red", "veil"), "blood_boil": ("cloth_red", "burst"), "blood_pact": ("cloth_red", "pact"),
    "curse_of_decay": ("void_purple", "rot"), "curse_of_terror": ("void_purple", "eye"), "doom": ("void_purple", "hourglass"),
    "plague_cloud": ("poison", "cloud"), "blood_moon_ritual": ("void_purple", "moon"),
    "shadow_step": ("ghost_blue", "step"), "spirit_bolt": ("ghost_blue", "orb"), "soul_sight": ("ghost_blue", "eye"),
    "shadow_cloak": ("ghost_blue", "veil"), "disguise_self": ("ghost_blue", "mask"), "possess": ("ghost_blue", "swirl"),
    "necrotic_salve": ("wood", "leaf"), "terror_aura": ("metal", "crown"), "dread_decree": ("metal", "burst"), "fell_banner": ("metal", "banner"),
    "raise_fallen": ("metal", "hand"), "siege_legion": ("metal", "tower"), "apotheosis": ("metal", "star"),
    "bone_golem": ("holy_gold", "golem"), "wraith_call": ("holy_gold", "swirl"), "army_of_the_dead": ("holy_gold", "skullburst"),
}


def _m_bolt(cv, pal, r, a):
    polygon(cv, [(14, 2), (5, 13), (11, 13), (8, 22), (19, 9), (12.5, 9)], r[3])
    polygon(cv, [(14, 2), (5, 13), (9, 13), (12, 6)], a)


def _m_claw(cv, pal, r, a):
    for x in (6, 11, 16):
        polygon(cv, [(x, 4), (x + 3, 4), (x + 5, 20), (x + 2, 14)], r[3])
        line(cv, x + 1, 5, x + 3, 17, a)


def _m_scythe(cv, pal, r, a):
    line(cv, 5, 21, 17, 5, pal.ramp("wood")[2])
    line(cv, 6, 21, 18, 5, pal.ramp("wood")[1])
    polygon(cv, [(18, 4), (10, 3), (4, 8), (3, 13), (8, 8.5), (13, 7), (17, 7)], r[3])
    line(cv, 4, 12, 12, 5, a)


def _m_burst(cv, pal, r, a):
    pts = []
    for i in range(16):
        ang = math.radians(i * 22.5)
        rr = 10.5 if i % 2 == 0 else 5.5
        pts.append((12 + math.cos(ang) * rr, 12 + math.sin(ang) * rr))
    polygon(cv, pts, r[2])
    _disc(cv, 12, 12, 4.5, 4.5, r[3])
    _disc(cv, 12, 12, 2, 2, a)


def _m_flake(cv, pal, r, a):
    for i in range(6):
        ang = math.radians(i * 60 + 90)
        line(cv, 12, 12, int(round(12 + math.cos(ang) * 9)), int(round(12 + math.sin(ang) * 9)), r[3])
    _disc(cv, 12, 12, 3, 3, a)


def _m_cage(cv, pal, r, a):
    b = pal.ramp("bone")
    for x in (6, 10, 14, 18):
        rect(cv, x, 4, 2, 17, b[2])
    rect(cv, 4, 4, 16, 2, b[3])
    rect(cv, 4, 19, 16, 2, b[3])
    _disc(cv, 12, 12, 2, 2, a)


def _m_chain(cv, pal, r, a):
    for cx, cy in ((8, 8), (15, 15)):
        _disc(cv, cx, cy, 5, 4, r[3])
        _disc(cv, cx, cy, 3, 2, pal.idx("shade_1"))
    line(cv, 11, 11, 13, 13, a)


def _m_spikes(cv, pal, r, a):
    b = pal.ramp("bone")
    for x, top in ((5, 9), (10, 3), (15, 6), (20, 11)):
        polygon(cv, [(x - 2, 20), (x + 0.5, top), (x + 3, 20)], b[3])
    rect(cv, 2, 20, 20, 2, pal.ramp("dirt")[1])


def _m_skullburst(cv, pal, r, a):
    pts = []
    for i in range(16):
        ang = math.radians(i * 22.5)
        rr = 11 if i % 2 == 0 else 7
        pts.append((12 + math.cos(ang) * rr, 12 + math.sin(ang) * rr))
    polygon(cv, pts, r[2])
    _skull(cv, pal, 12, 11, a)


def _m_drop(cv, pal, r, a):
    polygon(cv, [(12, 2), (5, 13), (7, 18), (12, 21), (17, 18), (19, 13)], r[2])
    _disc(cv, 12, 15, 5, 5, r[2])
    line(cv, 9, 14, 10, 18, r[3])
    _disc(cv, 9.5, 15, 1.5, 1.5, a)


def _m_wound(cv, pal, r, a):
    polygon(cv, [(3, 8), (21, 14), (21, 17), (3, 11)], r[3])
    line(cv, 4, 10, 20, 15, pal.idx("outline"))
    for x in (8, 13, 18):
        line(cv, x, 16, x, 20, r[2])


def _m_fangs(cv, pal, r, a):
    b = pal.ramp("bone")
    polygon(cv, [(4, 5), (20, 5), (20, 9), (4, 9)], r[2])
    polygon(cv, [(5, 9), (10, 9), (7.5, 19)], b[3])
    polygon(cv, [(14, 9), (19, 9), (16.5, 19)], b[3])


def _m_veil(cv, pal, r, a):
    polygon(cv, [(12, 3), (21, 8), (19, 20), (12, 22), (5, 20), (3, 8)], r[2])
    polygon(cv, [(12, 3), (3, 8), (5, 20), (12, 22)], r[1])
    line(cv, 8, 10, 16, 10, a)
    line(cv, 8, 14, 16, 14, a)


def _m_pact(cv, pal, r, a):
    _disc(cv, 12, 12, 9, 9, r[2])
    _disc(cv, 12, 12, 6, 6, pal.idx("shade_1"))
    polygon(cv, [(12, 6), (17, 12), (12, 18), (7, 12)], a)


def _m_rot(cv, pal, r, a):
    _disc(cv, 12, 12, 8, 8, r[2])
    for x, y in ((9, 10), (14, 13), (11, 16), (15, 8)):
        _disc(cv, x, y, 1.6, 1.6, pal.idx("shade_1"))
    line(cv, 12, 20, 12, 23, r[3])


def _m_eye(cv, pal, r, a):
    polygon(cv, [(2, 12), (12, 5), (22, 12), (12, 19)], r[2])
    _disc(cv, 12, 12, 4, 4, pal.idx("linen_3"))
    _disc(cv, 12, 12, 2, 2, a if a != pal.idx("linen_3") else pal.idx("outline"))


def _m_hourglass(cv, pal, r, a):
    polygon(cv, [(5, 3), (19, 3), (12, 12)], r[3])
    polygon(cv, [(5, 21), (19, 21), (12, 12)], r[2])
    rect(cv, 4, 2, 16, 2, pal.ramp("bone")[2])
    rect(cv, 4, 20, 16, 2, pal.ramp("bone")[2])


def _m_cloud(cv, pal, r, a):
    for cx, cy, rr in ((8, 14, 5), (14, 11, 6), (17, 15, 4.5), (11, 16, 5)):
        _disc(cv, cx, cy, rr, rr, r[2])
    _disc(cv, 12, 10, 3, 3, r[3])


def _m_moon(cv, pal, r, a):
    _disc(cv, 12, 12, 9, 9, r[3])
    _disc(cv, 16, 10, 8, 8, pal.idx("shade_1"))
    cv.set(7, 7, a)
    cv.set(18, 18, a)


def _m_step(cv, pal, r, a):
    polygon(cv, [(4, 18), (12, 4), (20, 18), (12, 14)], r[2])
    polygon(cv, [(12, 4), (20, 18), (12, 14)], r[3])


def _m_orb(cv, pal, r, a):
    _disc(cv, 12, 12, 8, 8, r[2])
    _disc(cv, 10, 10, 4, 4, r[3])
    cv.set(9, 9, pal.idx("linen_3"))


def _m_mask(cv, pal, r, a):
    polygon(cv, [(4, 5), (20, 5), (19, 15), (12, 21), (5, 15)], r[2])
    rect(cv, 7, 9, 3, 2, pal.idx("outline"))
    rect(cv, 14, 9, 3, 2, pal.idx("outline"))
    line(cv, 9, 16, 15, 16, pal.idx("outline"))


def _m_swirl(cv, pal, r, a):
    for i in range(40):
        ang = i * 0.35
        rr = 1.0 + i * 0.22
        x, y = 12 + math.cos(ang) * rr, 12 + math.sin(ang) * rr
        if 1 <= x <= 22 and 1 <= y <= 22:
            _disc(cv, x, y, 1.2, 1.2, r[3] if i > 20 else r[2])


def _m_leaf(cv, pal, r, a):
    g = pal.ramp("necro_green")
    polygon(cv, [(4, 20), (6, 8), (14, 3), (20, 4), (19, 12), (11, 19)], g[2])
    line(cv, 5, 20, 18, 5, g[3])


def _m_crown(cv, pal, r, a):
    polygon(cv, [(3, 18), (3, 7), (8, 12), (12, 5), (16, 12), (21, 7), (21, 18)], r[3])
    rect(cv, 3, 18, 18, 3, r[2])
    for x in (7, 12, 17):
        cv.set(x, 19, a)


def _m_banner(cv, pal, r, a):
    line(cv, 6, 3, 6, 22, pal.ramp("wood")[2])
    polygon(cv, [(7, 4), (20, 6), (17, 10), (20, 14), (7, 14)], r[2])
    _skull(cv, pal, 13, 9, r[1]) if False else None
    line(cv, 9, 8, 15, 8, a)


def _m_hand(cv, pal, r, a):
    b = pal.ramp("bone")
    rect(cv, 8, 14, 8, 7, b[2])
    for x in (7, 10, 13, 16):
        rect(cv, x, 5 + (x % 3), 2, 10, b[3])
    _disc(cv, 12, 22, 9, 3, pal.ramp("dirt")[1])


def _m_tower(cv, pal, r, a):
    rect(cv, 6, 8, 12, 14, r[2])
    for x in (6, 10, 14):
        rect(cv, x, 4, 3, 4, r[3])
    rect(cv, 10, 15, 4, 7, pal.idx("outline"))


def _m_star(cv, pal, r, a):
    pts = []
    for i in range(10):
        ang = math.radians(i * 36 - 90)
        rr = 10.5 if i % 2 == 0 else 4.5
        pts.append((12 + math.cos(ang) * rr, 12 + math.sin(ang) * rr))
    polygon(cv, pts, r[3])
    _disc(cv, 12, 12, 2, 2, a)


def _m_golem(cv, pal, r, a):
    b = pal.ramp("bone")
    rect(cv, 7, 3, 10, 7, b[2])
    rect(cv, 4, 10, 16, 8, b[2])
    rect(cv, 6, 18, 4, 4, b[3])
    rect(cv, 14, 18, 4, 4, b[3])
    rect(cv, 9, 5, 2, 2, pal.idx("outline"))
    rect(cv, 13, 5, 2, 2, pal.idx("outline"))
    cv.set(12, 13, r[3])


_MOTIFS = {k[3:]: v for k, v in list(globals().items()) if k.startswith("_m_")}


def _make(spell_id):
    ramp_name, motif = S28[spell_id]

    def paint(cv: Canvas, pal: Palette) -> None:
        r = pal.ramp(ramp_name)
        accent = pal.idx("linen_3") if ramp_name != "metal" else pal.ramp("holy_gold")[2]
        _MOTIFS[motif](cv, pal, r, accent)
    return paint


for _id, (_ramp, _motif) in S28.items():
    SCHOOL_RAMP[_id] = _ramp
    PAINT[_id] = _make(_id)
DEFINITIONS = [{"id": f"icons/spell/{k}", "name": k} for k in sorted(SCHOOL_RAMP)]


def generate(d: dict, rng: np.random.Generator, pal: Palette) -> tuple[list[Frame], list[Anim]]:
    name = d["name"]
    ramp = pal.ramp(SCHOOL_RAMP[name])
    art = Canvas.new(24, 24)
    PAINT[name](art, pal)
    outline(art, pal, pal.idx("outline"))
    cv = Canvas.new(24, 24)
    cv.px[:] = pal.idx("shade_1")
    cv.px[ellipse_mask(24, 24, 12, 12, 10, 10)] = pal.idx("shade_2") if SCHOOL_RAMP[name] == "holy_gold" else ramp[0]
    m = art.mask()
    cv.px[m] = art.px[m]
    for a, b in ((0, 24), (23, 24)):
        cv.px[a, :b] = ramp[2]
        cv.px[:b, a] = ramp[2]
    return [Frame(d["id"], cv, 0, 0)], []


def check_icons_doc(doc: dict) -> list[str]:
    errs = []
    frames = {f["key"]: f for f in doc.get("frames", [])}
    for d in DEFINITIONS:
        f = frames.get(d["id"])
        if f is None or (f["w"], f["h"]) != (24, 24):
            errs.append(f"{d['id']}: missing or not 24x24")
    return errs
