"""Art set `ui` (Step 17): the UI kit, drawn for the 960x540 GUI reference (1 art pixel = 1 GUI pixel).

Keys (`ui/<name>/<state>`; demo item icons `icon/ui_demo_<name>/base`):
  9-slice:  panel_stone, panel_parchment, panel_glass, button (normal hover pressed focused disabled), focus_ring,
            input (normal focused), tab (normal hover active), bar_frame, bar_frame_thin, scroll_track,
            scroll_thumb (normal hover)
  fixed:    slot (empty hover selected locked drop_ok drop_bad) 28x28 for 24x24 icons, bar fills (1 px wide strips:
            stretched horizontally), divider, cursors (origin = hotspot), 12x12 icons
The manifest slot `ui` records every 9-slice's insets and states, the slot / bar geometry, cursor and icon lists
(docs/schemas/art_manifest.md, "ui slot"). Stretch rule: 9-slice edges are uniform along their stretch axis and
centres are flat, so stretching never smears a pattern; details live in the corners only.
Palette: ART_BIBLE "UI roles" (bg outline, panel shade_1, border shade_3, text linen_3, accent gold_3, good necro_2,
bad red_2, warn fire_3, mana cool_3).
"""
from __future__ import annotations

from pathlib import Path

import numpy as np
from PIL import Image, ImageDraw

from atlas import Frame
from canvas import Canvas, ellipse_mask, outline, polygon_mask, shade_by_normal, sphere_height
from palette import Palette

SAME_LAYOUT = False
SET = {"name": "ui", "group": "ui", "preload": True, "version": 1, "tint_slots": []}

SLOT = 28
ICON = 12


# ------------------------------------------------------------------------------------------- helpers

class P:
    """Palette index shortcuts (filled in build_sets)."""
    pass


def _pal(pal: Palette) -> None:
    for n in pal.names:
        setattr(P, n, pal.idx(n))


def fill(cv: Canvas, x0: int, y0: int, w: int, h: int, c: int) -> None:
    if w > 0 and h > 0:
        cv.px[max(0, y0):max(0, y0 + h), max(0, x0):max(0, x0 + w)] = c


def ring(cv: Canvas, d: int, tl: int, br: int) -> None:
    """One-pixel ring at depth d: top/left edges colour tl, bottom/right colour br."""
    w, h = cv.w, cv.h
    fill(cv, d, d, w - 2 * d, 1, tl)
    fill(cv, d, d, 1, h - 2 * d, tl)
    fill(cv, d, h - 1 - d, w - 2 * d, 1, br)
    fill(cv, w - 1 - d, d, 1, h - 2 * d, br)


def cut_corners(cv: Canvas, n: int = 1) -> None:
    """Rounds the outer corners by clearing an n-pixel triangle."""
    for i in range(n):
        for j in range(n - i):
            for (x, y) in ((i, j), (cv.w - 1 - i, j), (i, cv.h - 1 - j), (cv.w - 1 - i, cv.h - 1 - j)):
                cv.px[y, x] = 255


def from_map(rows: list[str], cmap: dict[str, int], tint: bool = False) -> Canvas:
    h, w = len(rows), len(rows[0])
    cv = Canvas.new(w, h, tint)
    for y, line in enumerate(rows):
        if len(line) != w:
            raise ValueError(f"pixel map rows of unequal width: {rows}")
        for x, ch in enumerate(line):
            if ch != ".":
                cv.px[y, x] = cmap[ch]
    return cv


# ------------------------------------------------------------------------------------------- panels / boxes

def panel_stone() -> Canvas:
    cv = Canvas.new(24, 24)
    fill(cv, 0, 0, 24, 24, P.shade_1)
    ring(cv, 0, P.outline, P.outline)
    ring(cv, 1, P.shade_4, P.shade_2)
    ring(cv, 2, P.shade_3, P.shade_2)
    ring(cv, 3, P.outline, P.shade_2)
    for (x, y) in ((1, 1), (20, 1), (1, 20), (20, 20)):          # gold rivets in the corners
        fill(cv, x, y, 3, 3, P.gold_1)
        cv.px[y, x] = P.gold_3
        cv.px[y, x + 1] = P.gold_2
        cv.px[y + 1, x] = P.gold_2
        cv.px[y + 2, x + 2] = P.gold_0
    cut_corners(cv, 1)
    return cv


def panel_parchment() -> Canvas:
    cv = Canvas.new(24, 24)
    fill(cv, 0, 0, 24, 24, P.linen_2)
    ring(cv, 0, P.outline, P.outline)
    ring(cv, 1, P.brown_3, P.brown_1)
    ring(cv, 2, P.brown_2, P.brown_2)
    ring(cv, 3, P.linen_1, P.linen_3)                            # inner bevel: shadow under the top/left border
    for (x, y, dx, dy) in ((1, 1, 1, 1), (22, 1, -1, 1), (1, 22, 1, -1), (22, 22, -1, -1)):   # curled corners
        cv.px[y, x] = P.brown_1
        cv.px[y + dy, x + dx] = P.brown_4
        cv.px[y, x + dx] = P.brown_2
        cv.px[y + dy, x] = P.brown_2
    cut_corners(cv, 2)
    return cv


def panel_glass() -> Canvas:
    cv = Canvas.new(24, 24)
    fill(cv, 0, 0, 24, 24, P.cool_0)
    ring(cv, 0, P.outline, P.outline)
    ring(cv, 1, P.cool_2, P.cool_1)
    fill(cv, 2, 2, 20, 1, P.cool_1)                              # glare line under the top edge
    for (x, y) in ((2, 2), (21, 2), (2, 21), (21, 21)):
        cv.px[y, x] = P.cool_3
    cut_corners(cv, 2)
    return cv


def button(state: str) -> Canvas:
    cv = Canvas.new(16, 16)
    fills = {"normal": P.shade_2, "hover": P.shade_3, "pressed": P.shade_1, "focused": P.shade_3, "disabled": P.shade_1}
    fill(cv, 0, 0, 16, 16, fills[state])
    ring(cv, 0, P.outline, P.outline)
    if state == "pressed":
        ring(cv, 1, P.outline, P.shade_3)
    elif state == "disabled":
        ring(cv, 1, P.shade_2, P.shade_2)
    elif state == "focused":
        ring(cv, 0, P.gold_3, P.gold_2)
        ring(cv, 1, P.shade_5, P.shade_2)
    else:
        ring(cv, 1, P.shade_5 if state == "hover" else P.shade_4, P.shade_1)
    cut_corners(cv, 1)
    return cv


def focus_ring() -> Canvas:
    cv = Canvas.new(12, 12)
    ring(cv, 0, P.gold_2, P.gold_2)
    for (x, y, sx, sy) in ((0, 0, 1, 1), (11, 0, -1, 1), (0, 11, 1, -1), (11, 11, -1, -1)):   # corner brackets
        for i in range(4):
            cv.px[y, x + sx * i] = P.gold_4
            cv.px[y + sy * i, x] = P.gold_4
        cv.px[y + sy, x + sx] = P.gold_3
    return cv


def input_box(state: str) -> Canvas:
    cv = Canvas.new(12, 12)
    fill(cv, 0, 0, 12, 12, P.outline)
    if state == "focused":
        ring(cv, 0, P.gold_2, P.gold_3)
    else:
        ring(cv, 0, P.shade_2, P.shade_3)
    ring(cv, 1, P.shade_1, P.outline)
    return cv


def tab(state: str) -> Canvas:
    cv = Canvas.new(16, 14)
    body = {"normal": P.outline, "hover": P.shade_2, "active": P.shade_1}[state]
    fill(cv, 0, 0, 16, 14, body)
    fill(cv, 0, 0, 16, 1, P.outline)
    fill(cv, 0, 0, 1, 14, P.outline)
    fill(cv, 15, 0, 1, 14, P.outline)
    lit = {"normal": P.shade_2, "hover": P.shade_4, "active": P.gold_2}[state]
    fill(cv, 1, 1, 14, 1, lit)
    fill(cv, 1, 1, 1, 13, P.shade_3 if state != "normal" else P.shade_2)
    fill(cv, 14, 1, 1, 13, P.shade_2 if state != "normal" else P.shade_1)
    if state != "active":
        fill(cv, 0, 13, 16, 1, P.outline)                         # inactive tabs are closed at the bottom
    cv.px[0, 0] = 255
    cv.px[0, 15] = 255
    return cv


def bar_frame(thin: bool) -> Canvas:
    w, h = (8, 4) if thin else (12, 10)
    cv = Canvas.new(w, h)
    fill(cv, 0, 0, w, h, P.shade_1)
    ring(cv, 0, P.outline, P.outline)
    if not thin:
        ring(cv, 1, P.outline, P.shade_3)                          # recessed: dark top/left, lit bottom/right
    return cv


def bar_fill(ramp: list[int], thin: bool) -> Canvas:
    if thin:
        cv = Canvas.new(1, 2)
        cv.px[0, 0] = ramp[3]
        cv.px[1, 0] = ramp[1]
        return cv
    cv = Canvas.new(1, 6)
    for y, c in enumerate([ramp[3], ramp[2], ramp[2], ramp[1], ramp[1], ramp[0]]):
        cv.px[y, 0] = c
    return cv


def scroll_track() -> Canvas:
    cv = Canvas.new(6, 12)
    fill(cv, 0, 0, 6, 12, P.outline)
    fill(cv, 1, 1, 4, 10, P.shade_1)
    fill(cv, 1, 1, 4, 1, P.outline)
    return cv


def scroll_thumb(state: str) -> Canvas:
    cv = Canvas.new(6, 12)
    fill(cv, 0, 0, 6, 12, P.shade_3 if state == "normal" else P.shade_4)
    ring(cv, 0, P.outline, P.outline)
    ring(cv, 1, P.shade_5 if state == "hover" else P.shade_4, P.shade_2)
    for y in (5, 6):                                               # grip lines (centre row: stretched evenly)
        pass
    cut_corners(cv, 1)
    return cv


def slot(state: str) -> Canvas:
    cv = Canvas.new(SLOT, SLOT)
    if state in ("drop_ok", "drop_bad"):
        col, hi = (P.necro_2, P.necro_3) if state == "drop_ok" else (P.red_2, P.red_3)
        ring(cv, 0, hi, col)
        ring(cv, 1, col, col)
        for (x, y) in ((0, 0), (SLOT - 1, 0), (0, SLOT - 1), (SLOT - 1, SLOT - 1)):
            cv.px[y, x] = 255
        return cv
    fill(cv, 0, 0, SLOT, SLOT, P.shade_1 if state != "locked" else P.shade_2)
    if state == "selected":
        ring(cv, 0, P.gold_3, P.gold_2)
        ring(cv, 1, P.gold_1, P.gold_1)
    else:
        ring(cv, 0, P.outline, P.shade_3 if state == "hover" else P.shade_2)
        ring(cv, 1, P.outline if state != "hover" else P.shade_4, P.shade_2 if state != "hover" else P.shade_3)
    if state == "locked":
        for y in range(2, SLOT - 2):                               # hatch: the slot is unusable
            for x in range(2, SLOT - 2):
                if (x + y) % 4 == 0:
                    cv.px[y, x] = P.shade_1
        lock = icon_canvas("lock")
        m = lock.mask()
        oy, ox = (SLOT - ICON) // 2, (SLOT - ICON) // 2
        cv.px[oy:oy + ICON, ox:ox + ICON][m] = lock.px[m]
    cut_corners(cv, 1)
    return cv


def divider() -> Canvas:
    cv = Canvas.new(8, 2)
    fill(cv, 0, 0, 8, 1, P.outline)
    fill(cv, 0, 1, 8, 1, P.shade_3)
    return cv


# ------------------------------------------------------------------------------------------- cursors

CURSORS = {
    # name: (rows, hotspot)
    "arrow": ([
        "o.........",
        "oo........",
        "olo.......",
        "ollo......",
        "olllo.....",
        "ollllo....",
        "olllllo...",
        "ollllllo..",
        "olllllllo.",
        "ollllloooo",
        "olloolo...",
        "olo.olo...",
        "oo...olo..",
        ".....olo..",
        "......o...",
    ], (0, 0)),
    "hand": ([
        "...oo.......",
        "..olo.......",
        "..olo.......",
        "..olooo.....",
        "..ololoooo..",
        "..olollolo..",
        "ooollllllo..",
        "olollllllo..",
        "ollllllllo..",
        ".olllllllo..",
        "..olllllo...",
        "..olllllo...",
        "...ooooo....",
    ], (3, 0)),
    "text": ([
        "ooo.ooo",
        ".olol..",
        "..olo..",
        "..olo..",
        "..olo..",
        "..olo..",
        "..olo..",
        "..olo..",
        "..olo..",
        ".olol..",
        "ooo.ooo",
    ], (3, 5)),
    "crosshair": ([
        "....ooo....",
        "....olo....",
        "....olo....",
        "...........",
        "ooo.....ooo",
        "oll..o..llo",
        "ooo.....ooo",
        "...........",
        "....olo....",
        "....olo....",
        "....ooo....",
    ], (5, 5)),
}


def cursor(name: str) -> tuple[Canvas, tuple[int, int]]:
    rows, hot = CURSORS[name]
    w = max(len(r) for r in rows)
    rows = [r.ljust(w, ".") for r in rows]
    return from_map(rows, {"o": P.outline, "l": P.linen_3}), hot


# ------------------------------------------------------------------------------------------- 12x12 icons

# Letters: o outline, 0..3 = the icon's ramp (dark..highlight), w linen_3 (white-ish), k shade_1.
ICONS: dict[str, tuple[str, list[str]]] = {
    "close": ("cloth_red", [
        "............", ".oo......oo.", "o23o....o32o", "o123o..o321o", ".o123oo321o.", "..o122221o..",
        "..o122221o..", ".o123oo321o.", "o123o..o321o", "o21o....o12o", ".oo......oo.", "............"]),
    "check": ("necro_green", [
        "............", "..........oo", ".........o3o", "........o32o", ".oo....o32o.", "o33o..o32o..",
        "o232oo32o...", ".o23232o....", "..o2321o....", "...o11o.....", "....oo......", "............"]),
    "arrow_up": ("bone", [
        "............", ".....oo.....", "....o33o....", "...o3223o...", "..o322223o..", ".o32222223o.",
        ".ooo1221ooo.", "...o1221o...", "...o1221o...", "...o1111o...", "...oooooo...", "............"]),
    "arrow_down": ("bone", [
        "............", "...oooooo...", "...o3333o...", "...o2332o...", "...o2332o...", ".ooo2332ooo.",
        ".o32222221o.", "..o222211o..", "...o2211o...", "....o11o....", ".....oo.....", "............"]),
    "arrow_left": ("bone", [
        "............", ".....o......", "....oo......", "...o3oooooo.", "..o32333333o", ".o322222222o",
        ".o222222221o", "..o21111111o", "...o2oooooo.", "....oo......", ".....o......", "............"]),
    "arrow_right": ("bone", [
        "............", "......o.....", "......oo....", ".oooooo3o...", "o3333332o...", "o222222223o.",
        "o2222222221o", "o1111111211o", ".oooooo1o...", "......oo....", "......o.....", "............"]),
    "gear": ("metal", [
        "....oooo....", "..o.o33o.o..", ".o3o3223o3o.", "..o322223o..", "oo32oooo23oo", "o3320..0233o",
        "o2210..0122o", "oo21oooo21oo", "..o211112o..", ".o1o1111o1o.", "..o.o11o.o..", "....oooo...."]),
    "coin": ("holy_gold", [
        "............", "....oooo....", "..oo3332oo..", ".o33222221o.", ".o32o11o21o.", "o322o22o221o",
        "o322o22o211o", "o221o11o111o", ".o2222111o..", ".oo111111oo.", "...oooooo...", "............"]),
    "heart": ("cloth_red", [
        "............", ".oooo..oooo.", "o3322oo2221o", "o3w222222221", "o32222222211", "o22222222211",
        ".o222222211o", "..o2222211o.", "...o22211o..", "....o211o...", ".....oo.....", "............"]),
    "mana": ("water", [
        ".....oo.....", "....o33o....", "....o32o....", "...o3222o...", "..o32w221o..", "..o322221o..",
        ".o32222221o.", ".o22222211o.", ".o22222111o.", "..o221111o..", "...oooooo...", "............"]),
    "stamina": ("holy_gold", [
        "......ooo...", ".....o33o...", "....o32o....", "...o32o.....", "..o322ooo...", ".o3222223o..",
        "..ooo2221o..", "....o221o...", "...o221o....", "...o21o.....", "..o1o.......", "..oo........"]),
    "soul": ("ghost_blue", [
        "....oooo....", "...o3333o...", "..o332233o..", "..o3o22o3o..", "..o322223o..", "..o222222o..",
        "...o22222o..", "...o2221o...", "....o221o...", ".....o21o...", "......o1o...", ".......oo..."]),
    "lock": ("metal", [
        "....oooo....", "...o3333o...", "..o3o..o3o..", "..o2o..o2o..", ".oooooooooo.", ".o33333332o.",
        ".o3222o221o.", ".o222oo211o.", ".o2221o211o.", ".o22111111o.", ".oooooooooo.", "............"]),
    "star": ("holy_gold", [
        ".....oo.....", ".....o3o....", "....o33o....", "oooo3223oooo", "o33322222221", ".o322222221o",
        "..o2222221o.", "..o2221221o.", ".o221oo1121o", ".o21o..o11o.", ".oo......oo.", "............"]),
    "plus": ("necro_green", [
        "............", "....oooo....", "....o33o....", "....o32o....", ".oooo32oooo.", ".o33322221o.",
        ".o22222211o.", ".oooo21oooo.", "....o21o....", "....o11o....", "....oooo....", "............"]),
    "minus": ("cloth_red", [
        "............", "............", "............", "............", ".oooooooooo.", ".o33333332o.",
        ".o22222211o.", ".oooooooooo.", "............", "............", "............", "............"]),
    "question": ("holy_gold", [
        "...oooooo...", "..o333332o..", ".o32ooo221o.", ".oo....o21o.", "......o221o.", ".....o221o..",
        "....o221o...", "....o21o....", "....oooo....", "....o32o....", "....o21o....", "....oooo...."]),
    "exclaim": ("fire", [
        "....oooo....", "....o33o....", "....o32o....", "....o32o....", "....o22o....", "....o22o....",
        "....o21o....", "....o11o....", "....oooo....", "....o32o....", "....o21o....", "....oooo...."]),
    "skull": ("bone", [
        "...oooooo...", "..o333332o..", ".o33222221o.", ".o3222222o..", ".o2oo22oo1o.", ".o2ok22ko1o.",
        ".o22oo1oo1o.", "..o221121o..", "...o2o2o1o..", "...oo1o1oo..", "....oooo....", "............"]),
    "hourglass": ("sand", [
        ".oooooooooo.", ".o33333332o.", "..o322221o..", "...o3221o...", "....o21o....", ".....oo.....",
        "....o.1o....", "...o.221o...", "..o.12221o..", ".o22222221o.", ".oooooooooo.", "............"]),
    "eye": ("ghost_blue", [
        "............", "............", "...oooooo...", "..o333333o..", ".o32oooo22o.", "o32o2ww1o21o",
        "o22o2kk1o11o", ".o21oooo11o.", "..o111111o..", "...oooooo...", "............", "............"]),
    "sword": ("metal", [
        "..........oo", ".........o3o", "........o32o", ".......o32o.", "......o32o..", ".....o32o...",
        "..o.o32o....", "..oo32o.....", "...o2o......", "..o1oo......", ".o1o.o......", ".oo........."]),
    "shield": ("cloth_blue", [
        ".oooooooooo.", ".o33333332o.", ".o3222w221o.", ".o3222w221o.", ".o3wwwww21o.", ".o2222w211o.",
        ".o2222w211o.", "..o222w21o..", "..o222111o..", "...o2111o...", "....o11o....", ".....oo....."]),
    "bag": ("leather", [
        "....oooo....", "...o3oo2o...", "....o33o....", "...oo22oo...", "..o333322o..", ".o32222221o.",
        ".o22222221o.", ".o22w22211o.", ".o22222111o.", ".o22221111o.", "..oooooooo..", "............"]),
    # Step 17 part B: HUD weather icons, one per WeatherState name (climate.json `states`)
    "weather_clear": ("holy_gold", [
        "............", ".....33.....", ".3...oo...3.", "..3.o33o.3..", "...o3332o...", ".33o3322o33.",
        ".33o3221o33.", "...o2211o...", "..3.o11o.3..", ".3...oo...3.", ".....33.....", "............"]),
    "weather_cloudy": ("stone", [
        "............", "............", "....oooo....", "...o3333o...", ".oo3322222o.", "o3322222221o",
        "o3222222211o", "o2222222111o", ".o11111111o.", "..oooooooo..", "............", "............"]),
    "weather_rain": ("water", [
        "....oooo....", "...o3333o...", ".oo3322222o.", "o3322222221o", "o2222222111o", ".oooooooooo.",
        "..3...3...3.", ".3...3...3..", "...3...3....", "..3...3.....", "............", "............"]),
    "weather_storm": ("stone", [
        "....oooo....", "...o2222o...", ".oo2211111o.", "o2211111110o", "o11111w1000o", ".oooowwoooo.",
        "....www.....", "......ww....", ".....ww.....", "....w.......", "............", "............"]),
    "weather_fog": ("stone", [
        "............", "............", ".3333333....", "............", "...22222222.", "............",
        ".33333333...", "............", "....2222222.", "............", "..1111111...", "............"]),
    "weather_snow": ("snow_ice", [
        "............", ".....3......", "..3..3..3...", "...3.3.3....", "....333.....", ".3333w3333..",
        "....333.....", "...3.3.3....", "..3..3..3...", ".....3......", "............", "............"]),
    "weather_ash": ("fire", [
        "............", "..2.....1...", "......3.....", ".1..2.......", ".........2..", "...3....1...",
        "......2.....", ".2........3.", "....1..3....", "..3......1..", "......2.....", "............"]),
}


# Step 25 part B: legion icons (4 stances, hold, recall, focus mark, bond, evolve). Drawn as 10x10 masks
# ('#' ramp fill, 'w' white, 'k' dark accent, '.' empty) centred in the 12x12 icon; the outline and the 3-tone shading
# (light from the top-left) are added by `_auto_icon`, so every legion icon is shaded the same way.
LEGION_MASKS: dict[str, tuple[str, list[str]]] = {
    "stance_aggressive": ("cloth_red", [
        "##..##....", ".##..##...", "..##..##..", "...##..##.", "....##..##",
        "....##..##", "...##..##.", "..##..##..", ".##..##...", "##..##...."]),
    "stance_defensive": ("cloth_blue", [
        "##########", "##########", "####ww####", "##wwwwww##", "####ww####",
        "####ww####", ".########.", "..######..", "...####...", "....##...."]),
    "stance_support": ("necro_green", [
        ".###..###.", "##########", "####ww####", "##wwwwww##", "####ww####",
        ".########.", "..######..", "...####...", "....##....", ".........."]),
    "stance_passive": ("bone", [
        "##........", "##wwwwwww.", "##wwwwwwww", "##wwwwwww.", "##wwwwww..",
        "##........", "##........", "##........", "##........", "##........"]),
    "hold": ("metal", [
        ".###..###.", ".###..###.", ".###..###.", ".###..###.", ".###..###.",
        ".###..###.", ".###..###.", ".###..###.", ".###..###.", ".###..###."]),
    "recall": ("ghost_blue", [
        "..#.......", ".##.......", "#########.", ".##.....##", "..#......#",
        "........##", "........##", ".......###", "..#######.", "..........",]),
    "focus": ("fire", [
        "....##....", "..######..", ".##.##.##.", ".#..##..#.", "###.##.###",
        "###.##.###", ".#..##..#.", ".##.##.##.", "..######..", "....##...."]),
    "bond": ("holy_gold", [
        "..........", ".########.", "##..##..##", "#...##...#", "#...##...#",
        "#...##...#", "#...##...#", "##..##..##", ".########.", ".........."]),
    "evolve": ("water", [
        "....##....", "...####...", "..######..", ".########.", "....##....",
        "....##....", "...####...", "..######..", ".########.", "....##...."]),
}


# Step 38: dialogue emotes
EMOTE_MASKS: dict[str, tuple[str, list[str]]] = {
    "emote_neutral": ("holy_gold", [
        "..######..", ".########.", "##########", "##k####k##", "##k####k##", "##########", "##########", "##kkkkkk##", ".########.", "..######.."]),
    "emote_happy": ("holy_gold", [
        "..######..", ".########.", "##########", "##k####k##", "##########", "##########", "#k######k#", "##kkkkkk##", ".########.", "..######.."]),
    "emote_angry": ("cloth_red", [
        "..######..", ".########.", "#kk####kk#", "###k##k###", "##k####k##", "##########", "##########", "###kkkk###", ".#k####k#.", "..######.."]),
    "emote_sad": ("water", [
        "..######..", ".########.", "##########", "##k####k##", "##k####k##", "##w#######", "##w#######", "###kkkk###", ".#k####k#.", "..######.."]),
    "emote_afraid": ("water", [
        "..######..", ".########.", "#www##www#", "#wkw##wkw#", "#www##www#", "##########", "###kkkk###", "###k##k###", ".##kkkk##.", "..######.."]),
    "emote_smirk": ("holy_gold", [
        "..######..", ".########.", "##########", "#kkk##kkk#", "##k####k##", "##########", "#######k##", "###kkkk###", ".########.", "..######.."]),
    "emote_suspicious": ("necro_green", [
        "..######..", ".########.", "##########", "#kkk######", "######kkk#", "##k####k##", "##########", "###kkkk###", ".########.", "..######.."]),
    "emote_pained": ("void_purple", [
        "..######..", ".########.", "#k######k#", "##k####k##", "#k######k#", "##########", "##kkkkkk##", "##kwwwwk##", ".#kkkkkk#.", "..######.."]),
}


def _auto_icon(ramp: str, mask: list[str]) -> tuple[str, list[str]]:
    assert len(mask) == 10 and all(len(r) == 10 for r in mask), "legion icon masks are 10x10"
    grid = [["."] * 12 for _ in range(12)]
    filled = [[False] * 12 for _ in range(12)]
    for y, row in enumerate(mask):
        for x, ch in enumerate(row):
            filled[y + 1][x + 1] = ch != "."
    for y in range(12):
        for x in range(12):
            if filled[y][x]:
                ch = mask[y - 1][x - 1]
                if ch in "wk":
                    grid[y][x] = ch
                    continue
                up = not filled[y - 1][x] if y > 0 else True
                left = not filled[y][x - 1] if x > 0 else True
                down = not filled[y + 1][x] if y < 11 else True
                right = not filled[y][x + 1] if x < 11 else True
                grid[y][x] = "3" if (up or left) else ("1" if (down or right) else "2")
    for y in range(12):
        for x in range(12):
            if not filled[y][x]:
                near = any(0 <= y + dy < 12 and 0 <= x + dx < 12 and filled[y + dy][x + dx]
                           for dy, dx in ((1, 0), (-1, 0), (0, 1), (0, -1)))
                if near:
                    grid[y][x] = "o"
    return ramp, ["".join(r) for r in grid]


for _n, (_ramp, _mask) in (LEGION_MASKS | EMOTE_MASKS).items():
    ICONS[_n] = _auto_icon(_ramp, _mask)


def icon_canvas(name: str) -> Canvas:
    ramp_name, rows = ICONS[name]
    # P has no ramps; read them from the module-level palette set by build_sets
    r = _RAMPS[ramp_name]
    cv = from_map(rows, {"o": P.outline, "0": r[0], "1": r[1], "2": r[2], "3": r[3], "w": P.linen_3, "k": P.shade_1})
    return cv


_RAMPS: dict[str, list[int]] = {}


# ------------------------------------------------------------------------------------------- demo item icons (24x24)

def demo_icon(name: str, pal: Palette, rng: np.random.Generator) -> Canvas:
    cv = Canvas.new(24, 24)
    if name == "potion":
        m = ellipse_mask(24, 24, 12, 15, 6.5, 6.5)
        shade_by_normal(cv, m, pal.ramp("cloth_red"), height=sphere_height(24, 24, 12, 15, 6.5, 6.5))
        fill(cv, 10, 4, 4, 5, P.cool_4)
        fill(cv, 10, 4, 1, 5, P.cool_5)
        fill(cv, 9, 3, 6, 2, P.brown_3)
        cv.px[13, 9] = P.linen_3
    elif name == "gem":
        m = polygon_mask(24, 24, [(12, 3), (20, 10), (12, 21), (4, 10)])
        shade_by_normal(cv, m, pal.ramp("void_purple"), bias=0.1)
        for y in range(5, 10):
            cv.set(12 - (y - 4), y, P.void_3)
    elif name == "sword":
        for i in range(14):
            cv.set(5 + i, 18 - i, P.shade_5)
            cv.set(6 + i, 18 - i, P.shade_4)
            cv.set(6 + i, 19 - i, P.shade_3)
        for i in range(5):
            cv.set(3 + i, 15 + i, P.gold_3)
            cv.set(4 + i, 15 + i, P.gold_2)
        fill(cv, 3, 19, 3, 3, P.brown_2)
    elif name == "bone":
        for (cx, cy) in ((6, 6), (8, 4), (18, 18), (20, 16)):
            m = ellipse_mask(24, 24, cx, cy, 2.6, 2.6)
            cv.px[m] = P.linen_2
        for i in range(12):
            fill(cv, 7 + i, 6 + i, 2, 2, P.linen_2)
            cv.set(8 + i, 6 + i, P.linen_3)
    elif name == "scroll":
        fill(cv, 5, 6, 14, 12, P.linen_2)
        fill(cv, 5, 6, 14, 1, P.linen_3)
        for y in (9, 11, 13, 15):
            fill(cv, 7, y, 10 - (y % 3), 1, P.linen_0)
        fill(cv, 3, 4, 18, 3, P.brown_3)
        fill(cv, 3, 17, 18, 3, P.brown_2)
        fill(cv, 3, 4, 18, 1, P.brown_4)
    elif name == "coins":
        for (cx, cy) in ((9, 16), (15, 15), (12, 11)):
            m = ellipse_mask(24, 24, cx, cy, 5, 3.4)
            shade_by_normal(cv, m, pal.ramp("holy_gold"), height=sphere_height(24, 24, cx, cy, 5, 3.4), bias=0.2)
    outline(cv, pal, P.outline)
    return cv


DEMO_ICONS = ["potion", "gem", "sword", "bone", "scroll", "coins"]

# ------------------------------------------------------------------------------------------- definitions

NINE = {
    # name: (states, insets l t r b, content padding l t r b)
    "panel_stone": (["base"], (6, 6, 6, 6), (8, 8, 8, 8)),
    "panel_parchment": (["base"], (6, 6, 6, 6), (8, 8, 8, 8)),
    "panel_glass": (["base"], (5, 5, 5, 5), (6, 5, 6, 5)),
    "button": (["normal", "hover", "pressed", "focused", "disabled"], (4, 4, 4, 4), (6, 3, 6, 3)),
    "focus_ring": (["base"], (5, 5, 5, 5), (0, 0, 0, 0)),
    "input": (["normal", "focused"], (3, 3, 3, 3), (4, 3, 4, 3)),
    "tab": (["normal", "hover", "active"], (4, 4, 4, 2), (6, 3, 6, 2)),
    "bar_frame": (["base"], (3, 3, 3, 3), (2, 2, 2, 2)),
    "bar_frame_thin": (["base"], (2, 1, 2, 1), (1, 1, 1, 1)),
    "scroll_track": (["base"], (0, 3, 0, 3), (0, 0, 0, 0)),
    "scroll_thumb": (["normal", "hover"], (0, 4, 0, 4), (0, 0, 0, 0)),
    "dlg_name": (["base"], (5, 5, 5, 5), (8, 4, 8, 4)),
    "dlg_bubble": (["base"], (5, 5, 5, 5), (6, 5, 6, 5)),
}

BAR_FILLS = {"hp": "cloth_red", "mana": "water", "stamina": "grass_spring", "xp": "holy_gold", "soul": "necro_green",
             "taint": "void_purple", "white": "bone", "enemy": "ichor"}
SLOT_STATES = ["empty", "hover", "selected", "locked", "drop_ok", "drop_bad"]


def dlg_name() -> Canvas:
    """Name plate: dark stone with a gold rim."""
    cv = Canvas.new(16, 16)
    fill(cv, 0, 0, 16, 16, P.shade_2)
    ring(cv, 0, P.outline, P.outline)
    ring(cv, 1, P.gold_2, P.gold_1)
    ring(cv, 2, P.outline, P.shade_3)
    cut_corners(cv, 2)
    for (x, y) in ((1, 1), (14, 1), (1, 14), (14, 14)):
        cv.px[y, x] = P.outline
    return cv


def dlg_bubble() -> Canvas:
    """Speech bubble: light linen, dark outline, rounded (dark text on top)."""
    cv = Canvas.new(16, 16)
    fill(cv, 0, 0, 16, 16, P.linen_3)
    ring(cv, 0, P.outline, P.outline)
    ring(cv, 1, P.linen_3, P.linen_2)
    cut_corners(cv, 2)
    for (x, y) in ((1, 1), (14, 1), (1, 14), (14, 14)):
        cv.px[y, x] = P.outline
    return cv


def _nine_canvas(name: str, state: str) -> Canvas:
    if name == "dlg_name":
        return dlg_name()
    if name == "dlg_bubble":
        return dlg_bubble()
    if name == "panel_stone":
        return panel_stone()
    if name == "panel_parchment":
        return panel_parchment()
    if name == "panel_glass":
        return panel_glass()
    if name == "button":
        return button(state)
    if name == "focus_ring":
        return focus_ring()
    if name == "input":
        return input_box(state)
    if name == "tab":
        return tab(state)
    if name == "bar_frame":
        return bar_frame(False)
    if name == "bar_frame_thin":
        return bar_frame(True)
    if name == "scroll_track":
        return scroll_track()
    if name == "scroll_thumb":
        return scroll_thumb(state)
    raise KeyError(name)


# Step 31: broken / drop-to-ground marks and the five inventory tab icons (10x10 masks, auto-shaded)
INV_MASKS: dict[str, tuple[str, list[str]]] = {
    "broken": ("cloth_red", [
        "......##..", ".....###..", "....###...", "...###....", "..####....",
        "....####..", "....###...", "...###....", "..###.....", "..##......"]),
    "drop": ("holy_gold", [
        "....##....", "....##....", "....##....", "..######..", "...####...",
        "....##....", "..........", "#........#", "##########", ".........."]),
    "tab_all": ("bone", [
        "..........", ".###..###.", ".###..###.", ".###..###.", "..........",
        "..........", ".###..###.", ".###..###.", ".###..###.", ".........."]),
    "tab_gear": ("metal", [
        "........##", ".......###", "......###.", ".....###..", "#...###...",
        "##.###....", ".####.....", "..###.....", ".##.##....", "##...#...."]),
    "tab_consumables": ("cloth_red", [
        "...####...", "....##....", "....##....", "...####...", "..#....#..",
        ".#......#.", ".########.", ".########.", "..######..", ".........."]),
    "tab_materials": ("holy_gold", [
        "..........", "...####...", "..######..", "..######..", "..........",
        ".####.####", "#####.####", "#####.####", "..........", ".........."]),
    "tab_quest": ("fire", [
        "...####...", "..##..##..", "......##..", ".....##...", "....##....",
        "....##....", "..........", "....##....", "....##....", ".........."]),
}
for _n, (_ramp, _mask) in INV_MASKS.items():
    ICONS[_n] = _auto_icon(_ramp, _mask)


# Step 36: world map / minimap icons (10x10 masks, auto-shaded). Towns by tier 1..5, shrines, POIs, quest marks
# (used from Step 39), 6 pin colours, the hero arrow in ActorFacing order (down, up, right, left), dots, skull.
MAP_MASKS: dict[str, tuple[str, list[str]]] = {
    "map_town_1": ("leather", [
        "..........", "..........", "..........", "....##....", "...####...",
        "..######..", "..#kkkk#..", "..##kk##..", "..##kk##..", ".........."]),
    "map_town_2": ("leather", [
        "..........", "..........", "..#.......", ".###..#...", "#####.##..",
        "#k#k#####.", "#####k##..", "##k##k##..", "##k##k##..", ".........."]),
    "map_town_3": ("sand", [
        "..........", "....##....", "...####...", "..######..", "#.##kk##.#",
        "##########", "#k##kk##k#", "####kk####", "####kk####", ".........."]),
    "map_town_4": ("holy_gold", [
        "..........", "#.#....#.#", "###....###", "###.##.###", "##########",
        "##########", "#k##kk##k#", "####kk####", "####kk####", ".........."]),
    "map_town_5": ("holy_gold", [
        "....##....", "...wwww...", "....##....", "#.#.##.#.#", "###.##.###",
        "##########", "##k####k##", "####kk####", "###kkkk###", ".........."]),
    "map_shrine_off": ("stone", [
        "....##....", "...####...", "...#kk#...", "...####...", "...####...",
        "...####...", "..######..", "..######..", ".########.", ".........."]),
    "map_shrine_on": ("necro_green", [
        "....ww....", "...####...", "...#ww#...", "...####...", "...####...",
        "...####...", "..######..", "..######..", ".########.", ".........."]),
    "map_cave": ("stone", [
        "..........", "...####...", "..######..", ".###kk###.", ".##kkkk##.",
        "###kkkk###", "##kkkkkk##", "##kkkkkk##", "##kkkkkk##", ".........."]),
    "map_camp": ("fire", [
        "....#.....", "....##....", "...###....", "...####...", "..##ww##..",
        "..#wwww#..", "..######..", "...####...", "##......##", "..######.."]),
    "map_ruin": ("stone", [
        "..........", "##........", "##....##..", "##....##..", "##.#..##..",
        "##.##.##..", "##.##.##.#", "##.##.####", "##########", ".........."]),
    "map_dungeon": ("void_purple", [
        "..######..", ".########.", "###kkkk###", "##kkkkkk##", "##k#kk#k##",
        "##kkkkkk##", "##k#kk#k##", "##kkkkkk##", "##########", ".........."]),
    "map_start": ("cloth_red", [
        "#########.", "##......#.", "##.....www", "##.....w.w", "##.....www",
        "##........", "##........", "##........", "####......", ".........."]),
    "map_quest_new": ("holy_gold", [
        "...####...", "...####...", "...####...", "...####...", "....##....",
        "....##....", "..........", "...####...", "...####...", ".........."]),
    "map_quest_turnin": ("holy_gold", [
        "..######..", ".###..###.", ".##....##.", "......###.", ".....###..",
        "....###...", "..........", "....##....", "....##....", ".........."]),
    "map_arrow_down": ("bone", [
        "..........", "...wwww...", "...wwww...", "...wwww...", "wwwwwwwwww",
        ".wwwwwwww.", "..wwwwww..", "...wwww...", "....ww....", ".........."]),
    "map_arrow_up": ("bone", [
        "..........", "....ww....", "...wwww...", "..wwwwww..", ".wwwwwwww.",
        "wwwwwwwwww", "...wwww...", "...wwww...", "...wwww...", ".........."]),
    "map_arrow_right": ("bone", [
        "....w.....", "....ww....", "....www...", ".wwwwwww..", ".wwwwwwww.",
        ".wwwwwwww.", ".wwwwwww..", "....www...", "....ww....", "....w....."]),
    "map_arrow_left": ("bone", [
        ".....w....", "....ww....", "...www....", "..wwwwwww.", ".wwwwwwww.",
        ".wwwwwwww.", "..wwwwwww.", "...www....", "....ww....", ".....w...."]),
    "map_dot_minion": ("necro_green", [
        "..........", "..........", "..........", "....##....", "...####...",
        "...####...", "....##....", "..........", "..........", ".........."]),
    "map_dot_enemy": ("bone", [
        "..........", "..........", "..........", "....ww....", "...wwww...",
        "...wwww...", "....ww....", "..........", "..........", ".........."]),
    "map_skull": ("bone", [
        "..wwwwww..", ".wwwwwwww.", "wwkkwwkkww", "wwkkwwkkww", "wwwwwwwwww",
        ".wwwkkwww.", "..wwwwww..", "..wkwwkw..", "..wwwwww..", ".........."]),
    "map_corner": ("holy_gold", [
        "##########", "##########", "##........", "##..####..", "##..##....",
        "##..#.....", "##........", "##........", "##........", "##........"]),
}
for _i, _ramp in enumerate(("cloth_red", "holy_gold", "necro_green", "water", "void_purple", "bone")):
    MAP_MASKS[f"map_pin_{_i}"] = (_ramp, [
        "..######..", ".########.", ".###ww###.", ".###ww###.", ".########.",
        "..######..", "...####...", "....##....", "....##....", ".........."])
for _n, (_ramp, _mask) in MAP_MASKS.items():
    ICONS[_n] = _auto_icon(_ramp, _mask)

# Step 39: journal and tracker icons (the `!` / `?` marks are map_quest_new / map_quest_turnin above)
QUEST_MASKS: dict[str, tuple[str, list[str]]] = {
    "quest_diamond": ("holy_gold", [
        "....##....", "...####...", "..######..", ".###ww###.", "###wwww###",
        "###wwww###", ".###ww###.", "..######..", "...####...", "....##...."]),
    "quest_box": ("stone", [
        "..........", ".########.", ".#kkkkkk#.", ".#kkkkkk#.", ".#kkkkkk#.",
        ".#kkkkkk#.", ".#kkkkkk#.", ".#kkkkkk#.", ".########.", ".........."]),
    "quest_check": ("necro_green", [
        "..........", "........##", ".......###", "......###.", "##...###..",
        "###.###...", ".#####....", "..###.....", "...#......", ".........."]),
    "quest_failed": ("cloth_red", [
        "..........", "##......##", "###....###", ".###..###.", "..######..",
        "...####...", "..######..", ".###..###.", "###....###", "##......##"]),
    "quest_main": ("holy_gold", [
        "....##....", "....##....", "...####...", "##########", ".########.",
        "..######..", "..######..", ".###..###.", ".##....##.", ".........."]),
    "quest_side": ("bone", [
        "..######..", ".#kkkkkk#.", ".#k####k#.", ".#kkkkkk#.", ".#k####k#.",
        ".#kkkkkk#.", ".#k###kk#.", ".#kkkkkk#.", "..######..", ".........."]),
    "quest_guild": ("sand", [
        "##########", "##kkkkkk##", "##kk##kk##", "##k####k##", "##kk##kk##",
        ".#kkkkkk#.", ".##kkkk##.", "..##kk##..", "...####...", "....##...."]),
    "quest_dynamic": ("water", [
        "....####..", "...####...", "..####....", ".#######..", ".########.",
        "....####..", "...###....", "..###.....", "..##......", "..#......."]),
    "quest_contract": ("void_purple", [
        "..######..", ".########.", "##kk##kk##", "##kk##kk##", "##########",
        ".###kk###.", "..######..", "..#k##k#..", "..######..", ".........."]),
}
for _n, (_ramp, _mask) in QUEST_MASKS.items():
    ICONS[_n] = _auto_icon(_ramp, _mask)

# Step 51: town prosperity icons (10x10 masks, auto-shaded). The coin and shield icons already exist from Step 17.
PROSPERITY_MASKS: dict[str, tuple[str, list[str]]] = {
    "trend_up": ("necro_green", [
        "....##....", "...####...", "..######..", ".########.", "...####...",
        "...####...", "...####...", "...####...", "...####...", ".........."]),
    "trend_down": ("cloth_red", [
        "..........", "...####...", "...####...", "...####...", "...####...",
        ".########.", "..######..", "...####...", "....##....", ".........."]),
    "trend_flat": ("stone", [
        "..........", "......#...", "......##..", ".#########", ".#########",
        "......##..", "......#...", "..........", "..........", ".........."]),
    "wheat": ("sand", [
        ".....#....", "....###...", "...#.#.#..", "....###...", "...#.#.#..",
        "....###...", ".....#....", ".....#....", ".....#....", ".....#...."]),
}
for _n, (_ramp, _mask) in PROSPERITY_MASKS.items():
    ICONS[_n] = _auto_icon(_ramp, _mask)


# Step 53: event markers for the minimap and world map (10x10 masks, auto-shaded): raid red, plague green, festival gold, caravan blue,
# blood moon, alarm bell. Used by the director's marker provider (scr_raid_director).
THREAT_MASKS: dict[str, tuple[str, list[str]]] = {
    "map_raid": ("cloth_red", [
        "#........#", "##......##", ".##....##.", "..##..##..", "...####...",
        "...####...", "..##..##..", ".##....##.", "##......##", "#........#"]),
    "map_plague": ("necro_green", [
        "..######..", ".########.", "##########", "##kk##kk##", "##kk##kk##",
        "##########", ".###kk###.", "..#k##k#..", "..######..", ".........."]),
    "map_festival": ("holy_gold", [
        "#.........", "###.......", "#####.....", "#######...", "#########.",
        "#######...", "#####.....", "###.......", "#.........", "#........."]),
    "map_caravan": ("water", [
        "..........", "..######..", ".########.", "##########", "##kkkkkk##",
        "##########", ".#k.##.k#.", "..##..##..", "..........", ".........."]),
    "map_bloodmoon": ("cloth_red", [
        "...####...", "..###.....", ".###......", ".###......", ".###......",
        ".###......", ".###......", "..###.....", "...####...", ".........."]),
    "map_alarm": ("holy_gold", [
        "....##....", "...####...", "..######..", "..######..", ".########.",
        ".########.", "##########", "..........", "....##....", "....##...."]),
}
for _n, (_ramp, _mask) in THREAT_MASKS.items():
    ICONS[_n] = _auto_icon(_ramp, _mask)


# Step 31: the 13 paper-doll silhouettes (24x24), drawn as one dim shape with a darker rim
def _equip_shape(slot_id: str) -> list[tuple]:
    """Primitives: ("r", x0, y0, x1, y1) rectangle, ("e", ...) ellipse, ("p", [points]) polygon, "-" prefix = cut."""
    ring = [("e", 6, 8, 17, 19), ("-e", 9, 11, 14, 16), ("p", [(12, 3), (15, 6), (12, 9), (9, 6)])]
    shapes = {
        "main_hand": [("p", [(18, 3), (21, 3), (21, 6), (10, 17), (7, 14)]), ("p", [(5, 12), (12, 19), (10, 20), (4, 14)]),
                      ("p", [(6, 16), (8, 18), (5, 21), (3, 19)])],
        "off_hand": [("p", [(4, 4), (19, 4), (19, 12), (12, 21), (11, 21), (4, 12)]), ("-r", 11, 7, 12, 16)],
        "head": [("e", 5, 3, 18, 18), ("r", 5, 11, 18, 19), ("-r", 9, 11, 14, 19)],
        "chest": [("p", [(7, 4), (10, 4), (12, 7), (14, 4), (17, 4), (21, 9), (18, 12), (17, 11), (17, 20), (7, 20), (7, 11),
                         (6, 12), (3, 9)])],
        "legs": [("p", [(7, 4), (17, 4), (19, 20), (14, 20), (12, 10), (10, 20), (5, 20)])],
        "boots": [("p", [(7, 4), (13, 4), (13, 14), (20, 16), (20, 20), (7, 20)])],
        "gloves": [("r", 7, 10, 18, 17), ("r", 7, 4, 10, 10), ("r", 11, 3, 14, 10), ("r", 15, 4, 18, 10),
                   ("p", [(2, 11), (6, 11), (9, 15), (7, 18)]), ("r", 8, 18, 17, 21)],
        "cloak": [("p", [(9, 3), (14, 3), (17, 7), (20, 21), (15, 19), (12, 21), (9, 19), (3, 21), (6, 7)])],
        "amulet": [("p", [(5, 3), (7, 3), (12, 11), (17, 3), (19, 3), (13, 13), (10, 13)]), ("e", 8, 12, 15, 20)],
        "ring1": ring,
        "ring2": ring,
        "soul_vessel": [("r", 9, 3, 14, 5), ("r", 10, 5, 13, 8), ("e", 5, 7, 18, 20), ("-e", 9, 11, 14, 16),
                        ("e", 10, 12, 13, 15)],
        "bag": [("p", [(8, 8), (15, 8), (19, 14), (19, 20), (4, 20), (4, 14)]), ("r", 9, 4, 14, 7), ("-r", 8, 9, 15, 9)],
    }
    return shapes[slot_id]


EQUIP_SLOT_IDS = ["main_hand", "off_hand", "head", "chest", "legs", "boots", "gloves", "cloak", "amulet", "ring1", "ring2",
                  "soul_vessel", "bag"]


def equip_slot_canvas(slot_id: str) -> Canvas:
    mask = Image.new("L", (24, 24), 0)
    d = ImageDraw.Draw(mask)
    for prim in _equip_shape(slot_id):
        kind, args = prim[0], prim[1:]
        val = 0 if kind.startswith("-") else 255
        kind = kind.lstrip("-")
        if kind == "r":
            d.rectangle(list(args), fill=val)
        elif kind == "e":
            d.ellipse(list(args), fill=val)
        else:
            d.polygon(args[0], fill=val)
    on = np.asarray(mask) > 0
    cv = Canvas.new(24, 24)
    pad = np.pad(on, 1)
    inner = pad[:-2, 1:-1] & pad[2:, 1:-1] & pad[1:-1, :-2] & pad[1:-1, 2:] & on
    cv.px[on] = P.outline
    cv.px[inner] = P.shade_4
    return cv


def build_sets(global_seed: int, pal: Palette, seed_fn) -> list[dict]:
    _pal(pal)
    _RAMPS.clear()
    _RAMPS.update({k: pal.ramp(k) for k in pal.ramps})
    frames: list[Frame] = []
    nine = {}
    for name, (states, ins, pad) in NINE.items():
        keys = {}
        for st in states:
            key = f"ui/{name}/{st}"
            cv = _nine_canvas(name, st)
            l, t, r, b = ins
            if l + r >= cv.w + (1 if l + r == 0 else 0) or t + b >= cv.h + (1 if t + b == 0 else 0):
                raise ValueError(f"{key}: insets {ins} leave no centre in {cv.w}x{cv.h}")
            frames.append(Frame(key, cv, 0, 0))
            keys[st] = key
        nine[name] = {"states": keys, "l": ins[0], "t": ins[1], "r": ins[2], "b": ins[3],
                      "pad": list(pad), "w": _nine_canvas(name, states[0]).w, "h": _nine_canvas(name, states[0]).h}
    slots = {}
    for st in SLOT_STATES:
        key = f"ui/slot/{st}"
        frames.append(Frame(key, slot(st), 0, 0))
        slots[st] = key
    fills, thin = {}, {}
    for nm, ramp in BAR_FILLS.items():
        frames.append(Frame(f"ui/bar_fill/{nm}", bar_fill(pal.ramp(ramp), False), 0, 0))
        frames.append(Frame(f"ui/bar_fill_thin/{nm}", bar_fill(pal.ramp(ramp), True), 0, 0))
        fills[nm] = f"ui/bar_fill/{nm}"
        thin[nm] = f"ui/bar_fill_thin/{nm}"
    frames.append(Frame("ui/divider/base", divider(), 0, 0))
    cursors = {}
    for nm in CURSORS:
        cv, (hx, hy) = cursor(nm)
        frames.append(Frame(f"ui/cursor/{nm}", cv, hx, hy))
        cursors[nm] = f"ui/cursor/{nm}"
    icons = {}
    for nm in sorted(ICONS):
        frames.append(Frame(f"ui/icon/{nm}", icon_canvas(nm), 0, 0))
        icons[nm] = f"ui/icon/{nm}"
    for nm in EQUIP_SLOT_IDS:
        frames.append(Frame(f"ui/equip_slot/{nm}", equip_slot_canvas(nm), 0, 0))
    demo = {}
    for nm in DEMO_ICONS:
        rng = np.random.Generator(np.random.PCG64(seed_fn(f"icon/ui_demo_{nm}")))
        frames.append(Frame(f"icon/ui_demo_{nm}/base", demo_icon(nm, pal, rng), 0, 0))
        demo[nm] = f"icon/ui_demo_{nm}/base"
    slot_doc = {"schema": "ui_kit", "version": 1, "nine": nine,
                "slot": {"size": SLOT, "icon": 24, "icon_off": 2, "states": slots},
                "bar": {"frame": "bar_frame", "frame_thin": "bar_frame_thin", "fill_h": 6, "fill_h_thin": 2,
                        "fills": fills, "fills_thin": thin},
                "divider": "ui/divider/base", "cursors": cursors, "icons": icons, "icon_size": ICON,
                "demo_icons": demo}
    return [{"set": SET, "frames": frames, "anims": [], "extra": {"ui": slot_doc}}]


# ------------------------------------------------------------------------------------------- checks

def check_ui_doc(doc: dict) -> list[str]:
    """`ui` slot vs frames: every referenced key exists, 9-slice insets leave a centre, every state of a 9-slice
    has the declared size, slots are 28x28, icons 12x12, fills 1 px wide."""
    errs = []
    slot_doc = doc.get("ui")
    if not isinstance(slot_doc, dict):
        return ["manifest has no `ui` slot"]
    frames = {f["key"]: f for f in doc.get("frames", [])}
    for nm, n in sorted(slot_doc.get("nine", {}).items()):
        for st, key in sorted(n["states"].items()):
            f = frames.get(key)
            if f is None:
                errs.append(f"nine {nm}.{st}: frame {key} missing")
                continue
            if (f["w"], f["h"]) != (n["w"], n["h"]):
                errs.append(f"nine {nm}.{st}: {f['w']}x{f['h']} != declared {n['w']}x{n['h']}")
            if n["l"] + n["r"] > f["w"] - (0 if n["l"] + n["r"] == 0 else 1) or n["t"] + n["b"] > f["h"] - (0 if n["t"] + n["b"] == 0 else 1):
                errs.append(f"nine {nm}.{st}: insets leave no centre")
    for st, key in sorted(slot_doc["slot"]["states"].items()):
        f = frames.get(key)
        if f is None or (f["w"], f["h"]) != (SLOT, SLOT):
            errs.append(f"slot {st}: {key} missing or not {SLOT}x{SLOT}")
    for grp in ("fills", "fills_thin"):
        for nm, key in sorted(slot_doc["bar"][grp].items()):
            f = frames.get(key)
            if f is None or f["w"] != 1:
                errs.append(f"bar {grp}.{nm}: {key} missing or not 1 px wide")
    for nm, key in sorted(slot_doc["icons"].items()):
        f = frames.get(key)
        if f is None or (f["w"], f["h"]) != (ICON, ICON):
            errs.append(f"icon {nm}: {key} missing or not {ICON}x{ICON}")
    for nm, key in sorted(list(slot_doc["cursors"].items()) + list(slot_doc["demo_icons"].items()) + [("divider", slot_doc["divider"])]):
        if key not in frames:
            errs.append(f"{nm}: {key} missing")
    return errs


# ------------------------------------------------------------------------------------------- previews

def _frame_rgba(b, key: str) -> np.ndarray:
    for f in b.manifest["frames"]:
        if f["key"] == key:
            return b.pages[f["page"]][f["y"]:f["y"] + f["h"], f["x"]:f["x"] + f["w"]]
    raise KeyError(key)


def nine_slice(src: np.ndarray, l: int, t: int, r: int, b: int, w: int, h: int) -> np.ndarray:
    """Python mirror of the runtime 9-slice: corners copied, edges and centre stretched (nearest)."""
    sh, sw = src.shape[:2]
    out = np.zeros((h, w, 4), dtype=np.uint8)
    xs = _axis(sw, l, r, w)
    ys = _axis(sh, t, b, h)
    out[:, :] = src[np.ix_(ys, xs)]
    return out


def _axis(n: int, a: int, b: int, m: int) -> np.ndarray:
    """Source index for each destination pixel along one axis."""
    idx = np.empty(m, dtype=np.int64)
    mid_src = n - a - b
    mid_dst = m - a - b
    for i in range(m):
        if i < a:
            idx[i] = i
        elif i >= m - b:
            idx[i] = n - (m - i)
        else:
            idx[i] = a + min(mid_src - 1, (i - a) * mid_src // max(1, mid_dst)) if mid_src > 0 else min(i, n - 1)
    return idx


def previews(built: list, pal: Palette, out_dir) -> None:
    b = built[0]
    doc = b.manifest["ui"]
    S = 4
    items: list[tuple[str, np.ndarray]] = []
    for nm in ("panel_stone", "panel_parchment", "panel_glass"):
        n = doc["nine"][nm]
        src = _frame_rgba(b, n["states"]["base"])
        for (w, h) in ((24, 24), (64, 40), (140, 72)):
            items.append((f"{nm} {w}x{h}", nine_slice(src, n["l"], n["t"], n["r"], n["b"], w, h)))
    for nm in ("dlg_name", "dlg_bubble", "button", "input", "tab", "focus_ring", "scroll_thumb"):
        n = doc["nine"][nm]
        for st, key in n["states"].items():
            items.append((f"{nm}.{st} 60x18", nine_slice(_frame_rgba(b, key), n["l"], n["t"], n["r"], n["b"], 60, 18)
                          if nm not in ("scroll_thumb",) else nine_slice(_frame_rgba(b, key), n["l"], n["t"], n["r"], n["b"], 6, 30)))
    for st, key in doc["slot"]["states"].items():
        items.append((f"slot.{st}", _frame_rgba(b, key)))
    bf = doc["nine"]["bar_frame"]
    frame = _frame_rgba(b, bf["states"]["base"])
    for nm, key in doc["bar"]["fills"].items():
        for pct in (0, 25, 50, 100):
            w, h = 64, 10
            img = nine_slice(frame, bf["l"], bf["t"], bf["r"], bf["b"], w, h)
            fw = (w - 4) * pct // 100
            if fw > 0:
                strip = _frame_rgba(b, key)
                fillimg = np.repeat(strip, fw, axis=1)
                a = fillimg[:, :, 3] > 0
                img[2:2 + strip.shape[0], 2:2 + fw][a] = fillimg[a]
            items.append((f"bar {nm} {pct}%", img))
    tr = doc["nine"]["scroll_track"]
    items.append(("scroll_track 6x60", nine_slice(_frame_rgba(b, tr["states"]["base"]), 0, tr["t"], 0, tr["b"], 6, 60)))
    for nm, key in doc["cursors"].items():
        items.append((f"cursor {nm}", _frame_rgba(b, key)))
    for nm, key in doc["icons"].items():
        items.append((nm, _frame_rgba(b, key)))
    for nm, key in doc["demo_icons"].items():
        items.append((f"demo {nm}", _frame_rgba(b, key)))
    items.append(("divider 60", nine_slice(_frame_rgba(b, doc["divider"]), 0, 0, 0, 0, 60, 2)))
    # layout: wrap at 1400 px
    pad, lab = 10, 14
    x = y = pad
    row_h = 0
    W = 1400
    placed = []
    for label, arr in items:
        w, h = arr.shape[1] * S, arr.shape[0] * S
        cw = max(w, len(label) * 6) + pad
        if x + cw > W:
            x = pad
            y += row_h + lab + pad
            row_h = 0
        placed.append((x, y, label, arr))
        x += cw
        row_h = max(row_h, h)
    H = y + row_h + lab + pad + 20
    sheet = Image.new("RGBA", (W, H), (40, 36, 48, 255))
    d = ImageDraw.Draw(sheet)
    for (x, y, label, arr) in placed:
        img = Image.fromarray(arr).resize((arr.shape[1] * S, arr.shape[0] * S), Image.Resampling.NEAREST)
        sheet.alpha_composite(img, (x, y + 18))
        d.text((x, y + 2), label, fill=(230, 223, 203, 255))
    out = Path(out_dir)
    out.mkdir(parents=True, exist_ok=True)
    sheet.convert("RGB").save(out / "ui_contact_4x.png")
