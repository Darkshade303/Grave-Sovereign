"""overrides.py — apply design/world_overrides.json last (Step 10 Part B). Schema: docs/schemas/world_blueprint.md.

Every error names the file, the override index and the field; the build exits 1. After applying, generate.py re-runs
the counts, start-area and connectivity checks on the final world.
"""
from __future__ import annotations

from common import ROOT, WorldGenError, read_json

FILE = "world_overrides.json"


def _err(i: int, field: str, msg: str) -> WorldGenError:
    return WorldGenError(f"{FILE} :: overrides[{i}] :: {field} :: {msg}")


def _xy(i: int, field: str, v, S: int) -> tuple[int, int]:
    if (not isinstance(v, list) or len(v) != 2 or not all(isinstance(c, int) and not isinstance(c, bool) for c in v)
            or not (0 <= v[0] < S and 0 <= v[1] < S)):
        raise _err(i, field, f"must be [x, y] integers inside the map 0..{S - 1} (got {v!r})")
    return v[0], v[1]


def _rect(i: int, v, S: int) -> tuple[int, int, int, int]:
    if (not isinstance(v, list) or len(v) != 4 or not all(isinstance(c, int) and not isinstance(c, bool) for c in v)
            or v[2] <= 0 or v[3] <= 0 or v[0] < 0 or v[1] < 0 or v[0] + v[2] > S or v[1] + v[3] > S):
        raise _err(i, "rect", f"must be [x, y, w, h] inside the map (got {v!r})")
    return v[0], v[1], v[2], v[3]


def _structure_ids() -> set[str]:
    p = ROOT / "datafiles" / "data" / "structures.json"
    if not p.exists():
        return set()
    return {r.get("id") for r in read_json(p).get("rows", []) if isinstance(r, dict)}


def _find_poi(W, pid: str):
    for lst in (W.pois, W.shrines):
        for j, p in enumerate(lst):
            if p.get("id") == pid:
                return lst, j
    return None, -1


def apply(W, doc: dict) -> list[str]:
    S = W.size
    out: list[str] = []
    entries = doc.get("overrides", [])
    sids = None
    for i, o in enumerate(entries):
        if not isinstance(o, dict):
            raise _err(i, "-", "must be an object")
        if "terrain" in o:
            name = o["terrain"]
            if not isinstance(name, str) or name not in W.T.index:
                raise _err(i, "terrain", f"unknown terrain id '{name}' (known: {', '.join(W.T.names)})")
            t = W.T.index[name]
            if "rect" in o:
                x, y, w, h = _rect(i, o["rect"], S)
                if o.get("outline", False):
                    W.terrain[y, x:x + w] = t
                    W.terrain[y + h - 1, x:x + w] = t
                    W.terrain[y:y + h, x] = t
                    W.terrain[y:y + h, x + w - 1] = t
                    W.object[y, x:x + w] = 0
                    W.object[y + h - 1, x:x + w] = 0
                    W.object[y:y + h, x] = 0
                    W.object[y:y + h, x + w - 1] = 0
                    out.append(f"[{i}] rect outline {o['rect']} -> {name} ({2 * (w + h) - 4} tiles)")
                else:
                    W.terrain[y:y + h, x:x + w] = t
                    W.object[y:y + h, x:x + w] = 0
                    out.append(f"[{i}] rect {o['rect']} -> {name} ({w * h} tiles)")
            elif "tiles" in o:
                tl = o["tiles"]
                if not isinstance(tl, list) or not tl:
                    raise _err(i, "tiles", "must be a non-empty list of [x, y]")
                for j, v in enumerate(tl):
                    x, y = _xy(i, f"tiles[{j}]", v, S)
                    W.terrain[y, x] = t
                    W.object[y, x] = 0
                out.append(f"[{i}] {len(tl)} tiles -> {name}")
            else:
                raise _err(i, "rect/tiles", "a terrain override needs 'rect' or 'tiles'")
        elif "object" in o:
            x, y = _xy(i, "at", o.get("at"), S)
            name = o["object"]
            if name == "none":
                W.object[y, x] = 0
            elif name not in W.props:
                raise _err(i, "object", f"unknown prop id '{name}' (nature manifest tiles.props)")
            else:
                W.object[y, x] = W.props[name]
            out.append(f"[{i}] object {name} at ({x}, {y})")
        elif "structure" in o:
            if sids is None:
                sids = _structure_ids()
            sid = o["structure"]
            if sid not in sids:
                raise _err(i, "structure", f"unknown structure id '{sid}' (datafiles/data/structures.json)")
            x, y = _xy(i, "at", o.get("at"), S)
            # Step 11: baked into the bin like settlement buildings (the runtime registers it as an instance)
            try:
                W.baker.bake(sid, x, y, bool(o.get("mirror", False)), str(o.get("source", f"override {i}")))
            except WorldGenError as ex:
                raise _err(i, "at", str(ex)) from ex
            out.append(f"[{i}] structure {sid} at ({x}, {y})")
        elif "region" in o:
            rid = o["region"]
            if rid not in W.region_index:
                raise _err(i, "region", f"unknown region id '{rid}'")
            x, y, w, h = _rect(i, o.get("rect"), S)
            W.region[y:y + h, x:x + w] = W.region_index[rid]
            out.append(f"[{i}] region {rid} over {o['rect']}")
        elif "poi" in o:
            lst, j = _find_poi(W, o["poi"])
            if lst is None:
                raise _err(i, "poi", f"unknown POI/shrine id '{o['poi']}'")
            x, y = _xy(i, "move_to", o.get("move_to"), S)
            lst[j]["x"], lst[j]["y"] = x, y
            lst[j]["region"] = W.regions[int(W.region[y, x]) - 1]["id"]
            out.append(f"[{i}] moved {o['poi']} to ({x}, {y})")
        elif "poi_add" in o:
            p = o["poi_add"]
            if not isinstance(p, dict) or not isinstance(p.get("id"), str) or not isinstance(p.get("kind"), str):
                raise _err(i, "poi_add", "needs {id, kind, at}")
            if _find_poi(W, p["id"])[0] is not None:
                raise _err(i, "poi_add.id", f"id '{p['id']}' already exists")
            x, y = _xy(i, "poi_add.at", p.get("at"), S)
            rec = {"id": p["id"], "kind": p["kind"], "subkind": str(p.get("subkind", "")), "x": x, "y": y,
                   "region": W.regions[int(W.region[y, x]) - 1]["id"], "isolated": bool(p.get("isolated", False)),
                   "level": int(p.get("level", W.regions[int(W.region[y, x]) - 1]["levels"][0]))}
            (W.shrines if p["kind"] == "shrine" else W.pois).append(rec)
            out.append(f"[{i}] added {p['kind']} {p['id']} at ({x}, {y})")
        elif "structures_remove" in o:
            # Step 41: drop the generated buildings of one source (a hand-built village replaces them). Their tiles
            # must be repainted by a terrain override, which also clears the pieces.
            src = o["structures_remove"]
            keep = [r for r in W.structures if r.get("source") != src]
            if len(keep) == len(W.structures):
                raise _err(i, "structures_remove", f"no structure has the source '{src}'")
            out.append(f"[{i}] removed {len(W.structures) - len(keep)} structures of '{src}'")
            W.structures[:] = keep
        elif "poi_remove" in o:
            lst, j = _find_poi(W, o["poi_remove"])
            if lst is None:
                raise _err(i, "poi_remove", f"unknown POI/shrine id '{o['poi_remove']}'")
            if lst[j].get("start"):
                raise _err(i, "poi_remove", f"'{o['poi_remove']}' is a start-area POI and cannot be removed")
            del lst[j]
            out.append(f"[{i}] removed {o['poi_remove']}")
        else:
            raise _err(i, "-", "unknown override kind (terrain+rect/tiles, object, structure, region, poi, "
                                "poi_add, poi_remove, structures_remove)")
    return out
