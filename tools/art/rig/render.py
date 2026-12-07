"""render.py — layer definitions -> per-frame Canvas for every clip x direction x frame (Step 14).

Layer file (defs/<name>_layers.json, schema art_layer_defs): {rig, set_prefix, group, preload, layers [...]}
Layer: id, slot, sub (order inside the slot), tint (skin|hair|dye_a|dye_b|dye_c|none), clips ("*" | [..] | {"except":
[..]}), outline (true), clip_to (layer id: drawn only inside that layer's interior, no outline), hides [slots],
native_left (false), parts [...].
Part: name, shape (ellipse|capsule|poly|rect|line|template), ramp (palette ramp; tint layers use the grey ramp),
shade (pillow|cyl|vcyl|flat), tone (d|m|l|h|o for flat/detail), z (number or {dir: n}), dirs [..], when / unless
(pose flags), max_span (a line is drawn only while its ends are at most this far apart), edge (shadow contour on the earlier parts it overlaps), detail (drawn after shading, clipped to the
layer, no outline), by_dir {dir: {field overrides}}.
Geometry (joint-local, rotated by the joint's world angle): ellipse {joint, c, r}; rect {joint, xy, wh};
capsule {a, b, r | [ra, rb]}; poly {pts}; line {a, b}; template {joint, rows, at [ax, ay], off [dx, dy], rotate}.
Points are [joint, dx, dy] (rotated with the joint) or [joint, dx, dy, "world"] (not rotated: a fishing line hangs
straight down from the rod tip).
"""
from __future__ import annotations

from dataclasses import dataclass, field
from pathlib import Path

import numpy as np

from rig import raster as R
from canvas import Canvas
from palette import Palette
from rig.model import DEFS_DIR, Clip, Pose, Rig, RigError, load_json, solve, swap_lr

TINT_SLOTS = ("skin", "hair", "dye_a", "dye_b", "dye_c")
TINT_RAMP = [1, 2, 3, 4]               # tint-grey indices: dark, mid, light, highlight; 0 = outline
SHAPES = ("ellipse", "capsule", "poly", "rect", "line", "template")


@dataclass
class Layer:
    id: str
    slot: str
    sub: int
    tint: str
    clips: list[str]
    outline: bool
    clip_to: str | None
    hides: list[str]
    native_left: bool
    parts: list[dict]
    doc: dict = field(default_factory=dict)

    @property
    def is_tint(self) -> bool:
        return self.tint != "none"


@dataclass
class LayerSet:
    rig: str
    set_prefix: str
    group: str
    preload: bool
    version: int
    layers: list[Layer]

    def by_id(self) -> dict[str, Layer]:
        return {l.id: l for l in self.layers}


def _clip_list(spec, all_clips: list[str], where: str) -> list[str]:
    if spec == "*" or spec is None:
        return sorted(all_clips)
    if isinstance(spec, dict):
        ex = set(spec.get("except", []))
        bad = sorted(ex - set(all_clips))
        if bad:
            raise RigError(f"{where}: unknown clips {bad}")
        return sorted(c for c in all_clips if c not in ex)
    bad = sorted(set(spec) - set(all_clips))
    if bad:
        raise RigError(f"{where}: unknown clips {bad}")
    return sorted(spec)


def load_layers(name: str, rig: Rig, clips: dict[str, Clip], pal: Palette, defs_dir: Path = DEFS_DIR,
                doc: dict | None = None) -> LayerSet:
    """doc: a layer document built in code (Step 33 gear) instead of defs/<name>_layers.json."""
    doc = load_json(defs_dir / f"{name}_layers.json") if doc is None else doc
    if doc.get("schema") != "art_layer_defs":
        raise RigError(f"{name}_layers.json: schema must be 'art_layer_defs'")
    if doc.get("rig") != rig.id:
        raise RigError(f"{name}_layers.json: rig '{doc.get('rig')}' != '{rig.id}'")
    joints = set(rig.joint_names())
    layers = []
    seen = set()
    for ld in doc["layers"]:
        lid = ld["id"]
        where = f"{name}_layers.json :: {lid}"
        if lid in seen:
            raise RigError(f"{where}: duplicate layer id")
        seen.add(lid)
        if ld["slot"] not in rig.slots:
            raise RigError(f"{where}: unknown slot '{ld['slot']}'")
        tint = ld.get("tint", "none")
        if tint != "none" and tint not in TINT_SLOTS:
            raise RigError(f"{where}: tint '{tint}' not one of {TINT_SLOTS} or none")
        for p in ld["parts"]:
            _check_part(p, joints, pal, tint != "none", f"{where} :: {p.get('name')}")
        layers.append(Layer(lid, ld["slot"], int(ld.get("sub", 0)), tint, _clip_list(ld.get("clips", "*"), list(clips), where),
                            bool(ld.get("outline", True)), ld.get("clip_to"), sorted(ld.get("hides", [])),
                            bool(ld.get("native_left", False)), ld["parts"], ld))
    ids = {l.id for l in layers}
    for l in layers:
        if l.clip_to is not None and l.clip_to not in ids:
            raise RigError(f"{name}_layers.json :: {l.id}: clip_to '{l.clip_to}' is not a layer")
        for s in l.hides:
            if s not in rig.slots:
                raise RigError(f"{name}_layers.json :: {l.id}: hides unknown slot '{s}'")
    return LayerSet(rig.id, doc["set_prefix"], doc.get("group", doc["set_prefix"]), bool(doc.get("preload", True)),
                    int(doc.get("version", 1)), layers)


def _check_part(p: dict, joints: set[str], pal: Palette, tint: bool, where: str) -> None:
    variants = [p] + [dict(p, **o) for o in p.get("by_dir", {}).values()]
    for v in variants:
        sh = v.get("shape")
        if sh not in SHAPES:
            raise RigError(f"{where}: shape '{sh}' not one of {SHAPES}")
        for k in ("joint",):
            if k in v and v[k] not in joints:
                raise RigError(f"{where}: unknown joint '{v[k]}'")
        for k in ("a", "b"):
            if k in v and v[k][0] not in joints:
                raise RigError(f"{where}: unknown joint '{v[k][0]}'")
        for pt in v.get("pts", []):
            if pt[0] not in joints:
                raise RigError(f"{where}: unknown joint '{pt[0]}'")
        if not tint and "ramp" in v:
            try:
                pal.ramp(v["ramp"])
            except KeyError as ex:
                raise RigError(f"{where}: unknown ramp '{v['ramp']}'") from ex
        if not tint and "ramp" not in v and not v.get("detail") and v.get("colour") is None:
            raise RigError(f"{where}: fixed-colour layers need a 'ramp' per part")


# ------------------------------------------------------------------------------------------- renderer

def mirror_pose(p: Pose) -> Pose:
    return Pose("left", {k: (-x, y) for k, (x, y) in p.pos.items()}, {k: -a for k, a in p.ang.items()}, p.flags, dict(p.z))


@dataclass
class Rendered:
    canvas: Canvas
    mask: np.ndarray            # interior (before the outline)


class Renderer:
    def __init__(self, rig: Rig, clips: dict[str, Clip], layers: LayerSet, pal: Palette) -> None:
        self.rig, self.clips, self.layers, self.pal = rig, clips, layers, pal
        self.grid = R.Grid(rig.w, rig.h, rig.ox, rig.oy)
        self._poses: dict[tuple[str, str, int], Pose] = {}
        self._cache: dict[tuple[str, str, str, int], Rendered] = {}
        self._by_id = layers.by_id()
        self._swap = False

    def pose(self, clip: str, direction: str, f: int) -> Pose:
        k = (clip, direction, f)
        if k not in self._poses:
            if direction in self.rig.directions:
                self._poses[k] = solve(self.rig, self.clips[clip], direction, f)
            else:
                src = self.rig.mirror[direction]
                self._poses[k] = mirror_pose(self.pose(clip, src, f))
        return self._poses[k]

    def render(self, layer_id: str, clip: str, direction: str, f: int) -> Rendered:
        k = (layer_id, clip, direction, f)
        if k not in self._cache:
            self._cache[k] = self._render(self._by_id[layer_id], clip, direction, f)
        return self._cache[k]

    # ----------------------------------------------------------------------------------- internals

    def _ramp(self, layer: Layer, part: dict) -> list[int]:
        """[dark, mid, light, highlight]; `lift` n moves every tone n steps up the ramp (pale faces)."""
        r = list(TINT_RAMP if layer.is_tint else self.pal.ramp(part["ramp"]))
        n = int(part.get("lift", 0))
        return r[n:] + [r[-1]] * n if n > 0 else r

    def _outline_idx(self, layer: Layer) -> int:
        return 0                                      # palette `outline` / tint grey 0

    def _parts_for(self, layer: Layer, pose: Pose, direction: str) -> list[dict]:
        pdir = direction if direction in self.rig.directions else self.rig.mirror[direction]
        out = []
        for i, p in enumerate(layer.parts):
            q = dict(p)
            ov = p.get("by_dir", {}).get(direction) or p.get("by_dir", {}).get(pdir)
            if ov:
                q.update(ov)
            dirs = q.get("dirs")
            if dirs is not None and pdir not in dirs and direction not in dirs:
                continue
            when = q.get("when", [])
            when = [when] if isinstance(when, str) else when
            unless = q.get("unless", [])
            unless = [unless] if isinstance(unless, str) else unless
            if any(w not in pose.flags for w in when) or any(u in pose.flags for u in unless):
                continue
            z = q.get("z", 0)
            if isinstance(z, dict):
                z = z.get(direction, z.get(pdir, z.get("all", 0)))
            if "max_span" in q:
                ax, ay = self._pt(pose, q["a"], False)
                bx, by = self._pt(pose, q["b"], False)
                if (ax - bx) ** 2 + (ay - by) ** 2 > float(q["max_span"]) ** 2:
                    continue
            out.append((float(z), i, q))
        out.sort(key=lambda t: (t[0], t[1]))
        return [q for _, _, q in out]

    def _j(self, name: str) -> str:
        return swap_lr(name) if self._swap else name

    def _pt(self, pose: Pose, spec, mirror: bool) -> tuple[float, float]:
        j, dx, dy = self._j(spec[0]), float(spec[1]), float(spec[2])
        if len(spec) > 3:
            if spec[3] != "world":
                raise RigError(f"point {spec}: the 4th entry can only be 'world'")
            x, y = pose.pos[j]
            return x + (-dx if mirror else dx), y + dy
        return pose.point(j, -dx if mirror else dx, dy)

    def _shape(self, part: dict, pose: Pose, mirror: bool) -> tuple[np.ndarray, np.ndarray | None]:
        g = self.grid
        sh = part["shape"]
        if "joint" in part:
            part = dict(part, joint=self._j(part["joint"]))
        if sh == "ellipse":
            cx, cy = part.get("c", [0, 0])
            x, y = pose.point(part["joint"], -cx if mirror else cx, cy)
            rx, ry = part["r"]
            ang = pose.ang[part["joint"]] if part.get("rotate", True) else 0.0
            return R.ellipse(g, x, y, rx, ry, ang), None
        if sh == "rect":
            x0, y0 = part["xy"]
            w, h = part["wh"]
            corners = [(x0, y0), (x0 + w, y0), (x0 + w, y0 + h), (x0, y0 + h)]
            pts = [pose.point(part["joint"], -cx if mirror else cx, cy) for cx, cy in corners]
            return R.poly(g, pts), None
        if sh == "capsule":
            ax, ay = self._pt(pose, part["a"], mirror)
            bx, by = self._pt(pose, part["b"], mirror)
            r = part["r"]
            ra, rb = (r, r) if not isinstance(r, list) else (r[0], r[1])
            return R.capsule(g, ax, ay, bx, by, ra, rb), None
        if sh == "poly":
            return R.poly(g, [self._pt(pose, p, mirror) for p in part["pts"]]), None
        if sh == "line":
            ax, ay = self._pt(pose, part["a"], mirror)
            bx, by = self._pt(pose, part["b"], mirror)
            return R.line(g, ax, ay, bx, by), None
        if sh == "template":
            dx, dy = part.get("off", [0, 0])
            jx, jy = pose.point(part["joint"], -dx if mirror else dx, dy)
            ang = pose.ang[part["joint"]] if part.get("rotate", False) else 0.0
            ax, ay = part.get("at", [0, 0])
            return R.template(g, part["rows"], jx, jy, int(ax), int(ay), ang, flip=mirror)
        raise RigError(f"shape {sh}")

    def _render(self, layer: Layer, clip: str, direction: str, f: int) -> Rendered:
        native = direction not in self.rig.directions
        if native and not layer.native_left:
            raise RigError(f"layer {layer.id}: '{direction}' is a mirror direction (use mirror_of)")
        pose = self.pose(clip, direction, f)
        mirror = native                                   # native left: right geometry, local x negated
        # back view: part geometry is authored for the front view; _l/_r joint names swap so screen sides match
        self._swap = direction in self.rig.doc.get("swap_lr_dirs", [])
        g = self.grid
        cv = Canvas.new(g.w, g.h, tint=layer.is_tint)
        dark = np.zeros((g.h, g.w), dtype=np.uint8)       # per pixel: the ramp dark tone of the part that painted it
        mask = np.zeros((g.h, g.w), dtype=bool)
        clear = np.zeros((g.h, g.w), dtype=bool)          # template ',' pixels: never outlined (face openings)
        details = []
        units: list[tuple[str | None, list[dict]]] = []        # consecutive parts with the same `group` = one mask
        for part in self._parts_for(layer, pose, direction):
            if part.get("detail"):
                details.append(part)
                continue
            gname = part.get("group")
            if gname and units and units[-1][0] == gname:
                units[-1][1].append(part)
            else:
                units.append((gname, [part]))
        for _, plist in units:
            part = plist[0]
            m, tones = self._shape(part, pose, mirror)
            for extra in plist[1:]:
                m2, _ = self._shape(extra, pose, mirror)
                m = m | m2
            if part["shape"] not in ("line", "template"):
                m = R.cleanup(m)
            if tones is not None:
                clear |= tones == -3
            if not m.any():
                continue
            ramp = self._ramp(layer, part)
            if tones is None:
                tones = R.shade(m, part.get("shade", "pillow"), part.get("tone", "m"), float(part.get("bias", 0.0)))
            idx = np.where(tones < 0, self._outline_idx(layer), np.array(ramp, dtype=np.uint8)[np.clip(tones, 0, 3)])
            if part.get("edge"):
                cast = (R._shift(m, -1, 0) | R._shift(m, 0, -1)) & mask & ~m
                cv.px[cast] = dark[cast]
            cv.px[m] = idx[m]
            dark[m] = ramp[0]
            mask |= m
        if layer.clip_to is not None:
            inner = self.render(layer.clip_to, clip, direction, f).mask
            cv.px[~inner] = 255
            mask &= inner
        if layer.clip_to is not None or layer.doc.get("despeckle"):
            stray = R.orphans(mask)                    # a band cut down to one pixel by the clip or a rotation
            cv.px[stray] = 255
            mask &= ~stray
        for part in details:
            m, tones = self._shape(part, pose, mirror)
            m &= mask
            ramp = self._ramp(layer, part)
            if tones is None:
                t = R.TONE.get(part.get("tone", "d"), -1) if part.get("tone", "d") != "o" else -1
                tones = np.full(m.shape, t, dtype=np.int8)
            idx = np.where(tones < 0, self._outline_idx(layer), np.array(ramp, dtype=np.uint8)[np.clip(tones, 0, 3)])
            cv.px[m] = idx[m]
        if layer.outline and layer.clip_to is None:
            lit, shadow = R.outline_pixels(mask)
            lit &= ~clear
            shadow &= ~clear
            # lit side: the darkest ramp tone of the neighbouring part (right or below), shadow side: outline colour
            nb_dark = np.where(R._shift(mask, 1, 0), R._shift(dark, 1, 0), R._shift(dark, 0, 1))
            cv.px[lit] = (0 if layer.is_tint else nb_dark[lit])
            cv.px[shadow] = 0
        return Rendered(cv, mask)


def composite(layers: list[tuple[Canvas, tuple[int, int, int] | None]], pal: Palette) -> np.ndarray:
    """Preview compositing (same rule as the runtime): tint canvases are multiplied by their colour."""
    out = None
    for cv, tint in layers:
        rgba = cv.to_rgba(pal)
        if tint is not None and cv.tint:
            for c in range(3):
                rgba[:, :, c] = (rgba[:, :, c].astype(np.uint32) * tint[c] // 255).astype(np.uint8)
        if out is None:
            out = np.zeros_like(rgba)
        a = rgba[:, :, 3] == 255
        out[a] = rgba[a]
    return out
