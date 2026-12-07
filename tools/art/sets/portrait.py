"""Art set `portrait`: the large head-and-shoulders portrait of character creation and the Character screen
(64x72, drawn x3 / x1). Tint layers are coloured at runtime with the same choices as the in-game sprite.
Faces and the newer hair styles are built from the parameters in datafiles/data/appearance.json.

Keys ui/portrait/<name>, drawn in this order:
  back_<hair> (hair)        body_<outfit>_<build> (dye_a)     trim_<outfit>_<build> (dye_b)
  neck_<sex>_<build> (skin) head_<face id> (skin)             mark_<mark>
  blush, shadow_<colour>    eyes_<shape>_<sex>, liner         iris_<shape> (eye colour)
  mouth_<sex>_<mouth>       lips_<colour>_<mouth>             beauty_<id>
  beard_<beard> (hair)      brows_<shape>_<sex> (hair)        hair_<hair> (hair)
Origin top-left, light from the top-left. Tint levels: 0 outline .. 4 the chosen colour at full strength.
"""
from __future__ import annotations

import json
from pathlib import Path

import numpy as np

from atlas import Anim, Frame
from canvas import Canvas, ellipse_mask, outline, polygon_mask
from palette import Palette

SET = {"name": "portrait", "group": "portrait", "preload": True, "version": 3,
       "tint_slots": ["skin", "hair", "dye_a", "dye_b", "dye_c"]}

W, H = 64, 72
SEXES = ("male", "female")
BUILDS = ("slim", "average", "broad")
APPEARANCE = json.loads((Path(__file__).resolve().parents[3] / "datafiles" / "data" / "appearance.json")
                        .read_text(encoding="utf-8-sig"))
FACES = {r["id"]: r for r in APPEARANCE["faces"]}
HAIR_ROWS = {r["id"]: r for r in APPEARANCE["hair_styles"]}
EYES = ("standard", "narrow", "wide", "hooded", "almond", "round", "deep", "tilted")
BROWS = ("soft", "thick", "thin", "arched", "flat", "angled", "heavy", "short")
LIPS = ("rose", "crimson", "plum", "black")
SHADOWS = ("smoke", "violet", "moss", "gold")
BEAUTY = ("cheek", "lip", "eye", "chin", "pair", "gem")
MOUTHS = ("calm", "smile", "grim")
MARKS = ("scar", "freckles", "runes")
BEARDS = ("stubble", "short", "full")
HAIRS = tuple(HAIR_ROWS)
OUTFITS = ("m_tunic", "m_jerkin", "m_robe", "f_dress", "f_leathers", "f_robe")


def _defs() -> list[dict]:
    out = [{"id": f"iris_{e}", "kind": "iris", "eyes": e} for e in EYES]
    out += [{"id": f"eyes_{e}_{s}", "kind": "eyes", "eyes": e, "sex": s} for e in EYES for s in SEXES]
    out += [{"id": f"brows_{b}_{s}", "kind": "brows", "brows": b, "sex": s} for b in BROWS for s in SEXES]
    out += [{"id": f"mouth_{s}_{m}", "kind": "mouth", "sex": s, "mouth": m} for s in SEXES for m in MOUTHS]
    out += [{"id": f"lips_{c}_{m}", "kind": "lips", "colour": c, "mouth": m} for c in LIPS for m in MOUTHS]
    out += [{"id": f"shadow_{c}", "kind": "shadow", "colour": c} for c in SHADOWS]
    out += [{"id": "blush", "kind": "blush"}, {"id": "liner", "kind": "liner"}]
    out += [{"id": f"beauty_{b}", "kind": "beauty", "beauty": b} for b in BEAUTY]
    out += [{"id": f"mark_{m}", "kind": "mark", "mark": m} for m in MARKS]
    out += [{"id": f"beard_{b}", "kind": "beard", "beard": b} for b in BEARDS]
    out += [{"id": f"hair_{h}", "kind": "hair", "hair": h} for h in HAIRS]
    out += [{"id": f"back_{h}", "kind": "back", "hair": h} for h in HAIRS]
    out += [{"id": f"neck_{s}_{b}", "kind": "neck", "sex": s, "build": b} for s in SEXES for b in BUILDS]
    out += [{"id": f"head_{f}", "kind": "head", "face": f} for f in FACES]
    for part in ("body", "trim"):
        out += [{"id": f"{part}_{o}_{b}", "kind": part, "outfit": o, "build": b} for o in OUTFITS for b in BUILDS]
    return [dict(d, id="ui/portrait/" + d["id"]) for d in out]


DEFINITIONS = _defs()


def oval(cx, cy, rx, ry):
    return ellipse_mask(W, H, cx, cy, rx, ry)


def poly(*pts):
    return polygon_mask(W, H, list(pts))


def mirror(pts):
    return [(64 - x, y) for x, y in pts]


def fill(cv: Canvas, mask: np.ndarray, c: int) -> None:
    cv.px[mask] = c


def run(cv: Canvas, x0: int, x1: int, y: int, c: int) -> None:
    for x in range(x0, x1 + 1):
        cv.set(x, y, c)


# ------------------------------------------------------------------------------------------- head

# half outline of the jaw, from the temple to the chin (male, left side; female faces are a pixel narrower)
JAW = {
    "soft": [(19, 28), (20, 37), (24, 43), (29, 46)], "sharp": [(19, 28), (21, 36), (26, 43), (30, 48)],
    "strong": [(18, 28), (18, 39), (22, 45), (27, 47)], "round": [(18, 28), (18, 36), (22, 43), (29, 46)],
    "point": [(20, 28), (23, 37), (28, 44), (31, 49)], "square": [(18, 28), (18, 42), (23, 47), (28, 48)],
    "narrow": [(21, 28), (22, 38), (26, 44), (30, 47)], "wide": [(17, 28), (17, 37), (23, 44), (29, 46)],
    "heart": [(18, 28), (21, 35), (27, 42), (31, 46)], "long": [(20, 28), (21, 39), (25, 46), (29, 50)],
}
NECK = {("male", "slim"): 6, ("male", "average"): 7, ("male", "broad"): 9,
        ("female", "slim"): 4, ("female", "average"): 5, ("female", "broad"): 6}
# nose: single pixels, then (x0, x1, y, level) runs
NOSE = {
    "straight": ([(33, 30), (33, 31), (33, 32), (33, 33), (34, 34), (34, 35)], [(30, 33, 36, 3)]),
    "button": ([(33, 33), (34, 34)], [(31, 33, 35, 3)]),
    "hooked": ([(33, 29), (34, 30), (34, 31), (35, 32), (35, 33), (34, 34), (34, 35)], [(31, 33, 36, 2)]),
    "broad": ([(34, 31), (34, 32), (34, 33), (35, 34), (36, 35), (28, 35)], [(29, 35, 36, 3), (30, 31, 36, 2), (34, 35, 36, 2)]),
    "long": ([(33, y) for y in range(29, 37)] + [(34, 36)], [(30, 33, 37, 3)]),
    "upturned": ([(33, 31), (33, 32), (34, 33)], [(30, 34, 34, 3), (31, 31, 34, 2), (33, 33, 34, 2)]),
    "aquiline": ([(33, 29), (33, 30), (34, 31), (34, 32), (34, 33), (33, 34), (33, 35)], [(30, 33, 36, 3)]),
    "flat": ([(34, 33), (34, 34)], [(29, 35, 35, 3)]),
}


def neck(pal: Palette, sex: str, build: str) -> Canvas:
    cv = Canvas.new(W, H, tint=True)
    n = NECK[(sex, build)]
    mask = poly((32 - n, 38), (32 + n, 38), (32 + n, 52), (32, 58), (32 - n, 52))
    fill(cv, mask, 3)
    fill(cv, mask & poly((22, 40), (42, 40), (42, 50), (32, 52), (22, 47)), 2)          # shadow under the chin
    outline(cv, pal)
    return cv


def detail(cv: Canvas, head: np.ndarray, kind: str) -> None:
    if kind == "cheekbones":
        fill(cv, head & poly((20, 33), (25, 36), (28, 42), (23, 40)), 3)
        run(cv, 37, 41, 35, 3)
    elif kind == "hollow":
        fill(cv, head & poly((21, 35), (26, 38), (27, 42), (23, 40)), 3)
        fill(cv, head & poly((43, 35), (38, 38), (37, 42), (41, 40)), 2)
        run(cv, 23, 28, 32, 3)
        run(cv, 36, 41, 32, 3)
    elif kind == "dimples":
        for x, y in ((26, 39), (26, 40), (38, 39), (38, 40)):
            cv.set(x, y, 2)
    elif kind == "lines":
        run(cv, 27, 36, 21, 3)
        for x, y in ((28, 36), (27, 37), (27, 38), (37, 36), (38, 37), (38, 38)):
            cv.set(x, y, 3)
    elif kind == "age":
        for x0, x1, y in ((26, 37, 19), (28, 35, 22), (23, 27, 33), (37, 41, 33)):
            run(cv, x0, x1, y, 3)
        for x, y in ((28, 36), (27, 37), (26, 38), (26, 39), (37, 36), (38, 37), (39, 38), (39, 39), (20, 29), (44, 29),
                     (26, 43), (38, 43)):
            cv.set(x, y, 2)
    elif kind == "cleft":
        run(cv, 28, 36, 45, 3)
        cv.set(32, 44, 2)
        cv.set(32, 45, 2)
    elif kind == "chubby":
        for x, y in ((22, 34), (22, 35), (22, 36), (23, 38), (24, 39), (42, 34), (42, 35), (42, 36), (41, 38), (40, 39)):
            cv.set(x, y, 3)
        run(cv, 29, 35, 44, 3)
    elif kind == "stern":
        for y in (22, 23, 24):
            cv.set(30, y, 3)
            cv.set(34, y, 3)
        for x, y in ((28, 39), (28, 40), (36, 39), (36, 40)):
            cv.set(x, y, 3)
    elif kind == "laugh":
        for x, y in ((21, 29), (21, 31), (43, 29), (43, 31), (27, 38), (26, 39), (37, 38), (38, 39)):
            cv.set(x, y, 3)


def head(pal: Palette, face: str) -> Canvas:
    f = FACES[face]
    female = f["sex"] == "female"
    cv = Canvas.new(W, H, tint=True)
    fill(cv, oval(18.5, 31, 2.6, 4) | oval(45.5, 31, 2.6, 4), 3)
    jaw = [(x + (1 if female else 0), y - (1 if female and y > 40 else 0)) for x, y in JAW[f["jaw"]]]
    mask = oval(32, 26, 13.4 - (0.5 if female else 0), 14.5) | poly(*(jaw + mirror(jaw)[::-1]))
    fill(cv, mask, 4)
    fill(cv, mask & poly((42, 16), (50, 16), (50, 40), (36, 51), (33, 51), (40, 39), (43, 30)), 3)
    run(cv, 23, 28, 27, 3)
    run(cv, 36, 41, 27, 3)
    if f["eyes"] == "deep":
        for y in (25, 26, 27):
            run(cv, 23, 28, y, 3 if y < 27 else 2)
            run(cv, 36, 41, y, 3 if y < 27 else 2)
    dots, runs = NOSE[f["nose"]]
    for x, y in dots:
        cv.set(x, y, 3)
    for x0, x1, y, c in runs:
        run(cv, x0, x1, y, c)
    detail(cv, mask, f["detail"])
    cv.set(18, 31, 2)
    cv.set(45, 31, 2)
    outline(cv, pal)
    return cv


# one eye (the left one, x 23..28): lid pixels, white pixels, iris pixels, pupil; the right eye mirrors the lids
def _span(x0, x1, y):
    return [(x, y) for x in range(x0, x1 + 1)]


EYE = {
    "standard": (_span(23, 28, 28), _span(24, 27, 29) + _span(24, 27, 30), [(25, 29), (26, 29), (25, 30)], (26, 30)),
    "narrow": (_span(23, 28, 29), _span(24, 27, 30), [(25, 30)], (26, 30)),
    "wide": (_span(24, 27, 27) + [(23, 28), (28, 28)], _span(24, 27, 28) + _span(24, 27, 29) + _span(24, 27, 30),
             [(25, 29), (26, 29), (25, 30)], (26, 30)),
    "hooded": (_span(23, 28, 28) + _span(23, 25, 29), _span(26, 27, 29) + _span(24, 27, 30), [(25, 30), (26, 29)], (26, 30)),
    "almond": (_span(24, 27, 28) + [(23, 29), (28, 28), (22, 28)], _span(24, 27, 29) + _span(25, 26, 30),
               [(25, 29), (26, 29), (25, 30)], (26, 30)),
    "round": (_span(24, 27, 28) + _span(25, 26, 31), _span(23, 28, 29) + _span(24, 27, 30),
              [(25, 29), (26, 29), (25, 30)], (26, 30)),
    "deep": (_span(24, 27, 28), _span(24, 27, 29), [(25, 29)], (26, 29)),
    "tilted": ([(23, 27), (24, 28), (25, 28), (26, 29), (27, 29), (28, 29)], _span(24, 27, 30) + [(24, 29), (25, 29)],
               [(25, 29), (25, 30)], (26, 30)),
}


def eyes(pal: Palette, shape: str, sex: str) -> Canvas:
    cv = Canvas.new(W, H)
    dark, white = pal.idx("outline"), pal.ramp("bone")[-1]
    lid, whites, _iris, _pupil = EYE[shape]
    for x, y in whites:
        cv.set(x, y, white)
        cv.set(x + 13, y, white)
    top = min(y for _x, y in lid)
    for x, y in lid:
        cv.set(x, y, dark)
        cv.set(64 - x, y, dark)
    if sex == "female":                              # lashes
        outer = min(lid)
        for x, y in ((outer[0] - 1, outer[1] - 1), (24, top - 1), (26, top - 1)):
            cv.set(x, y, dark)
            cv.set(64 - x, y, dark)
    return cv


def iris(pal: Palette, shape: str) -> Canvas:
    cv = Canvas.new(W, H, tint=True)
    _lid, _white, spots, pupil = EYE[shape]
    for dx in (0, 13):
        for i, (x, y) in enumerate(spots):
            cv.set(x + dx, y, 4 if i == 0 else 3)
        cv.set(pupil[0] + dx, pupil[1], 0)
    return cv


# one brow (the left one) as (x, y); mirrored for the right
BROW = {
    "soft": _span(23, 28, 25), "thick": _span(23, 28, 25) + _span(24, 28, 24), "thin": _span(24, 27, 24),
    "arched": [(23, 26), (24, 25), (25, 24), (26, 24), (27, 24), (28, 25)], "flat": _span(22, 28, 25),
    "angled": [(23, 24), (24, 24), (25, 25), (26, 25), (27, 26), (28, 26)],
    "heavy": _span(22, 28, 25) + _span(23, 28, 26) + _span(25, 27, 24), "short": _span(25, 27, 25),
}


def brows(pal: Palette, shape: str, sex: str) -> Canvas:
    cv = Canvas.new(W, H, tint=True)
    level = 1 if sex == "male" else 2
    for x, y in BROW[shape]:
        cv.set(x, y, level)
        cv.set(64 - x, y, level)
    return cv


def mouth(pal: Palette, sex: str, kind: str) -> Canvas:
    cv = Canvas.new(W, H)
    lip = pal.ramp("cloth_red") if sex == "female" else pal.ramp("leather")
    line = lip[0]
    if kind == "calm":
        run(cv, 29, 35, 40, line)
    elif kind == "smile":
        run(cv, 30, 34, 41, line)
        cv.set(29, 40, line)
        cv.set(35, 40, line)
        cv.set(28, 39, line)
        cv.set(36, 39, line)
    else:
        run(cv, 30, 34, 40, line)
        cv.set(29, 41, line)
        cv.set(35, 41, line)
    if sex == "female":
        run(cv, 30, 34, 42 if kind == "smile" else 41, lip[2])
        cv.set(31, 39, lip[1])
        cv.set(33, 39, lip[1])
    return cv


def mark(pal: Palette, kind: str) -> Canvas:
    cv = Canvas.new(W, H)
    if kind == "scar":
        red = pal.ramp("cloth_red")
        for i, (x, y) in enumerate(((39, 22), (39, 23), (40, 24), (40, 25), (41, 31), (41, 32), (42, 33), (42, 34), (43, 35))):
            cv.set(x, y, red[1] if i % 3 else red[0])
    elif kind == "freckles":
        brown = pal.ramp("leather")[1]
        for x, y in ((23, 33), (26, 34), (24, 36), (29, 33), (36, 33), (39, 34), (41, 33), (38, 36), (33, 32)):
            cv.set(x, y, brown)
    else:                                           # runes: pale green marks under one eye and on the brow
        green = pal.ramp("necro_green")
        for x, y in ((32, 19), (32, 20), (32, 21), (31, 22), (33, 22), (24, 33), (24, 34), (24, 35), (25, 35), (26, 36),
                     (24, 37), (22, 34)):
            cv.set(x, y, green[2])
        cv.set(32, 20, green[-1])
        cv.set(24, 34, green[-1])
    return cv


def lips(pal: Palette, colour: str, kind: str) -> Canvas:
    """Painted lips over the mouth line of the same mouth shape."""
    cv = Canvas.new(W, H)
    ramp = {"rose": ("cloth_red", 3, 2), "crimson": ("cloth_red", 2, 1), "plum": ("cloth_purple", 2, 1),
            "black": ("cloth_black", 1, 0)}[colour]
    r = pal.ramp(ramp[0])
    light, dark = r[ramp[1]], r[ramp[2]]
    run(cv, 30, 34, 39 if kind != "smile" else 40, light)
    cv.set(32, 39 if kind != "smile" else 40, dark)
    run(cv, 29 if kind != "grim" else 30, 35 if kind != "grim" else 34, 40 if kind != "smile" else 41, dark)
    run(cv, 30, 34, 41 if kind != "smile" else 42, light)
    if kind == "smile":
        cv.set(29, 40, dark)
        cv.set(35, 40, dark)
    return cv


def shadow(pal: Palette, colour: str) -> Canvas:
    cv = Canvas.new(W, H)
    ramp, tone = {"smoke": ("cloth_black", 1), "violet": ("cloth_purple", 2), "moss": ("cloth_green", 2),
                  "gold": ("holy_gold", 2)}[colour]
    c = pal.ramp(ramp)[tone]
    for x0 in (23, 36):
        run(cv, x0, x0 + 5, 26, c)
        run(cv, x0, x0 + 5, 27, c)
        cv.set(x0 - 1 if x0 < 32 else x0 + 6, 27, c)
    return cv


def blush(pal: Palette) -> Canvas:
    cv = Canvas.new(W, H)
    c = pal.ramp("cloth_red")[-1]
    for x0, y0 in ((22, 34), (38, 34)):
        for dx, dy in ((0, 0), (2, 0), (4, 0), (1, 1), (3, 1), (2, 2)):
            cv.set(x0 + dx, y0 + dy, c)
    return cv


def liner(pal: Palette) -> Canvas:
    cv = Canvas.new(W, H)
    dark = pal.idx("outline")
    for x, y in ((22, 28), (21, 27), (23, 31), (24, 31), (25, 31), (26, 31)):
        cv.set(x, y, dark)
        cv.set(64 - x, y, dark)
    return cv


def beauty(pal: Palette, kind: str) -> Canvas:
    cv = Canvas.new(W, H)
    dark = pal.idx("outline")
    spots = {"cheek": [(25, 36)], "lip": [(37, 38)], "eye": [(40, 33)], "chin": [(35, 44)], "pair": [(24, 35), (26, 37)]}
    if kind == "gem":
        blue = pal.ramp("ghost_blue")
        for x, y in ((32, 20), (31, 21), (33, 21), (32, 22)):
            cv.set(x, y, blue[2])
        cv.set(32, 21, blue[-1])
    else:
        for x, y in spots[kind]:
            cv.set(x, y, dark)
    return cv


def beard(pal: Palette, kind: str) -> Canvas:
    cv = Canvas.new(W, H, tint=True)
    if kind == "stubble":
        jaw = poly((22, 36), (27, 38), (37, 38), (42, 36), (39, 43), (32, 47), (25, 43))
        gap = poly((28, 39), (36, 39), (36, 43), (28, 43))
        for y in range(H):
            for x in range(W):
                if jaw[y, x] and not gap[y, x] and y >= 39 and (x + 2 * y) % 4 == 0:
                    cv.set(x, y, 2)
        for x in range(30, 36, 2):
            cv.set(x, 38, 2)
        return cv
    if kind == "short":
        mask = poly((20, 33), (23, 38), (28, 38), (32, 37), (36, 38), (41, 38), (44, 33), (43, 41), (37, 48), (32, 50),
                    (27, 48), (21, 41))
    else:
        mask = poly((19, 31), (23, 37), (28, 38), (32, 37), (36, 38), (41, 37), (45, 31), (46, 44), (42, 55), (36, 62),
                    (32, 64), (28, 62), (22, 55), (18, 44))
    mask &= ~poly((28, 39), (37, 39), (36, 43), (29, 43))                               # the mouth stays free
    fill(cv, mask, 3)
    fill(cv, mask & poly((18, 32), (24, 40), (24, 56), (18, 46)), 4)
    fill(cv, mask & poly((40, 40), (46, 34), (46, 48), (38, 58)), 2)
    for x, y0, y1 in ((26, 45, 52), (32, 46, 56), (38, 45, 52), (29, 50, 58), (35, 50, 58)):
        for y in range(y0, y1):
            if mask[y, x]:
                cv.set(x, y, 2)
    outline(cv, pal)
    return cv


# ------------------------------------------------------------------------------------------- hair

def cap(lift: float = 0.0, width: float = 15.2) -> np.ndarray:
    top = oval(32, 22 - lift, width, 13.5 + lift)
    opening = poly((21, 27), (23, 22), (28, 19), (36, 19), (41, 22), (43, 27), (45, 48), (19, 48))
    return top & ~opening


def shade_hair(cv: Canvas, mask: np.ndarray, strands) -> None:
    fill(cv, mask, 3)
    fill(cv, mask & poly((14, 24), (20, 11), (31, 7), (27, 13), (21, 20), (19, 30)), 4)
    fill(cv, mask & poly((40, 10), (50, 22), (50, 66), (44, 66), (44, 26)), 2)
    for x0, y0, x1, y1 in strands:
        n = max(abs(x1 - x0), abs(y1 - y0), 1)
        for i in range(n + 1):
            x, y = round(x0 + (x1 - x0) * i / n), round(y0 + (y1 - y0) * i / n)
            if 0 <= x < W and 0 <= y < H and mask[y, x]:
                cv.px[y, x] = 2


def sides(depth_left: int, depth_right: int) -> np.ndarray:
    left = poly((17, 20), (22, 21), (21, 36), (23, depth_left - 8), (20, depth_left), (14, depth_left - 2), (15, 36))
    right = poly((47, 20), (42, 21), (43, 36), (41, depth_right - 8), (44, depth_right), (50, depth_right - 2), (49, 36))
    return left | right


def made_masks(s: dict) -> tuple[np.ndarray, np.ndarray, list]:
    """(front, behind, strands) of a style described by parameters."""
    lift, width = {"flat": (0, 14.4), "round": (1, 15.4), "high": (4, 15.8), "spiky": (1, 14.6), "shaved": (0, 13.8)}[s["top"]]
    front = cap(lift, width)
    if s["top"] == "spiky":
        for x, y in ((20, 12), (26, 4), (32, 2), (39, 4), (45, 12)):
            front |= poly((x - 4, y + 10), (x, y), (x + 4, y + 10))
    fringe = {"full": poly((20, 17), (44, 17), (44, 24), (38, 23), (32, 24), (26, 23), (20, 24)),
              "left": poly((20, 16), (44, 16), (42, 20), (33, 23), (22, 27)),
              "right": poly((20, 16), (44, 16), (42, 27), (31, 23), (22, 20)),
              "part": poly((20, 18), (31, 15), (24, 23), (20, 31)) | poly((44, 18), (33, 15), (40, 23), (44, 31))}
    front |= fringe.get(s["fringe"], np.zeros((H, W), dtype=bool))
    if s["sides"] == 1:
        front |= poly((18, 22), (22, 22), (20, 31), (18, 29)) | poly((42, 22), (46, 22), (46, 29), (44, 31))
    elif s["sides"] >= 2:
        depth = {2: 46, 3: 56, 4: 68}[s["sides"]]
        front |= sides(depth, depth)
    behind = oval(32, 24, 13.5, 12.5)
    if s["back"] == 1:
        behind = oval(32, 25, 15.5, 16)
    elif s["back"] == 2:
        behind = oval(32, 27, 18, 19)
    elif s["back"] == 3:
        behind = oval(32, 28, 18.5, 21) | poly((15, 30), (49, 30), (53, 56), (44, 60), (20, 60), (11, 56))
    elif s["back"] == 4:
        behind = oval(32, 28, 19, 22) | poly((14, 30), (50, 30), (57, 71), (7, 71))
    e = s["extra"]
    if e == "topknot":
        front |= oval(32, 7, 6, 5.5) | poly((28, 10), (36, 10), (35, 15), (29, 15))
    elif e == "twin_buns":
        front |= oval(19, 11, 6.5, 6.5) | oval(45, 11, 6.5, 6.5)
    elif e == "high_tail":
        front |= oval(36, 7, 6, 5)
        behind |= poly((36, 2), (48, 5), (55, 18), (53, 36), (57, 52), (50, 62), (47, 44), (48, 24), (40, 12))
    elif e == "side_tail":
        front |= oval(45, 33, 5, 5) | poly((42, 34), (52, 36), (54, 52), (49, 66), (44, 60), (45, 46))
    elif e == "twin_tails":
        for pts in (((17, 22), (10, 30), (8, 48), (12, 62), (18, 52), (16, 38)),):
            front |= poly(*pts) | poly(*mirror(list(pts))) | oval(17, 24, 4, 4) | oval(47, 24, 4, 4)
    elif e == "twin_braids":
        for y in (36, 42, 48, 54, 60):
            front |= oval(17, y, 3.8, 3.6) | oval(47, y, 3.8, 3.6)
    strands = []
    if s["texture"] == "straight":
        strands = [(32, 8, 24, 18), (32, 8, 40, 18), (17, 26, 17, 44), (47, 26, 47, 44), (28, 11, 22, 21)]
    elif s["texture"] == "wavy":
        for x in (16, 20, 44, 48, 26, 38):
            for y in range(10, 66, 8):
                strands += [(x, y, x + 3, y + 4), (x + 3, y + 4, x, y + 8)]
    elif s["texture"] == "curly":
        for y in range(6, 66, 5):
            for x in range(12 + (y // 5) % 2 * 3, 54, 6):
                strands += [(x, y, x + 1, y - 1), (x + 1, y - 1, x + 3, y)]
        bumps = front.copy()
        for y in range(8, 62, 6):
            for x in range(10, 56, 4):
                if front[y, x] and (not front[y, max(0, x - 3)] or not front[y, min(W - 1, x + 3)] or not front[max(0, y - 3), x]):
                    bumps |= oval(x, y, 3.2, 3.2)
        front = bumps & (cap(lift + 2, width + 2) | ~poly((20, 20), (44, 20), (44, 52), (20, 52)))
    else:                                            # locs
        for x in range(12, 54, 4):
            strands.append((x, 12, x, 66))
    return front, behind, strands


def hair(pal: Palette, style: str) -> Canvas:
    cv = Canvas.new(W, H, tint=True)
    s = HAIR_ROWS[style]
    if "top" in s:
        if s["top"] == "shaved":                     # stubble only, no outline
            mask = cap(0, 13.8)
            for y in range(H):
                for x in range(W):
                    if mask[y, x] and (x + y) % 2 == 0:
                        cv.set(x, y, 1)
            return cv
        mask, _behind, strands = made_masks(s)
        shade_hair(cv, mask, strands)
        outline(cv, pal)
        return cv
    short = poly((18, 22), (22, 22), (20, 31), (18, 29)) | poly((42, 22), (46, 22), (46, 29), (44, 31))
    if style == "cropped":
        mask = cap(0, 14.4) | short
        strands = ((24, 14, 22, 20), (32, 11, 30, 17), (40, 13, 41, 19), (28, 12, 26, 16), (36, 12, 36, 16))
    elif style == "shoulder":
        mask = cap(1, 16) | sides(54, 54)
        strands = ((32, 9, 24, 19), (32, 9, 40, 19), (17, 28, 18, 48), (20, 40, 19, 52), (46, 28, 45, 48), (43, 40, 45, 52))
    elif style == "ponytail":
        mask = cap(2, 14.2) | short | oval(42, 10, 4.5, 4)
        strands = ((22, 18, 36, 9), (26, 20, 40, 10), (32, 18, 44, 12), (19, 22, 27, 13))
    elif style == "swept":
        fringe = poly((19, 20), (24, 11), (36, 9), (47, 18), (48, 30), (44, 31), (41, 24), (33, 24), (25, 22), (20, 28))
        mask = cap(2, 15.6) | fringe | poly((16, 22), (21, 22), (20, 38), (16, 42), (15, 32))
        strands = ((22, 15, 40, 22), (26, 11, 45, 22), (31, 10, 46, 17), (20, 19, 32, 23), (17, 26, 17, 38))
    elif style == "long":
        mask = cap(2, 16.5) | sides(68, 68)
        strands = ((32, 7, 22, 19), (32, 7, 42, 19), (16, 28, 17, 62), (20, 42, 18, 66), (47, 28, 46, 62), (44, 42, 46, 66))
    elif style == "bun":
        mask = cap(1, 14.6) | oval(32, 6.5, 7.5, 6) | short
        strands = ((28, 4, 36, 4), (27, 8, 37, 8), (24, 16, 31, 11), (40, 16, 33, 11), (32, 12, 32, 18))
    elif style == "braid":
        mask = cap(1, 15.4) | short
        for y in (34, 40, 46, 52, 58):               # a braid over the right shoulder
            mask |= oval(47 - (y - 34) * 0.22, y, 4.2, 3.8)
        mask |= poly((39, 61), (45, 61), (43, 69), (40, 68))
        strands = ((23, 18, 40, 9), (45, 32, 49, 36), (44, 38, 49, 42), (43, 44, 48, 48), (42, 50, 47, 54),
                   (41, 56, 46, 60))
    else:                                           # mohawk
        mask = poly((27, 3), (37, 3), (40, 12), (37, 20), (32, 17), (27, 20), (24, 12))
        strands = ((29, 4, 29, 16), (33, 4, 33, 15), (36, 5, 36, 16))
        for y in range(11, 24):                      # shaved sides
            for x in range(19, 46):
                if (x + y) % 2 == 0 and cap(0, 13.8)[y, x] and not mask[y, x]:
                    cv.set(x, y, 1)
    stubble = cv.px.copy()
    shade_hair(cv, mask, strands)
    outline(cv, pal)
    keep = (stubble != 255) & (cv.px == 255)
    cv.px[keep] = stubble[keep]
    return cv


def back(pal: Palette, style: str) -> Canvas:
    cv = Canvas.new(W, H, tint=True)
    if "top" in HAIR_ROWS[style]:
        mask = made_masks(HAIR_ROWS[style])[1]
        if HAIR_ROWS[style]["top"] == "shaved":
            return cv
    elif style == "shoulder":
        mask = oval(32, 28, 18, 21) | poly((15, 30), (49, 30), (53, 56), (44, 60), (20, 60), (11, 56))
    elif style == "long":
        mask = oval(32, 28, 19, 22) | poly((14, 30), (50, 30), (56, 71), (8, 71))
    elif style == "ponytail":
        mask = poly((40, 8), (50, 11), (55, 22), (54, 36), (57, 50), (52, 60), (49, 46), (47, 34), (47, 22), (40, 15))
    elif style == "swept":
        mask = oval(32, 25, 16.5, 17) | poly((16, 28), (30, 28), (22, 46), (14, 44))
    elif style in ("mohawk", "bun"):
        mask = oval(32, 24, 12.5, 12)
    else:
        mask = oval(32, 24, 14, 13)
    fill(cv, mask, 2)
    fill(cv, mask & poly((8, 20), (24, 10), (20, 50), (10, 68)), 3)
    if style == "mohawk":
        fill(cv, mask, 1)
    outline(cv, pal)
    return cv


# ------------------------------------------------------------------------------------------- clothes

# half width of the shoulders at the bottom of the portrait, and how high they start
SHOULDERS = {("m", "slim"): (24, 50), ("m", "average"): (29, 48), ("m", "broad"): (32, 45),
             ("f", "slim"): (19, 52), ("f", "average"): (22, 51), ("f", "broad"): (27, 49)}


def torso_mask(outfit: str, build: str) -> np.ndarray:
    half, top = SHOULDERS[(outfit[0], build)]
    n = NECK[("male" if outfit[0] == "m" else "female", build)]
    left = [(32 - n - 1, top - 2), (32 - half + 7, top + 4), (32 - half + 1, top + 11), (32 - half, 72)]
    mask = poly(*(left + mirror(left)[::-1]))
    mask &= ~poly((32 - n, top - 6), (32 + n, top - 6), (32, top + 6))
    return mask


def body(pal: Palette, outfit: str, build: str) -> Canvas:
    cv = Canvas.new(W, H, tint=True)
    half, top = SHOULDERS[(outfit[0], build)]
    mask = torso_mask(outfit, build)
    if outfit == "f_dress":                          # a wide neckline
        mask &= ~poly((23, top - 4), (41, top - 4), (39, top + 8), (32, top + 11), (25, top + 8))
    if outfit == "f_leathers":
        mask &= ~poly((27, top - 4), (37, top - 4), (32, top + 14))
    fill(cv, mask, 3)
    fill(cv, mask & poly((32 - half, 72), (32 - half + 2, top + 9), (22, top + 2), (24, top + 8), (32 - half + 8, 72)), 4)
    fill(cv, mask & poly((43, top + 2), (32 + half, top + 11), (32 + half, 72), (32 + half - 9, 72)), 2)
    for x in (32 - half + 10, 32 + half - 10):       # arm creases
        fill(cv, mask & poly((x, top + 12), (x + 2, top + 12), (x + 1, 72), (x - 1, 72)), 1)
    if outfit == "m_jerkin":
        pad = oval(32 + half - 7, top + 8, 9, 6)
        fill(cv, pad, 4)
        fill(cv, pad & poly((32 + half - 7, top), (64, top), (64, top + 20), (32 + half - 10, top + 20)), 2)
    if outfit in ("m_robe", "f_robe"):               # a standing collar
        wing = 9 if outfit == "m_robe" else 11
        left = [(32 - wing, top - 6), (27, top - 3), (31, top + 10), (32 - wing - 3, top + 4)]
        fill(cv, poly(*left), 4)
        fill(cv, poly(*mirror(left)), 2)
    outline(cv, pal)
    return cv


def trim(pal: Palette, outfit: str, build: str) -> Canvas:
    cv = Canvas.new(W, H, tint=True)
    half, top = SHOULDERS[(outfit[0], build)]
    mask = torso_mask(outfit, build)
    if outfit == "m_tunic":
        band = poly((25, top - 2), (28, top - 2), (32, top + 6), (36, top - 2), (39, top - 2), (32, top + 11))
        fill(cv, band, 4)
        for y in (top + 12, top + 15, top + 18):     # laces
            run(cv, 30, 34, min(y, 71), 4)
    elif outfit == "m_jerkin":
        strap = poly((32 - half + 6, top + 3), (32 - half + 12, top + 2), (32 + half - 8, 72), (32 + half - 16, 72)) & mask
        fill(cv, strap, 3)
        buckle = poly((29, top + 11), (35, top + 11), (35, top + 17), (29, top + 17))
        fill(cv, buckle & mask, 4)
    elif outfit == "m_robe":
        stripe = (poly((28, top + 6), (31, top + 8), (31, 72), (27, 72)) | poly((36, top + 6), (33, top + 8), (33, 72), (37, 72)))
        fill(cv, stripe & mask, 4)
        clasp = oval(32, top + 10, 4, 4)
        fill(cv, clasp, 4)
        fill(cv, clasp & poly((32, top), (40, top), (40, top + 20), (31, top + 20)), 2)
    elif outfit == "f_dress":
        band = poly((23, top - 2), (25, top + 7), (32, top + 10), (39, top + 7), (41, top - 2), (43, top - 1),
                    (40, top + 10), (32, top + 14), (24, top + 10), (21, top - 1))
        fill(cv, band & mask, 4)
        gem = oval(32, top + 13, 2.6, 2.8)
        fill(cv, gem, 4)
    elif outfit == "f_leathers":
        corset = poly((22, top + 12), (27, top + 10), (32, top + 14), (37, top + 10), (42, top + 12), (39, 72), (25, 72))
        fill(cv, corset & mask, 3)
        fill(cv, corset & mask & poly((20, top), (29, top), (28, 72), (20, 72)), 4)
        for y in range(top + 15, 71, 3):             # laces
            run(cv, 30, 34, y, 1)
    else:                                            # f_robe: a moon brooch and a crossed front
        cross = (poly((24, top + 4), (27, top + 4), (40, 72), (37, 72))
                 | poly((40, top + 4), (37, top + 4), (34, top + 12), (36, top + 14)))
        fill(cv, cross & mask, 3)
        moon = oval(32, top + 10, 3.6, 3.6) & ~oval(34, top + 9, 3, 3)
        fill(cv, moon, 4)
    outline(cv, pal)
    return cv


def generate(d: dict, rng: np.random.Generator, pal: Palette) -> tuple[list[Frame], list[Anim]]:
    k, key = d["kind"], d["id"]
    tinted = {
        "iris": lambda: (iris(pal, d["eyes"]), "dye_c"), "brows": lambda: (brows(pal, d["brows"], d["sex"]), "hair"),
        "beard": lambda: (beard(pal, d["beard"]), "hair"), "hair": lambda: (hair(pal, d["hair"]), "hair"),
        "back": lambda: (back(pal, d["hair"]), "hair"), "neck": lambda: (neck(pal, d["sex"], d["build"]), "skin"),
        "head": lambda: (head(pal, d["face"]), "skin"), "body": lambda: (body(pal, d["outfit"], d["build"]), "dye_a"),
        "trim": lambda: (trim(pal, d["outfit"], d["build"]), "dye_b"),
    }
    fixed = {
        "eyes": lambda: eyes(pal, d["eyes"], d["sex"]), "mouth": lambda: mouth(pal, d["sex"], d["mouth"]),
        "lips": lambda: lips(pal, d["colour"], d["mouth"]), "shadow": lambda: shadow(pal, d["colour"]),
        "blush": lambda: blush(pal), "liner": lambda: liner(pal), "beauty": lambda: beauty(pal, d["beauty"]),
        "mark": lambda: mark(pal, d["mark"]),
    }
    if k in tinted:
        cv, tint = tinted[k]()
        return [Frame(key, cv, 0, 0, tint=tint)], []
    return [Frame(key, fixed[k](), 0, 0)], []


def check_portrait_doc(doc: dict) -> list[str]:
    frames = {f["key"]: f for f in doc.get("frames", [])}
    errs = []
    for d in DEFINITIONS:
        f = frames.get(d["id"])
        if f is None or (f["w"], f["h"]) != (W, H):
            errs.append(f"{d['id']}: missing or not {W}x{H}")
    return errs
