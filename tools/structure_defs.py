"""structure_defs.py — structure definition model (Step 09), shared by the art build (roof composition, assembled
previews) and validate_data.py. Standard library only (+ core_ref for the stateless hash).

GML mirror: scr_bld (bld__compile, bld__wall_piece, bld__plan). The rules below are the contract; change
both sides together (docs/systems/structures.md "Stamp rules").

Definition rows live in datafiles/data/structures.json (schema docs/schemas/structures.md). A footprint is a list of
equal-length strings; every non-space character must be in the row's `legend`:
    {"wall": "wall" | "window" | "<culture>:wall" ...}   wall layer (auto-connected, see resolve_piece)
    {"door": "door"}                                     door cell (needs an entry in `doors`)
    {"floor": "floor_a" | "<culture>:floor_b"}           floor terrain under the cell
    {"furniture": "<prop>"}                              prop anchored here (bottom-left of its footprint)
    {"interior": true}                                   cell belongs to the interior mask (roof fade, Step 12)
    {}                                                   occupied, nothing written (outdoor props)
A space ' ' is outside the footprint (irregular shapes).
"""
from __future__ import annotations

import json
from dataclasses import dataclass, field
from pathlib import Path

import core_ref

ROOT = Path(__file__).resolve().parent.parent
STRUCTURES_JSON = ROOT / "datafiles" / "data" / "structures.json"

CULTURES = ("imperial", "peasant", "frontier", "bandit", "crypt", "cathedral")
MATERIALS = ("wood", "stone", "timber_stone", "canvas", "thatch")
LIGHT_TYPES = ("window", "lamp", "torch", "hearth")
ANCHOR_TYPES = ("bed", "seat", "work", "counter", "storage", "altar", "door_in", "door_out")
FACINGS = ("down", "up", "left", "right")
DIRS = {"up": (0, -1), "down": (0, 1), "left": (-1, 0), "right": (1, 0)}
MIRROR_FACING = {"left": "right", "right": "left", "up": "up", "down": "down"}
WALL_KINDS = ("wall", "window", "door")
LEGEND_KEYS = ("wall", "door", "floor", "furniture", "interior")
STATE_OPS = ("ruin", "burnt")

# roof sprite geometry (px): the roof covers the footprint cells shifted up by RISE (3/4 view: the south wall row
# stays visible as the facade), widened by EAVE_X left/right and lowered by EAVE_Y over the facade cap.
ROOF_RISE = 16
ROOF_EAVE_X = 2
ROOF_EAVE_Y = 3

# hash salts for the ruin/burnt plan (stateless rng_hash; GML scr_bld uses the same numbers)
SALT_PICK = 0x5BD1E995
SALT_FURN = 0x27D4EB2F


@dataclass
class Cell:
    char: str
    kind: str | None = None            # wall | window | door | None
    wall_key: str = ""                 # legend value of the wall layer ("wall", "imperial:wall", "window" ...)
    floor: str = ""                    # legend floor key ("" = keep the terrain)
    furniture: str = ""                # legend furniture key at this anchor
    interior: bool = False


@dataclass
class Grid:
    w: int
    h: int
    cells: list[list[Cell | None]] = field(default_factory=list)

    def at(self, x: int, y: int) -> Cell | None:
        if 0 <= x < self.w and 0 <= y < self.h:
            return self.cells[y][x]
        return None


def load(path: Path = STRUCTURES_JSON) -> dict:
    return json.loads(Path(path).read_text(encoding="utf-8-sig"))


def rows_by_id(doc: dict) -> dict[str, dict]:
    return {r["id"]: r for r in doc.get("rows", []) if isinstance(r, dict) and isinstance(r.get("id"), str)}


def styles_by_id(doc: dict) -> dict[str, dict]:
    return {s["id"]: s for s in doc.get("ruin_styles", []) if isinstance(s, dict) and isinstance(s.get("id"), str)}


def footprint_rows(row: dict, mirror: bool = False) -> list[str]:
    rows = [str(r) for r in row.get("footprint", [])]
    return [r[::-1] for r in rows] if mirror else rows


def grid_of(row: dict, mirror: bool = False) -> Grid:
    rows = footprint_rows(row, mirror)
    h = len(rows)
    w = max((len(r) for r in rows), default=0)
    legend = row.get("legend") or {}
    g = Grid(w, h, [[None] * w for _ in range(h)])
    for y, r in enumerate(rows):
        for x, ch in enumerate(r):
            if ch == " ":
                continue
            e = legend.get(ch)
            c = Cell(ch)
            if isinstance(e, dict):
                if "wall" in e:
                    c.kind = "window" if str(e["wall"]).split(":")[-1] == "window" else "wall"
                    c.wall_key = str(e["wall"])
                if "door" in e:
                    c.kind = "door"
                    c.wall_key = "door"
                c.floor = str(e.get("floor", ""))
                c.furniture = str(e.get("furniture", ""))
                c.interior = e.get("interior", False) is True
            g.cells[y][x] = c
    return g


def wall_like(g: Grid, x: int, y: int) -> bool:
    c = g.at(x, y)
    return c is not None and c.kind in WALL_KINDS


def exposed(g: Grid, x: int, y: int) -> bool:
    """The wall's south side is visible (3/4 view: draw the facade) when the cell below is not wall-like: outside
    the footprint, an open footprint cell, or interior (a north wall shows its inner face once the roof fades)."""
    c = g.at(x, y + 1)
    return c is None or c.kind not in WALL_KINDS


def split_key(key: str, culture: str) -> tuple[str, str]:
    """'imperial:wall' -> ('imperial', 'wall'); 'wall' -> (culture, 'wall')."""
    if ":" in key:
        a, b = key.split(":", 1)
        return a, b
    return culture, key


def resolve_wall(g: Grid, x: int, y: int, culture: str) -> str:
    """Prop name of a wall/window cell (base state).
    wall:   exposed -> <c>_face_m<N1|E2|W4>, else <c>_wall_m<N1|E2|S4|W8>   (bits = wall-like neighbours)
    window: exposed -> <c>_win_face, wall-like N or S -> <c>_win_v, else <c>_win_h"""
    c = g.at(x, y)
    cul, name = split_key(c.wall_key, culture)
    n, e, s, w = wall_like(g, x, y - 1), wall_like(g, x + 1, y), wall_like(g, x, y + 1), wall_like(g, x - 1, y)
    if c.kind == "window":
        if exposed(g, x, y):
            return f"{cul}_win_face"
        return f"{cul}_win_v" if (n or s) else f"{cul}_win_h"
    if exposed(g, x, y):
        return f"{cul}_face_m{(1 if n else 0) | (2 if e else 0) | (4 if w else 0)}"
    return f"{cul}_wall_m{(1 if n else 0) | (2 if e else 0) | (4 if s else 0) | (8 if w else 0)}"


def door_style(g: Grid, x: int, y: int) -> str:
    """Same geometry rule as windows: exposed -> 'face' (facade door), wall-like N or S -> 'v' (top-view door in a
    north-south wall), else 'h'."""
    if exposed(g, x, y):
        return "face"
    return "v" if (wall_like(g, x, y - 1) or wall_like(g, x, y + 1)) else "h"


def floor_name(key: str, culture: str) -> str:
    cul, name = split_key(key, culture)
    return f"{cul}_{name}"


def furniture_names(key: str, culture: str) -> list[str]:
    """Candidates in lookup order: the culture's own kit piece, then the shared furniture/outdoor prop."""
    if ":" in key:
        cul, name = key.split(":", 1)
        return [f"{cul}_{name}"]
    return [f"{culture}_{key}", key]


def door_at(row: dict, x: int, y: int, mirror: bool, w: int) -> dict | None:
    for d in row.get("doors") or []:
        at = d.get("at") or [None, None]
        dx = (w - 1 - at[0]) if mirror and isinstance(at[0], int) else at[0]
        if dx == x and at[1] == y:
            return d
    return None


def facing_of(f: str, mirror: bool) -> str:
    return MIRROR_FACING.get(f, f) if mirror else f


def pick_prop(names: list[str], props: dict) -> str | None:
    for n in names:
        if n in props:
            return n
    return None


def stamp_plan(row: dict, x0: int, y0: int, mirror: bool, props: dict, style: dict | None = None
               ) -> dict[tuple[int, int], dict]:
    """What a placement writes, per footprint cell (x, y) of the (mirrored) grid, world tile = (x0 + x, y0 + y).
    props = prop metadata by name (manifest tiles.props of the structure sets). Entry:
        wall      prop name of the wall layer ("" none)          door   door style face|h|v ("" none)
        floor     floor terrain name ("" = keep the terrain)     interior  bool
        furniture prop anchored at this cell ("" none); mirrored placements move the anchor so the piece keeps
                  covering the same mirrored cells (anchor = bottom-left = the char cell - (fw - 1) when mirrored)
    style = a ruin_styles row -> the ruin / burnt plan (deterministic, salt = string_hash(style id)):
        wall-like cell: u = rng_hash(wx, wy, salt) / 2^32; not a door and u < keep -> <piece>_<op>;
                        else u < keep + rubble -> rubble_props[rng_hash(wx, wy, salt ^ SALT_PICK) % n]; else nothing.
                        Doors are gone.
        floor -> <floor>_<op>;  furniture: rng_hash(wx, wy, salt ^ SALT_FURN) / 2^32 < furniture_keep -> <prop>_<op>
        (hash at the legend char cell). Unknown names stay as they are (the runtime shows the magenta placeholder).
    GML mirror: scr_bld bld__plan."""
    cul = row.get("culture", "peasant")
    g = grid_of(row, mirror)
    out: dict[tuple[int, int], dict] = {}
    for y in range(g.h):
        for x in range(g.w):
            c = g.at(x, y)
            if c is not None:
                out[(x, y)] = {"wall": "", "door": "", "floor": "", "furniture": "", "interior": c.interior}
    op = style.get("op", "ruin") if style else ""
    salt = core_ref.string_hash(style.get("id", "")) if style else 0
    keep = float(style.get("keep", 0.5)) if style else 1.0
    rub = float(style.get("rubble", 0.3)) if style else 0.0
    rprops = list(style.get("rubble_props") or []) if style else []
    fkeep = float(style.get("furniture_keep", 0.5)) if style else 1.0
    for y in range(g.h):
        for x in range(g.w):
            c = g.at(x, y)
            if c is None:
                continue
            e = out[(x, y)]
            wx, wy = x0 + x, y0 + y
            if c.kind in ("wall", "window"):
                e["wall"] = resolve_wall(g, x, y, cul)
            elif c.kind == "door":
                e["door"] = door_style(g, x, y)
            if c.floor:
                e["floor"] = floor_name(c.floor, cul)
            if style:
                if c.kind in WALL_KINDS:
                    u = core_ref.rng_hash(wx, wy, salt) / 4294967296.0
                    if c.kind != "door" and u < keep:
                        e["wall"] = e["wall"] + "_" + op
                    elif u < keep + rub and rprops:
                        e["wall"] = rprops[core_ref.rng_hash(wx, wy, salt ^ SALT_PICK) % len(rprops)]
                    else:
                        e["wall"] = ""
                    e["door"] = ""
                if e["floor"]:
                    e["floor"] += "_" + op
            if c.furniture:
                name = pick_prop(furniture_names(c.furniture, cul), props) or furniture_names(c.furniture, cul)[-1]
                if style:
                    u2 = core_ref.rng_hash(wx, wy, salt ^ SALT_FURN) / 4294967296.0
                    name = name + "_" + op if u2 < fkeep else ""
                if name:
                    fw = int((props.get(name) or {}).get("footprint", [1, 1])[0])
                    ax = x - (fw - 1) if mirror else x
                    if (ax, y) in out:
                        out[(ax, y)]["furniture"] = name
    return out


# ------------------------------------------------------------------------------------------- validation

def _is_int(v) -> bool:
    return isinstance(v, int) and not isinstance(v, bool)


def _is_num(v) -> bool:
    return isinstance(v, (int, float)) and not isinstance(v, bool)


def _furniture_footprint(name_candidates: list[str], art: dict | None) -> tuple[str | None, tuple[int, int]]:
    if art is None:
        return name_candidates[-1], (1, 1)
    for n in name_candidates:
        if n in art["props"]:
            return n, tuple(art["props"][n].get("footprint", [1, 1]))
    return None, (1, 1)


def validate_row(row: dict, styles: dict[str, dict], art: dict | None) -> list[tuple[str, str]]:
    """Problems of one definition row as (field, message). art = art_index() or None (skips art cross-references)."""
    errs: list[tuple[str, str]] = []

    def E(f, m):
        errs.append((f, m))

    cul = row.get("culture")
    if cul not in CULTURES:
        E("culture", f"must be one of {', '.join(CULTURES)}")
        cul = "peasant"
    tier = row.get("tier")
    if not _is_int(tier) or not 1 <= tier <= 5:
        E("tier", "must be an integer 1..5")
    if row.get("material") not in MATERIALS:
        E("material", f"must be one of {', '.join(MATERIALS)}")
    fl = row.get("flammability")
    if not _is_num(fl) or not 0 <= fl <= 1:
        E("flammability", "must be a number 0..1")
    hp = row.get("hp")
    if not _is_num(hp) or hp <= 0:
        E("hp", "must be a number > 0")
    if "mirror" in row and not isinstance(row["mirror"], bool):
        E("mirror", "must be true or false")
    for f in ("ruin_id", "burnt_id"):
        sid = row.get(f)
        want = "ruin" if f == "ruin_id" else "burnt"
        if not isinstance(sid, str) or sid not in styles:
            E(f, f"'{sid}' is not a ruin_styles id")
        elif styles[sid].get("op") != want:
            E(f, f"style '{sid}' has op '{styles[sid].get('op')}', expected '{want}'")
    # footprint (geometry checks below need a sound footprint + legend: stop on their errors only)
    n_before = len(errs)
    fp = row.get("footprint")
    if not isinstance(fp, list) or not fp or not all(isinstance(r, str) for r in fp):
        E("footprint", "must be a non-empty array of strings")
        return errs
    w = len(fp[0])
    if w == 0 or any(len(r) != w for r in fp):
        E("footprint", f"rows must be rectangular (row lengths {[len(r) for r in fp]})")
        return errs
    if w > 16 or len(fp) > 16:
        E("footprint", "at most 16x16 cells")
    legend = row.get("legend")
    if not isinstance(legend, dict):
        E("legend", "must be an object (char -> layers)")
        return errs
    for ch, ent in legend.items():
        if len(ch) != 1 or ch == " ":
            E("legend", f"key '{ch}' must be one character other than space")
        if not isinstance(ent, dict):
            E(f"legend.{ch}", "must be an object")
            continue
        for k in ent:
            if k not in LEGEND_KEYS:
                E(f"legend.{ch}.{k}", f"unknown layer (known: {', '.join(LEGEND_KEYS)})")
        if "wall" in ent and "door" in ent:
            E(f"legend.{ch}", "a cell is either wall or door")
        if ("wall" in ent or "door" in ent) and ent.get("interior"):
            E(f"legend.{ch}", "wall and door cells cannot be interior")
        if "furniture" in ent and ("wall" in ent or "door" in ent):
            E(f"legend.{ch}", "furniture cannot share a cell with a wall or door")
        if "floor" in ent and not ent.get("interior"):
            E(f"legend.{ch}.floor", "floors only on interior cells (the interior flag comes from the floor terrain)")
    used = {ch for r in fp for ch in r if ch != " "}
    for ch in sorted(used):
        if ch not in legend:
            E("footprint", f"character '{ch}' is not in the legend")
    if len(errs) > n_before:
        return errs
    g = grid_of(row)
    # signs (Step 56 follow-up): hung on an exposed south wall cell, a ui/sign/<kind> frame
    for i, sg in enumerate(row.get("signs") or []):
        at = sg.get("at") if isinstance(sg, dict) else None
        if not (isinstance(at, list) and len(at) == 2 and all(_is_int(v) for v in at)):
            E(f"signs[{i}].at", "must be [x, y] integers")
            continue
        c = g.at(at[0], at[1])
        if c is None or c.kind not in WALL_KINDS or not exposed(g, at[0], at[1]):
            E(f"signs[{i}].at", f"({at[0]},{at[1]}) is not an exposed (south) wall cell")
        fr = sg.get("frame")
        if not (isinstance(fr, str) and fr.startswith("ui/sign/")):
            E(f"signs[{i}].frame", "must be a ui/sign/<kind> frame key (art set guild)")
    # doors: on the perimeter, facing out, one entry per door cell
    door_cells = {(x, y) for y in range(g.h) for x in range(g.w) if g.at(x, y) and g.at(x, y).kind == "door"}
    listed = set()
    for i, d in enumerate(row.get("doors") or []):
        f = f"doors[{i}]"
        at = d.get("at") if isinstance(d, dict) else None
        if not (isinstance(at, list) and len(at) == 2 and all(_is_int(v) for v in at)):
            E(f"{f}.at", "must be [x, y] integers")
            continue
        x, y = at
        if (x, y) not in door_cells:
            E(f"{f}.at", f"({x},{y}) is not a door cell of the footprint")
            continue
        listed.add((x, y))
        fac = d.get("facing")
        if fac not in FACINGS:
            E(f"{f}.facing", f"must be one of {', '.join(FACINGS)}")
            continue
        dx, dy = DIRS[fac]
        out = g.at(x + dx, y + dy)
        if out is not None and (out.interior or out.kind in WALL_KINDS):
            E(f"{f}.facing", f"door at ({x},{y}) faces '{fac}' but that side is not outside the building")
        on_edge = any(g.at(x + ax, y + ay) is None or not (g.at(x + ax, y + ay).interior or g.at(x + ax, y + ay).kind in WALL_KINDS)
                      for ax, ay in DIRS.values())
        if not on_edge:
            E(f"{f}.at", f"door at ({x},{y}) is not on the wall perimeter (it must border the outside)")
        if fac == "down" and not exposed(g, x, y):
            E(f"{f}.facing", "a door facing down must sit in an exposed (south) wall")
        if not isinstance(d.get("locked", False), bool):
            E(f"{f}.locked", "must be true or false")
        if d.get("locked") and not (isinstance(d.get("key_id"), str) and d.get("key_id")):
            E(f"{f}.key_id", "a locked door needs a key_id")
        if "target_map" in d and not isinstance(d["target_map"], str):
            E(f"{f}.target_map", "must be a string")
    for (x, y) in sorted(door_cells - listed):
        E("doors", f"door cell ({x},{y}) has no entry in doors")
    # anchors inside the interior (door_out outside it)
    for i, a in enumerate(row.get("anchors") or []):
        f = f"anchors[{i}]"
        if not isinstance(a, dict) or a.get("type") not in ANCHOR_TYPES:
            E(f"{f}.type", f"must be one of {', '.join(ANCHOR_TYPES)}")
            continue
        at = a.get("at")
        if not (isinstance(at, list) and len(at) == 2 and all(_is_int(v) for v in at)):
            E(f"{f}.at", "must be [x, y] integers (tile offset from the footprint's top-left)")
            continue
        c = g.at(*at)
        if a["type"] == "door_out":
            if c is not None and c.interior:
                E(f"{f}.at", "door_out must lie outside the interior mask")
        elif c is None or not c.interior:
            E(f"{f}.at", f"({at[0]},{at[1]}) is outside the interior mask")
        if a.get("facing", "down") not in FACINGS:
            E(f"{f}.facing", f"must be one of {', '.join(FACINGS)}")
        if "job" in a and not isinstance(a["job"], str):
            E(f"{f}.job", "must be a string")
    for i, L in enumerate(row.get("lights") or []):
        f = f"lights[{i}]"
        if not isinstance(L, dict) or L.get("type") not in LIGHT_TYPES:
            E(f"{f}.type", f"must be one of {', '.join(LIGHT_TYPES)}")
            continue
        at = L.get("at")
        if not (isinstance(at, list) and len(at) == 2 and all(_is_num(v) for v in at)
                and -1 <= at[0] <= g.w + 1 and -1 <= at[1] <= g.h + 1):
            E(f"{f}.at", "must be [x, y] tiles within the footprint (+1 margin)")
        if not _is_num(L.get("radius")) or L["radius"] <= 0:
            E(f"{f}.radius", "must be a number > 0 (px)")
        col = L.get("colour")
        if not (isinstance(col, str) and len(col) == 7 and col.startswith("#")):
            E(f"{f}.colour", "must be '#rrggbb'")
        fk = L.get("flicker", 0)
        if not _is_num(fk) or not 0 <= fk <= 1:
            E(f"{f}.flicker", "must be 0..1")
    ch = row.get("chimney")
    if ch is not None and not (isinstance(ch, list) and len(ch) == 2 and all(_is_int(v) for v in ch) and g.at(*ch) is not None):
        E("chimney", "must be [x, y] of a footprint cell")
    # furniture footprints inside the building, not on walls, not overlapping
    taken: dict[tuple[int, int], str] = {}
    for y in range(g.h):
        for x in range(g.w):
            c = g.at(x, y)
            if c is None or not c.furniture:
                continue
            name, (fw, fh) = _furniture_footprint(furniture_names(c.furniture, cul), art)
            if name is None:
                E(f"legend.{c.char}.furniture", f"unknown piece '{c.furniture}' (not in the structure/furniture/outdoor art manifests)")
                continue
            for yy in range(y - fh + 1, y + 1):
                for xx in range(x, x + fw):
                    cc = g.at(xx, yy)
                    if cc is None or cc.kind in WALL_KINDS:
                        E(f"legend.{c.char}.furniture", f"'{name}' ({fw}x{fh}) anchored at ({x},{y}) leaves the footprint or covers a wall")
                    elif (xx, yy) in taken:
                        E(f"legend.{c.char}.furniture", f"'{name}' overlaps '{taken[(xx, yy)]}' at ({xx},{yy})")
                    else:
                        taken[(xx, yy)] = name
    # art cross-references
    rid = row.get("roof_id")
    if not isinstance(rid, str):
        E("roof_id", "must be a string ('none' for no roof)")
    elif art is not None:
        if rid != "none" and rid not in art["roofs"]:
            E("roof_id", f"'{rid}' is not a roof style in the structure art manifests")
        for sfx in ("", "_m") if row.get("mirror") else ("",):
            if rid != "none" and f"structure/{row.get('id')}/roof{sfx}" not in art["frames"]:
                E("roof_id", f"roof sprite structure/{row.get('id')}/roof{sfx} is missing "
                             "(rebuild: python tools/art/build.py --set structures)")
    if art is not None:
        for y in range(g.h):
            for x in range(g.w):
                c = g.at(x, y)
                if c is None:
                    continue
                if c.kind in ("wall", "window"):
                    p = resolve_wall(g, x, y, cul)
                    if p not in art["props"]:
                        E(f"legend.{c.char}.wall", f"piece '{p}' (from '{c.wall_key}') is not in the art manifests")
                if c.kind == "door":
                    d = door_at(row, x, y, False, g.w)
                    if d is not None:
                        dc, _ = split_key(str(d.get("style", "door")), cul)
                        key = f"structure/{dc}_door/{door_style(g, x, y)}_0"
                        if key not in art["frames"]:
                            E(f"legend.{c.char}.door", f"door frames {key} missing in the art manifests")
                if c.floor:
                    fn = floor_name(c.floor, cul)
                    if fn not in art["floors"]:
                        E(f"legend.{c.char}.floor", f"floor '{fn}' is not in the art manifests")
    return errs


def prop_families(art_dir: Path | None = None) -> set[str]:
    """Every prop `family` in every art manifest (nature + structures): the names `clear_families` may use."""
    art_dir = art_dir or (ROOT / "datafiles" / "art")
    out: set[str] = set()
    for m in sorted(art_dir.glob("*_manifest.json")):
        try:
            doc = json.loads(m.read_text(encoding="utf-8-sig"))
        except (OSError, ValueError):
            continue
        for v in ((doc.get("tiles") or {}).get("props") or {}).values():
            if isinstance(v, dict) and isinstance(v.get("family"), str):
                out.add(v["family"])
    return out


def prop_names(art_dir: Path | None = None) -> set[str]:
    """Every prop name in every art manifest (what `clear_props` may list)."""
    art_dir = art_dir or (ROOT / "datafiles" / "art")
    out: set[str] = set()
    for m in sorted(art_dir.glob("*_manifest.json")):
        try:
            doc = json.loads(m.read_text(encoding="utf-8-sig"))
        except (OSError, ValueError):
            continue
        out.update(((doc.get("tiles") or {}).get("props") or {}).keys())
    return out


def art_index(art_dir: Path | None = None) -> dict:
    """Props, floors, roofs and frame keys of every structure-kind manifest (+ nature props for furniture lookups)."""
    art_dir = art_dir or (ROOT / "datafiles" / "art")
    out = {"props": {}, "floors": {}, "roofs": {}, "frames": set(), "sets": []}
    for m in sorted(art_dir.glob("*_manifest.json")):
        try:
            doc = json.loads(m.read_text(encoding="utf-8-sig"))
        except (OSError, ValueError):
            continue
        t = doc.get("tiles") or {}
        if t.get("kind") != "structures":
            continue
        out["sets"].append(doc.get("set"))
        out["props"].update(t.get("props") or {})
        out["floors"].update(t.get("floors") or {})
        out["roofs"].update(t.get("roofs") or {})
        out["frames"].update(f["key"] for f in doc.get("frames") or [])
    return out


# ------------------------------------------------------------------------------------------- GML parity

# Cases of the GML selftest bld.plan_parity (scr_bld_selftests): (id, x0, y0, mirror, state) on a grass_lush map.
PARITY_CASES = [
    ("imperial_house", 3, 4, False, "intact"),
    ("peasant_house", 20, 6, True, "intact"),
    ("barn", 4, 30, False, "ruin"),
    ("chapel", 30, 30, False, "burnt"),
    ("bandit_hut", 44, 8, True, "ruin"),
]


def plan_signature(row: dict, x0: int, y0: int, mirror: bool, props: dict, style: dict | None = None) -> str:
    """The text the GML test builds from the stamped map: per footprint cell in row-major order
    'x,y:<object>|<floor>;' where object = furniture, else wall, else 'doorway_closed' for an intact door, else ''."""
    plan = stamp_plan(row, x0, y0, mirror, props, style)
    parts = []
    for (x, y) in sorted(plan, key=lambda k: (k[1], k[0])):
        e = plan[(x, y)]
        obj = e["furniture"] or e["wall"] or ("doorway_closed" if e["door"] else "")
        parts.append(f"{x},{y}:{obj}|{e['floor']};")
    return "".join(parts)


def parity_table() -> list[tuple[str, int, int, bool, str, int]]:
    doc = load()
    rows, styles, props = rows_by_id(doc), styles_by_id(doc), art_index()["props"]
    out = []
    for sid, x0, y0, mir, state in PARITY_CASES:
        row = rows[sid]
        style = None if state == "intact" else styles[row["ruin_id" if state == "ruin" else "burnt_id"]]
        out.append((sid, x0, y0, mir, state, core_ref.string_hash(plan_signature(row, x0, y0, mir, props, style))))
    return out


if __name__ == "__main__":
    # python tools/structure_defs.py  -> the expected hashes of selftest bld.plan_parity (paste into scr_bld_selftests)
    for sid, x0, y0, mir, state, h in parity_table():
        print(f'        ["{sid}", {x0}, {y0}, {str(mir).lower()}, "{state}", {h}],')
