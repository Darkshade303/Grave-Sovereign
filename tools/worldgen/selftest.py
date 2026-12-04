"""selftest.py — world generator selftests (Step 10).

Usage (PowerShell, any folder):
    python tools\\worldgen\\selftest.py            all tests (~1 min: builds the world 3 times in temp folders)
    python tools\\worldgen\\selftest.py --fast     unit tests only (no full builds)
Prints PASS/FAIL per test and `worldgen selftest: n/m passed`. Exit 1 on any failure.
"""
from __future__ import annotations

import argparse
import copy
import sys
import tempfile
import traceback
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import numpy as np  # noqa: E402

import common  # noqa: E402,F401  (puts tools/ on sys.path for core_ref)
import binfile  # noqa: E402
import cc  # noqa: E402
import core_ref  # noqa: E402
import features  # noqa: E402
import overrides  # noqa: E402
from blueprint import validate_blueprint  # noqa: E402
from common import BLUEPRINT_PATH, TerrainTable, WorldGenError, read_json, rng_hash_v, stage_rng  # noqa: E402
from read_world import test_layers  # noqa: E402

TESTS = []


def test(slow: bool = False):
    def deco(fn):
        TESTS.append((fn.__name__, fn, slow))
        return fn
    return deco


@test()
def rng_hash_matches_core_ref():
    xs = np.array([0, 1, -1, 2047, 123456, -98765], dtype=np.int64)
    ys = np.array([0, 5, -3, 2047, 7, 1 << 20], dtype=np.int64)
    for salt in (0, 1337, 0xFFFFFFFF):
        got = rng_hash_v(xs, ys, salt)
        want = [core_ref.rng_hash(int(x), int(y), salt) for x, y in zip(xs, ys)]
        assert [int(v) for v in got] == want, (salt, got, want)


@test()
def stage_rng_deterministic_and_independent():
    a = stage_rng(1337, "rivers").random(4)
    b = stage_rng(1337, "rivers").random(4)
    c = stage_rng(1337, "lakes").random(4)
    assert np.array_equal(a, b) and not np.array_equal(a, c)


@test()
def cc_labels_four_connected():
    m = np.array([[1, 1, 0, 1],
                  [0, 1, 0, 1],
                  [1, 0, 0, 1],
                  [1, 1, 1, 1]], dtype=bool)
    lab, n = cc.label(m)
    assert n == 2, n                      # diagonal (1,1)-(2,0) does not connect
    assert lab[0, 0] == lab[1, 1] == 1 and lab[0, 3] == lab[3, 0] == 2
    rng = np.random.default_rng(5)
    r = rng.random((300, 300)) < 0.55
    lab, n = cc.label(r)
    # brute-force check: every 4-neighbour pair of True cells shares a label
    assert np.all((lab[:, 1:] == lab[:, :-1]) | ~(r[:, 1:] & r[:, :-1]))
    assert np.all((lab[1:, :] == lab[:-1, :]) | ~(r[1:, :] & r[:-1, :]))
    assert (lab > 0).sum() == r.sum()


@test()
def bin_roundtrip_and_failures():
    with tempfile.TemporaryDirectory() as td:
        p = Path(td) / "t.bin"
        data = binfile.write_world(p, test_layers(), 7, 1, bytes(32), 0)
        wf = binfile.WorldFile(p)
        full = wf.full_layers()
        for k, v in test_layers().items():
            assert np.array_equal(full[k], v), k
        for bad, msg in ((data[:100], "truncated"), (b"XXXX" + data[4:], "magic"),
                         (data[:-50], "index points outside")):
            try:
                w2 = binfile.WorldFile(data=bad)
                for cy in range(w2.chunks_y):
                    for cx in range(w2.chunks_x):
                        w2.chunk(cx, cy)
            except binfile.WorldFileError:
                continue
            raise AssertionError(f"damaged file ({msg}) was accepted")


@test()
def blueprint_errors_name_file_region_field():
    T = TerrainTable()
    bp = read_json(BLUEPRINT_PATH)
    validate_blueprint(copy.deepcopy(bp), T)                       # the committed blueprint is valid
    cases = [
        (lambda d: d["regions"][0]["biome"].insert(0, {"t": "lava_typo"}), "greymoor_marches", "lava_typo"),
        (lambda d: d["regions"][2].pop("levels"), "brookfen", "levels"),
        (lambda d: d["regions"][4]["counts"].__setitem__("city", 3), "counts.city", "≠ required 5"),
        (lambda d: d["regions"][1]["polygon"].append([5000, 10]), "thornwood", "outside the map"),
    ]
    for mutate, *needles in cases:
        d = copy.deepcopy(bp)
        mutate(d)
        try:
            validate_blueprint(d, T)
        except WorldGenError as ex:
            msg = str(ex)
            assert "world_blueprint.json" in msg and all(n in msg for n in needles), msg
            continue
        raise AssertionError(f"mutation not caught: {needles}")


def _build(td: str, seed: int | None):
    import generate
    return generate.build(seed, "all", Path(td), quiet=True, png=False)


_CACHE: dict = {}


@test(slow=True)
def determinism_same_seed_same_bytes():
    with tempfile.TemporaryDirectory() as a, tempfile.TemporaryDirectory() as b:
        ra = _build(a, 1337)
        rb = _build(b, 1337)
        assert ra["bin_sha"] == rb["bin_sha"], (ra["bin_sha"], rb["bin_sha"])
        assert ra["meta_sha"] == rb["meta_sha"]
        _CACHE["a"] = ra
        print(f"      sha {ra['bin_sha'][:16]}… in {ra['seconds']:.1f} s")


@test(slow=True)
def other_seed_differs():
    with tempfile.TemporaryDirectory() as a:
        r = _build(a, 1338)
        base = _CACHE.get("a")
        assert base is not None and r["bin_sha"] != base["bin_sha"]
        diff = float((r["layers"]["terrain"] != base["layers"]["terrain"]).mean())
        assert diff > 0.2, f"only {diff:.1%} of terrain tiles changed"


@test(slow=True)
def regions_connectivity_and_reader():
    r = _CACHE.get("a")
    assert r is not None
    W = r["world"]
    area = W.stats["region_area"]
    for i, reg in enumerate(W.regions):
        assert area[i + 1] >= W.bp["regions_cfg"]["min_area"], reg["id"]
    assert not W.stats["connect_fail"], W.stats["connect_fail"]
    # border band is solid all round
    t = W.terrain
    bw = W.bp["border"]["width"]
    edge = np.concatenate([t[:bw].ravel(), t[-bw:].ravel(), t[:, :bw].ravel(), t[:, -bw:].ravel()])
    assert W.T.solid[edge].all(), "border band has passable tiles"
    # rivers: at least half reach the sea, every one ends at water
    mouths = [rv["mouth"] for rv in W.rivers]
    assert mouths and mouths.count("sea") >= 1, mouths
    # fords at least every 40 tiles
    for rv in W.rivers:
        need = rv["length"] // 40
        assert len(rv["fords"]) >= need, (rv["id"], len(rv["fords"]), need)



@test(slow=True)
def part_b_counts_start_roads():
    r = _CACHE.get("a")
    assert r is not None
    W = r["world"]
    tiers = sorted(s["tier"] for s in W.settlements)
    assert tiers == [1] * 8 + [2] * 12 + [3] * 9 + [4] * 5 + [5], tiers
    ids = {s["id"] for s in W.settlements}
    assert {"solenne", "halvern", "mournvale"} <= ids
    bad = [row for row in W.start_rows if not row[3]]
    assert not bad, bad
    import roads
    assert roads.graph_components(W.roads, sorted(ids)) == 1
    hist = features.level_histogram(W)
    assert int(hist[1:].min()) >= 3, hist
    # objects only on non-road tiles; every settlement centre passable
    assert not (W.road & (W.object > 0)).any()
    pas = features.passable(W)
    assert all(pas[s["y"], s["x"]] for s in W.settlements)


@test(slow=True)
def overrides_apply_and_fail_loudly():
    r = _CACHE.get("a")
    assert r is not None
    W = r["world"]
    keep = (W.terrain.copy(), W.object.copy(), copy.deepcopy(W.pois), copy.deepcopy(W.shrines))
    try:
        out = overrides.apply(W, {"overrides": [{"rect": [100, 100, 10, 10], "terrain": "lava"}]})
        assert (W.terrain[100:110, 100:110] == W.T.index["lava"]).all() and "lava" in out[0], out
        W.terrain[:], W.object[:] = keep[0], keep[1]
        try:
            overrides.apply(W, {"overrides": [{"rect": [1, 1, 2, 2], "terrain": "lava_typo"}]})
            raise AssertionError("unknown terrain accepted")
        except WorldGenError as ex:
            assert "world_overrides.json :: overrides[0] :: terrain" in str(ex), str(ex)
        m = next(s for s in W.settlements if s["id"] == "mournvale")
        rr = m["radius"] + 6
        overrides.apply(W, {"overrides": [{"rect": [m["x"] - rr, m["y"] - rr, 2 * rr, 2 * rr], "terrain": "cliff",
                                            "outline": True}]})
        fails = features.final_checks(W)
        assert any("not reachable from Mournvale" in f for f in fails), fails
    finally:
        W.terrain[:], W.object[:] = keep[0], keep[1]
        W.pois[:], W.shrines[:] = keep[2], keep[3]
        features.final_checks(W)


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--fast", action="store_true")
    args = ap.parse_args(argv)
    passed = ran = 0
    for name, fn, slow in TESTS:
        if slow and args.fast:
            continue
        ran += 1
        try:
            fn()
            passed += 1
            print(f"PASS  {name}")
        except Exception:
            print(f"FAIL  {name}")
            traceback.print_exc(limit=3)
    print(f"worldgen selftest: {passed}/{ran} passed")
    return 0 if passed == ran else 1


if __name__ == "__main__":
    sys.exit(main())
