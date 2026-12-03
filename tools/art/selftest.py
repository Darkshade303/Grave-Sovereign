"""selftest.py — Python art pipeline selftests (Step 05).

Usage: python tools\\art\\selftest.py   ->  `art selftest: N passed, M failed`, exit 1 on failure.
Covers: planted off-palette pixel, semi-transparent pixel, tint-grey exception, packer (no overlap, gutter,
<= 2048, multi-page), determinism (same seed -> same SHA-256, other seed -> other pixels), the preload budget gate
(planted oversized set), palette/Bible sync, manifest validator (duplicate key, variants, mirror, anchors).
Builds go to a temporary folder: datafiles/ is never touched.
"""
from __future__ import annotations

import copy
import json
import sys
import tempfile
import traceback
from pathlib import Path

import numpy as np

ART_DIR = Path(__file__).resolve().parent
sys.path.insert(0, str(ART_DIR))
sys.path.insert(0, str(ART_DIR.parent))

import build  # noqa: E402
from atlas import GUTTER, Frame, pack  # noqa: E402
from canvas import Canvas, rect  # noqa: E402
from palette import BIBLE_PATH, bible_tables, check_bible_sync, load_palette  # noqa: E402
from validate import Report, check_pixels, check_size, validate_manifest_doc  # noqa: E402

PAL = load_palette()
RESULTS: list[tuple[str, bool, str]] = []


def case(fn):
    try:
        fn()
        RESULTS.append((fn.__name__, True, ""))
    except AssertionError as ex:
        RESULTS.append((fn.__name__, False, str(ex) or "assertion failed"))
    except Exception:                                     # noqa: BLE001 — report any crash as a failure
        RESULTS.append((fn.__name__, False, traceback.format_exc(limit=3)))
    return fn


@case
def off_palette_pixel_is_caught():
    cv = Canvas.new(16, 16)
    rect(cv, 0, 0, 16, 16, PAL.idx("green_2"))
    rgba = cv.to_rgba(PAL)
    assert check_pixels(rgba, PAL, False) is None, "clean tile should pass"
    rgba[5, 7] = (1, 2, 3, 255)                           # planted
    msg = check_pixels(rgba, PAL, False)
    assert msg and "off-palette pixel at (7,5)" in msg, f"planted pixel not reported: {msg}"


@case
def alpha_and_tint_rules():
    rgba = Canvas.new(4, 4).to_rgba(PAL)
    rgba[1, 1] = (*PAL.rgb[3], 128)
    assert "semi-transparent" in (check_pixels(rgba, PAL, False) or ""), "half alpha must fail"
    t = Canvas.new(4, 4, tint=True)
    rect(t, 0, 0, 4, 4, len(PAL.tint_grey) - 1)
    assert check_pixels(t.to_rgba(PAL), PAL, True) is None, "tint-grey pixels allowed on a tint frame"
    assert check_pixels(t.to_rgba(PAL), PAL, False) is not None, "tint-grey white is not a palette colour"
    c = Canvas.new(4, 4)
    rect(c, 0, 0, 4, 4, PAL.idx("red_2"))
    assert check_pixels(c.to_rgba(PAL), PAL, True) is not None, "palette colour on a tint frame must fail"


@case
def size_rules():
    assert check_size("tile/x/base", 16, 16) is None
    assert check_size("tile/x/base", 16, 17) is not None
    assert check_size("humanoid/x/walk_down_0", 16, 24) is None
    assert check_size("creature/x/idle_0", 100, 40) is not None
    assert check_size("icon/x/base", 24, 24) is None
    assert check_size("status/x/base", 12, 12) is None
    assert "unknown category" in (check_size("weird/x/y", 8, 8) or "")


@case
def packer_no_overlap_and_limits():
    rng = np.random.Generator(np.random.PCG64(99))
    frames = [Frame(f"fx/p/f_{i}", Canvas.new(int(rng.integers(4, 129)), int(rng.integers(4, 129))), 0, 0)
              for i in range(400)]
    placed, pages = pack(frames, max_page=512)
    assert len(pages) > 1, "expected several 512 pages"
    assert len(placed) == 400
    for pw, ph in pages:
        assert pw <= 512 and ph <= 512, "page too large"
    by_page: dict[int, list] = {}
    for p in placed:
        pw, ph = pages[p.page]
        assert p.x >= GUTTER and p.y >= GUTTER and p.x + p.w + GUTTER <= pw and p.y + p.h + GUTTER <= ph, "outside page/gutter"
        by_page.setdefault(p.page, []).append(p)
    for lst in by_page.values():
        for i, a in enumerate(lst):
            for b in lst[i + 1:]:
                sep = (a.x + a.w + GUTTER <= b.x or b.x + b.w + GUTTER <= a.x or
                       a.y + a.h + GUTTER <= b.y or b.y + b.h + GUTTER <= a.y)
                assert sep, f"{a.frame.key} and {b.frame.key} overlap or touch"
    big, bpages = pack([Frame("fx/q/a", Canvas.new(100, 100), 0, 0)])
    assert bpages == [(128, 128)], f"single small frame -> smallest square page, got {bpages}"
    # input order must not matter
    p2, _ = pack(list(reversed(frames)), max_page=512)
    assert [(p.frame.key, p.page, p.x, p.y) for p in placed] == [(p.frame.key, p.page, p.x, p.y) for p in p2]


@case
def determinism_same_seed_same_hash():
    with tempfile.TemporaryDirectory() as d1, tempfile.TemporaryDirectory() as d2, tempfile.TemporaryDirectory() as d3:
        h1 = build.run(["test", "test_lazy"], build.DEFAULT_SEED, out_art=Path(d1), out_preview=None, quiet=True)
        h2 = build.run(["test", "test_lazy"], build.DEFAULT_SEED, out_art=Path(d2), out_preview=None, quiet=True)
        assert h1 == h2, "same seed must give identical SHA-256"
        h3 = build.run(["test"], 7, out_art=Path(d3), out_preview=None, quiet=True)
        assert h3["art/test_atlas_0.png"] != h1["art/test_atlas_0.png"], "seed 7 must change the pixels"


@case
def per_asset_seed_is_independent():
    a = build.asset_seed(1009, "tile/test_dirt")
    assert a == build.asset_seed(1009, "tile/test_dirt")
    assert a != build.asset_seed(1009, "tile/test_sand")
    assert a != build.asset_seed(7, "tile/test_dirt")


@case
def oversized_preload_set_fails_budget():
    with tempfile.TemporaryDirectory() as d:
        try:
            build.run(["test"], build.DEFAULT_SEED, out_art=Path(d), out_preview=None, plant_oversized=True, quiet=True)
        except build.BuildError as ex:
            assert "preload budget exceeded" in str(ex), f"wrong message: {ex}"
            assert not any(Path(d).iterdir()), "nothing may be written when the gate fails"
            return
        raise AssertionError("oversized preload set did not fail the build")


@case
def palette_bible_sync():
    t, r = bible_tables(PAL)
    text = f"<!-- palette:begin -->\n{t}\n<!-- palette:end -->\n<!-- ramps:begin -->\n{r}\n<!-- ramps:end -->\n"
    assert check_bible_sync(PAL, text) == [], "generated tables must be in sync"
    bad = copy.deepcopy(PAL)
    bad.hexes[5] = "#123456"
    errs = check_bible_sync(bad, text)
    assert errs and "palette-mismatch" in errs[0], "changed colour must be reported"
    if BIBLE_PATH.exists():
        assert check_bible_sync(PAL, BIBLE_PATH.read_text(encoding="utf-8-sig")) == [], "docs/ART_BIBLE.md out of sync"


def _doc(frames, anims=None, vgroups=None):
    return {"schema": "art_manifest", "version": 1, "set": "t", "group": "t", "preload": True,
            "pages": [{"file": "art/t_atlas_0.png", "w": 64, "h": 64}], "frames": frames,
            "animations": anims or [], "tint_slots": ["cloth_primary"], "variant_groups": vgroups or {}, "tiles": {}}


def _fr(key, x=1, **kw):
    d = {"key": key, "page": 0, "x": x, "y": 1, "w": 16, "h": 16, "ox": 8, "oy": 15, "flip": False}
    d.update(kw)
    return d


@case
def manifest_validator_cases():
    rep = Report()
    validate_manifest_doc(_doc([_fr("tile/a/base"), _fr("tile/b/base", x=18)]), "ok", rep)
    assert not rep.errors, rep.errors
    rep = Report()
    validate_manifest_doc(_doc([_fr("tile/a/base"), _fr("tile/a/base", x=18)]), "dup", rep)
    assert any("duplicate key" in e for e in rep.errors), "duplicate key"
    rep = Report()
    vg = {"season": ["spring", "summer"]}
    validate_manifest_doc(_doc([_fr("tile/g/base", variant_group="season", variant="spring"),
                                _fr("tile/g/base", x=18, variant_group="season", variant="summer")], vgroups=vg), "var", rep)
    assert not rep.errors, f"same key across variants is allowed: {rep.errors}"
    rep = Report()
    validate_manifest_doc(_doc([_fr("fx/a/right", anchors={"head": [0, -40]}),
                                _fr("fx/a/left", flip=True, mirror_of="fx/a/nope", x=1)]), "mir", rep)
    assert any("anchor 'head'" in e for e in rep.errors), "anchor outside the frame"
    assert any("mirror_of 'fx/a/nope'" in e for e in rep.errors), "missing mirror source"
    rep = Report()
    validate_manifest_doc(_doc([_fr("fx/a/b_0"), _fr("fx/a/b_1", x=10)],
                               anims=[{"key": "fx/a/b", "frames": ["fx/a/b_0", "fx/a/zz"], "fps": 10, "loop": True,
                                       "hit_frames": [5], "events": []}]), "anim", rep)
    assert any("overlap" in e for e in rep.errors), "overlapping rects"
    assert any("'fx/a/zz' does not exist" in e for e in rep.errors), "missing anim frame"
    assert any("hit frame 5" in e for e in rep.errors), "hit frame out of range"


@case
def written_manifest_is_valid_json_without_timestamps():
    m = ART_DIR.parent.parent / "datafiles" / "art" / "test_manifest.json"
    if not m.exists():
        return
    text = m.read_text(encoding="utf-8")
    doc = json.loads(text)
    assert "time" not in text.lower() and "date" not in text.lower(), "no timestamps in outputs"
    assert doc["schema"] == "art_manifest"


def main() -> int:
    failed = [r for r in RESULTS if not r[1]]
    for name, ok, msg in RESULTS:
        print(f"{'PASS' if ok else 'FAIL'} {name}" + ("" if ok else f" :: {msg}"))
    print(f"art selftest: {len(RESULTS) - len(failed)} passed, {len(failed)} failed")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
