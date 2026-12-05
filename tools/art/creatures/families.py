"""families.py — the six creature rigs (Step 20): blob, quadruped, critter, bird, winged, arachnid.

A family turns (species params, direction, pose) into a back-to-front part list. Coordinates: origin = feet centre,
x right, y down (negative = up). `right` is a side view; left is the runtime mirror.
Pose fields (all pixels): bob (body lift), step (-1..1 gait phase), hop (whole body off the ground), lunge (forward),
head (head dx forward, dy down), squash (blob), mouth, wing (-1..1), flat (0..1 collapse, death), eyes (False = shut).
Part tuples: (kind, role, geometry, flags). kind: ell (cx, cy, rx, ry) | cap (ax, ay, bx, by, ra, rb) |
poly ([points]) | line (ax, ay, bx, by) | px (x, y). flags: d = detail (no outline, drawn on top), t = tone 0..3,
bone = exposed bone in the undead variant.
"""
from __future__ import annotations

import math


def ell(role, cx, cy, rx, ry, **f):
    return ("ell", role, (cx, cy, rx, ry), f)


def cap(role, ax, ay, bx, by, ra, rb=None, **f):
    return ("cap", role, (ax, ay, bx, by, ra, ra if rb is None else rb), f)


def tri(role, a, b, c, **f):
    return ("poly", role, [a, b, c], f)


def poly(role, pts, **f):
    return ("poly", role, pts, f)


def line(role, ax, ay, bx, by, **f):
    return ("line", role, (ax, ay, bx, by), f)


def px(role, x, y, **f):
    return ("px", role, (x, y), f)


def eye(x, y):
    return px("eye", x, y, d=True, t=2, eye=True)


def dot(s, x, y):
    """Eye pixel; black-eyed species use the darkest tone so the eye still reads."""
    return px("eye", x, y, d=True, t=0 if s["ramps"]["eye"] == "cloth_black" else 2, eye=True)


# ------------------------------------------------------------------------------------------- blob

def puddle(s, p):
    """A burst slime: lobes of different sizes and a few stray drops, never a straight-edged bar."""
    rx = s["params"]["rx"]
    spread = 0.85 + 0.15 * p["flat"]
    lobes = ((-0.55, -1.9, 0.55, 1.6), (0.05, -2.4, 0.62, 2.3), (0.6, -1.6, 0.45, 1.4))
    out = [ell("body", x * rx * spread, y, w * rx * spread, h) for x, y, w, h in lobes]
    out += [ell("body", -1.05 * rx * spread, -3.6, 1.1, 1.0), ell("body", 0.8 * rx * spread, -4.6, 1.0, 1.0)]
    out += [px("body", -rx * 0.25, -3.4, d=True, t=3), px("body", rx * 0.1, -3.0, d=True, t=2),
            px("eye", rx * 0.35, -1.8, d=True, t=0)]
    return out


def lying(s, p):
    """A dead four-legged animal on its side (side view): stiff legs on the ground, a thin neck, the head down,
    the tail stretched out - so it never reads as one lump."""
    q = s["params"]
    ln, h, leg, hr = q["len"], q["h"], q["leg"], q["head"]
    r = h * 0.33
    half = ln * 0.5 - r
    cx = q.get("shift", -1.5) - 0.5
    cy = -(r + leg * 0.65) - (1.0 - p["flat"]) * 3
    hrole = "dark" if q.get("darkhead") else "body"
    legw = max(0.7, h * 0.07 + 0.2)
    out = []

    def stiff(x, reach, role, bone):
        fx, fy = x + reach, -0.8
        return [cap(role, x, cy + r * 0.5, fx, fy, legw + 0.2, legw, bone=bone), px("dark", fx + 0.6, fy, t=0)]

    out += stiff(cx - half + 2.5, -leg * 0.15, "dark", False) + stiff(cx + half, leg * 0.75, "dark", False)
    tx = cx - half - r
    if q["tail"] == "bush":
        out.append(cap("body", tx + 1, cy, tx - ln * 0.22, -1.8, h * 0.13 + 0.3, h * 0.07))
    elif q["tail"] == "curl":
        out.append(line("body", tx, cy, tx - 2, cy + 1))
    else:
        out.append(line("body", tx, cy, tx - 2.5, -1.0))
    out.append(cap("body", cx - half, cy, cx + half, cy + 0.5, r, r * 1.05))
    out.append(ell("belly", cx, cy + r * 0.65, half * 0.85, r * 0.4, d=True, t=1))
    if q.get("patches"):
        out.append(ell("dark", cx - half * 0.4, cy - r * 0.2, 2.6, 1.8, d=True, t=1))
        out.append(ell("dark", cx + half * 0.5, cy, 2.0, 1.5, d=True, t=1))
    if q.get("wool"):
        out += [ell("body", cx - half + i * half * 0.5, cy - r * 0.75, 2.0, 1.7) for i in range(5)]
    if q.get("bristle"):
        out += [tri("dark", (x - 1, cy - r + 1), (x - 1.5, cy - r - 2), (x + 1.5, cy - r + 1))
                for x in (cx - half + i * half * 0.45 for i in range(5))]
    out += stiff(cx - half + 0.5, -leg * 0.55, "body", True) + stiff(cx + half - 3, leg * 0.5, "body", True)
    neck = q.get("neck", 0)
    hx, hy = cx + half + r + hr * 0.45 + neck * 0.4, -hr * 0.8 - 0.5
    out.append(cap("body", cx + half, cy - r * 0.2, hx - 1, hy, r * 0.45, hr * 0.45))
    if q.get("mane"):
        out.append(ell("dark", cx + half + 0.5, cy - r * 0.3, r * 0.5, r * 0.6))
    out.append(tri(hrole, (hx - hr * 0.7, hy - hr * 0.3), (hx - hr * 1.1, hy - hr - q["ear"] * 0.7), (hx, hy - hr * 0.6)))
    out.append(ell(hrole, hx, hy, hr * 0.85, hr * 0.75, edge=True))
    out.append(cap(hrole, hx + hr * 0.3, hy + hr * 0.15, hx + hr * 0.4 + q["snout"] * 0.8, -1.4, hr * 0.38, hr * 0.28))
    out.append(line("eye", hx - 0.5, hy - 0.5, hx + 1.0, hy - 0.5, d=True, t=0))
    if q.get("tusk"):
        out.append(line("beak", hx + hr, -1.5, hx + hr + 1, hy - 1.5))
    if q.get("antler"):
        ax, ay = hx - 1, hy - hr * 0.6
        out += [line("beak", ax, ay, ax - 2, ay - 5), line("beak", ax - 1, ay - 3, ax + 2, ay - 4),
                line("beak", ax - 2, ay - 5, ax - 5, ay - 5)]
    if q.get("horn"):
        out.append(cap("beak", hx, hy - hr * 0.6, hx + 2, hy - hr - 1.5, 0.8, 0.5))
    return out


def blob(s, d, p):
    p_ = s["params"]
    if p["flat"] >= 0.6:
        return puddle(s, p)
    rx = p_["rx"] + p["squash"]
    ry = max(2.0, p_["ry"] - p["squash"] * 0.9) * (1 - p["flat"] * 0.55)
    rx *= 1 + p["flat"] * 0.08
    fx = p["lunge"] if d == "right" else 0
    fy = p["lunge"] * (0.5 if d == "down" else -0.5) if d != "right" else 0
    cy = -ry - p["hop"] - p["bob"] + fy
    out = [ell("body", fx, cy, rx, ry),
           poly("body", [(fx - rx, cy), (fx + rx, cy), (fx + rx * 0.8, -p["hop"] + fy), (fx - rx * 0.8, -p["hop"] + fy)],
                group=True)]
    out.append(ell("body", fx + rx * 0.15, cy + ry * 0.3, rx * 0.45, ry * 0.4, d=True, t=0))        # core seen through
    out.append(line("body", fx - rx * 0.7, -p["hop"] + fy - 1, fx + rx * 0.7, -p["hop"] + fy - 1, d=True, t=0))
    out.append(cap("body", fx - rx * 0.55, cy - ry * 0.25, fx - rx * 0.2, cy - ry * 0.6, 0.9, d=True, t=3))   # gloss
    if p_.get("bubble") and p["flat"] < 0.5:
        out.append(px("body", fx + rx * 0.35, cy + ry * 0.35, d=True, t=2))
        out.append(px("body", fx - rx * 0.2, cy + ry * 0.55, d=True, t=2))
    if d != "up" and p["flat"] < 0.8:
        ex = fx + (2.0 if d == "right" else 0)
        out += [line("eye", ex - 2, cy - 0.5, ex - 2, cy + 0.5, d=True, t=0), line("eye", ex + 1.5, cy - 0.5, ex + 1.5, cy + 0.5, d=True, t=0)]
        if p["mouth"]:
            out.append(line("eye", ex - 1, cy + 2, ex + 1, cy + 2, d=True, t=0))
    return out


# ------------------------------------------------------------------------------------------- quadruped

def quadruped(s, d, p):
    q = s["params"]
    ln, h, leg, hr = q["len"], q["h"], q["leg"], q["head"]
    flat, st = p["flat"], p["step"]
    if flat >= 0.6:
        return lying(s, p)
    leg_now = leg * (1 - flat * 0.85)
    lift = p["hop"] + p["bob"]
    body_r = h * 0.5 * (1 - flat * 0.2)
    by = -(leg_now + body_r * 0.8) - lift
    neck = q.get("neck", 0)
    drop = q.get("headdrop", 0)
    hdx, hdy = p["head"]
    out = []

    if d == "right":
        half = ln * 0.5 - body_r * 0.4
        cx = p["lunge"] * 0.5 + q.get("shift", -1.5)
        legw = max(0.8, h * 0.09 + 0.2)

        def side_leg(x, phase, near):
            swing = phase * leg * 0.32
            up = max(0.0, phase) * 1.2 if st else 0.0
            foot = (x + swing + flat * leg * 0.6, -up - p["hop"] - flat * (0 if near else 2))
            role = "body" if near else "dark"
            rear = x < cx
            hipy = by + body_r * 0.35
            # hind legs bend backwards at the hock, fore legs are straight: reads as an animal, not a table
            kx = x + swing * 0.5 + (-1.3 if rear else 0.2) * (1 - flat)
            ky = (hipy + foot[1]) * 0.5 + 0.3
            o = [cap(role, x, hipy, kx, ky, legw + (1.1 if rear else 0.5), legw + 0.1, bone=near),
                 cap(role, kx, ky, foot[0], foot[1] - 0.8, legw + 0.1, legw * 0.75, bone=near, edge=near)]
            o.append(cap("dark", foot[0] - 0.2, foot[1] - 0.5, foot[0] + 1.0, foot[1] - 0.5, 0.6, d=True, t=1))
            return o

        out += side_leg(cx - half + 1.5, -st, False) + side_leg(cx + half + 0.5, st, False)
        tx, ty = cx - half - body_r * 0.7, by - body_r * 0.3
        t = q["tail"]
        sway = st * 1.0
        if t == "bush":
            mx, my = tx - ln * 0.16, ty + 0.6 - sway * 0.5 + flat * 2
            out.append(cap("body", tx + 1, ty, mx, my, h * 0.12 + 0.3, h * 0.19 + 0.2))
            out.append(cap("body", mx, my, tx - ln * 0.29, ty + 3.0 - sway + flat * 3, h * 0.19 + 0.2, 0.4))
            out.append(px("belly", tx - ln * 0.27, ty + 2.6 - sway + flat * 3, d=True, t=2))
        elif t == "curl":
            out.append(line("body", tx, ty, tx - 2, ty - 2))
            out.append(px("body", tx - 1, ty - 3))
        elif t == "tuft":
            out.append(line("body", tx, ty, tx - 2, ty + h * 0.7))
            out.append(ell("dark", tx - 2, ty + h * 0.7 + 1, 1.2, 1.6))
        else:
            out.append(cap("belly" if t == "stub" else "body", tx + 0.5, ty, tx - 1.5, ty - 1, 1.1, 0.8))
        out.append(cap("body", cx - half, by, cx + half, by, body_r, body_r * 1.05))
        out.append(ell("belly", cx + half * 0.15, by + body_r * 0.85, half * 0.75, body_r * 0.42, d=True, t=1))
        if q.get("ruff") or q.get("antler"):
            out.append(cap("dark", cx - half * 0.9, by - body_r * 0.75, cx + half * 0.7, by - body_r * 0.8, body_r * 0.2,
                           d=True, t=2))                                   # darker back line
        if not q.get("wool"):
            out.append(ell("body", cx + half * 0.75, by + 0.2, body_r * 0.8, body_r * 0.95, edge=True))     # shoulder
        if q.get("ruff"):
            for i in range(4):
                rx_, ry_ = cx + half + body_r * 0.35 - i * 0.5, by - body_r * 0.5 + i * body_r * 0.4
                out.append(tri("belly", (rx_ - 1.5, ry_ - 1), (rx_ + 2.2, ry_ + 1.6), (rx_ - 1.5, ry_ + 1.5)))
        if q.get("wool"):
            for i in range(5):
                wx = cx - half + i * half * 0.5
                out.append(ell("body", wx, by - body_r * 0.75, 2.2, 2.0))
        if q.get("patches"):
            out.append(ell("dark", cx - half * 0.4, by - body_r * 0.2, 3.2, 2.4, d=True, t=1))
            out.append(ell("dark", cx + half * 0.55, by + body_r * 0.15, 2.4, 2.0, d=True, t=1))
        if q.get("bristle"):
            for i in range(6):
                bx_ = cx - half + i * half * 0.4
                out.append(tri("dark", (bx_ - 1, by - body_r + 1), (bx_, by - body_r - 2), (bx_ + 1.5, by - body_r + 1)))
        out.append(ell("body", cx - half, by, body_r * 0.95, body_r, bone=False))
        out.append(px("body", cx - half * 0.1, by - 1, d=True, t=0, rib=True))
        out.append(px("body", cx + half * 0.3, by - 1, d=True, t=0, rib=True))
        out += side_leg(cx - half, st, True) + side_leg(cx + half - 1, -st, True)
        hx = cx + half + hr * 0.75 + hdx + neck * 0.35
        hy = by - body_r * 0.55 - neck + hdy + drop + flat * (body_r)
        out.append(cap("body", cx + half - 0.5, by - body_r * 0.1, hx - 1, hy + 1, body_r * 0.62, hr * 0.7))
        if q.get("mane"):
            out.append(ell("dark", cx + half, by - body_r * 0.45, body_r * 0.6, body_r * 0.65))
        hrole = "dark" if q.get("darkhead") else "body"
        er = q["ear"]
        out.append(tri("dark", (hx - hr * 0.2, hy - hr * 0.5), (hx - hr * 0.1, hy - hr - er * 0.8), (hx + hr * 0.5, hy - hr * 0.6)))
        out.append(tri(hrole, (hx - hr * 0.9, hy - hr * 0.4), (hx - hr * 0.9, hy - hr - er), (hx - hr * 0.1, hy - hr * 0.7)))
        out.append(line("skin", hx - hr * 0.55, hy - hr - er * 0.35, hx - hr * 0.5, hy - hr * 0.6, d=True, t=1))
        out.append(ell(hrole, hx, hy, hr, hr * 0.88, edge=True))
        if not q.get("darkhead"):
            out.append(ell("belly", hx + hr * 0.45, hy + hr * 0.55, hr * 0.55, hr * 0.28, d=True, t=1))
        sn = q["snout"]
        mo = 1.2 if p["mouth"] else 0.0
        out.append(cap(hrole, hx + hr * 0.4, hy + hr * 0.15, hx + hr * 0.5 + sn, hy + hr * 0.3 - mo * 0.5, hr * 0.48, hr * 0.34))
        if p["mouth"]:
            out.append(cap("dark", hx + hr * 0.3, hy + hr * 0.75, hx + hr * 0.4 + sn * 0.75, hy + hr * 0.6 + mo, 0.8))
        out.append(ell("dark", hx + hr * 0.45 + sn, hy + hr * 0.18 - mo * 0.5, 0.9, 0.8, d=True, t=0))
        if p["eyes"]:
            out.append(line("dark", hx - 0.2, hy - hr * 0.42, hx + hr * 0.6, hy - hr * 0.38, d=True, t=0))   # brow
        if p["mouth"]:
            out += [px("beak", hx + hr * 0.5 + sn * 0.6, hy + hr * 0.55, d=True, t=3),
                    px("beak", hx + hr * 0.4 + sn * 0.3, hy + hr * 0.6, d=True, t=3)]
        if q.get("tusk"):
            out.append(line("beak", hx + hr * 0.5 + sn * 0.5, hy + hr * 0.7, hx + hr * 0.5 + sn * 0.8, hy - 0.5, d=False))
        if q.get("antler"):
            for dx_, role in ((-2.0, "dark"), (0.5, "beak")):
                ax = hx + dx_
                out += [line(role, ax, hy - hr, ax - 1, hy - hr - 5), line(role, ax - 1, hy - hr - 3, ax + 2, hy - hr - 5),
                        line(role, ax - 1, hy - hr - 5, ax - 3, hy - hr - 7)]
        if q.get("horn"):
            out.append(cap("beak", hx, hy - hr * 0.7, hx + 1.5, hy - hr - 2.5, 0.9, 0.5))
        if p["eyes"]:
            out.append(dot(s, hx + hr * 0.3, hy - hr * 0.2))
        return out

    # front / back view
    bw = h * 0.56 + (1.2 if q.get("wool") else 0.8)
    back = d == "up"
    fwd = p["lunge"] * (-0.6 if back else 0.6)
    depth = ln * 0.22
    body_cy = by + fwd
    legw = max(0.9, h * 0.09 + 0.3)

    def front_leg(x, phase, role, yoff):
        up = max(0.0, phase) * 1.6
        foot_y = -up - p["hop"] + yoff
        return [cap(role, x, body_cy + body_r * 0.4, x + flat * (1.5 if x > 0 else -1.5), foot_y - 0.5, legw + 0.2, legw,
                    bone=x > 0), px("dark", x, foot_y - 0.5, d=True, t=1)]

    head_front = not back
    hx = (hdx * 0.2 if p["head"] else 0)
    hy = (body_cy + body_r * 0.1 - neck + hdy * 0.6 + drop * 0.6) if head_front else (body_cy - depth - body_r * 0.55 - neck * 0.7 + hdy * 0.3)
    er = q["ear"]
    hrole = "dark" if q.get("darkhead") else "body"

    def head_parts():
        o = []
        o.append(tri(hrole, (hx - hr, hy - hr * 0.2), (hx - hr * 0.95, hy - hr - er), (hx - hr * 0.1, hy - hr * 0.75)))
        o.append(tri(hrole, (hx + hr, hy - hr * 0.2), (hx + hr * 0.95, hy - hr - er), (hx + hr * 0.1, hy - hr * 0.75)))
        if q.get("antler"):
            for sg in (-1, 1):
                ax = hx + sg * 2
                o += [line("beak", ax, hy - hr, ax + sg * 2, hy - hr - 5), line("beak", ax + sg, hy - hr - 3, ax + sg * 4, hy - hr - 3),
                      line("beak", ax + sg * 2, hy - hr - 5, ax + sg, hy - hr - 7)]
        if q.get("horn"):
            for sg in (-1, 1):
                o.append(cap("beak", hx + sg * hr * 0.6, hy - hr * 0.6, hx + sg * (hr + 2), hy - hr - 1.5, 0.9, 0.5))
        o.append(ell(hrole, hx, hy, hr, hr * 0.92, edge=True))
        if not back:
            sn = max(1.4, q["snout"] * 0.6)
            o.append(ell("belly" if not q.get("darkhead") else "dark", hx, hy + hr * 0.5, sn, sn * 0.75, edge=True))
            o.append(px("dark", hx - 0.5, hy + hr * 0.35, d=True, t=0))
            if p["mouth"]:
                o.append(ell("dark", hx, hy + hr * 0.9, sn * 0.7, 1.1, d=True, t=0))
            if q.get("tusk"):
                for sg in (-1, 1):
                    o.append(line("beak", hx + sg * (sn - 0.2), hy + hr * 0.8, hx + sg * (sn + 0.8), hy + hr * 0.1))
            if p["eyes"]:
                o += [dot(s, hx - hr * 0.55 - 0.3, hy - hr * 0.15), dot(s, hx + hr * 0.55 - 0.3, hy - hr * 0.15)]
        return o

    out += front_leg(-bw * 0.65, -st, "dark", -depth * 0.6) + front_leg(bw * 0.65, st, "dark", -depth * 0.6)
    if back:
        out += head_parts()
    out.append(cap("body", 0, body_cy - depth, 0, body_cy, bw * 0.92, bw))
    if q.get("wool"):
        for sg in (-1, 0, 1):
            out.append(ell("body", sg * bw * 0.6, body_cy - depth - bw * 0.4, 2.4, 2.2))
    if q.get("patches"):
        out.append(ell("dark", -bw * 0.4, body_cy - depth * 0.6, 2.8, 2.4, d=True, t=1))
    if q.get("bristle"):
        for i in range(3):
            y0 = body_cy - depth - bw * 0.7 + i * 3
            out.append(tri("dark", (-1.5, y0 + 2), (0, y0 - 1.5), (1.5, y0 + 2)))
    out += front_leg(-bw * 0.55, st, "body", 0) + front_leg(bw * 0.55, -st, "body", 0)
    if not q.get("wool"):
        for sg in (-1, 1):
            out.append(ell("body", sg * bw * 0.55, body_cy + body_r * 0.15, bw * 0.45, body_r * 0.75, edge=True))
        if back:
            out.append(line("dark", 0, body_cy - depth - bw * 0.5, 0, body_cy - 1, d=True, t=1))
    if back:
        t = q["tail"]
        ty = body_cy + body_r * 0.1
        if t == "bush":
            out.append(cap("body", 0, ty - 2, st, ty + leg * 0.6, h * 0.17 + 0.3, h * 0.11, edge=True))
        elif t == "tuft":
            out.append(line("dark", 0, ty - 1, st, ty + leg * 0.7))
            out.append(ell("dark", st, ty + leg * 0.7 + 1, 1.2, 1.5))
        elif t == "curl":
            out.append(ell("body", 0, ty - 1, 1.6, 1.4, edge=True))
        else:
            out.append(ell("belly", 0, ty - 1, 1.7, 1.9, edge=True))
    else:
        for i, fx_ in enumerate((-bw * 0.25, 0.0, bw * 0.25)):
            out.append(tri("belly", (fx_ - 1.5, body_cy - 1), (fx_, body_cy + body_r * (0.75 if i == 1 else 0.5)),
                           (fx_ + 1.5, body_cy - 1), d=True, t=1))
        if q.get("mane"):
            out.append(ell("dark", hx, hy + 1.5, hr + 1.2, hr + 0.5, edge=True))
        out += head_parts()
    return out


# ------------------------------------------------------------------------------------------- critter

def critter(s, d, p):
    kind = s["params"]["kind"]
    st, flat = p["step"], p["flat"]
    lift = p["hop"] + p["bob"]
    hdx, hdy = p["head"]
    out = []
    side = d == "right"
    back = d == "up"
    lx = p["lunge"] if side else 0
    ly = p["lunge"] * (-0.5 if back else 0.5) if not side else 0
    sq = 1 - flat * 0.5

    if kind == "frog":
        cy = -3.2 * sq - lift + ly
        if side:
            out.append(cap("body", lx - 3, cy + 1, lx - 5 - st * 2, -p["hop"] - 0.5, 1.4, 0.8, bone=True))
            out.append(ell("body", lx - 1, cy, 4.2, 2.8 * sq + 0.4))
            out.append(ell("body", lx + 2, cy - 1.2, 2.6, 2.2 * sq + 0.3))
            if p["throat"]:
                out.append(ell("belly", lx + 3.6, cy + 0.8, 1.6 + p["throat"], 1.4 + p["throat"]))
            else:
                out.append(cap("belly", lx - 0.5, cy + 1.6, lx + 3.0, cy + 0.9, 0.7, d=True, t=1))
                out += [px("body", lx - 2.0, cy - 1.2, d=True, t=3), px("body", lx - 0.2, cy - 0.2, d=True, t=0)]
            out.append(cap("body", lx + 2, cy + 1, lx + 3, -p["hop"] - 0.5, 0.9, 0.7))
            if p["eyes"]:
                out += [ell("body", lx + 2.5, cy - 3, 1.4, 1.2), dot(s, lx + 2.5, cy - 3)]
        else:
            for sg in (-1, 1):
                out.append(cap("body", sg * 3, cy, sg * (5 + st * 0.5), -p["hop"] - 0.5 - max(0, st) * 1.5, 1.5, 0.9, bone=sg > 0))
            out.append(ell("body", 0, cy + ly * 0, 4.4, 3.0 * sq + 0.3))
            if not back:
                out.append(ell("belly", 0, cy + 1.3, 1.8 + p["throat"], 1.2 + p["throat"], d=p["throat"] == 0, t=1))
            for sg in (-1, 1):
                out.append(ell("body", sg * 2.4, cy - 2.6 * sq, 1.5, 1.4, edge=True))
                if not back and p["eyes"]:
                    out.append(dot(s, sg * 2.4 - 0.3, cy - 2.8 * sq))
        return out

    if kind == "rat" and side:
        cy = -4.2 * sq - lift
        w = st * 0.7
        for a, b in (((lx - 3.5, cy + 1.5), (lx - 5.2, cy + 2.8)), ((lx - 5.2, cy + 2.8), (lx - 6.4, cy + 1.2 + w)),
                     ((lx - 6.4, cy + 1.2 + w), (lx - 6.0, cy - 1.8 + w))):
            out.append(line("skin", a[0], a[1], b[0], b[1], t=2))
        out.append(ell("body", lx - 1.6, cy - 0.4, 3.2, 3.4 * sq + 0.2))                  # arched haunch
        out.append(cap("body", lx - 0.8, cy + 0.4, lx + 1.8, cy + 0.8, 2.6, 2.0))
        for x0, ph in ((-2.4, st), (1.6, -st)):
            fx_ = lx + x0 + ph * 1.5
            out.append(line("body", lx + x0, cy + 2.2, fx_, -max(0, ph) - 1.0, bone=True, t=1))
            out.append(line("skin", fx_, -max(0, ph) - 0.5, fx_ + 1.2, -max(0, ph) - 0.5, t=2))
        hx, hy = lx + 2.8 + hdx * 0.8, cy + 0.4 + hdy
        out.append(poly("body", [(hx - 1.5, hy - 2.0), (hx + 1.0, hy - 1.8), (hx + 4.4, hy + 0.8), (hx + 4.0, hy + 1.8),
                                 (hx - 1.0, hy + 2.0)], edge=True))
        out.append(ell("body", hx - 1.0, hy - 2.8, 1.5, 1.6, edge=True))
        out.append(px("skin", hx - 1.0, hy - 2.7, d=True, t=2))
        out.append(px("skin", hx + 4.2, hy + 0.9, d=True, t=2))
        if p["mouth"]:
            out += [line("skin", hx + 1.5, hy + 2.6, hx + 3.5, hy + 3.0, t=1), px("beak", hx + 3.6, hy + 2.0, d=True, t=3)]
        if p["eyes"]:
            out.append(px("eye", hx + 1.0, hy - 0.4, d=True, t=3, eye=True))
        return out

    rabbit = kind == "rabbit"
    cy = -(3.6 if rabbit else 3.2) * sq - lift + ly
    if side:
        tail_x = lx - 4.0
        if not rabbit:
            out.append(line("skin", tail_x + 1, cy + 1, tail_x - 1, cy + 0.5 + st))
            out.append(line("skin", tail_x - 1, cy + 0.5 + st, tail_x - 2, cy - 1.5 + st))
        for x0, ph in ((-3, -st), (1.5, st)):
            out.append(cap("body", lx + x0, cy + 1, lx + x0 + ph * 1.8, -max(0, ph) - p["hop"] - 0.5, 1.0, 0.7))
        out.append(ell("body", lx - 1.2, cy - (0.4 if rabbit else 0), 4.0, (3.0 if rabbit else 2.7) * sq + 0.4))
        if rabbit:
            out.append(ell("belly", tail_x, cy - 0.5, 1.4, 1.4))
        for x0, ph in ((-2, st), (2.5, -st)):
            out.append(cap("body", lx + x0, cy + 1.4, lx + x0 + ph * 1.8, -max(0, ph) - p["hop"] - 0.5, 1.0, 0.7, bone=True))
        out.append(ell("belly", lx - 0.5, cy + 1.8, 2.4, 0.9, d=True, t=2))
        hx, hy = lx + 3.0 + hdx, cy - (1.6 if rabbit else 0.2) + hdy
        if rabbit:
            out.append(cap("body", hx - 1, hy - 1.5, hx - 3 - st * 0.5, hy - 5.5, 0.9, 1.0))
            out.append(cap("skin", hx, hy - 1.5, hx - 1 - st * 0.5, hy - 6, 0.9, 0.8))
        else:
            out.append(ell("skin", hx - 1.2, hy - 2.2, 1.3, 1.3))
        out.append(ell("body", hx, hy, 2.5, 2.2, edge=True))
        out.append(cap("body", hx + 1, hy + 0.4, hx + (2.2 if rabbit else 3.6), hy + 0.9, 1.3, 0.6))
        out.append(px("skin", hx + (2.4 if rabbit else 4.0), hy + 0.5 - (0.8 if p["mouth"] else 0), d=not (not rabbit), t=1))
        if p["mouth"]:
            out.append(px("eye", hx + 2.5, hy + 2.0, d=True, t=0))
        if p["eyes"]:
            out.append(dot(s, hx + 0.6, hy - 0.6))
        return out

    hy = (cy + 0.4 + hdy * 0.6) if not back else (cy - 3.2 + hdy * 0.4)
    for sg in (-1, 1):
        out.append(cap("body", sg * 2.5, cy + 1, sg * 3, -max(0, st * sg) - p["hop"] - 0.5, 1.2, 0.8, bone=sg > 0))

    def head():
        o = []
        if rabbit:
            for sg in (-1, 1):
                o.append(cap("body", sg * 1.2, hy - 1.5, sg * 2.2, hy - 6, 0.9, 1.0))
                if not back:
                    o.append(line("skin", sg * 1.3, hy - 2.5, sg * 1.9, hy - 5, d=True, t=1))
        else:
            for sg in (-1, 1):
                o.append(ell("skin", sg * 2.4, hy - 1.8, 1.4, 1.4))
        o.append(ell("body", 0, hy, 2.8, 2.5, edge=True))
        if not back:
            o.append(ell("belly", 0, hy + 1.3, 1.5, 1.0, d=True, t=2))
            o.append(px("skin", -0.5, hy + 1.0, d=True, t=2))
            if p["mouth"]:
                o.append(px("eye", -0.5, hy + 2.2, d=True, t=0))
            if p["eyes"]:
                o += [dot(s, -2, hy - 0.4), dot(s, 1.2, hy - 0.4)]
        return o

    if back:
        out += head()
        out.append(ell("body", 0, cy - 0.2, 3.6, 3.2 * sq + 0.3, edge=True))
        if rabbit:
            out.append(ell("belly", 0, cy + 1.4, 1.5, 1.4, edge=True))
        else:
            out.append(line("skin", 0, cy + 2, st, cy + 3.5))
            out.append(line("skin", st, cy + 3.5, st + 2, -0.5 - p["hop"]))
    else:
        out.append(ell("body", 0, cy - 1.2, 3.4, 3.0 * sq + 0.3))
        out += head()
    return out


# ------------------------------------------------------------------------------------------- bird

def bird(s, d, p):
    kind = s["params"]["kind"]
    flat, st = p["flat"], p["step"]
    chick = kind == "chicken"
    song = kind == "songbird"
    rx, ry = {"crow": (3.6, 2.8), "songbird": (2.8, 2.4), "chicken": (4.0, 3.4)}[kind]
    leg = 2.0 if not chick else 2.6
    lift = p["hop"] + p["bob"]
    cy = -(leg * (1 - flat) + ry * (1 - flat * 0.5)) - lift
    hdx, hdy = p["head"]
    wing = p["wing"]
    side = d == "right"
    back = d == "up"
    lx = p["lunge"] if side else 0
    ly = p["lunge"] * (-0.5 if back else 0.5) if not side else 0
    cy += ly
    out = []

    def legs(xs):
        o = []
        for x, ph in xs:
            if p["hop"] < 2 and flat < 0.6:
                o.append(line("beak", x, cy + ry - 0.5, x + ph * 1.2, -max(0, ph) - p["hop"] - 0.5))
        return o

    if side:
        out += legs([(lx - 1, -st), (lx + 1, st)])
        out.append(tri("wing", (lx - rx + 1, cy - 1), (lx - rx - 3.5, cy - (3.5 if chick else 1.2)), (lx - rx + 0.5, cy + 1.5)))
        out.append(tri("wing", (lx - rx + 1, cy), (lx - rx - 3, cy + (-1 if chick else 1.4)), (lx - rx + 0.5, cy + 1.8)))
        out.append(ell("body", lx, cy, rx, ry * (1 - flat * 0.4)))
        if song:
            out.append(ell("belly", lx + 0.8, cy + 0.9, 2.0, 1.3, d=True, t=2))
        hx, hy = lx + rx * 0.75 + hdx, cy - ry * 0.85 + hdy
        out.append(cap("body", lx + rx * 0.4, cy - 0.5, hx, hy, 1.5, 1.4))
        if chick:
            out.append(ell("comb", hx - 0.3, hy - 2.2, 1.3, 1.1))
            out.append(px("comb", hx + 1.2, hy + 1.8))
        out.append(ell("body", hx, hy, 1.9, 1.8))
        bl = 3.0 if kind == "crow" else 1.8
        out.append(tri("beak", (hx + 1.4, hy - 1.0), (hx + 1.6 + bl, hy + (0.3 if not p["mouth"] else -0.6)), (hx + 1.4, hy + 0.9)))
        if p["mouth"]:
            out.append(line("beak", hx + 1.5, hy + 1.2, hx + 1.5 + bl * 0.7, hy + 1.8))
        if p["eyes"]:
            out.append(dot(s, hx + 0.3, hy - 0.6))
        wx, wy = lx - 0.5, cy - 0.5
        if wing:
            out.append(poly("wing", [(wx + 2, wy), (wx - 1, wy - wing * 5), (wx - 4, wy - wing * 3), (wx - 2.5, wy + 1)], edge=True))
        else:
            out.append(ell("wing", wx - 0.3, wy + 0.4, rx * 0.65, ry * 0.5, edge=True, bone=True))
            out += [line("wing", wx - 2.2, wy + 0.2, wx + 0.5, wy + 1.2, d=True, t=0),
                    px("wing", wx - 0.5, wy - 0.4, d=True, t=3)]
        return out

    out += legs([(-1.5, -st), (1.5, st)])
    hy = cy - ry * 0.8 + hdy * 0.7
    for sg in (-1, 1):
        if wing:
            out.append(poly("wing", [(sg * 1.5, cy - 1.5), (sg * 7, cy - wing * 4.5), (sg * 5.5, cy - wing * 2 + 1.5), (sg * 1.5, cy + 1.5)], bone=sg > 0))

    def head():
        o = []
        if chick:
            o.append(ell("comb", 0, hy - 2.3, 1.0, 1.3))
        o.append(ell("body", 0, hy, 2.2, 2.1, edge=True))
        if not back:
            o.append(tri("beak", (-1.2, hy + 0.2), (1.2, hy + 0.2), (0, hy + (3.2 if p["mouth"] else 2.2))))
            if chick:
                o.append(px("comb", -0.5, hy + 3.0))
            if p["eyes"]:
                o += [dot(s, -1.8, hy - 0.5), dot(s, 1.0, hy - 0.5)]
        return o

    if back:
        out += head()
    out.append(ell("body", 0, cy, rx * 0.88, ry * (1 - flat * 0.4), edge=back))
    if not wing:
        for sg in (-1, 1):
            out.append(ell("wing", sg * rx * 0.72, cy + 0.3, 1.2, ry * 0.7, edge=True, bone=sg > 0))
    if back:
        out.append(tri("wing", (-2, cy + 0.5), (2, cy + 0.5), (0, cy + ry + (2 if not chick else 0.5)), edge=True))
    else:
        if song:
            out.append(ell("belly", 0, cy + 0.8, 1.7, 1.6, d=True, t=2))
        out += head()
    return out


# ------------------------------------------------------------------------------------------- winged (bat)

def winged(s, d, p):
    flat, wing = p["flat"], p["wing"]
    cy = -7.0 - p["hop"] - p["bob"] + flat * 4.5
    side = d == "right"
    back = d == "up"
    lx = p["lunge"] if side else 0
    cy += (p["lunge"] * (-0.5 if back else 0.5)) if not side else 0
    tip = cy - wing * 4.0 + flat * 3.0
    out = []
    if side:
        out.append(poly("wing", [(lx, cy), (lx - 3, tip - 1), (lx - 6, tip + 1), (lx - 4, cy + 1), (lx - 1, cy + 1.5)]))
        out.append(ell("body", lx, cy + 0.5, 2.6, 2.8))
        hx, hy = lx + 2.2 + p["head"][0], cy - 1.5 + p["head"][1]
        out.append(tri("body", (hx - 1.6, hy - 0.8), (hx - 1.4, hy - 4.5), (hx + 0.4, hy - 1.6)))
        out.append(ell("body", hx, hy, 2.2, 2.1, edge=True))
        if p["mouth"]:
            out.append(px("eye", hx + 1.2, hy + 1.2, d=True, t=0))
        if p["eyes"]:
            out.append(dot(s, hx + 0.6, hy - 0.5))
        out.append(poly("wing", [(lx + 1, cy), (lx - 1.5, tip - 1.5), (lx - 5, tip + 1.5), (lx - 3, tip + 2.5),
                                 (lx - 3.5, cy + 2.5), (lx - 1.5, cy + 1.2), (lx - 0.5, cy + 3), (lx + 1, cy + 1.5)],
                        edge=True, bone=True))
        out.append(line("body", lx + 1, cy, lx - 4.5, tip + 1.2, d=True, t=2))
        out.append(line("body", lx + 1, cy, lx - 1.5, tip - 1, d=True, t=2))
    else:
        for sg in (-1, 1):
            out.append(poly("wing", [(sg * 1.5, cy - 1), (sg * 4.2, tip - 2), (sg * 7.8, tip - 0.5), (sg * 7.0, tip + 4),
                                     (sg * 5.6, tip + 2.2), (sg * 4.6, cy + 3), (sg * 3.2, cy + 0.8), (sg * 1.5, cy + 2.5)],
                            bone=sg > 0))
            out.append(line("body", sg * 4.2, tip - 2, sg * 5.6, tip + 2.2, d=True, t=1))
            out.append(line("body", sg * 1.0, cy + 3.5, sg * 1.2, cy + 5, t=1))
            out.append(line("body", sg * 1.5, cy - 1, sg * 4.5, tip - 1.5, d=True, t=1))
        out.append(ell("body", 0, cy + 1, 2.4, 2.8, edge=True))
        hy = cy - 1.5 + p["head"][1] * 0.6
        for sg in (-1, 1):
            out.append(tri("body", (sg * 0.5, hy - 1.2), (sg * 2.6, hy - 4.5), (sg * 2.4, hy)))
        out.append(ell("body", 0, hy, 2.5, 2.2, edge=True))
        if not back:
            if p["eyes"]:
                out += [dot(s, -1.8, hy - 0.4), dot(s, 1.0, hy - 0.4)]
            if p["mouth"]:
                out.append(ell("eye", 0, hy + 1.4, 1.1, 0.8, d=True, t=0))
            out += [px("beak", -1.2, hy + 1.5, d=True, t=3), px("beak", 0.6, hy + 1.5, d=True, t=3)]   # fangs
    return out


# ------------------------------------------------------------------------------------------- arachnid

def arachnid(s, d, p):
    flat, st = p["flat"], p["step"]
    cy = -6.0 - p["hop"] - p["bob"] + flat * 3.0
    side = d == "right"
    back = d == "up"
    lx = p["lunge"] if side else 0
    ly = (p["lunge"] * (-0.5 if back else 0.5)) if not side else 0
    cy += ly
    out = []

    def leg(ax, ay, kx, ky, fx, fy, role="leg", bone=False):
        return [cap(role, ax, ay, kx, ky, 0.9, 0.7, bone=bone), line(role, kx, ky, fx, fy, bone=bone),
                px(role, kx, ky, d=True, t=3)]

    curl = 1 - flat * 0.5
    if side:
        for i, (reach, ph) in enumerate(((-9, st), (-5, -st), (5, st), (9, -st))):
            up = max(0, ph) * 1.5
            out += leg(lx + reach * 0.2, cy, lx + reach * 0.75 * curl, cy - 5 + flat * 7, lx + (reach + ph) * curl, -1 - up - p["hop"], "leg")
        out.append(ell("body", lx - 4, cy - 0.5, 4.8, 4.0 - flat))
        out.append(ell("mark", lx - 5, cy - 2.2, 2.0, 1.2, d=True, t=2))
        out += [px("mark", lx - 6.5, cy + 0.2, d=True, t=1), px("mark", lx - 3.5, cy + 0.6, d=True, t=1),
                px("leg", lx - 6, cy - 3, d=True, t=3)]
        out.append(ell("body", lx + 2.5 + p["head"][0], cy + 0.5 + p["head"][1], 3.0, 2.6, edge=True))
        for i, (reach, ph) in enumerate(((-7, -st), (-2, st), (6, -st), (10, st))):
            up = max(0, ph) * 1.5
            out += leg(lx + reach * 0.15, cy + 1, lx + reach * 0.7 * curl, cy - 3 + flat * 6, lx + (reach + ph) * curl, -0.5 - up - p["hop"], "leg", i > 1)
        hx, hy = lx + 3.8 + p["head"][0], cy + p["head"][1]
        if p["eyes"]:
            out += [dot(s, hx, hy - 0.5), dot(s, hx + 1.5, hy + 0.3)]
        out.append(line("leg", hx + 1, hy + 2, hx + 2 + (1 if p["mouth"] else 0), hy + 3.5))
        out.append(px("beak", hx + 2 + (1 if p["mouth"] else 0), hy + 4, d=True, t=3))
    else:
        for sg in (-1, 1):
            for i, (dx_, dy_) in enumerate(((8.5, -6), (10.5, -2), (10.5, 2), (8, 5))):
                ph = st * (1 if (i + (sg > 0)) % 2 == 0 else -1)
                out += leg(sg * 2, cy + i - 1, sg * dx_ * 0.7 * curl, cy + dy_ * 0.5 - 4 + flat * 5,
                           sg * dx_ * curl, min(-0.5, cy + dy_ + 3 - max(0, ph) * 1.5), "leg", sg > 0 and i > 1)
        front_y = cy - 3.5 if back else cy + 2.5
        rear_y = cy + 1.5 if back else cy - 2.5

        def thorax():
            o = [ell("body", 0, front_y, 3.2, 2.8, edge=True)]
            if not back:
                if p["eyes"]:
                    o += [dot(s, -2, front_y - 0.5), dot(s, 1.2, front_y - 0.5), dot(s, -0.9, front_y + 0.5), dot(s, 0.2, front_y + 0.5)]
                for sg in (-1, 1):
                    o.append(line("leg", sg * 1, front_y + 2, sg * (1 + (1.5 if p["mouth"] else 0)), front_y + 4))
            return o

        def abdomen():
            return [ell("body", 0, rear_y, 4.6, 4.2 - flat, edge=True),
                    tri("mark", (-1.8, rear_y - 2), (1.8, rear_y - 2), (0, rear_y + 0.5), d=True, t=2),
                    tri("mark", (-1.4, rear_y + 2.4), (1.4, rear_y + 2.4), (0, rear_y), d=True, t=1)]

        out += (thorax() + abdomen()) if back else (abdomen() + thorax())
    return out


def wraith(s, d, p):
    """A floating hooded shroud: no legs, ragged tails, two cold eyes."""
    flat = p["flat"]
    cy = -17.0 - p["bob"] - p["hop"] + flat * 11
    side, back = d == "right", d == "up"
    lx = p["lunge"] if side else 0
    cy += 0 if side else p["lunge"] * (-0.5 if back else 0.5)
    sway = p["step"] * 1.5
    w = 5.0 + flat * 2
    low = min(-3.0, cy + 13)
    out = []
    for sg in (-1, 1):                                  # arms
        reach = 5 + (p["lunge"] if p["mouth"] else 0)
        ax = lx + (reach if side else sg * (w + 2))
        out.append(cap("body", lx + sg * 2, cy + 3, ax, cy + 6 - (4 if p["mouth"] else 0) + sg, 1.6, 0.8))
        out.append(px("skin", ax, cy + 6 - (4 if p["mouth"] else 0) + sg))
        if side:
            break
    out.append(poly("body", [(lx - w * 0.6, cy), (lx + w * 0.6, cy), (lx + w, low - 3), (lx + w * 0.5 + sway, low + 2),
                             (lx + w * 0.15, low - 2), (lx - sway * 0.5, low + 3), (lx - w * 0.35, low - 2),
                             (lx - w * 0.75 + sway, low + 1), (lx - w, low - 4)]))
    hx, hy = lx + (1.0 if side else 0) + p["head"][0], cy - 1 + p["head"][1]
    out.append(ell("body", hx, hy, 4.2, 4.4, edge=True))
    if not back:
        fx = hx + (1.2 if side else 0)
        out.append(ell("dark", fx, hy + 0.8, 2.2 if side else 2.8, 2.9, d=True, t=0))
        if p["eyes"]:
            out += [eye(fx + 0.4, hy)] if side else [eye(fx - 1.6, hy), eye(fx + 1.0, hy)]
        if p["mouth"]:
            out.append(px("skin", fx - 0.3, hy + 2.4, d=True, t=1))
    return out


FAMILIES = {"wraith": wraith, "blob": blob, "quadruped": quadruped, "critter": critter, "bird": bird, "winged": winged, "arachnid": arachnid}


# ------------------------------------------------------------------------------------------- clips

def base_pose() -> dict:
    return {"bob": 0.0, "step": 0.0, "hop": 0.0, "lunge": 0.0, "head": (0.0, 0.0), "squash": 0.0, "mouth": False,
            "wing": 0.0, "flat": 0.0, "eyes": True, "throat": 0.0}


def _frames(**tracks) -> list[dict]:
    n = len(next(iter(tracks.values())))
    out = []
    for i in range(n):
        p = base_pose()
        for k, v in tracks.items():
            p[k] = v[i]
        out.append(p)
    return out


def clips_for(sp: dict) -> dict[str, dict]:
    """{clip: {fps, loop, hit: [..], events: [(f, name)], poses: [pose per frame]}} for one species."""
    rig = sp["rig"]
    kind = sp["params"].get("kind", "")
    blobby, flyer = rig == "blob", rig in ("winged", "wraith")
    hop_gait = kind in ("rabbit", "frog", "songbird")

    def C(fps, loop, poses, hit=(), events=()):
        return {"fps": fps, "loop": loop, "poses": poses, "hit": list(hit), "events": list(events)}

    out: dict[str, dict] = {}
    # idle
    if blobby:
        idle = _frames(squash=[0, 0.5, 1.0, 0.5])
    elif flyer:
        idle = _frames(wing=[1.0, 0.2, -0.7, 0.2], bob=[0, 0.5, 1.5, 0.5])
    elif kind == "frog":
        idle = _frames(throat=[0, 0, 0.5, 0], bob=[0, 0, 0, 0])
    else:
        idle = _frames(bob=[0, 0, 1, 1], head=[(0, 0), (0, 0), (0, 0), (0, 0)])
    out["idle"] = C(4, True, idle)

    # move
    def move(fps, fast):
        k = 1.5 if fast else 1.0
        ph = [1.0, 0.5, -0.5, -1.0, -0.5, 0.5]
        if blobby:
            poses = _frames(squash=[0.9, -1.2, -1.0, 0.0, 0.8, 0.4], hop=[0, 2, 4, 3, 0, 0])
        elif flyer:
            poses = _frames(wing=[1.0, 0.5, -0.3, -1.0, -0.3, 0.5], bob=[0, 0, 1, 2, 1, 0])
        elif hop_gait:
            poses = _frames(step=[0, -1.0, -1.0, 0.5, 1.0, 0], hop=[0, 1 * k, 3 * k, 2 * k, 0, 0],
                            wing=[0, 0.8, -0.6, 0.8, 0, 0] if kind == "songbird" else [0] * 6)
        else:
            poses = _frames(step=[v * min(1.0, k) for v in ph], bob=[0, 1, 0, 0, 1, 0],
                            head=[(1.0 if fast else 0.0, 1.0 if fast else 0.0)] * 6,
                            wing=[0.6, 0, -0.4, 0.6, 0, -0.4] if (fast and rig == "bird") else [0] * 6)
        events = [] if flyer else [(0, "footstep"), (3, "footstep")]
        if blobby or hop_gait:
            events = [(4, "footstep")]
        return C(fps, True, poses, events=events)

    out["move"] = move(10 if rig in ("critter", "arachnid", "winged") else 8, False)
    # attack
    if sp["hostile"] or True:
        if blobby:
            atk = _frames(squash=[1.0, -1.2, 0.5, 0.3], lunge=[-1, 2, 3, 1], hop=[0, 3, 0, 0], mouth=[False, True, True, False])
        elif flyer:
            atk = _frames(wing=[1.0, 0.5, -1.0, 0.2], lunge=[-1, 1, 3, 1], head=[(0, -1), (1, 0), (1, 1), (0, 0)], mouth=[False, True, True, False])
        else:
            atk = _frames(lunge=[-1, 1, 3, 1], head=[(-1, -1), (0, -1), (2, 1), (1, 0)], mouth=[False, True, True, False],
                          step=[0, 0.5, -0.5, 0])
        out["attack"] = C(14, False, atk, hit=[2])
    out["hurt"] = C(10, False, _frames(lunge=[-2, -1], head=[(-1, -1), (-1, 0)], squash=[1.5, 0.5], eyes=[False, True], mouth=[True, False]))
    out["death"] = C(8, False, _frames(flat=[0.1, 0.35, 0.65, 0.9, 1.0], squash=[0.3, 0.4, 0.3, 0.2, 0.2], head=[(-1, -1), (-1, 0), (0, 1), (0, 2), (0, 3)],
                                       eyes=[True, False, False, False, False], mouth=[True, True, False, False, False],
                                       wing=[0.8, 0.4, 0, -0.5, -0.7]))

    for name in sp.get("specials", []):
        if name == "squish":
            c = C(8, False, _frames(squash=[0.5, 0.9, 1.1, 0.0, -1.2, 0.0]))
        elif name == "swoop":
            c = C(12, False, _frames(wing=[1.0, 1.0, -0.2, -1.0, 0.5, 1.0], bob=[2, 1, -3, -4, -1, 1], lunge=[-2, 0, 2, 3, 2, 0],
                                     mouth=[False, False, True, True, False, False]), hit=[3])
        elif name == "howl":
            c = C(6, False, _frames(head=[(0, 0), (-1, -2), (-2, -3), (-2, -3), (-1, -1)], mouth=[False, True, True, True, False]),
                  events=[(2, "howl")])
        elif name == "pounce":
            c = C(12, False, _frames(bob=[-2, 1, 2, 0, -1], hop=[0, 3, 4, 1, 0], lunge=[-2, 0, 2, 3, 1], step=[0, 1, 1, -0.5, 0],
                                     mouth=[False, True, True, True, False]), hit=[3])
        elif name == "charge":
            c = C(12, True, _frames(step=[1.0, 0.3, -1.0, -0.3], bob=[0, 1, 0, 1], head=[(2, 2), (2, 3), (2, 2), (2, 3)]),
                  hit=[0], events=[(0, "footstep"), (2, "footstep")])
        elif name == "web_spit":
            c = C(10, False, _frames(head=[(-1, 0), (-1, -2), (2, 0), (0, 0)], bob=[0, 1, -1, 0], mouth=[False, True, True, False]),
                  hit=[2])
        elif name == "dive":
            c = C(12, False, _frames(hop=[4, 5, 2, 0, 1], wing=[1.0, 1.0, -1.0, -0.5, 0.5], lunge=[-2, -1, 2, 3, 1],
                                     head=[(0, 0), (1, 1), (1, 2), (1, 1), (0, 0)], mouth=[False, True, True, True, False]), hit=[3])
        elif name in ("graze", "peck"):
            drop = 2 + sp["params"].get("leg", 4) + sp["params"].get("neck", 0) if rig == "quadruped" else (4 if rig == "bird" else 2)
            if name == "graze":
                c = C(4, True, _frames(head=[(1, drop * 0.7), (1, drop * 0.8), (1, drop * 0.8 - 1), (1, drop * 0.8)],
                                       mouth=[False, False, True, False]))
            else:
                c = C(8, True, _frames(head=[(0, 0), (1, drop), (0, 1), (1, drop)], mouth=[False, True, False, True]))
        elif name == "flee":
            c = move(14, True)
        elif name == "wail":
            c = C(8, False, _frames(bob=[0, 2, 3, 3, 1], head=[(0, 0), (0, -1), (0, -2), (0, -2), (0, 0)],
                                    mouth=[False, True, True, True, False]), hit=[2])
        elif name == "croak":
            c = C(6, False, _frames(throat=[0.5, 1.5, 2.0, 0.5], mouth=[False, True, True, False]), events=[(2, "croak")])
        else:
            raise ValueError(f"{sp['id']}: unknown special '{name}'")
        out[name] = c
    return out
