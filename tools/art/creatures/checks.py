"""checks.py — Step 20 creature checks on the committed manifests and atlases (no re-rendering): every species and
variant has every clip x direction with the right frame count / fps, hit frames on attacks, corpse + decay stages,
no orphan pixels, feet jitter <= 1 px on idle loops. Palette adherence is tools/art/validate.py; frame bounds are
enforced by the generator itself.

    python tools\\art\\creatures\\checks.py
"""
from __future__ import annotations

import json
import sys
from pathlib import Path

import numpy as np
from PIL import Image

ART = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ART))
sys.path.insert(0, str(ART.parent))

from creatures import families as F  # noqa: E402
from rig import raster as R  # noqa: E402
from sets import creatures as S  # noqa: E402

DATA = ART.parents[1] / "datafiles"
REQUIRED = {"idle": (2, 4, 4, 4), "move": (4, 6, 8, 10), "attack": (4, 4, 14, 14), "hurt": (2, 2, 10, 10),
            "death": (5, 5, 8, 8)}


def run() -> int:
    errs: list[str] = []
    frames: dict[str, np.ndarray] = {}
    anims: dict[str, dict] = {}
    for meta in S.SETS:
        path = DATA / "art" / f"{meta['name']}_manifest.json"
        if not path.exists():
            errs.append(f"{path.name} :: missing (run gen_monsters.py)")
            continue
        man = json.loads(path.read_text(encoding="utf-8-sig"))
        pages = [np.asarray(Image.open(DATA / p["file"]).convert("RGBA")) for p in man["pages"]]
        for f in man["frames"]:
            frames[f["key"]] = pages[f["page"]][f["y"]:f["y"] + f["h"], f["x"]:f["x"] + f["w"]]
        anims.update({a["key"]: a for a in man["animations"]})
    for sp in S.species():
        clips = S.clips_of(sp)
        for name, (lo, hi, flo, fhi) in REQUIRED.items():
            c = clips.get(name)
            if c is None or not lo <= len(c["poses"]) <= hi or not flo <= c["fps"] <= fhi:
                errs.append(f"{sp['id']} :: {name} :: missing or wrong frame count / fps")
        for variant in S.variants_of(sp):
            aid = S.art_id(sp, variant)
            rises = variant == "undead" or "rise" in sp.get("also", [])
            names = sorted(clips) + (["rise"] if rises else [])
            for clip in names:
                for d in S.DIRS:
                    where = f"{aid} :: {clip} :: {d}"
                    a = anims.get(f"creature/{aid}/{clip}_{d}")
                    if a is None:
                        errs.append(f"{where} :: animation missing")
                        continue
                    want = 5 if clip == "rise" else len(clips[clip]["poses"])
                    if len(a["frames"]) != want or any(k not in frames for k in a["frames"]):
                        errs.append(f"{where} :: expected {want} frames")
                        continue
                    if clip == "attack" and not a["hit_frames"]:
                        errs.append(f"{where} :: no hit frame")
                    arrs = [frames[k][:, :, 3] == 255 for k in a["frames"]]
                    if any(R.orphans(m).any() for m in arrs):
                        errs.append(f"{where} :: orphan pixel")
                    if clip == "idle" and sp["rig"] not in ("winged", "arachnid", "wraith"):
                        low = [int(np.nonzero(m.any(axis=1))[0].max()) for m in arrs]
                        if max(low) - min(low) > 1:
                            errs.append(f"{where} :: feet jitter {max(low) - min(low)} px")
            for stage in ("fresh", "rotting", "bones"):
                if f"creature/{aid}/corpse_{stage}" not in frames:
                    errs.append(f"{aid} :: corpse_{stage} :: missing")
    for e in errs[:60]:
        print("ERROR", e)
    print(f"creature checks: {len(frames)} frames, {len(errs)} errors")
    return len(errs)


if __name__ == "__main__":
    sys.exit(1 if run() else 0)
