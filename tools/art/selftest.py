"""selftest.py — Python art pipeline selftests (Step 05).

Usage: python tools\\art\\selftest.py   ->  `art selftest: N passed, M failed`, exit 1 on failure.
Covers: planted off-palette pixel, semi-transparent pixel, tint-grey exception, packer (no overlap, gutter,
<= 2048, multi-page), determinism (same seed -> same SHA-256, other seed -> other pixels), the preload budget gate
(planted oversized set), palette/Bible sync, manifest validator (duplicate key, variants, mirror, anchors).
Step 07: blob-47 mask examples, terrain subset build (clean, deterministic, seed changes pixels not metadata),
planted off-palette terrain pixel, missing/mistyped metadata field, broken seam, missing overlay, border notch,
season-set equality, season remap scope, nature props (origin, canopy, animation, missing state/field),
cross-set duplicate animation / frame keys (the GML loader rule).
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


# ------------------------------------------------------------------------------------------- Step 07: terrain/nature

import blob47  # noqa: E402
import tile_checks  # noqa: E402
from sets import nature as NAT  # noqa: E402
from sets import terrain as TER  # noqa: E402

SUBSET = ["sand", "grass_lush", "shallow_water"]          # static + seasonal + animated (with foam)


def _built(mod, seed: int, **kw) -> list:
    """In-memory build of a module subset through the real packer + validators (build._package)."""
    outs = mod.build_sets(seed, PAL, lambda aid: build.asset_seed(seed, aid), **kw)
    return [build._package(o["set"], o["frames"], o.get("anims", []), PAL, seed, 0.0, o.get("tiles"),
                           o.get("variant_groups"), mod.__name__) for o in outs]


_CACHE: dict = {}


def _terrain(seed: int = build.DEFAULT_SEED) -> list:
    if seed not in _CACHE:
        _CACHE[seed] = _built(TER, seed, terrain_ids=SUBSET)
    return _CACHE[seed]


def _tile_errors(b, doc=None, arrays=None) -> list[str]:
    rep = Report()
    doc = doc if doc is not None else b.manifest
    arrays = arrays if arrays is not None else b.pages
    validate_manifest_doc(doc, b.name, rep, PAL, arrays)
    tile_checks.check_tiles_doc(doc, b.name, rep, arrays)
    return rep.errors


def _rect(doc: dict, key: str) -> dict:
    return next(f for f in doc["frames"] if f["key"] == key)


@case
def blob47_mask_examples():
    E, S, SE = blob47.E, blob47.S, blob47.SE
    assert E + S == 20 and blob47.reduce(E | S) == 20, "E+S must be 20"
    assert blob47.reduce(E | S | SE) == 28, "E+S+SE must be 28"
    assert blob47.reduce(S | SE) == 16, "S+SE without E: the corner bit must be dropped (16)"
    m2t = blob47.mask_to_tile()
    assert len(m2t) == 256 and len(set(m2t)) == 47 and len(blob47.tile_masks()) == 47
    assert m2t[S | SE] == m2t[S], "an unsupported corner bit must not change the tile"


@case
def terrain_subset_builds_clean_and_deterministic():
    a = _terrain()
    for b in a:
        assert not _tile_errors(b), f"{b.name}: {_tile_errors(b)[:3]}"
    again = _built(TER, build.DEFAULT_SEED, terrain_ids=SUBSET)
    assert [x.files for x in again] == [x.files for x in a], "same seed must give identical bytes"
    other = _terrain(7)
    k = "tile/sand/base_0"
    r1, r2 = _rect(a[1].manifest, k), _rect(other[1].manifest, k)
    t1 = a[1].pages[r1["page"]][r1["y"]:r1["y"] + 16, r1["x"]:r1["x"] + 16]
    t2 = other[1].pages[r2["page"]][r2["y"]:r2["y"] + 16, r2["x"]:r2["x"] + 16]
    assert not np.array_equal(t1, t2), "seed 7 must change the pixels"
    assert a[1].manifest["tiles"] == other[1].manifest["tiles"], "the seed must not change tile metadata"


@case
def terrain_planted_off_palette_pixel():
    b = _terrain()[1]
    arrays = [p.copy() for p in b.pages]
    r = _rect(b.manifest, "tile/grass_lush/base_3")
    arrays[r["page"]][r["y"] + 7, r["x"] + 7] = (1, 2, 3, 255)
    errs = _tile_errors(b, arrays=arrays)
    assert any("off-palette" in e for e in errs), f"planted pixel not reported: {errs[:3]}"


@case
def terrain_planted_missing_metadata_field():
    b = _terrain()[1]
    doc = copy.deepcopy(b.manifest)
    del doc["tiles"]["terrains"]["sand"]["footstep"]
    errs = _tile_errors(b, doc=doc)
    assert any("terrain sand" in e and "'footstep' missing" in e for e in errs), f"not reported: {errs[:3]}"
    doc = copy.deepcopy(b.manifest)
    doc["tiles"]["terrains"]["sand"]["water_depth"] = "deep"
    assert any("'water_depth' has type str" in e for e in _tile_errors(b, doc=doc)), "wrong type not reported"


@case
def terrain_planted_broken_seam():
    b = _terrain()[1]
    arrays = [p.copy() for p in b.pages]
    r = _rect(b.manifest, "tile/sand/base_2")
    ring = arrays[r["page"]][r["y"]:r["y"] + 16, r["x"]:r["x"] + 16]
    ring[0, 3:9] = (*PAL.rgb[PAL.idx("outline")], 255)    # dark dash on the top border of one variant
    errs = _tile_errors(b, arrays=arrays)
    assert any("base_2" in e and "border ring" in e for e in errs), f"seam break not reported: {errs[:3]}"
    # a seam shared by every variant (identical rings) must still fail the wrap test: a dark -> light ramp across
    # the tile is smooth inside but jumps at the wrap
    arrays = [p.copy() for p in b.pages]
    ramp = [PAL.rgb[PAL.idx(n)] for n in ("shade_1", "shade_2", "shade_3", "shade_4")]
    for v in range(8):
        r = _rect(b.manifest, f"tile/sand/base_{v}")
        for x in range(16):
            arrays[r["page"]][r["y"]:r["y"] + 16, r["x"] + x, :3] = ramp[x // 4]
    errs = _tile_errors(b, arrays=arrays)
    assert any("terrain sand" in e and "wrap seam (x)" in e for e in errs), f"wrap test missed the seam: {errs[:3]}"


@case
def terrain_planted_missing_overlay_and_border():
    b = _terrain()[1]
    doc = copy.deepcopy(b.manifest)
    doc["frames"] = [f for f in doc["frames"] if f["key"] != "tile/grass_lush/edge_20"]
    assert any("missing frame tile/grass_lush/edge_20" in e for e in _tile_errors(b, doc=doc))
    shapes = [blob47.assemble(m, lambda sh, sv, c: np.ones((8, 8), dtype=bool) if (sh or sv) else
                              np.zeros((8, 8), dtype=bool)) for m in blob47.tile_masks()]
    broken = [s.copy() for s in shapes]
    broken[blob47.mask_to_tile()[blob47.E]][0, 15] = False   # notch in an edge that must stay solid
    assert blob47.border_report(broken, limit=3), "border consistency did not flag the notch"


@case
def season_sets_must_match():
    docs = {b.name: copy.deepcopy(b.manifest) for b in _terrain()}
    rep = Report()
    tile_checks.check_season_sets(docs, rep)
    assert not rep.errors, rep.errors[:3]
    docs["terrain_winter"]["frames"][0]["key"] = "tile/sand/renamed"
    docs["terrain_autumn"]["tiles"]["terrains"]["sand"]["move_cost"] = 9.0
    rep = Report()
    tile_checks.check_season_sets(docs, rep)
    assert any("terrain_winter" in e and "keys/layout" in e for e in rep.errors), rep.errors[:3]
    assert any("terrain_autumn" in e and "metadata differs" in e for e in rep.errors), rep.errors[:3]


@case
def season_remap_changes_only_colours():
    t = _terrain()
    k = "tile/grass_lush/base_0"
    summer, winter = t[1], t[3]
    rs, rw = _rect(summer.manifest, k), _rect(winter.manifest, k)
    a = summer.pages[rs["page"]][rs["y"]:rs["y"] + 16, rs["x"]:rs["x"] + 16]
    w = winter.pages[rw["page"]][rw["y"]:rw["y"] + 16, rw["x"]:rw["x"] + 16]
    assert not np.array_equal(a, w), "winter grass must differ from summer"
    k2 = "tile/shallow_water/base_0_f0"
    r1, r2 = _rect(summer.manifest, k2), _rect(winter.manifest, k2)
    assert np.array_equal(summer.pages[r1["page"]][r1["y"]:r1["y"] + 16, r1["x"]:r1["x"] + 16],
                          winter.pages[r2["page"]][r2["y"]:r2["y"] + 16, r2["x"]:r2["x"] + 16]), \
        "water has no season table and no snow cover"


@case
def nature_props_and_planted_errors():
    ids = ["oak_1", "boulder_small", "fishing_ripple_1"]
    sets = _built(NAT, build.DEFAULT_SEED, ids=ids)
    b = sets[1]
    assert not _tile_errors(b), _tile_errors(b)[:3]
    props = b.manifest["tiles"]["props"]
    assert sorted(props) == sorted(ids)
    assert props["oak_1"]["above"] and props["oak_1"]["above_offset"][1] < 0, "tree canopy above the base point"
    assert props["fishing_ripple_1"]["frames"] == 4 and "prop/fishing_ripple_1/base" in \
        {a["key"] for a in b.manifest["animations"]}
    for k in ("prop/oak_1/base", "prop/oak_1/depleted", "prop/oak_1/burnt"):
        r = _rect(b.manifest, k)
        assert r["oy"] == r["h"] and 0 <= r["ox"] <= r["w"], f"{k}: origin must be the base point (bottom edge)"
    doc = copy.deepcopy(b.manifest)
    del doc["tiles"]["props"]["boulder_small"]["solid"]
    doc["frames"] = [f for f in doc["frames"] if f["key"] != "prop/oak_1/burnt"]
    errs = _tile_errors(b, doc=doc)
    assert any("boulder_small" in e and "'solid' missing" in e for e in errs), errs[:3]
    assert any("missing frame prop/oak_1/burnt" in e for e in errs), errs[:3]


@case
def cross_set_duplicate_animation_is_caught():
    from validate import cross_set_errors
    sets = _built(NAT, build.DEFAULT_SEED, ids=["fishing_ripple_1", "boulder_small"])
    docs = {b.name: b.manifest for b in sets}
    assert not cross_set_errors(docs), cross_set_errors(docs)[:3]
    assert [b.name for b in sets if b.manifest["animations"]] == ["nature_summer"], "ripple anim only in summer"
    docs["nature_winter"] = copy.deepcopy(docs["nature_winter"])
    docs["nature_winter"]["animations"] = copy.deepcopy(docs["nature_summer"]["animations"])   # planted (the F5 bug)
    errs = cross_set_errors(docs)
    assert any(w == "nature_winter" and "animation prop/fishing_ripple_1/base already defined" in m for w, m in errs), errs
    docs["nature_winter"]["frames"][0]["variant"] = "summer"                                     # same key + variant
    assert any("already defined by nature_summer" in m and m.startswith("frame ") for _, m in cross_set_errors(docs))


def main() -> int:
    failed = [r for r in RESULTS if not r[1]]
    for name, ok, msg in RESULTS:
        print(f"{'PASS' if ok else 'FAIL'} {name}" + ("" if ok else f" :: {msg}"))
    print(f"art selftest: {len(RESULTS) - len(failed)} passed, {len(failed)} failed")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
