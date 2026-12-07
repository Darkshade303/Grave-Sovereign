"""hairgen.py - in-game (16x24) hair for the styles of appearance.json that are described by parameters:
top (flat|round|high|spiky|shaved), fringe (none|full|left|right|part), sides 0..4, back 0..4, extra
(none|topknot|twin_buns|high_tail|side_tail|twin_tails|twin_braids), texture (straight|wavy|curly|locs).

Each view is a character grid 8 wide: columns 1..6 are the head, rows 0..1 sit above it, row 2 is the crown, rows 5..6
hold the eyes. Letters: h highlight, l light, m mid, d dark; ',' the face stays free; '.' empty.
"""
from __future__ import annotations

import json
from pathlib import Path

APPEARANCE = Path(__file__).resolve().parents[3] / "datafiles" / "data" / "appearance.json"
W, H = 8, 14


def styles() -> list[dict]:
    doc = json.loads(APPEARANCE.read_text(encoding="utf-8-sig"))
    return [r for r in doc["hair_styles"] if "top" in r]


class Grid:
    def __init__(self) -> None:
        self.c = [["."] * W for _ in range(H)]

    def put(self, y: int, text: str) -> None:
        """Writes a row; '.' keeps what is there."""
        for x, ch in enumerate(text):
            if ch != "." and 0 <= y < H:
                self.c[y][x] = ch

    def col(self, x: int, y0: int, y1: int, ch: str) -> None:
        for y in range(y0, y1 + 1):
            if 0 <= y < H and 0 <= x < W:
                self.c[y][x] = ch

    def texture(self, kind: str) -> None:
        for y in range(H):
            for x in range(W):
                ch = self.c[y][x]
                if ch not in "hlm":
                    continue
                if kind == "curly" and (x + y) % 2 == 0:
                    self.c[y][x] = "h" if y < 5 else "l"
                elif kind == "curly":
                    self.c[y][x] = "d" if y >= 7 else "m"
                elif kind == "wavy" and (y + x // 2) % 3 == 0:
                    self.c[y][x] = "d" if ch == "m" else "m"
                elif kind == "locs" and x % 2 == 1 and y >= 3:
                    self.c[y][x] = "d"

    def rows(self) -> list[str]:
        return ["".join(r) for r in self.c]


# how far the hair hangs: sides / back level -> last row
DROP = {0: 4, 1: 6, 2: 8, 3: 10, 4: 12}


def _crown(g: Grid, top: str) -> None:
    if top == "shaved":
        g.put(2, "..dddd..")
        g.put(3, ".dddddd.")
        return
    g.put(2, "..mhhm..")
    g.put(3, ".mhllmm.")
    if top == "flat":
        g.put(2, "..mmmm..")
    elif top == "high":
        g.put(1, "..mhhm..")
        g.put(2, ".mhllmm.")
    elif top == "spiky":
        g.put(1, ".h.hh.h.")
        g.put(0, "...h....")


def down(s: dict) -> list[str]:
    g = Grid()
    _crown(g, s["top"])
    g.put(4, {"none": ".m,,,,m.", "full": ".mllllm.", "left": ".mlllm,.", "right": ".,mlllm.", "part": ".ml,,lm.",
              }[s["fringe"]] if s["top"] != "shaved" else ".d,,,,d.")
    for y in range(5, 9):
        g.put(y, ",,,,,,,,"[:0] + ".,,,,,,.")
    if s["sides"] >= 1:
        last = DROP[s["sides"]]
        g.col(1, 4, min(last, 5), "m")
        g.col(6, 4, min(last, 5), "d")
        if s["sides"] >= 2:
            g.col(0, 4, last, "m")
            g.col(7, 4, last, "d")
            g.col(1, 4, last, "l")
            g.col(6, 4, last, "m")
    e = s["extra"]
    if e == "topknot":
        g.put(0, "...hl...")
        g.put(1, "...mm...")
    elif e == "twin_buns":
        g.put(1, "mh....hm")
        g.put(2, "mm....md")
    elif e == "high_tail":
        g.put(0, "....mm..")
        g.put(1, ".....hm.")
        g.col(7, 3, 8, "m")
    elif e == "side_tail":
        g.col(7, 5, 11, "m")
        g.col(6, 7, 10, "l")
    elif e == "twin_tails":
        for x, ch in ((0, "m"), (7, "d")):
            g.col(x, 4, 11, ch)
        g.col(1, 6, 9, "l")
        g.col(6, 6, 9, "m")
    elif e == "twin_braids":
        for x in (1, 6):
            for y in range(6, 12):
                g.col(x, y, y, "l" if y % 2 == 0 else "d")
    if s["texture"] in ("curly", "wavy") and s["sides"] >= 3:
        for y in (6, 8):
            g.put(y, "m......m")
    g.texture(s["texture"])
    return g.rows()


def up(s: dict) -> list[str]:
    g = Grid()
    _crown(g, s["top"])
    if s["top"] == "shaved":
        g.put(4, ".dddddd.")
        g.put(5, ".dddddd.")
        g.put(6, "..dddd..")
        return g.rows()
    last = max(7, DROP[max(s["back"], min(s["sides"], 2))] + 1)
    for y in range(4, min(last, H - 1) + 1):
        wide = s["back"] >= 2 and y >= 5
        g.put(y, "mlllllmd" if wide and y < last else ".mllmmd." if y < last else "..dddd..")
    e = s["extra"]
    if e == "topknot":
        g.put(0, "...hl...")
        g.put(1, "...mm...")
    elif e == "twin_buns":
        g.put(1, "mh....hm")
        g.put(2, "mm....md")
    elif e == "high_tail":
        g.put(0, "...mm...")
        for y in range(2, 11):
            g.put(y, "...hm..." if y % 3 else "..dlld..")
    elif e == "side_tail":
        g.col(0, 5, 11, "m")
        g.col(1, 7, 10, "l")
    elif e in ("twin_tails", "twin_braids"):
        for y in range(6, 12):
            braid = e == "twin_braids" and y % 2 == 1
            g.put(y, ("dd....dd" if braid else "ml....lm"))
    g.texture(s["texture"])
    return g.rows()


def right(s: dict) -> list[str]:
    """Facing right: the back of the head is on the left."""
    g = Grid()
    _crown(g, s["top"])
    if s["top"] == "shaved":
        g.put(4, ".dd,,,,.")
        g.put(5, ".d,,,,,.")
        return g.rows()
    g.put(4, {"none": "mll,,,,.", "full": "mlllllm.", "left": "mllll,,.", "right": "mlllm,,.", "part": "mll,l,,."}[s["fringe"]])
    g.put(5, "ml,,,,,.")
    g.put(6, "md,,,,,.")
    if s["sides"] >= 2:
        for y in range(5, DROP[s["sides"]] + 1):
            g.put(y, "mld.....")
    if s["back"] >= 1:
        for y in range(6, DROP[s["back"]] + 1):
            g.put(y, "mm......" if y < DROP[s["back"]] else ".d......")
    e = s["extra"]
    if e == "topknot":
        g.put(0, "..hl....")
        g.put(1, "..mm....")
    elif e == "twin_buns":
        g.put(1, ".mh.....")
        g.put(2, ".mm.....")
    elif e == "high_tail":
        g.put(0, ".mm.....")
        g.col(0, 1, 10, "m")
        g.col(1, 2, 8, "l")
    elif e in ("side_tail", "twin_tails"):
        g.col(0, 5, 11, "m")
        g.col(1, 6, 10, "l")
    elif e == "twin_braids":
        for y in range(6, 12):
            g.col(2, y, y, "l" if y % 2 == 0 else "d")
    g.texture(s["texture"])
    return g.rows()
