"""gen_structures.py — structure kit generator (Step 09): wall / facade / window / door pieces per culture, floor
tiles, per-definition roofs, furniture and outdoor props. Config (cultures, materials, furniture list): sets/
structures.py. Contract: docs/systems/structures.md; piece resolution: tools/structure_defs.py.

Everything is drawn on 16-periodic material textures so neighbouring pieces continue seamlessly. Ruin / burnt pieces
are always operations on the base drawing (op_ruin_*, op_burn), never drawn by hand.
Light from the top-left; 1 px selective outline on props; walls / floors are full cells (no outline on joins).
"""
from __future__ import annotations

import numpy as np

import structure_defs as SD
from canvas import TRANSPARENT, Canvas, ellipse_mask, line, outline, value_noise
from gen_nature import crop_base, op_char, op_cut, op_erode
from palette import Palette

T = 16
CAP = 5                         # facade: cap rows (wall top seen from above), then the face, then 1 shadow row


def R(pal: Palette, names: list[str]) -> np.ndarray:
    return np.array([pal.idx(n) for n in names], dtype=np.uint8)


def rng_of(seed_fn, key: str) -> np.random.Generator:
    return np.random.Generator(np.random.PCG64(seed_fn(key)))


# ------------------------------------------------------------------------------------------- textures
# Each returns an int level array (0 dark .. 3 highlight) of shape (h, w); periodic over 16 px in x (and y for caps
# and floors). Colour = ramp[level].

def _lv(a) -> np.ndarray:
    return np.clip(a, 0, 3).astype(np.int64)


def tex_grain(rng, h=T, w=T, period=4) -> np.ndarray:
    """Planks along x (wall walkways, floors): a dark gap row per plank, seams at random x per plank row."""
    n = value_noise(w, h, 4, rng, tileable=True)
    a = np.where(n > 0.62, 3, np.where(n < 0.30, 1, 2))
    for y0 in range(0, h, period):
        a[min(h - 1, y0 + period - 1), :] = 0
        a[y0, :] = np.maximum(a[y0, :], 2)
        sx = int(rng.integers(0, w))
        a[y0:y0 + period - 1, sx] = 0
        if rng.random() < 0.5:
            sx2 = (sx + 8 + int(rng.integers(-2, 3))) % w
            a[y0:y0 + period - 1, sx2] = 0
    return _lv(a)


def tex_logs(rng, h=T, w=T, period=5) -> np.ndarray:
    """Horizontal logs (facade): highlight / mid / mid / shade / gap rows, knots."""
    prof = [3, 2, 2, 1, 0]
    a = np.array([[prof[(y % period)] for _ in range(w)] for y in range(h)])
    for _ in range(3):
        kx, ky = int(rng.integers(0, w)), int(rng.integers(0, h))
        if prof[ky % period] in (2, 1):
            a[ky, kx] = 0
            a[ky, (kx + 1) % w] = 1
    return _lv(a)


def tex_stakes(rng, h=T, w=T, width=4) -> np.ndarray:
    """Vertical stakes (palisade facade): lit left edge, shade right edge, dark gap."""
    prof = [3, 2, 1, 0]
    a = np.array([[prof[x % width] for x in range(w)] for _ in range(h)])
    n = value_noise(w, h, 4, rng, tileable=True)
    a = np.where((n < 0.25) & (a == 2), 1, a)
    return _lv(a)


def tex_blocks(rng, h=T, w=T, bw=8, bh=4, rough=0.0) -> np.ndarray:
    """Ashlar / slabs: mortar 0, block body 2 with noise flecks 1, top/left edge highlight 3, bottom shade 1."""
    a = np.full((h, w), 2)
    n = value_noise(w, h, 2, rng, tileable=True)
    a[n < 0.28 + rough] = 1
    for y in range(h):
        row = y // bh
        off = (bw // 2) * (row % 2)
        for x in range(w):
            k = (x + off) % bw
            if y % bh == bh - 1 or k == bw - 1:
                a[y, x] = 0
            elif y % bh == 0 or k == 0:
                a[y, x] = 3 if a[y, x] == 2 else 2
            elif y % bh == bh - 2:
                a[y, x] = min(a[y, x], 1)
    return _lv(a)


def tex_rubble(rng, h=T, w=T, cells=4) -> np.ndarray:
    """Irregular fieldstones (periodic Voronoi): mortar 0, stones 1/2 per seed, lit top edge 3."""
    step = w // cells
    pts = []
    tone = []
    for gy in range(h // step):
        for gx in range(cells):
            pts.append((gx * step + rng.random() * step, gy * step + rng.random() * step))
            tone.append(2 if rng.random() < 0.6 else 1)
    pts = np.array(pts)
    ys, xs = np.mgrid[0:h, 0:w].astype(np.float64)
    d = np.full((len(pts), h, w), 1e9)
    for i, (px, py) in enumerate(pts):
        dx = np.abs(xs + 0.5 - px)
        dy = np.abs(ys + 0.5 - py)
        dx = np.minimum(dx, w - dx)
        dy = np.minimum(dy, h - dy)
        d[i] = np.sqrt(dx * dx + dy * dy)
    order = np.argsort(d, axis=0)
    d1 = np.take_along_axis(d, order[:1], 0)[0]
    d2 = np.take_along_axis(d, order[1:2], 0)[0]
    nearest = order[0]
    a = np.array(tone)[nearest]
    a = np.where(d2 - d1 < 1.1, 0, a)
    up = np.roll(a, 1, axis=0)
    a = np.where((a > 0) & (up == 0), 3, a)
    return _lv(a)


def tex_canvas(rng, h=T, w=T) -> np.ndarray:
    a = np.full((h, w), 2)
    n = value_noise(w, h, 8, rng, tileable=True)
    a[n < 0.35] = 1
    a[n > 0.75] = 3
    a[:, 7] = 1
    a[:, 15] = 1
    for y in range(1, h, 3):
        a[y, 8] = 0
    return _lv(a)


def tex_dirt(rng, h=T, w=T) -> np.ndarray:
    n = value_noise(w, h, 4, rng, tileable=True, octaves=2)
    a = np.where(n < 0.33, 0, np.where(n < 0.62, 1, 2))
    for _ in range(4):
        a[int(rng.integers(0, h)), int(rng.integers(0, w))] = 3
    return _lv(a)


def tex_checker(rng, h=T, w=T) -> np.ndarray:
    """Marble: 8 px checker of light/mid with a vein of shade."""
    ys, xs = np.mgrid[0:h, 0:w]
    a = np.where(((xs // 8) + (ys // 8)) % 2 == 0, 3, 2)
    a = np.where((xs % 8 == 7) | (ys % 8 == 7), 1, a)
    vx = int(rng.integers(0, w))
    for y in range(h):
        x = (vx + y // 3) % w
        if a[y, x] >= 2:
            a[y, x] -= 1
    return _lv(a)


def tex_rug(rng, h=T, w=T) -> np.ndarray:
    """Woven rug: mid field, diamond motif (3), border rows (0) every 16."""
    ys, xs = np.mgrid[0:h, 0:w]
    dmd = (np.abs(xs - 7.5) + np.abs(ys - 7.5))
    a = np.where(dmd < 3, 3, np.where(dmd < 4.2, 0, 2))
    a = np.where((xs + ys) % 4 == 0, np.minimum(a, 1) + (a == 3) * 2, a)
    return _lv(a)


TEXTURES = {"grain": tex_grain, "logs": tex_logs, "stakes": tex_stakes, "blocks": tex_blocks,
            "slab": lambda rng, h=T, w=T: tex_blocks(rng, h, w, 8, 8), "rubble": tex_rubble,
            "canvas": tex_canvas, "dirt": tex_dirt, "checker": tex_checker, "rug": tex_rug,
            "flag": lambda rng, h=T, w=T: tex_rubble(rng, h, w, 2),
            "planks": lambda rng, h=T, w=T: tex_grain(rng, h, w, 4)}


def paint(levels: np.ndarray, ramp: np.ndarray) -> np.ndarray:
    return ramp[levels].astype(np.uint8)


# ------------------------------------------------------------------------------------------- kit (per culture)

class Kit:
    """Material textures of one culture, built once (deterministic from the culture seed)."""

    def __init__(self, culture: str, cfg: dict, pal: Palette, seed_fn):
        self.c = culture
        self.cfg = cfg
        self.pal = pal
        rng = rng_of(seed_fn, f"structure/{culture}/kit")
        self.cap_r = R(pal, cfg["cap_ramp"])
        self.face_r = R(pal, cfg["face_ramp"])
        self.trim_r = R(pal, cfg["trim_ramp"])
        self.door_r = R(pal, cfg["door_ramp"])
        self.cap = paint(TEXTURES[cfg["cap"]](rng), self.cap_r)
        self.face = paint(TEXTURES[cfg["face"]](rng), self.face_r)
        self.o = pal.idx("outline")
        self.sh = pal.idx("shade_1")

    # --- top-view wall cell -------------------------------------------------------------------------------
    def cap_piece(self, n: bool, e: bool, s: bool, w: bool) -> np.ndarray:
        a = self.cap.copy()
        r = self.cap_r
        if not n:
            a[0, :] = self.o
            a[1, 1:15] = r[3]
        if not w:
            a[:, 0] = self.o
            a[1:15, 1] = r[3]
        if not s:
            a[15, :] = self.o
            a[14, 1:15] = r[0]
        if not e:
            a[:, 15] = self.o
            a[1:15, 14] = r[0]
        # outer corners stay outline; inner joins keep the texture
        for cx, cy, a1, a2 in ((0, 0, n, w), (15, 0, n, e), (0, 15, s, w), (15, 15, s, e)):
            if not a1 and not a2:
                a[cy, cx] = self.o
        return a

    # --- facade (south side visible) ----------------------------------------------------------------------
    def face_piece(self, n: bool, e: bool, w: bool) -> np.ndarray:
        a = np.empty((T, T), dtype=np.uint8)
        a[:CAP, :] = self.cap[:CAP, :]
        a[CAP:T - 1, :] = self.face[CAP:T - 1, :]
        r, fr, tr = self.cap_r, self.face_r, self.trim_r
        if not n:
            a[0, :] = self.o
            a[1, :] = r[3]
        a[CAP - 1, :] = r[3]                     # lit lip of the cap
        a[CAP, :] = self.o                       # cap / face edge
        a[CAP + 1, :] = fr[0]                    # shade under the cap's overhang
        a[T - 1, :] = self.sh                    # contact shadow row
        band = self.cfg.get("band")              # e.g. imperial timber beam across the face
        if band:
            a[band, :] = tr[1]
            a[band - 1, :] = tr[2]
        if not w:
            a[:, 0] = self.o
            a[CAP + 1:T - 1, 1] = tr[3]
            a[CAP + 1:T - 1, 2] = tr[2]
            a[:CAP, 1] = r[3]
        if not e:
            a[:, 15] = self.o
            a[CAP + 1:T - 1, 14] = tr[1]
            a[CAP + 1:T - 1, 13] = tr[2]
            a[:CAP, 14] = r[0]
        return a

    def window_face(self, lit: bool) -> np.ndarray:
        a = self.face_piece(False, True, True)
        pal, tr = self.pal, self.trim_r
        x0, y0, w, h = 5, CAP + 2, 6, 6
        a[y0 - 1, x0 - 1:x0 + w + 1] = self.o
        a[y0:y0 + h, x0 - 1] = self.o
        a[y0:y0 + h, x0 + w] = self.o
        a[y0:y0 + h, x0:x0 + w] = tr[2]
        g = (R(pal, ["gold_2", "gold_3", "gold_4", "fire_3"]) if lit else R(pal, ["outline", "cool_0", "cool_1", "cool_3"]))
        a[y0 + 1:y0 + h - 1, x0 + 1:x0 + w - 1] = g[1]
        a[y0 + 1, x0 + 1:x0 + w - 1] = g[2]
        a[y0 + 1, x0 + 1] = g[3]
        a[y0 + 1:y0 + h - 1, x0 + w // 2] = tr[1]      # mullion
        a[y0 + h // 2, x0 + 1:x0 + w - 1] = tr[1]
        a[y0 + h, x0 - 1:x0 + w + 1] = tr[3]          # sill
        return a

    def window_top(self, vertical: bool) -> np.ndarray:
        if vertical:
            a = self.cap_piece(True, False, True, False)
            a[2:14, 6:10] = self.trim_r[1]
            a[3:13, 7:9] = self.pal.idx("cool_1")
            a[3:13, 7] = self.pal.idx("cool_3")
        else:
            a = self.cap_piece(False, True, False, True)
            a[6:10, 2:14] = self.trim_r[1]
            a[7:9, 3:13] = self.pal.idx("cool_1")
            a[7, 3:13] = self.pal.idx("cool_3")
        return a

    def foundation(self) -> np.ndarray:
        rng = np.random.Generator(np.random.PCG64(len(self.c) * 7919))
        st = R(self.pal, ["shade_1", "shade_2", "shade_3", "shade_4"])
        a = paint(tex_blocks(rng, T, T, 8, 4), st)
        a[0, :] = st[3]
        return a

    # --- door frames (structure/<c>_door/<style>_<k>) ------------------------------------------------------
    def door_frames(self) -> dict[str, np.ndarray]:
        pal, dr, tr = self.pal, self.door_r, self.trim_r
        dark = pal.idx("outline")
        gold = R(pal, ["gold_1", "gold_2", "gold_3", "gold_4"])
        iron = R(pal, ["outline", "shade_2", "shade_3", "shade_4"])
        out = {}
        # facade door: lintel (cap rows) + posts + leaf
        for k in ("0", "1", "2", "locked"):
            a = self.face_piece(False, True, True)
            a[CAP + 1:T - 1, 0:2] = tr[1]
            a[CAP + 1:T - 1, 1] = tr[3]
            a[CAP + 1:T - 1, 14:16] = tr[0]
            a[CAP + 1:T - 1, 14] = tr[2]
            a[CAP + 1:T, 2:14] = dark                 # doorway darkness
            a[T - 1, 2:14] = iron[1]                  # threshold
            if k in ("0", "locked"):
                for x in range(2, 14):
                    a[CAP + 1:T - 1, x] = dr[3] if x == 2 else (dr[1] if (x - 2) % 4 == 3 else dr[2])
                a[CAP + 3, 3:13] = iron[2]
                a[T - 4, 3:13] = iron[2]
                a[CAP + 6, 11] = gold[3]
                if k == "locked":
                    a[CAP + 5:CAP + 9, 10:13] = gold[1]
                    a[CAP + 6, 11] = dark
                    a[CAP + 7, 11] = dark
                    a[CAP + 2:T - 2, 7] = iron[1]
            elif k == "1":
                for x in range(2, 8):
                    a[CAP + 1:T - 1, x] = dr[1] if x != 2 else dr[2]
                a[CAP + 3, 3:7] = iron[2]
            else:
                a[CAP + 1:T - 1, 2] = dr[1]
                a[CAP + 1:T - 1, 3] = dr[0]
            out[f"face_{k}"] = a
        # top-view doors: h = gap in an east-west run, v = gap in a north-south run
        for k in ("0", "1", "2", "locked"):
            a = self.cap_piece(False, True, False, True)
            a[:, 4:12] = iron[1]
            a[:, 4] = self.o
            a[:, 11] = self.o
            if k in ("0", "locked"):
                a[6:10, 4:12] = dr[2]
                a[6, 4:12] = dr[3]
                a[9, 4:12] = dr[0]
                if k == "locked":
                    a[7:9, 7:9] = gold[2]
            elif k == "1":
                for i in range(6):
                    a[min(15, 7 + i), 5 + i] = dr[2]
                    a[min(15, 7 + i), 6 + i] = dr[1]
            else:
                a[6:14, 5] = dr[2]
                a[6:14, 6] = dr[1]
            out[f"h_{k}"] = a
            out[f"v_{k}"] = self._rot_v(a, k)
        return out

    def _rot_v(self, h: np.ndarray, k: str) -> np.ndarray:
        """Vertical door = transposed horizontal door on the N-S cap (light stays top-left)."""
        a = self.cap_piece(True, False, True, False)
        g = h.T.copy()
        a[4:12, :] = g[4:12, :]
        a[4, :] = self.o
        a[11, :] = self.o
        # restore the cap's lit / shaded borders of this run
        a[4:12, 0] = self.o
        a[4:12, 15] = self.o
        return a

    def chimney(self) -> Canvas:
        st = R(self.pal, self.cfg.get("chimney_ramp", ["red_0", "red_1", "red_2", "red_3"]))
        cv = Canvas.new(8, 14)
        rng = np.random.Generator(np.random.PCG64(len(self.c) * 104729))
        cv.px[:, :] = paint(tex_blocks(rng, 14, 8, 4, 3), st)
        cv.px[0:2, :] = st[3]
        cv.px[1, 2:6] = self.pal.idx("outline")
        outline_cv = Canvas.new(10, 15)
        outline_cv.px[1:15, 1:9] = cv.px
        outline(outline_cv, self.pal, self.pal.idx("outline"))
        return outline_cv


# ------------------------------------------------------------------------------------------- state ops (pieces)

def op_ruin_cap(a: np.ndarray, pal: Palette, rng) -> np.ndarray:
    """Top-view wall: eroded edges, broken holes, cracks (transparent where the wall is gone)."""
    cv = Canvas(T, T, a.copy())
    cv = op_erode(cv, rng, 0.35, 2, keep_rows=0)
    for _ in range(int(rng.integers(1, 3))):
        hx, hy = int(rng.integers(2, 12)), int(rng.integers(2, 12))
        cv.px[hy:hy + 3, hx:hx + int(rng.integers(2, 5))] = TRANSPARENT
    _crack(cv, pal, rng)
    _rim(cv, pal)
    return cv.px


def op_ruin_face(a: np.ndarray, pal: Palette, rng) -> np.ndarray:
    """Facade: the wall top is knocked down to a jagged line (rows 3..9), cracks, eroded edges."""
    cv = Canvas(T, T, a.copy())
    top = int(rng.integers(4, 9))
    for x in range(T):
        top = int(np.clip(top + rng.integers(-1, 2), 3, 10))
        cv.px[:top, x] = TRANSPARENT
        cv.px[top, x] = pal.idx("shade_3") if cv.px[top, x] != TRANSPARENT else TRANSPARENT
    cv = op_erode(cv, rng, 0.25, 1, keep_rows=3)
    _crack(cv, pal, rng)
    _rim(cv, pal)
    return cv.px


def op_burn(a: np.ndarray, pal: Palette, rng, face: bool) -> np.ndarray:
    """Charred piece + blackened beams (2 dark diagonals) + a few embers; edges slightly eroded."""
    cv = op_char(Canvas(a.shape[1], a.shape[0], a.copy()), pal, rng, embers=0.02)
    cv = op_erode(cv, rng, 0.12, 1, keep_rows=3 if face else 0)
    o = pal.idx("outline")
    for _ in range(2):
        x0 = int(rng.integers(0, T))
        y0 = CAP + 1 if face else int(rng.integers(0, 8))
        for i in range(6):
            x, y = (x0 + i) % T, y0 + i
            if y < T - 1 and cv.px[y, x] != TRANSPARENT:
                cv.px[y, x] = o
    return cv.px


def _crack(cv: Canvas, pal: Palette, rng) -> None:
    x, y = int(rng.integers(3, 13)), int(rng.integers(2, 6))
    for _ in range(8):
        if 0 <= x < T and 0 <= y < T and cv.px[y, x] != TRANSPARENT:
            cv.px[y, x] = pal.idx("outline")
        x += int(rng.integers(-1, 2))
        y += 1


def _rim(cv: Canvas, pal: Palette) -> None:
    """Outline the newly exposed edges (pixels next to a hole) without growing the piece."""
    m = cv.mask()
    pad = np.pad(m, 1, constant_values=True)
    hole_nb = ~(pad[:-2, 1:-1] & pad[2:, 1:-1] & pad[1:-1, :-2] & pad[1:-1, 2:])
    cv.px[m & hole_nb] = pal.idx("outline")


# ------------------------------------------------------------------------------------------- floors

def floor_tiles(kind: str, ramp_names: list[str], pal: Palette, seed_fn, name: str) -> list[np.ndarray]:
    ramp = R(pal, ramp_names)
    return [paint(TEXTURES[kind](rng_of(seed_fn, f"tile/{name}/base_{v}")), ramp) for v in range(2)]


def floor_ruin(a: np.ndarray, pal: Palette, rng) -> np.ndarray:
    out = a.copy()
    dirt = R(pal, ["brown_0", "brown_1", "brown_2", "shade_3"])
    n = value_noise(T, T, 4, rng, tileable=True)
    patch = n > 0.74
    out[patch] = paint(tex_dirt(rng), dirt)[patch]
    for _ in range(6):
        out[int(rng.integers(0, T)), int(rng.integers(0, T))] = pal.idx("shade_3")
    x, y = int(rng.integers(0, T)), 0
    for _ in range(T):
        out[y % T, x % T] = pal.idx("outline")
        x += int(rng.integers(-1, 2))
        y += 1
    return out


def floor_burnt(a: np.ndarray, pal: Palette, rng) -> np.ndarray:
    cv = op_char(Canvas(T, T, a.copy()), pal, rng, embers=0.0)
    n = value_noise(T, T, 4, rng, tileable=True)
    cv.px[n > 0.7] = pal.idx("shade_3")          # ash
    return cv.px


# ------------------------------------------------------------------------------------------- roofs

def _runs(mask: np.ndarray) -> tuple[np.ndarray, np.ndarray, np.ndarray, np.ndarray]:
    """Per masked pixel: distance (px) to the mask edge to the left, right, top and bottom (same row / column)."""
    h, w = mask.shape
    lft = np.zeros((h, w))
    rgt = np.zeros((h, w))
    top = np.zeros((h, w))
    bot = np.zeros((h, w))
    for x in range(w):
        lft[:, x] = np.where(mask[:, x], (lft[:, x - 1] + 1) if x else 1, 0)
    for x in range(w - 1, -1, -1):
        rgt[:, x] = np.where(mask[:, x], (rgt[:, x + 1] + 1) if x < w - 1 else 1, 0)
    for y in range(h):
        top[y, :] = np.where(mask[y, :], (top[y - 1, :] + 1) if y else 1, 0)
    for y in range(h - 1, -1, -1):
        bot[y, :] = np.where(mask[y, :], (bot[y + 1, :] + 1) if y < h - 1 else 1, 0)
    return lft, rgt, top, bot


def roof_levels(mask: np.ndarray, style: dict, rng) -> np.ndarray:
    """Hip roof in 3/4 view as flat pixel-art planes: the south slope (towards the viewer) takes the lower ~60 % of
    the roof (level 1), the foreshortened north slope the upper ~40 % (level 2, lit from the top-left), the west hip
    is lit (2), the east hip in shade (0); ridge and lit hip edges highlight (3). Material courses add +-1."""
    lft, rgt, top, bot = _runs(mask)
    f = float(style.get("ridge", 0.4))                    # ridge position from the top
    kt, kb = (1.0 - f) / max(f, 0.05), 1.0                # top distance scaled so north/south planes meet at f
    kx = 2.0 * float(style.get("hip", 1.0))               # hips: shallow in x (narrow triangles at the ends)
    cand = np.stack([top * kt, bot * kb, lft * kx, rgt * kx])
    plane = np.argmin(cand, axis=0)                       # 0 north, 1 south, 2 west hip, 3 east hip
    L = np.choose(plane, [2, 1, 2, 0]).astype(np.int64)
    h, w = mask.shape
    ys, xs = np.mgrid[0:h, 0:w]
    pat = style["pattern"]
    flat = np.zeros((h, w), dtype=np.int64)
    if pat == "thatch":
        off = rng.integers(0, 5, size=w)
        streak = rng.random(w) < 0.35
        flat -= ((((ys + off[None, :]) % 5) == 0) & streak[None, :]).astype(np.int64)
        flat += ((rng.random((h, w)) < 0.04)).astype(np.int64)
    elif pat in ("tile", "slate", "shingle"):
        ch = {"tile": 4, "slate": 3, "shingle": 4}[pat]
        jw = {"tile": 4, "slate": 6, "shingle": 5}[pat]
        course = ys // ch
        joint = ((xs + course * (jw // 2) + (course * 7 if pat == "shingle" else 0)) % jw) == 0
        flat -= ((ys % ch) == ch - 1).astype(np.int64)
        flat -= (joint & ((ys % ch) != ch - 1)).astype(np.int64)
    elif pat == "canvas":
        flat -= ((xs % 12) == 0).astype(np.int64)
    L = np.where(plane == 3, L + np.maximum(flat, 0), L + flat)   # the shaded east hip only takes highlights
    # ridge line and hip edges (plane boundaries towards the lit side)
    edge = np.zeros((h, w), dtype=bool)
    edge[1:, :] |= (plane[1:, :] != plane[:-1, :])
    edge[:, 1:] |= (plane[:, 1:] != plane[:, :-1])
    ridge = edge & ((plane == 1) | (plane == 0)) & mask
    hipe = edge & (plane >= 2) & mask
    L = np.where(ridge, 3, L)
    L = np.where(hipe & (plane == 2), 3, L)
    L = np.where(hipe & (plane == 3), 1, L)
    return np.clip(L, 0, 3)


def roof_canvas(row: dict, style: dict, pal: Palette, rng, chimney: Canvas | None, mirror: bool = False
                ) -> tuple[Canvas, int, int]:
    """structure/<def>/roof (or roof_m for the mirrored footprint: light stays top-left, so a mirrored roof is its own
    frame, not a flipped one): (W*16 + 2*EAVE_X) x (H*16 + RISE) px; origin = bottom-left of the footprint."""
    g = SD.grid_of(row, mirror)
    EX, EY, RISE = SD.ROOF_EAVE_X, SD.ROOF_EAVE_Y, SD.ROOF_RISE
    cw, chh = g.w * T + 2 * EX, g.h * T + RISE
    m = np.zeros((chh, cw), dtype=bool)
    for y in range(g.h):
        for x in range(g.w):
            if g.at(x, y) is not None:
                m[y * T:(y + 1) * T, x * T + EX:(x + 1) * T + EX] = True
    grown = m.copy()
    for k in range(1, EX + 1):
        grown[:, :-k] |= m[:, k:]
        grown[:, k:] |= m[:, :-k]
    m2 = grown.copy()
    for k in range(1, EY + 1):
        m2[k:, :] |= grown[:-k, :]
    L = roof_levels(m2, style, rng)
    ramp = R(pal, style["ramp"])
    cv = Canvas.new(cw, chh)
    cv.px[m2] = ramp[L][m2]
    # eave edge: darker fringe on the bottom row of each column
    bottom = m2 & ~np.vstack([m2[1:, :], np.zeros((1, cw), dtype=bool)])
    cv.px[bottom] = ramp[0]
    if chimney is not None and isinstance(row.get("chimney"), list):
        cx, cy = row["chimney"]
        if mirror:
            cx = g.w - 1 - cx
        bx, by = cx * T + EX + 3, max(0, cy * T - 4)
        sub = chimney.px
        hh, ww = sub.shape
        y0 = max(0, by)
        for yy in range(hh):
            for xx in range(ww):
                v = sub[yy, xx]
                if v != TRANSPARENT and 0 <= y0 + yy < chh and 0 <= bx + xx < cw and m2[y0 + yy, bx + xx]:
                    cv.px[y0 + yy, bx + xx] = v
    outline(cv, pal, pal.idx("outline"))
    return cv, EX, chh


# ------------------------------------------------------------------------------------------- furniture / props

def _box(cv: Canvas, x: int, y: int, w: int, h: int, top: int, rt: np.ndarray, rf: np.ndarray) -> None:
    """3/4 box: `top` rows of lid (lit), then the front face (mid, darker bottom row, lit left column)."""
    x1, y1 = x + w, y + h
    cv.px[y:min(y1, y + top), x:x1] = rt[2]
    cv.px[y, x:x1] = rt[3]
    cv.px[y:min(y1, y + top), x] = rt[3]
    if top < h:
        cv.px[y + top:y1, x:x1] = rf[1]
        cv.px[y + top, x:x1] = rf[0]
        cv.px[y1 - 1, x:x1] = rf[0]
        cv.px[y + top + 1:y1 - 1, x] = rf[2]


def _plank_lines(cv: Canvas, x: int, y: int, w: int, h: int, c: int, step: int = 4, vertical: bool = True) -> None:
    if vertical:
        for xx in range(x + step, x + w, step):
            cv.px[y:y + h, xx] = c
    else:
        for yy in range(y + step, y + h, step):
            cv.px[yy, x:x + w] = c


def _legs(cv: Canvas, xs: list[int], y0: int, y1: int, c: int) -> None:
    for x in xs:
        cv.px[y0:y1, x] = c


def _haystack(cv: Canvas, pal: Palette, rng) -> None:
    """A domed heap seen from the front: pointed tuft, straw strands, a tying rope, loose straw on the ground."""
    W, H = cv.w, cv.h
    hay = R(pal, ["brown_1", "gold_0", "gold_1", "gold_2", "gold_3"])
    cx, top, base = W / 2 - 0.5, 3, H - 3        # the canvas is only about 20 px high
    inside = np.zeros((H, W), dtype=bool)
    for y in range(top, base + 1):
        t = (y - top) / (base - top)
        half = 3.0 + 10.0 * min(1.0, 1.0 - (1.0 - min(1.0, t / 0.75)) ** 2) ** 0.65 - (1.0 if y == base else 0.0)
        for x in range(W):
            u = (x - cx) / half
            if abs(u) > 1.0:
                continue
            inside[y, x] = True
            light = -0.60 * u - 0.75 * (t - 0.45)
            cv.px[y, x] = hay[3 if light > 0.28 else 2 if light > -0.18 else 1 if light > -0.60 else 0]
    step = {int(c): i for i, c in enumerate(hay)}
    for _ in range(46):                          # strands fall away from the tip
        y, x = int(rng.integers(top + 2, base - 2)), int(rng.integers(3, W - 3))
        slope = (x - cx) / 16.0
        delta = 1 if rng.random() < 0.55 else -1
        for i in range(int(rng.integers(3, 6))):
            px, py = int(round(x + slope * i)), y + i
            if 0 <= px < W and py < H and inside[py, px]:
                cv.px[py, px] = hay[min(4, max(0, step.get(int(cv.px[py, px]), 2) + delta))]
    band = top + (base - top) * 2 // 5
    for x in range(W):                           # rope: dips in the middle, so the heap reads as round
        y = band + int(round(2.0 * (1.0 - min(1.0, ((x - cx) / 12.0) ** 2))))
        if inside[y, x]:
            cv.px[y, x] = pal.idx("brown_2") if x < cx else pal.idx("brown_1")
            cv.px[y + 1, x] = hay[0]
    for x, y, c in ((15, top - 1, 3), (16, top - 2, 2), (14, top - 2, 3), (17, top - 1, 1), (13, top - 1, 4)):
        cv.set(x, y, hay[c])
    for x in range(3, W - 3, 3):                 # ragged hem
        cv.set(x, base + 1, hay[1 if x < cx else 0])
    for x, y, c in ((1, H - 2, 3), (2, H - 2, 2), (3, H - 3, 3), (W - 2, H - 1, 2), (W - 3, H - 1, 1), (W - 4, H - 2, 2)):
        cv.set(x, y, hay[c])


def draw_prop(d: dict, pal: Palette, rng) -> Canvas:
    """Furniture / outdoor props on a (fw*16) x size_h canvas, base point = bottom centre. Raw (no outline)."""
    fw, fh = d["footprint"]
    W, H = fw * T, d["size"]
    cv = Canvas.new(W, H)
    k = d["kind"]
    wood = R(pal, d.get("ramp", ["brown_0", "brown_1", "brown_2", "brown_3"]))
    stone = R(pal, ["shade_2", "shade_3", "shade_4", "shade_5"])
    iron = R(pal, ["outline", "shade_1", "shade_2", "shade_4"])
    cloth = R(pal, d.get("cloth", ["red_0", "red_1", "red_2", "red_3"]))
    gold = R(pal, ["gold_1", "gold_2", "gold_3", "gold_4"])
    linen = R(pal, ["linen_0", "linen_1", "linen_2", "linen_3"])
    fire = R(pal, ["fire_0", "fire_1", "fire_2", "fire_3"])
    o = pal.idx("outline")
    B = H - 1                                     # bottom row
    if k == "bed":                                # 1x2: headboard at the top, blanket, pillow
        _box(cv, 1, H - 30, 14, 29, 26, wood, wood)
        cv.px[H - 28:H - 6, 2:14] = cloth[2]
        cv.px[H - 28:H - 6, 2] = cloth[3]
        cv.px[H - 18:H - 6, 2:14] = cloth[1]
        cv.px[H - 18, 2:14] = cloth[3]
        cv.px[H - 27:H - 22, 4:12] = linen[3]
        cv.px[H - 22, 4:12] = linen[1]
        cv.px[H - 31:H - 28, 1:15] = wood[1]
    elif k == "bedroll":
        cv.px[H - 26:H - 3, 3:13] = cloth[1]
        cv.px[H - 26:H - 3, 3] = cloth[2]
        cv.px[H - 24:H - 20, 4:12] = linen[2]
        for yy in range(H - 18, H - 3, 4):
            cv.px[yy, 3:13] = cloth[0]
    elif k == "table":
        _box(cv, 1, H - 13, W - 2, 7, 5, wood, wood)
        _legs(cv, [2, W - 3], H - 6, H, wood[0])
        if d.get("items"):
            cv.px[H - 12, W // 2 - 2:W // 2 + 1] = linen[3]
            cv.px[H - 11, W // 2 + 3] = fire[3]
    elif k == "chair":
        _box(cv, 4, H - 16, 8, 6, 6, wood, wood)       # back rest
        _box(cv, 4, H - 9, 8, 4, 3, wood, wood)
        _legs(cv, [4, 11], H - 5, H, wood[0])
    elif k == "bench":
        _box(cv, 1, H - 9, W - 2, 4, 3, wood, wood)
        _legs(cv, [3, W - 4], H - 5, H, wood[0])
    elif k == "barrel":
        mk = ellipse_mask(W, H, W / 2, H / 2 + 1, 6.5, H / 2 - 1)
        cv.px[mk] = wood[2]
        cv.px[mk & (np.arange(W)[None, :] < W / 2 - 3)] = wood[3]
        cv.px[mk & (np.arange(W)[None, :] > W / 2 + 3)] = wood[1]
        for yy in (4, H - 5):
            cv.px[yy, :][mk[yy, :]] = iron[2]
        cv.px[1:4, 3:13][ellipse_mask(10, 3, 5, 1.5, 4.5, 1.5)] = wood[3]
    elif k == "crate":
        _box(cv, 1, H - 15, 14, 15, 4, wood, wood)
        line(cv, 2, H - 10, 13, H - 2, wood[0])
        line(cv, 13, H - 10, 2, H - 2, wood[0])
        _plank_lines(cv, 1, H - 15, 14, 4, wood[1], 5)
    elif k in ("shelf", "bookshelf"):
        _box(cv, 1, 0, 14, H, 3, wood, wood)
        for yy in range(5, H - 2, 6):
            cv.px[yy, 2:14] = wood[3]
            cv.px[yy - 1, 2:14] = wood[0]
            for xx in range(2, 14):
                v = rng.random()
                if k == "bookshelf":
                    cols = [cloth[1], pal.idx("cool_2"), pal.idx("green_1"), linen[1], gold[0], cloth[2]]
                    h_b = int(rng.integers(3, 5))
                    if v < 0.85:
                        cv.px[yy - 1 - h_b:yy - 1, xx] = cols[int(rng.integers(0, len(cols)))]
                elif v < 0.4:
                    cv.px[yy - 3:yy - 1, xx] = [stone[2], linen[2], gold[1]][int(rng.integers(0, 3))]
    elif k == "forge":
        _box(cv, 1, H - 20, W - 2, 20, 4, stone, stone)
        cv.px[H - 13:H - 5, 8:W - 8] = o
        cv.px[H - 11:H - 5, 10:W - 10] = fire[2]
        cv.px[H - 9:H - 5, 12:W - 12] = fire[3]
        cv.px[H - 20:H - 17, 3:W - 3] = fire[1]
    elif k == "anvil":
        _box(cv, 5, H - 6, 6, 6, 1, wood, wood)
        cv.px[H - 11:H - 8, 2:14] = iron[2]
        cv.px[H - 11, 2:14] = iron[3]
        cv.px[H - 8:H - 6, 6:10] = iron[1]
    elif k == "alchemy_table":
        _box(cv, 1, H - 13, W - 2, 7, 5, wood, wood)
        _legs(cv, [2, W - 3], H - 6, H, wood[0])
        for i, c in enumerate(["green_4", "void_2", "red_2", "cool_3"]):
            x = 5 + i * 6
            cv.px[H - 17:H - 13, x:x + 3] = pal.idx(c)
            cv.px[H - 19:H - 17, x + 1] = pal.idx("cool_4")
    elif k == "altar":
        _box(cv, 1, H - 14, W - 2, 14, 5, stone, stone)
        cv.px[H - 13:H - 9, W // 2 - 6:W // 2 + 6] = cloth[2]
        cv.px[H - 9:H - 3, W // 2 - 4:W // 2 + 4] = gold[2]
        cv.px[H - 8:H - 4, W // 2] = gold[0]
        cv.px[H - 7, W // 2 - 2:W // 2 + 3] = gold[0]
        for x in (4, W - 5):
            cv.px[H - 19:H - 14, x] = linen[3]
            cv.px[H - 20, x] = fire[3]
    elif k == "cauldron":
        mk = ellipse_mask(W, H, W / 2, H - 6, 7, 6)
        cv.px[mk] = iron[1]
        cv.px[mk & (np.arange(W)[None, :] < W / 2 - 2)] = iron[2]
        cv.px[H - 12:H - 9, 2:14] = iron[2]
        cv.px[H - 11:H - 9, 3:13] = pal.idx("green_3")
        cv.px[H - 11, 5:8] = pal.idx("green_5")
        _legs(cv, [4, 11], H - 2, H, o)
    elif k == "stove":
        _box(cv, 2, H - 16, 12, 16, 4, iron, iron)
        cv.px[H - 9:H - 4, 5:11] = o
        cv.px[H - 7:H - 4, 6:10] = fire[2]
        cv.px[H - 22:H - 16, 10:13] = iron[1]
    elif k == "counter":
        _box(cv, 0, H - 14, W, 14, 5, wood, wood)
        _plank_lines(cv, 0, H - 9, W, 9, wood[0], 8)
    elif k == "notice_board":                    # Step 56: fill 0 (empty) / 1 (a few notes) / 2 (full, the original)
        _legs(cv, [2, 13], H - 12, H, wood[0])
        _box(cv, 1, H - 22, 14, 12, 1, wood, wood)
        notes = ((3, H - 20, 4, 5), (8, H - 19, 5, 4), (4, H - 14, 6, 3))[:{0: 0, 1: 1}.get(d.get("fill", 2), 3)]
        for (x, y, w_, h_) in notes:
            cv.px[y:y + h_, x:x + w_] = linen[3]
            cv.px[y + 1, x + 1:x + w_ - 1] = linen[1]
        if d.get("fill", 2) == 0:                 # bare pins
            for x, y in ((4, H - 19), (10, H - 18), (6, H - 14)):
                cv.set(x, y, iron[3])
    elif k == "guild_banner":                    # Step 56: crossed sword and quill on the guild's blue
        cv.px[H - 30:H, 3] = wood[2]
        cv.px[H - 30, 2:14] = gold[2]
        cv.px[H - 29:H - 10, 5:13] = cloth[2]
        cv.px[H - 29:H - 10, 5] = cloth[3]
        cv.px[H - 29:H - 10, 12] = cloth[1]
        for x in range(5, 13, 2):
            cv.set(x, H - 10, cloth[1])
        line(cv, 6, H - 27, 11, H - 14, iron[3])     # sword: top-left to bottom-right; quill the other way
        line(cv, 11, H - 27, 6, H - 14, linen[3])
        cv.px[H - 24, 6:10] = gold[3]                 # cross-guard
        cv.px[H - 16:H - 14, 8:10] = gold[2]
    elif k == "roster_wall":                     # Step 56: a board of name plates
        _box(cv, 0, H - 24, 16, 20, 1, wood, wood)
        for r_ in range(4):
            y = H - 22 + r_ * 4
            for x0 in (2, 9):
                cv.px[y:y + 2, x0:x0 + 5] = gold[1] if (r_ + x0) % 3 else linen[2]
                cv.px[y, x0:x0 + 5] = gold[3] if (r_ + x0) % 3 else linen[3]
        _legs(cv, [2, 13], H - 4, H, wood[0])
    elif k == "vault_chest":                     # Step 56: iron-bound strongbox
        _box(cv, 1, H - 13, 14, 13, 5, wood, wood)
        cv.px[H - 13:H, 1] = iron[2]
        cv.px[H - 13:H, 14] = iron[2]
        cv.px[H - 9, 1:15] = iron[1]
        cv.px[H - 8, 1:15] = iron[3]
        cv.px[H - 8:H - 4, 7:9] = gold[2]
        cv.set(7, H - 6, o)
        cv.set(8, H - 6, gold[0])
    elif k == "training_dummy":                  # Step 56: a straw man on a post
        cv.px[H - 6:H, 7:9] = wood[1]
        cv.px[H - 6:H, 7] = wood[3]
        cv.px[H - 2:H, 4:12] = wood[0]
        hay = R(pal, ["gold_0", "gold_1", "gold_2", "gold_3"])
        body = ellipse_mask(W, H, 8, H - 11, 4.5, 6)
        cv.px[body] = hay[1]
        cv.px[body & (np.arange(W)[None, :] < 7)] = hay[2]
        cv.px[H - 17:H - 15, 3:13] = hay[0]
        head = ellipse_mask(W, H, 8, H - 20, 3, 3)
        cv.px[head] = cloth[1]
        cv.px[head & (np.arange(W)[None, :] < 7)] = cloth[2]
        cv.px[H - 11, 5:11] = wood[0]           # rope belt
        cv.set(6, H - 9, cloth[3])              # target patch
        cv.set(9, H - 13, cloth[3])
    elif k == "arena_mat":                       # Step 56: chalked sparring ring (walkable floor decal)
        mk = ellipse_mask(W, H, 8, H / 2, 7, H / 2 - 1) & ~ellipse_mask(W, H, 8, H / 2, 5.5, H / 2 - 2.5)
        cv.px[mk] = linen[2]
        cv.px[H // 2, 6:11] = linen[1]
    elif k == "cell_bars":
        cv.px[1, 0:16] = iron[2]
        cv.px[H - 2, 0:16] = iron[2]
        for x in range(1, 16, 3):
            cv.px[1:H - 1, x] = iron[3]
            cv.px[1:H - 1, x + 1] = iron[1] if x + 1 < 16 else iron[1]
    elif k == "weapon_rack":
        _legs(cv, [2, 13], H - 18, H, wood[0])
        cv.px[H - 17, 1:15] = wood[2]
        cv.px[H - 6, 1:15] = wood[2]
        for x, h_ in ((4, 16), (7, 13), (10, 15)):
            cv.px[H - h_ - 2:H - 3, x] = iron[3]
            cv.px[H - 8, x - 1:x + 2] = gold[1]
    elif k == "shackles":                       # empty cuffs + chain on the floor (non-graphic)
        for i in range(6):
            cv.set(3 + i * 2, H - 4 - (i % 2), iron[2])
        for cx in (3, 13):
            mk = ellipse_mask(W, H, cx, H - 4, 2.2, 1.6) & ~ellipse_mask(W, H, cx, H - 4, 1.0, 0.6)
            cv.px[mk] = iron[3]
    elif k == "tool_rack":                      # hammer, saw, tongs silhouettes on a board
        _box(cv, 1, H - 20, 14, 18, 1, wood, wood)
        cv.px[H - 18:H - 8, 4] = wood[3]
        cv.px[H - 18:H - 16, 3:7] = iron[2]
        cv.px[H - 17:H - 9, 8:11] = iron[3]
        cv.px[H - 17, 8:11] = wood[0]
        cv.px[H - 16:H - 8, 12] = iron[2]
        cv.px[H - 16:H - 8, 13] = iron[1]
    elif k == "rug":
        cv.px[H - 14:H - 2, 1:W - 1] = cloth[1]
        cv.px[H - 13:H - 3, 2:W - 2] = cloth[2]
        cv.px[H - 9:H - 7, 4:W - 4] = gold[2]
        cv.px[H - 14, 1:W - 1] = gold[1]
        cv.px[H - 3, 1:W - 1] = gold[1]
    elif k == "candle_stand":
        cv.px[H - 14:H - 1, 7] = iron[3]
        cv.px[H - 2, 5:11] = iron[2]
        cv.px[H - 17:H - 14, 7] = linen[3]
        cv.px[H - 18, 7] = fire[3]
    elif k == "sarcophagus":
        _box(cv, 1, H - 16, W - 2, 16, 9, stone, stone)
        cv.px[H - 14:H - 9, W // 2] = stone[0]
        cv.px[H - 12, W // 2 - 3:W // 2 + 4] = stone[0]
    # ---- outdoor
    elif k == "well":
        mk = ellipse_mask(W, H, W / 2, H - 9, 13, 8)
        cv.px[mk] = stone[2]
        inner = ellipse_mask(W, H, W / 2, H - 11, 8.5, 4.5)
        cv.px[inner] = pal.idx("cool_0")
        cv.px[mk & (np.arange(H)[:, None] > H - 8)] = stone[1]
        _legs(cv, [5, W - 6], H - 30, H - 10, wood[1])
        cv.px[H - 31:H - 28, 3:W - 3] = wood[2]
        cv.px[H - 31, 3:W - 3] = wood[3]
        cv.px[H - 28:H - 18, W // 2] = linen[1]
        cv.px[H - 18:H - 15, W // 2 - 1:W // 2 + 2] = wood[1]
    elif k == "stall":
        _box(cv, 1, H - 12, W - 2, 12, 4, wood, wood)
        _legs(cv, [2, W - 3], H - 28, H - 12, wood[0])
        for x in range(0, W):
            cv.px[H - 32:H - 25, x] = cloth[2] if (x // 4) % 2 == 0 else linen[3]
        cv.px[H - 32, :] = cloth[3]
        cv.px[H - 25, :] = cloth[0]
        for i, c in enumerate(["green_3", "red_2", "gold_3", "fire_2", "green_4"]):
            cv.px[H - 13:H - 11, 4 + i * 5:7 + i * 5] = pal.idx(c)
    elif k == "signpost":
        cv.px[H - 22:H, 7:9] = wood[1]
        cv.px[H - 22:H, 7] = wood[3]
        _box(cv, 1, H - 22, 14, 5, 1, wood, wood)
        cv.px[H - 19, 3:12] = wood[0]
    elif k in ("fence_h", "fence_v"):
        if k == "fence_h":
            for x in (1, 7, 13):
                cv.px[H - 12:H, x:x + 2] = wood[2]
                cv.px[H - 12:H, x] = wood[3]
            cv.px[H - 10, :] = wood[2]
            cv.px[H - 6, :] = wood[2]
            cv.px[H - 9, :] = wood[0]
            cv.px[H - 5, :] = wood[0]
        else:
            cv.px[0:H, 7:9] = wood[2]
            cv.px[0:H, 7] = wood[3]
            for y in (2, 10):
                cv.px[y:y + 4, 6:10] = wood[1]
    elif k == "torch_pole":
        cv.px[H - 20:H, 7:9] = wood[1]
        cv.px[H - 20:H, 7] = wood[3]
        cv.px[H - 22:H - 19, 6:10] = iron[2]
        cv.px[H - 26:H - 22, 6:10] = fire[2]
        cv.px[H - 25:H - 22, 7:9] = fire[3]
        cv.px[H - 27, 7] = fire[1]
    elif k == "lamppost":
        cv.px[H - 26:H, 7:9] = iron[2]
        cv.px[H - 26:H, 7] = iron[3]
        cv.px[H - 2:H, 5:11] = iron[1]
        _box(cv, 4, H - 32, 8, 7, 1, iron, iron)
        cv.px[H - 30:H - 26, 5:11] = gold[3]
        cv.px[H - 29:H - 27, 6:10] = gold[3]
    elif k == "haystack":
        _haystack(cv, pal, rng)
    elif k == "grave_plot":
        mk = ellipse_mask(W, H, W / 2, H - 4, 6, 3.5)
        cv.px[mk] = pal.idx("brown_1")
        cv.px[mk & (np.arange(H)[:, None] < H - 5)] = pal.idx("brown_2")
        cv.px[H - 17:H - 6, 7:9] = wood[1]
        cv.px[H - 14, 4:12] = wood[1]
        cv.px[H - 17:H - 6, 7] = wood[3]
    elif k == "saint_statue":
        _box(cv, 2, H - 8, 12, 8, 3, stone, stone)
        body = ellipse_mask(W, H, W / 2, H - 16, 4, 9)
        lin = R(pal, ["shade_4", "shade_5", "linen_2", "linen_3"])
        cv.px[body & (np.arange(H)[:, None] < H - 8)] = lin[1]
        cv.px[body & (np.arange(W)[None, :] < W / 2) & (np.arange(H)[:, None] < H - 8)] = lin[2]
        head = ellipse_mask(W, H, W / 2, H - 27, 2.6, 2.6)
        cv.px[head] = lin[2]
        halo = ellipse_mask(W, H, W / 2, H - 28, 4.5, 4.5) & ~ellipse_mask(W, H, W / 2, H - 28, 3.4, 3.4)
        cv.px[halo & (cv.px == TRANSPARENT)] = gold[3]
    elif k == "banner":
        cv.px[H - 30:H, 3] = wood[2]
        cv.px[H - 30, 2:14] = gold[2]
        cv.px[H - 29:H - 12, 5:13] = cloth[2]
        cv.px[H - 29:H - 12, 5] = cloth[3]
        cv.px[H - 12, 5:13:2] = cloth[1]
        cv.px[H - 24:H - 18, 8:10] = gold[3]
        cv.px[H - 22:H - 20, 7:11] = gold[3]
    elif k == "scaffold":                         # two poles, planks and a brace
        for x in (2, 12):
            cv.px[H - 28:H, x:x + 2] = wood[1]
            cv.px[H - 28:H, x] = wood[3]
        for y in (H - 22, H - 11):
            cv.px[y:y + 2, 0:16] = wood[2]
            cv.px[y, 0:16] = wood[3]
        line(cv, 3, H - 11, 12, H - 22, wood[1])
    elif k == "stairs_down":
        for i in range(5):
            y = H - 15 + i * 3
            cv.px[y:y + 3, 1 + i:15 - i] = stone[max(0, 2 - i)] if i < 3 else o
            cv.px[y, 1 + i:15 - i] = stone[3 - min(i, 3)]
        cv.px[H - 16, 0:16] = stone[3]
    elif k == "rubble":
        mat = stone if d.get("material") == "stone" else wood
        for _ in range(d.get("count", 5)):
            cx, cy = rng.uniform(3, W - 3), rng.uniform(H - 7, H - 2)
            mk = ellipse_mask(W, H, cx, cy, rng.uniform(1.5, 3.2), rng.uniform(1.2, 2.2))
            cv.px[mk] = mat[int(rng.integers(1, 3))]
            ys, xs = np.nonzero(mk)
            if len(ys):
                cv.px[ys.min(), xs[ys == ys.min()].min()] = mat[3]
    elif k == "beam":
        ch = R(pal, ["outline", "shade_1", "shade_2", "shade_3"])
        x0, x1 = 1, W - 2
        y0, y1 = (H - 9, H - 3) if d.get("variant", 1) == 1 else (H - 3, H - 8)
        for t in range(3):
            line(cv, x0, y0 + t, x1, y1 + t, ch[1 + (t == 0)])
        cv.set(int(W * 0.6), int((y0 + y1) / 2), fire[2])
    elif k == "gallows":                          # two posts, the beam, braces and one empty noose
        for x in (4, W - 7):
            cv.px[H - 42:H, x:x + 3] = wood[1]
            cv.px[H - 42:H, x] = wood[3]
            cv.px[H - 2:H, x - 2:x + 5] = wood[0]
        cv.px[H - 46:H - 41, 1:W - 1] = wood[2]
        cv.px[H - 46, 1:W - 1] = wood[3]
        cv.px[H - 42, 1:W - 1] = wood[0]
        line(cv, 7, H - 33, 15, H - 41, wood[1])
        line(cv, W - 8, H - 33, W - 16, H - 41, wood[1])
        cv.px[H - 41:H - 29, W // 2] = linen[1]
        ring = ellipse_mask(W, H, W / 2, H - 25, 3.2, 4.2) & ~ellipse_mask(W, H, W / 2, H - 25, 1.9, 2.9)
        cv.px[ring] = linen[1]
    elif k == "block":                            # a scarred stump with a hollow for the neck
        _box(cv, 2, H - 11, 12, 11, 5, wood, wood)
        cv.px[H - 10:H - 8, 6:10] = wood[0]
        cv.px[H - 5:H - 1, 5] = wood[0]
        cv.px[H - 4:H - 1, 11] = wood[0]
    elif k == "axe_stump":                        # a woodsman's axe left in a chopping stump
        _box(cv, 3, H - 9, 11, 9, 4, wood, wood)
        cv.px[H - 8:H - 6, 6:11] = wood[3]
        line(cv, 9, H - 9, 14, H - 19, wood[2])
        line(cv, 10, H - 9, 15, H - 19, wood[1])
        cv.px[H - 13:H - 8, 6:9] = iron[3]
        cv.px[H - 12:H - 8, 5] = iron[2]
        cv.px[H - 13, 6:10] = iron[2]
    elif k == "log_pile":                         # three tiers of felled logs, end grain to the left (Step 51b)
        for tier, (x0, x1) in enumerate(((2, W - 2), (5, W - 5), (8, W - 8))):
            y = H - 6 - tier * 5
            cv.px[y:y + 5, x0:x1] = wood[1]
            cv.px[y, x0:x1] = wood[3]
            cv.px[y + 4, x0:x1] = wood[0]
            cv.px[y + 1:y + 4, x0:x0 + 4] = wood[2]
            cv.px[y + 2, x0 + 1:x0 + 3] = wood[0]
            cv.px[y + 1:y + 4, x1 - 2] = wood[0]
    elif k == "ore_pile":                         # a heap of dark rock chunks flecked with ore (Step 51d)
        for (cx, cy, r) in ((8, H - 5, 5), (17, H - 5, 6), (25, H - 4, 4), (12, H - 10, 4), (20, H - 11, 4)):
            for yy in range(max(0, cy - r), min(H, cy + 2)):
                for xx in range(max(0, cx - r), min(W, cx + r)):
                    if (xx - cx) ** 2 + 2 * (yy - cy) ** 2 <= r * r:
                        cv.px[yy, xx] = stone[1] if yy > cy - r // 2 else stone[2]
            cv.px[max(0, cy - r), max(0, cx - 1):cx + 1] = stone[3]
        for (fx, fy) in ((7, H - 6), (15, H - 8), (21, H - 7), (11, H - 11), (26, H - 5)):
            cv.px[fy, fx] = gold[2]
            cv.px[fy, fx + 1] = gold[3]
    elif k == "ore_seam":                         # a rock face with a vein of ore
        for yy in range(H - 20, H):
            for xx in range(2, W - 2):
                edge = (xx < 4 or xx > W - 5 or yy < H - 18)
                cv.px[yy, xx] = stone[0] if edge else (stone[2] if yy < H - 12 else stone[1])
        cv.px[H - 20, 4:W - 4] = stone[3]
        line(cv, 4, H - 3, 12, H - 15, gold[1])
        line(cv, 5, H - 3, 13, H - 15, gold[2])
        cv.px[H - 12:H - 10, 9:12] = gold[3]
        cv.px[H - 7:H - 5, 4:6] = gold[3]
    elif k == "doorway":                          # threshold sill under the door leaf (leaf drawn by bld)
        cv.px[H - 3:H, 0:16] = stone[1]
        cv.px[H - 3, 0:16] = stone[3]
    else:
        raise ValueError(f"unknown prop kind '{k}'")
    return cv


def finish_prop(cv: Canvas, pal: Palette) -> tuple[Canvas, int, int]:
    out = cv.copy()
    outline(out, pal, pal.idx("outline"))
    return crop_base(out, cv.w // 2)


def prop_ruin(cv: Canvas, rng) -> Canvas:
    return op_erode(op_cut(cv, rng, 0.6), rng, 0.25, 1)


def prop_burnt(cv: Canvas, pal: Palette, rng) -> Canvas:
    return op_erode(op_char(cv, pal, rng, embers=0.03), rng, 0.15, 1)
