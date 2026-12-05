"""model.py — rig and clip definitions, keyframe interpolation, forward kinematics, snapping (Step 14).

Coordinates: world units = pixels, origin = the frame origin (feet centre for characters), x right, y down.
Frame pixel (px, py) covers world [px - ox, px - ox + 1] x [py - oy, py - oy + 1]. Joint positions are solved in
float and snapped to whole pixels (pixel corners) once per frame: a pure translation never changes a part's pixels.

Rig file (defs/<rig>.json, schema art_rig_def):
    id, category, frame [w, h], origin [ox, oy], directions (authored), mirror {"left": "right"},
    joints [{name, parent, rest {dir|all: [dx, dy]}, inherit (default true)}], anchors {name: [joint, dx, dy]},
    slots [...], order {dir: [slot...]}, z_slots [...] (slots that accept per-frame behind/front flags)
Clip file (defs/<rig>_clips.json, schema art_clip_defs): clips {name: {frames, fps, loop, hold, hit_frames,
    events [{frame, name, ...}], tags [..], dirs {dir: {keys [{f, pose {joint: [dx, dy(, deg)]}, ease}],
    flags {f: [..]}, z {slot: [per-frame "behind"|"front"|""]}} | {like: dir, mirror_x | flip_x: bool, z}}}}
  pose "@joint": [x, y(, deg)] = world target for the end of a two-bone chain (a hand): the load step moves the
    parent joint (elbow) half way and the joint the rest of the way, so authors place hands where they want them.
  like + mirror_x: the other side's joints play the move (left/right names swapped; the walk's back view);
  like + flip_x: the same joints, x and angles negated (the staff hand stays the staff hand; attacks' back view).
  tags: free words for the checks (feet_free = feet may leave the ground line, e.g. dodge, death, lying).
"""
from __future__ import annotations

import json
import math
from dataclasses import dataclass, field
from pathlib import Path

DEFS_DIR = Path(__file__).resolve().parent / "defs"
EASES = ("linear", "ease", "step")


class RigError(Exception):
    pass


def snap(v: float) -> int:
    """Round half up (never Python's banker's rounding): deterministic pixel snapping."""
    return int(math.floor(v + 0.5))


def swap_lr(name: str) -> str:
    if name.endswith("_l"):
        return name[:-2] + "_r"
    if name.endswith("_r"):
        return name[:-2] + "_l"
    return name


def load_json(path: Path) -> dict:
    try:
        return json.loads(path.read_text(encoding="utf-8-sig"))
    except (OSError, ValueError) as ex:
        raise RigError(f"{path.name}: {ex}") from ex


# ------------------------------------------------------------------------------------------- rig

@dataclass
class Joint:
    name: str
    parent: str | None
    rest: dict[str, tuple[float, float]]
    inherit: bool = True


@dataclass
class Rig:
    id: str
    category: str
    w: int
    h: int
    ox: int
    oy: int
    directions: list[str]
    mirror: dict[str, str]
    joints: list[Joint]                                # parents before children
    anchors: dict[str, tuple[str, float, float]]
    slots: list[str]
    order: dict[str, list[str]]
    z_slots: list[str]
    doc: dict = field(default_factory=dict)

    @property
    def all_directions(self) -> list[str]:
        return list(self.directions) + [d for d in self.mirror if d not in self.directions]

    def joint_names(self) -> list[str]:
        return [j.name for j in self.joints]


def load_rig(rig_id: str, defs_dir: Path = DEFS_DIR) -> Rig:
    doc = load_json(defs_dir / f"{rig_id}.json")
    if doc.get("schema") != "art_rig_def":
        raise RigError(f"{rig_id}.json: schema must be 'art_rig_def'")
    w, h = doc["frame"]
    ox, oy = doc["origin"]
    if not (16 <= w <= 96 and 16 <= h <= 96):
        raise RigError(f"{rig_id}: frame {w}x{h} outside 16..96")
    dirs = list(doc["directions"])
    joints: list[Joint] = []
    seen: set[str] = set()
    for jd in doc["joints"]:
        name, parent = jd["name"], jd.get("parent")
        if name in seen:
            raise RigError(f"{rig_id}: duplicate joint '{name}'")
        if parent is not None and parent not in seen:
            raise RigError(f"{rig_id}: joint '{name}' lists parent '{parent}' before it is defined")
        rest_doc = jd.get("rest", {"all": [0, 0]})
        rest = {}
        for d in dirs:
            v = rest_doc.get(d, rest_doc.get("all"))
            if v is None:
                raise RigError(f"{rig_id}: joint '{name}' has no rest offset for '{d}' (or 'all')")
            rest[d] = (float(v[0]), float(v[1]))
        joints.append(Joint(name, parent, rest, bool(jd.get("inherit", True))))
        seen.add(name)
    anchors = {k: (v[0], float(v[1]), float(v[2])) for k, v in sorted(doc.get("anchors", {}).items())}
    for k, (j, _, _) in anchors.items():
        if j not in seen:
            raise RigError(f"{rig_id}: anchor '{k}' uses unknown joint '{j}'")
    order = {d: list(doc["order"][d]) for d in dirs}
    slots = list(doc.get("slots", []))
    for d, lst in order.items():
        if sorted(lst) != sorted(slots):
            raise RigError(f"{rig_id}: order['{d}'] must list every slot exactly once")
    return Rig(rig_id, doc.get("category", "creature"), int(w), int(h), int(ox), int(oy), dirs,
               dict(doc.get("mirror", {})), joints, anchors, slots, order, list(doc.get("z_slots", [])), doc)


# ------------------------------------------------------------------------------------------- clips

@dataclass
class Key:
    f: float
    pose: dict[str, tuple[float, float, float]]
    ease: str = "linear"


@dataclass
class Track:
    keys: list[Key]
    flags: dict[int, list[str]]
    z: dict[str, list[str]]


@dataclass
class Clip:
    name: str
    frames: int
    fps: float
    loop: bool
    hold: bool
    hit_frames: list[int]
    events: list[dict]
    tracks: dict[str, Track]                           # authored directions only
    tags: list[str] = field(default_factory=list)


def _pose(doc: dict, where: str, joints: set[str]) -> dict[str, tuple[float, float, float]]:
    out = {}
    for j, v in doc.items():
        if j.startswith("@"):
            if j[1:] not in joints:
                raise RigError(f"{where}: unknown target joint '{j[1:]}'")
        elif j not in joints:
            raise RigError(f"{where}: unknown joint '{j}'")
        if not isinstance(v, list) or len(v) not in (2, 3):
            raise RigError(f"{where}: joint '{j}' needs [dx, dy] or [dx, dy, degrees]")
        out[j] = (float(v[0]), float(v[1]), float(v[2]) if len(v) == 3 else 0.0)
    return out


def _mirror_track(t: Track, swap: bool = True) -> Track:
    keys = [Key(k.f, {(swap_lr(j) if swap else j): (-dx, dy, -a) for j, (dx, dy, a) in k.pose.items()}, k.ease)
            for k in t.keys]
    return Track(keys, dict(t.flags), {s: list(v) for s, v in t.z.items()})


def _fk(rig: Rig, direction: str, off: dict) -> tuple[dict[str, tuple[float, float]], dict[str, float]]:
    """Unsnapped forward kinematics. pos = parent + rotate(rest + offset, parent angle)."""
    fpos: dict[str, tuple[float, float]] = {}
    fang: dict[str, float] = {}
    for j in rig.joints:
        rx, ry = j.rest[direction]
        dx, dy, deg = off.get(j.name, (0.0, 0.0, 0.0))
        lx, ly = rx + dx, ry + dy
        if j.parent is None:
            fpos[j.name] = (lx, ly)
            fang[j.name] = math.radians(deg)
            continue
        pa = fang[j.parent] if j.inherit else 0.0
        px, py = fpos[j.parent]
        if pa != 0.0:
            c, s = math.cos(pa), math.sin(pa)
            lx, ly = lx * c - ly * s, lx * s + ly * c
        fpos[j.name] = (px + lx, py + ly)
        fang[j.name] = pa + math.radians(deg)
    return fpos, fang


def _local(fang: dict[str, float], parent: str | None, dx: float, dy: float) -> tuple[float, float]:
    a = fang[parent] if parent else 0.0
    if a == 0.0:
        return dx, dy
    c, s = math.cos(-a), math.sin(-a)
    return dx * c - dy * s, dx * s + dy * c


def _resolve_targets(rig: Rig, direction: str, pose: dict, where: str) -> dict:
    """Turn '@joint' world targets into offsets (parent joint moves half way, the joint the rest)."""
    out = {j: v for j, v in pose.items() if not j.startswith("@")}
    by = {j.name: j for j in rig.joints}
    for t in sorted(j for j in pose if j.startswith("@")):
        name = t[1:]
        tx, ty, deg = pose[t]
        jt = by[name]
        if jt.parent is None or by[jt.parent].parent is None:
            raise RigError(f"{where}: target '{t}' needs a two-bone chain (joint, parent, grandparent)")
        el = by[jt.parent]
        fpos, fang = _fk(rig, direction, out)
        cx, cy = fpos[name]
        hx, hy = _local(fang, el.parent, (tx - cx) / 2, (ty - cy) / 2)
        o = out.get(el.name, (0.0, 0.0, 0.0))
        out[el.name] = (o[0] + hx, o[1] + hy, o[2])
        fpos, fang = _fk(rig, direction, out)
        cx, cy = fpos[name]
        lx, ly = _local(fang, el.name, tx - cx, ty - cy)
        o = out.get(name, (0.0, 0.0, 0.0))
        out[name] = (o[0] + lx, o[1] + ly, deg)
    return out


def load_clips(rig: Rig, defs_dir: Path = DEFS_DIR) -> dict[str, Clip]:
    doc = load_json(defs_dir / f"{rig.id}_clips.json")
    if doc.get("schema") != "art_clip_defs":
        raise RigError(f"{rig.id}_clips.json: schema must be 'art_clip_defs'")
    joints = set(rig.joint_names())
    out: dict[str, Clip] = {}
    for name in sorted(doc["clips"]):
        cd = doc["clips"][name]
        n = int(cd["frames"])
        if n < 1:
            raise RigError(f"clip '{name}': frames must be >= 1")
        tracks: dict[str, Track] = {}
        pending: list[tuple[str, dict]] = []
        for d in rig.directions:
            td = cd["dirs"].get(d)
            if td is None:
                raise RigError(f"clip '{name}': direction '{d}' missing")
            if "like" in td:
                pending.append((d, td))
                continue
            keys = []
            for kd in td["keys"]:
                ease = kd.get("ease", td.get("ease", "linear"))
                if ease not in EASES:
                    raise RigError(f"clip '{name}' {d}: unknown ease '{ease}'")
                f = float(kd["f"])
                if not 0 <= f <= n:
                    raise RigError(f"clip '{name}' {d}: key f={f} outside 0..{n}")
                where = f"clip '{name}' {d} f={f}"
                keys.append(Key(f, _resolve_targets(rig, d, _pose(kd.get("pose", {}), where, joints), where), ease))
            keys.sort(key=lambda k: k.f)
            if not keys or keys[0].f != 0:
                raise RigError(f"clip '{name}' {d}: the first key must be at f=0")
            flags = {int(k): sorted(v) for k, v in td.get("flags", cd.get("flags", {})).items()}
            z = {s: list(v) for s, v in td.get("z", {}).items()}
            for s, v in z.items():
                if s not in rig.z_slots:
                    raise RigError(f"clip '{name}' {d}: slot '{s}' does not accept z flags")
                if len(v) != n or any(x not in ("", "behind", "front") for x in v):
                    raise RigError(f"clip '{name}' {d}: z['{s}'] needs {n} entries of ''/behind/front")
            tracks[d] = Track(keys, flags, z)
        for d, td in pending:
            src = tracks.get(td["like"])
            if src is None:
                raise RigError(f"clip '{name}' {d}: like '{td['like']}' is not an authored track")
            if td.get("mirror_x") and td.get("flip_x"):
                raise RigError(f"clip '{name}' {d}: mirror_x and flip_x exclude each other")
            if td.get("mirror_x") or td.get("flip_x"):
                t = _mirror_track(src, swap=bool(td.get("mirror_x")))
            else:
                t = Track(list(src.keys), dict(src.flags), dict(src.z))
            if "flags" in td:
                t.flags = {int(k): sorted(v) for k, v in td["flags"].items()}
            if "z" in td:
                t.z = {s: list(v) for s, v in td["z"].items()}
                for s_, v in t.z.items():
                    if s_ not in rig.z_slots or len(v) != n or any(x not in ("", "behind", "front") for x in v):
                        raise RigError(f"clip '{name}' {d}: bad z['{s_}'] (z slot, {n} entries of ''/behind/front)")
            tracks[d] = t
        hits = [int(x) for x in cd.get("hit_frames", [])]
        for x in hits:
            if not 0 <= x < n:
                raise RigError(f"clip '{name}': hit frame {x} outside 0..{n - 1}")
        evs = []
        for e in cd.get("events", []):
            if not 0 <= int(e["frame"]) < n or not isinstance(e.get("name"), str):
                raise RigError(f"clip '{name}': bad event {e}")
            evs.append(dict(e))
        evs.sort(key=lambda e: (e["frame"], e["name"]))
        out[name] = Clip(name, n, float(cd["fps"]), bool(cd["loop"]), bool(cd.get("hold", False)),
                         sorted(hits), evs, tracks, sorted(str(x) for x in cd.get("tags", [])))
    return out


def _ease(t: float, mode: str) -> float:
    if mode == "step":
        return 0.0
    if mode == "ease":
        return t * t * (3 - 2 * t)
    return t


def pose_at(clip: Clip, direction: str, f: int) -> dict[str, tuple[float, float, float]]:
    """Interpolated joint offsets at frame f. Looping clips interpolate from the last key back to the first
    (placed at f = frames); non-looping clips hold the last key."""
    t = clip.tracks[direction]
    keys = t.keys
    k0 = keys[0]
    k1 = None
    for i, k in enumerate(keys):
        if k.f <= f:
            k0 = k
            k1 = keys[i + 1] if i + 1 < len(keys) else None
    if k1 is None:
        if not clip.loop or k0.f == f:
            return dict(k0.pose)
        k1 = Key(float(clip.frames), keys[0].pose, keys[0].ease)
    span = k1.f - k0.f
    u = _ease((f - k0.f) / span if span > 0 else 0.0, k0.ease)
    out = {}
    for j in sorted(set(k0.pose) | set(k1.pose)):
        a = k0.pose.get(j, (0.0, 0.0, 0.0))
        b = k1.pose.get(j, (0.0, 0.0, 0.0))
        out[j] = tuple(a[i] + (b[i] - a[i]) * u for i in range(3))
    return out


@dataclass
class Pose:
    """Solved pose of one frame: snapped joint positions (ints), world angles (radians), flags, z per slot."""
    direction: str
    pos: dict[str, tuple[int, int]]
    ang: dict[str, float]
    flags: frozenset[str]
    z: dict[str, str]

    def point(self, joint: str, dx: float = 0.0, dy: float = 0.0) -> tuple[float, float]:
        """A point given in a joint's local frame (rotated by the joint's world angle)."""
        x, y = self.pos[joint]
        a = self.ang[joint]
        if a == 0.0:
            return x + dx, y + dy
        c, s = math.cos(a), math.sin(a)
        return x + dx * c - dy * s, y + dx * s + dy * c


def solve(rig: Rig, clip: Clip, direction: str, f: int) -> Pose:
    """Forward kinematics for an authored direction. pos = parent + rotate(rest + offset, parent angle);
    angle = parent angle (if inherit) + local angle. Positions snapped to whole pixels at the end."""
    off = pose_at(clip, direction, f)
    fpos, fang = _fk(rig, direction, off)
    t = clip.tracks[direction]
    z = {s: v[f] for s, v in t.z.items() if v[f]}
    return Pose(direction, {k: (snap(x), snap(y)) for k, (x, y) in fpos.items()}, fang,
                frozenset(t.flags.get(f, [])), z)


def anchors_of(rig: Rig, pose: Pose) -> dict[str, tuple[int, int]]:
    """Named anchors as integer offsets from the origin, clamped inside the frame."""
    out = {}
    for name, (j, dx, dy) in rig.anchors.items():
        x, y = pose.point(j, dx, dy)
        ax = min(max(snap(x), -rig.ox), rig.w - rig.ox - 1)
        ay = min(max(snap(y), -rig.oy), rig.h - rig.oy - 1)
        out[name] = (ax, ay)
    return out
