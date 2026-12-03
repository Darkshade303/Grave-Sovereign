// scr_asset_selftests (IDE folder Assets) — Step 05 selftests: manifest validation from inline JSON, frame lookup
// (hit / miss + exactly one log line), variants, animation timing / hit-frames / once-mode, tint helper, and the
// group logic with a fake loader (no files, no sprites): ref counts, oldest-first eviction, the resident cap,
// referenced groups never evicted, release-then-request revival, handle stability across unload and reload.
// Tests swap global.__asset for a fake state and always restore the live one.

/// @function selftest_register_asset()
/// @description Registers the Step 05 selftests (called from obj_game's DEBUG block).
function selftest_register_asset() {
    selftest_register("asset.manifest_validate", selftest_asset_manifest_validate);
    selftest_register("asset.lookup", selftest_asset_lookup);
    selftest_register("asset.variants", selftest_asset_variants);
    selftest_register("asset.mirror_anchor", selftest_asset_mirror_anchor);
    selftest_register("asset.tint", selftest_asset_tint);
    selftest_register("anim.timing", selftest_anim_timing);
    selftest_register("anim.hit_once", selftest_anim_hit_once);
    selftest_register("anim.once_ends", selftest_anim_once_ends);
    selftest_register("asset.group_refcount", selftest_asset_group_refcount);
    selftest_register("asset.evict_oldest", selftest_asset_evict_oldest);
    selftest_register("asset.cap_referenced", selftest_asset_cap_referenced);
    selftest_register("asset.revive", selftest_asset_revive);
    selftest_register("asset.handle_stable", selftest_asset_handle_stable);
}

// ------------------------------------------------------------------------------------- fixtures

/// Inline manifest JSON: one 64x64 page, 4 orb frames + anim, a variant tile, a mirrored arrow.
function selftest__asset_manifest_json(_set, _group, _preload, _prefix, _page_px) {
    var _p = string(_page_px);
    return "{\"schema\":\"art_manifest\",\"version\":1,\"set\":\"" + _set + "\",\"group\":\"" + _group + "\",\"preload\":" + (_preload ? "true" : "false")
        + ",\"pages\":[{\"file\":\"art/" + _set + "_atlas_0.png\",\"w\":" + _p + ",\"h\":" + _p + "}],"
        + "\"frames\":["
        + "{\"key\":\"fx/" + _prefix + "_orb/b_0\",\"page\":0,\"x\":1,\"y\":1,\"w\":16,\"h\":16,\"ox\":8,\"oy\":15,\"flip\":false},"
        + "{\"key\":\"fx/" + _prefix + "_orb/b_1\",\"page\":0,\"x\":18,\"y\":1,\"w\":16,\"h\":16,\"ox\":8,\"oy\":15,\"flip\":false},"
        + "{\"key\":\"fx/" + _prefix + "_orb/b_2\",\"page\":0,\"x\":35,\"y\":1,\"w\":16,\"h\":16,\"ox\":8,\"oy\":15,\"flip\":false},"
        + "{\"key\":\"fx/" + _prefix + "_orb/b_3\",\"page\":0,\"x\":1,\"y\":18,\"w\":16,\"h\":16,\"ox\":8,\"oy\":15,\"flip\":false},"
        + "{\"key\":\"fx/" + _prefix + "_arrow/left\",\"page\":0,\"x\":18,\"y\":18,\"w\":16,\"h\":16,\"ox\":6,\"oy\":8,\"flip\":true,\"mirror_of\":\"fx/" + _prefix + "_arrow/right\",\"anchors\":{\"tip\":[-5,0]}},"
        + "{\"key\":\"fx/" + _prefix + "_arrow/right\",\"page\":0,\"x\":18,\"y\":18,\"w\":16,\"h\":16,\"ox\":10,\"oy\":8,\"flip\":false,\"anchors\":{\"tip\":[5,0]}},"
        + "{\"key\":\"tile/" + _prefix + "_grass/base\",\"page\":0,\"x\":35,\"y\":18,\"w\":16,\"h\":16,\"ox\":0,\"oy\":0,\"flip\":false,\"variant_group\":\"season\",\"variant\":\"spring\"},"
        + "{\"key\":\"tile/" + _prefix + "_grass/base\",\"page\":0,\"x\":1,\"y\":35,\"w\":16,\"h\":16,\"ox\":0,\"oy\":0,\"flip\":false,\"variant_group\":\"season\",\"variant\":\"winter\"}"
        + "],\"animations\":[{\"key\":\"fx/" + _prefix + "_orb/b\",\"frames\":[\"fx/" + _prefix + "_orb/b_0\",\"fx/" + _prefix + "_orb/b_1\",\"fx/" + _prefix + "_orb/b_2\",\"fx/" + _prefix + "_orb/b_3\"],"
        + "\"fps\":10,\"loop\":true,\"hit_frames\":[2],\"events\":[{\"frame\":0,\"name\":\"land\"}]}],"
        + "\"tint_slots\":[],\"variant_groups\":{\"season\":[\"spring\",\"winter\"]},\"tiles\":{}}";
}

/// Fake loader: counts alive "sprites" (ids are plain numbers), fails for files containing "missing".
function selftest__asset_fake_loader() {
    var _L = { alive: 0, loads: 0, next_id: 100000, fake: true };
    _L.load = method(_L, function(_path, _bytes) {
        if (string_pos("missing", _path) > 0) return -1;
        alive += 1;
        loads += 1;
        next_id += 1;
        return next_id;
    });
    _L.free = method(_L, function(_spr, _bytes) { alive -= 1; });
    return _L;
}

/// Builds a fake state from {set: [group, preload, prefix, page_px]} and makes it global.__asset.
/// Returns the live state (restore it with selftest__asset_end).
function selftest__asset_begin(_sets, _cap_mib = 256, _unload_after = 10) {
    var _live = global.__asset;
    var _S = asset__state_create(selftest__asset_fake_loader());
    _S.placeholder = _live.placeholder;
    _S.max_resident_bytes = _cap_mib * 1048576;
    _S.unload_after_min = _unload_after;
    _S.fake_docs = {};
    var _entries = [];
    var _names = variable_struct_get_names(_sets);
    array_sort(_names, true);
    for (var _i = 0; _i < array_length(_names); _i++) {
        var _n = _names[_i];
        var _d = _sets[$ _n];
        _S.fake_docs[$ "art/" + _n + "_manifest.json"] = json_parse(selftest__asset_manifest_json(_n, _d[0], _d[1], _d[2], _d[3]));
        array_push(_entries, { set: _n, manifest: "art/" + _n + "_manifest.json", group: _d[0], preload: _d[1] });
    }
    _S.fake_index = { schema: "art_index", version: 1, sets: _entries };
    global.__asset = _S;
    asset__load_all(_S, {}, {});
    return _live;
}

function selftest__asset_end(_live) {
    global.__asset = _live;
    log_set_expected(false);
}

/// Runs the fake loader until the queue is empty (one page per call, like one per frame).
function selftest__asset_drain(_S) {
    var _guard = 0;
    while (!asset__load_step(_S) && _guard < 100) _guard += 1;
}

// ------------------------------------------------------------------------------------- tests

function selftest_asset_manifest_validate() {
    var _good = json_parse(selftest__asset_manifest_json("t", "t", true, "st", 64));
    assert_eq(array_length(asset_manifest_validate(_good)), 0, "inline manifest is valid");
    var _bad = json_parse(selftest__asset_manifest_json("t", "t", true, "st", 64));
    array_push(_bad.frames, { key: "fx/st_orb/b_0", page: 0, x: 1, y: 1, w: 16, h: 16, ox: 8, oy: 15, flip: false });   // duplicate
    array_push(_bad.frames, { key: "fx/st_x/a", page: 3, x: 1, y: 1, w: 16, h: 16, ox: 8, oy: 15, flip: false });     // no page 3
    array_push(_bad.frames, { key: "fx/st_x/b", page: 0, x: 60, y: 1, w: 16, h: 16, ox: 8, oy: 15, flip: false });    // outside page
    array_push(_bad.frames, { key: "fx/st_x/c", page: 0, x: 1, y: 1, w: 16, h: 16, ox: 8, oy: 15, flip: true, mirror_of: "fx/st_x/nope" });
    array_push(_bad.frames, { key: "Bad Key", page: 0, x: 1, y: 1, w: 16, h: 16, ox: 8, oy: 15, flip: false });
    _bad.animations[0][$ "fps"] = 0;                    // [$ ] accessor: `fps` is a read-only built-in
    var _errs = asset_manifest_validate(_bad);
    var _all = util_str_join(_errs, " | ");
    assert_true(string_pos("duplicate key", _all) > 0, "duplicate key reported: " + _all);
    assert_true(string_pos("page 3 does not exist", _all) > 0, "missing page reported");
    assert_true(string_pos("rect outside page", _all) > 0, "rect outside page reported");
    assert_true(string_pos("mirror_of 'fx/st_x/nope'", _all) > 0, "missing mirror source reported");
    assert_true(string_pos("category/name/anim_dir", _all) > 0, "bad key reported");
    assert_true(string_pos("fps", _all) > 0, "bad fps reported");
    assert_true(array_length(asset_manifest_validate({ schema: "nope" })) > 0, "wrong schema reported");
    return true;
}

function selftest_asset_lookup() {
    var _live = selftest__asset_begin({ t1: ["g1", true, "st", 64] });
    try {
        var _S = global.__asset;
        var _h = asset_frame("fx/st_orb/b_1");
        assert_true(_S.h_rec[_h] >= 0, "hit resolves to a record");
        assert_eq(asset_frame("fx/st_orb/b_1"), _h, "same key -> same handle");
        assert_eq(asset_frame_status(_h), 0, "preload page is ready");
        assert_eq(asset_frame_w(_h), 16, "frame width");
        log_set_expected(true);
        var _w0 = log_count(LogLevel.WARN);
        var _m = asset_frame("fx/st_nothing/here");
        assert_eq(log_count(LogLevel.WARN) - _w0, 1, "miss logs exactly one line");
        assert_eq(asset_frame("fx/st_nothing/here"), _m, "miss returns the same handle again");
        assert_eq(log_count(LogLevel.WARN) - _w0, 1, "second lookup logs nothing");
        assert_eq(asset_frame_status(_m), 2, "missing -> placeholder status");
        assert_eq(asset_frame_w(_m), 16, "placeholder size");
        log_set_expected(false);
    } catch (_ex) { selftest__asset_end(_live); throw _ex; }
    selftest__asset_end(_live);
    return true;
}

function selftest_asset_variants() {
    var _live = selftest__asset_begin({ t1: ["g1", true, "st", 64] });
    try {
        var _S = global.__asset;
        var _h = asset_frame("tile/st_grass/base");
        var _pin = asset_frame_variant("tile/st_grass/base", "winter");
        assert_eq(asset_get_variant("season"), "spring", "first variant is the default");
        assert_eq(_S.r_x[_S.h_rec[_h]], 35, "spring rect");
        assert_true(asset_set_variant("season", "winter"), "switch to winter");
        assert_eq(asset_frame("tile/st_grass/base"), _h, "handle unchanged by the switch");
        assert_eq(_S.r_x[_S.h_rec[_h]], 1, "winter rect after the switch");
        asset_set_variant("season", "spring");
        assert_eq(_S.r_x[_S.h_rec[_pin]], 1, "pinned handle stays on winter");
        log_set_expected(true);
        assert_true(!asset_set_variant("season", "monsoon"), "unknown variant refused");
        log_set_expected(false);
    } catch (_ex) { selftest__asset_end(_live); throw _ex; }
    selftest__asset_end(_live);
    return true;
}

function selftest_asset_mirror_anchor() {
    var _live = selftest__asset_begin({ t1: ["g1", true, "st", 64] });
    try {
        var _S = global.__asset;
        var _r = asset_frame("fx/st_arrow/right");
        var _l = asset_frame("fx/st_arrow/left");
        assert_true(_S.r_flip[_S.h_rec[_l]] && !_S.r_flip[_S.h_rec[_r]], "left is flagged mirrored");
        assert_eq(_S.r_oxr[_S.h_rec[_l]], _S.r_oxr[_S.h_rec[_r]], "same origin in atlas coordinates");
        assert_eq(asset_anchor_dx(_r, "tip"), 5, "anchor dx");
        assert_eq(asset_anchor_dx(_l, "tip"), -5, "mirrored frame stores its own (negated) dx");
        assert_eq(asset_anchor_dx(_r, "tip", true), -5, "caller flip negates dx");
        assert_eq(asset_anchor_dy(_r, "nope"), 0, "missing anchor -> 0");
    } catch (_ex) { selftest__asset_end(_live); throw _ex; }
    selftest__asset_end(_live);
    return true;
}

function selftest_asset_tint() {
    assert_eq(asset_tint_colour("#ff8000"), make_colour_rgb(255, 128, 0), "hex parse");
    assert_eq(asset_tint_colour("c65a43"), make_colour_rgb(198, 90, 67), "hex without #");
    assert_eq(asset_tint_colour("#zzz"), c_white, "bad hex -> white");
    // GPU: white x tint = the tint colour at full strength (one draw call, colour multiply)
    var _px = render_px_sprite();
    if (_px == -1) return true;
    var _surf = surface_create(2, 2);
    if (!surface_exists(_surf)) return true;
    dev_count_create(DevRes.SURFACE, 16);
    var _c = make_colour_rgb(198, 90, 67);
    surface_set_target(_surf);
    draw_clear_alpha(c_black, 0);
    draw_sprite_ext(_px, 0, 0, 0, 1, 1, 0, _c, 1);
    surface_reset_target();
    var _got = surface_getpixel(_surf, 0, 0) & 0xFFFFFF;
    surface_free(_surf);
    dev_count_destroy(DevRes.SURFACE, 16);
    assert_eq(_got, _c, "white pixel tinted = tint colour");
    return true;
}

function selftest_anim_timing() {
    var _live = selftest__asset_begin({ t1: ["g1", true, "st", 64] });
    try {
        // 6-frame @10 fps animation built from the fixture frames
        var _S = global.__asset;
        var _six = { key: "fx/st_orb/six", frames: ["fx/st_orb/b_0", "fx/st_orb/b_1", "fx/st_orb/b_2", "fx/st_orb/b_3", "fx/st_orb/b_0", "fx/st_orb/b_1"],
            loop: true, hit_frames: [], events: [] };
        _six[$ "fps"] = 10;                              // not a literal key: `fps` is a read-only built-in
        _S.anim_def[$ "fx/st_orb/six"] = _six;
        var _p = new AnimPlayer();
        _p.play(asset_anim("fx/st_orb/six"));
        var _changes = [];
        var _last = _p.index;
        for (var _s = 1; _s <= 36; _s++) {
            _p.update();
            if (_p.index != _last) { array_push(_changes, _s); _last = _p.index; }
        }
        assert_eq(array_length(_changes), 6, "6 frame changes in 36 Steps");
        for (var _i = 0; _i < array_length(_changes); _i++) assert_eq(_changes[_i], (_i + 1) * 6, "change every 6 Steps (at Step " + string((_i + 1) * 6) + ")");
        assert_eq(_p.index, 0, "wrapped to frame 0 after one full loop");
        _p.play(asset_anim("fx/st_orb/six"));
        _p.rate = 2;
        for (var _t = 0; _t < 3; _t++) _p.update();
        assert_eq(_p.index, 1, "rate 2: frame 1 after 3 Steps");
    } catch (_ex) { selftest__asset_end(_live); throw _ex; }
    selftest__asset_end(_live);
    return true;
}

function selftest_anim_hit_once() {
    var _live = selftest__asset_begin({ t1: ["g1", true, "st", 64] });
    try {
        var _p = new AnimPlayer();
        var _rec = { hits: 0, lands: 0, frames: [] };
        _p.on_event = method(_rec, function(_name, _frame) {
            if (_name == "hit") { hits += 1; array_push(frames, _frame); }
            if (_name == "land") lands += 1;
        });
        _p.play(asset_anim("fx/st_orb/b"));      // 4 frames @10 fps, hit on 2, land on 0
        for (var _s = 0; _s < 71; _s++) _p.update();   // just under 1.2 s: frames 0..11 = 3 loops
        assert_eq(_rec.hits, 3, "hit fires once per loop");
        assert_eq(_rec.lands, 3, "land fires once per loop");
        for (var _i = 0; _i < array_length(_rec.frames); _i++) assert_eq(_rec.frames[_i], 2, "hit on frame 2");
        // a long hitch: one huge advance still fires the hit only once
        _rec.hits = 0;
        _p.advance(600);
        assert_eq(_rec.hits, 1, "huge advance fires at most one pass");
    } catch (_ex) { selftest__asset_end(_live); throw _ex; }
    selftest__asset_end(_live);
    return true;
}

function selftest_anim_once_ends() {
    var _live = selftest__asset_begin({ t1: ["g1", true, "st", 64] });
    try {
        var _p = new AnimPlayer();
        var _rec = { hits: 0 };
        _p.on_event = method(_rec, function(_name, _frame) { if (_name == "hit") hits += 1; });
        _p.play(asset_anim("fx/st_orb/b"), true);  // once
        for (var _s = 0; _s < 23; _s++) _p.update();
        assert_true(!_p.finished, "not finished before 4 frames (24 Steps)");
        assert_eq(_p.index, 3, "on the last frame");
        _p.update();
        assert_true(_p.finished, "finished after 24 Steps");
        for (var _t = 0; _t < 60; _t++) _p.update();
        assert_eq(_p.index, 3, "holds the last frame");
        assert_eq(_rec.hits, 1, "hit fired once in once-mode");
        log_set_expected(true);
        var _ph = asset_anim("fx/st_orb/nope");
        log_set_expected(false);
        assert_eq(asset_anim_length(_ph), 1, "missing animation = 1 placeholder frame");
    } catch (_ex) { selftest__asset_end(_live); throw _ex; }
    selftest__asset_end(_live);
    return true;
}

function selftest_asset_group_refcount() {
    var _live = selftest__asset_begin({ t1: ["g1", true, "st", 64], z1: ["lazy_a", false, "za", 512] }, 256, 10);
    try {
        var _S = global.__asset;
        var _L = _S.loader;
        assert_eq(_L.alive, 1, "only the preload page is resident at boot");
        var _h = asset_frame("fx/za_orb/b_0");
        assert_eq(asset_frame_status(_h), 1, "lazy frame is pending before a request");
        assert_true(asset_group_request("lazy_a"), "request");
        assert_true(asset_group_request("lazy_a"), "second request");
        assert_eq(asset_group_refs("lazy_a"), 2, "refs 2");
        assert_true(!asset_group_ready("lazy_a"), "not ready before the loader ran");
        selftest__asset_drain(_S);
        assert_true(asset_group_ready("lazy_a"), "ready after loading");
        assert_eq(asset_frame_status(_h), 0, "frame ready");
        asset_group_release("lazy_a");
        _S.now_min += 100;
        asset__evict(_S);
        assert_true(asset_group_ready("lazy_a"), "still referenced (1): never evicted");
        asset_group_release("lazy_a");
        assert_eq(asset_group_refs("lazy_a"), 0, "refs 0");
        assert_true(!asset_group_release("lazy_a"), "release below 0 refused");
        _S.now_min += 5;
        asset__evict(_S);
        assert_true(asset_group_ready("lazy_a"), "kept until unload_after (10 min) has passed");
        _S.now_min += 6;
        asset__evict(_S);
        assert_true(!asset_group_ready("lazy_a"), "evicted after 11 unused minutes");
        assert_eq(_L.alive, 1, "sprite count back to baseline");
        log_set_expected(true);
        assert_true(!asset_group_request("no_such_group"), "unknown group refused");
        log_set_expected(false);
    } catch (_ex) { selftest__asset_end(_live); throw _ex; }
    selftest__asset_end(_live);
    return true;
}

function selftest_asset_evict_oldest() {
    // three 1 MiB lazy groups (512x512 pages), cap 2.5 MiB
    var _live = selftest__asset_begin({ za: ["ga", false, "za", 512], zb: ["gb", false, "zb", 512], zc: ["gc", false, "zc", 512] }, 2.5, 1000);
    try {
        var _S = global.__asset;
        _S.now_min = 1; asset_group_request("ga"); selftest__asset_drain(_S); asset_group_release("ga");
        _S.now_min = 2; asset_group_request("gb"); selftest__asset_drain(_S); asset_group_release("gb");
        _S.now_min = 3; asset_group_request("gc"); selftest__asset_drain(_S);
        assert_true(!asset_group_ready("ga"), "oldest unreferenced group (ga) evicted at once");
        assert_true(asset_group_ready("gb"), "gb kept");
        assert_true(asset_group_ready("gc"), "gc (referenced) kept");
        assert_eq(_S.loader.alive, 2, "2 pages resident");
        assert_true(!_S.over_cap, "under the cap again");
    } catch (_ex) { selftest__asset_end(_live); throw _ex; }
    selftest__asset_end(_live);
    return true;
}

function selftest_asset_cap_referenced() {
    var _live = selftest__asset_begin({ za: ["ga", false, "za", 512], zb: ["gb", false, "zb", 512] }, 1.5, 1000);
    try {
        var _S = global.__asset;
        log_set_expected(true);
        var _w0 = log_count(LogLevel.WARN);
        asset_group_request("ga");
        asset_group_request("gb");
        selftest__asset_drain(_S);
        assert_true(asset_group_ready("ga") && asset_group_ready("gb"), "referenced groups are never evicted");
        assert_true(_S.over_cap, "over_cap flag set (overlay red)");
        assert_eq(log_count(LogLevel.WARN) - _w0, 1, "logged once");
        asset__evict(_S);
        assert_eq(log_count(LogLevel.WARN) - _w0, 1, "still one line after another check");
        log_set_expected(false);
        asset_group_release("gb");
        asset__evict(_S);
        assert_true(!asset_group_ready("gb") && !_S.over_cap, "released group evicted for the cap");
    } catch (_ex) { selftest__asset_end(_live); throw _ex; }
    selftest__asset_end(_live);
    return true;
}

function selftest_asset_revive() {
    var _live = selftest__asset_begin({ za: ["ga", false, "za", 512] }, 256, 10);
    try {
        var _S = global.__asset;
        asset_group_request("ga");
        selftest__asset_drain(_S);
        var _loads = _S.loader.loads;
        asset_group_release("ga");
        _S.now_min += 5;
        asset__evict(_S);
        asset_group_request("ga");
        assert_true(asset_group_ready("ga"), "revived without a reload");
        assert_eq(_S.loader.loads, _loads, "no page loaded again");
        assert_eq(array_length(_S.queue), 0, "nothing queued");
    } catch (_ex) { selftest__asset_end(_live); throw _ex; }
    selftest__asset_end(_live);
    return true;
}

function selftest_asset_handle_stable() {
    var _live = selftest__asset_begin({ t1: ["g1", true, "st", 64], za: ["ga", false, "za", 512] }, 256, 0);
    try {
        var _S = global.__asset;
        var _h = asset_frame("fx/za_orb/b_2");
        var _a = asset_anim("fx/za_orb/b");
        asset_group_request("ga");
        selftest__asset_drain(_S);
        assert_eq(asset_frame_status(_h), 0, "ready");
        asset_group_release("ga");
        _S.now_min += 1;
        asset__evict(_S);
        assert_eq(asset_frame_status(_h), 1, "unloaded -> pending, same handle");
        asset__reload_in(_S);
        assert_eq(asset_frame("fx/za_orb/b_2"), _h, "same handle after reload");
        assert_eq(asset_anim("fx/za_orb/b"), _a, "same animation handle after reload");
        assert_eq(asset_frame_status(_h), 1, "reload does not load non-resident lazy groups");
        assert_eq(_S.loader.alive, 1, "only the preload page after reload");
        asset_group_request("ga");
        selftest__asset_drain(_S);
        assert_eq(asset_frame_status(_h), 0, "ready again via the same handle");
        asset__reload_in(_S);
        assert_eq(asset_frame_status(_h), 0, "reload reloads resident lazy groups");
        assert_eq(_S.loader.alive, 2, "no leaked pages across reloads");
        // a page that disappears: handle -> placeholder (missing), back after it returns
        _S.fake_docs[$ "art/za_manifest.json"].pages[0].file = "art/missing_atlas_0.png";
        log_set_expected(true);
        asset__reload_in(_S);
        assert_eq(asset_frame_status(_h), 2, "missing page -> placeholder");
        _S.fake_docs[$ "art/za_manifest.json"].pages[0].file = "art/za_atlas_0.png";
        asset__reload_in(_S);
        log_set_expected(false);
        assert_eq(asset_frame_status(_h), 0, "page restored -> same handle works");
    } catch (_ex) { selftest__asset_end(_live); throw _ex; }
    selftest__asset_end(_live);
    return true;
}
