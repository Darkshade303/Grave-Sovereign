// scr_anim_selftests (IDE folder Assets) — Step 14 selftests of the layered rig helper (scr_anim_rig):
//   anim.rig_order      draw order per direction from an inline rig (slot order, sub, hides only in the clips the
//                       hiding layer is drawn in, z behind / front frame flags, no body slot, left = right's order)
//   anim.rig_events     player timing: footstep events with their extra field, hit-frames, once-mode end, loops,
//                       seek
//   anim.rig_manifest   the shipped rig (art/rig_humanoid.json) against the loaded manifests: every layer x clip x
//                       direction x frame key exists, the timeline animations match the rig's frames and fps
// The inline rig is compiled without asset handles and registered under a test id only while a test runs.

#macro ANIM_ST_RIG "selftest_rig"

/// @function selftest_register_anim()
/// @description Registers the Step 14 selftests (called from obj_game's DEBUG block).
function selftest_register_anim() {
    selftest_register("anim.rig_order", selftest_anim_rig_order);
    selftest_register("anim.rig_events", selftest_anim_rig_events);
    selftest_register("anim.rig_manifest", selftest_anim_rig_manifest);
}

/// Inline rig doc (same shape as the generated rig file).
function selftest__anim_rig_doc() {
    var _ord_front = ["cloak", "body", "outfit", "hair", "headgear", "main_hand"];
    return {
        schema: "art_rig", version: 1, rig: ANIM_ST_RIG, category: "st", frame: [16, 24], origin: [8, 23],
        directions: ["down", "up", "right", "left"], mirror: { left: "right" },
        slots: ["body", "outfit", "cloak", "hair", "headgear", "main_hand"],
        order: { down: _ord_front, up: ["main_hand", "body", "outfit", "cloak", "hair", "headgear"],
                 right: ["main_hand", "cloak", "body", "outfit", "hair", "headgear"],
                 left: ["main_hand", "cloak", "body", "outfit", "hair", "headgear"] },
        z_slots: ["main_hand"],
        frame_z: { main_hand: { swing_down: [1, 0, 2], swing_up: [0, 2, 0] } },
        timeline_layer: "body", anchors: ["feet"],
        clips: {
            idle: { frames: 2, fps: 10, loop: true, hold: false, hit_frames: [], events: [{ frame: 1, name: "blink" }] },
            swing: { frames: 3, fps: 10, loop: false, hold: false, hit_frames: [2],
                     events: [{ frame: 0, name: "footstep", foot: "r" }] }
        },
        layers: {
            body:  { set: "st_body", slot: "body", sub: 0, tint: "skin", clips: ["idle", "swing"], hides: [], native_left: false },
            cloth: { set: "st_cloth", slot: "body", sub: 1, tint: "none", clips: ["idle", "swing"], hides: [], native_left: false },
            robe:  { set: "st_robe", slot: "outfit", sub: 0, tint: "dye_a", clips: ["idle", "swing"], hides: [], native_left: false },
            cape:  { set: "st_cape", slot: "cloak", sub: 0, tint: "dye_b", clips: ["idle", "swing"], hides: [], native_left: false },
            hair:  { set: "st_hair", slot: "hair", sub: 0, tint: "hair", clips: ["idle", "swing"], hides: [], native_left: false },
            hood:  { set: "st_hood", slot: "headgear", sub: 0, tint: "dye_a", clips: ["idle"], hides: ["hair"], native_left: false },
            staff: { set: "st_staff", slot: "main_hand", sub: 0, tint: "none", clips: ["idle", "swing"], hides: [], native_left: false }
        },
        tint_slots: ["dye_a", "dye_b", "hair", "skin"], key_format: "st/{layer}/{clip}_{dir}_{frame}"
    };
}

/// Runs fn(R) with the inline rig registered under ANIM_ST_RIG; always unregisters it.
function selftest__anim_with_rig(_fn) {
    var _res = anim__compile_rig(selftest__anim_rig_doc(), "selftest", false);
    assert_eq(_res.err, "", "inline rig compiles");
    var _A = global.__anim;
    _A.rigs[$ ANIM_ST_RIG] = _res.R;
    try {
        _fn(_res.R);
    } finally {
        variable_struct_remove(_A.rigs, ANIM_ST_RIG);
    }
    return true;
}

function selftest__anim_order_str(_L, _clip, _dir, _f) {
    var _out = [];
    anim_look_order(_L, anim_clip(ANIM_ST_RIG, _clip), anim_dir(ANIM_ST_RIG, _dir), _f, _out);
    return util_str_join(_out, ",");
}

function selftest_anim_rig_order() {
    return selftest__anim_with_rig(function(_R) {
        var _L = anim_look_create(ANIM_ST_RIG, ["hair", "staff", "body", "robe", "cape", "cloth"], {});
        assert_eq(selftest__anim_order_str(_L, "idle", "down", 0), "cape,body,cloth,robe,hair,staff", "down: slot order, sub inside a slot");
        assert_eq(selftest__anim_order_str(_L, "idle", "up", 0), "staff,body,cloth,robe,cape,hair", "up: back view order");
        assert_eq(selftest__anim_order_str(_L, "idle", "left", 1), selftest__anim_order_str(_L, "idle", "right", 1), "left uses right's order");
        // z flags: behind goes right before the body slot, front after everything
        assert_eq(selftest__anim_order_str(_L, "swing", "down", 0), "cape,staff,body,cloth,robe,hair", "z behind: before body");
        assert_eq(selftest__anim_order_str(_L, "swing", "down", 1), "cape,body,cloth,robe,hair,staff", "z none: slot order");
        assert_eq(selftest__anim_order_str(_L, "swing", "up", 1), "body,cloth,robe,cape,hair,staff", "z front: after everything");
        // hides: the hood hides hair, but only in the clips the hood is drawn in
        anim_look_set_layer(_L, "hood", true);
        assert_eq(selftest__anim_order_str(_L, "idle", "down", 0), "cape,body,cloth,robe,hood,staff", "hood hides hair");
        assert_eq(selftest__anim_order_str(_L, "swing", "down", 1), "cape,body,cloth,robe,hair,staff", "hood not in swing: hair shows");
        anim_look_set_layer(_L, "hood", false);
        assert_eq(selftest__anim_order_str(_L, "idle", "down", 0), "cape,body,cloth,robe,hair,staff", "hood off");
        // no body slot: behind layers go first
        var _L2 = anim_look_create(ANIM_ST_RIG, ["robe", "staff"], {});
        assert_eq(selftest__anim_order_str(_L2, "swing", "down", 0), "staff,robe", "no body: behind first");
        // unknown layer: skipped (logged once), the rest still draws
        var _L3 = anim_look_create(ANIM_ST_RIG, ["body", "no_such_layer"], {});
        assert_eq(selftest__anim_order_str(_L3, "idle", "down", 0), "body", "unknown layer skipped");
        // tints: colour per entry follows its slot
        var _L4 = anim_look_create(ANIM_ST_RIG, ["body", "staff"], { skin: c_red });
        assert_eq(_L4.col[0], c_red, "skin tint on body");
        assert_eq(_L4.col[1], c_white, "untinted layer stays white");
        anim_look_set_tint(_L4, "skin", c_blue);
        assert_eq(_L4.col[0], c_blue, "tint change");
    });
}

function selftest_anim_rig_events() {
    return selftest__anim_with_rig(function(_R) {
        var _L = anim_look_create(ANIM_ST_RIG, ["body"], {});
        var _P = anim_player_create(_L);
        var _log = { steps: 0, hits: 0, foot: "", blinks: 0 };
        _P.on_event = method(_log, function(_name, _frame, _ev) {
            if (_name == "footstep") { steps += 1; foot = _ev.foot; }
            if (_name == "hit") hits += 1;
            if (_name == "blink") blinks += 1;
        });
        anim_player_play(_P, anim_clip(ANIM_ST_RIG, "swing"));
        for (var _i = 0; _i < 60; _i++) anim_player_update(_P);          // 1 s at 10 fps: a 3-frame once clip ends
        assert_eq(_log.steps, 1, "footstep once");
        assert_eq(_log.foot, "r", "event carries its extra field");
        assert_eq(_log.hits, 1, "hit-frame once");
        assert_true(_P.finished, "once clip finished");
        assert_eq(_P.frame, 2, "holds the last frame");
        anim_player_play(_P, anim_clip(ANIM_ST_RIG, "idle"));
        for (var _j = 0; _j < 60; _j++) anim_player_update(_P);          // frames 0..10 entered: blink on 1,3,5,7,9
        assert_eq(_log.blinks, 5, "loop fires each pass");
        assert_true(!_P.finished, "loop never finishes");
        anim_player_play(_P, anim_clip(ANIM_ST_RIG, "swing"));
        anim_player_seek(_P, 2, true);
        assert_eq(_log.hits, 2, "seek fires the frame's events");
        assert_eq(_P.frame, 2, "seek frame");
        anim_player_set_dir(_P, anim_dir(ANIM_ST_RIG, "left"));
        assert_eq(_P.dir, 3, "direction index");
    });
}

function selftest_anim_rig_manifest() {
    var _ids = anim_rig_ids();
    if (array_length(_ids) == 0) assert_fail("no rig loaded (art/index.json rigs): run python tools/art/gen_hero.py");
    for (var _r = 0; _r < array_length(_ids); _r++) {
        var _R = anim__rig(_ids[_r]);
        var _missing = 0;
        var _first = "";
        var _wrong = 0;
        var _first_wrong = "";
        for (var _l = 0; _l < _R.nlayers; _l++) {
            for (var _c = 0; _c < _R.nclips; _c++) {
                if (!_R.l_clip[_l][_c]) continue;
                for (var _d = 0; _d < _R.ndirs; _d++) {
                    var _base = _R.category + "/" + _R.layers[_l] + "/" + _R.clips[_c] + "_" + _R.dirs[_d] + "_";
                    for (var _f = 0; _f < _R.c_frames[_c]; _f++) {
                        var _key = _base + string(_f);
                        if (!asset_frame_exists(_key)) {
                            _missing += 1;
                            if (_first == "") _first = _key;
                        }
                        // the compiled handle must resolve to this very key in the live asset state (a rig
                        // compiled inside a swapped-in test state once drew walk_up for walk_down)
                        if (asset_frame_key(_R.h[_l][_c][_d][_f]) != _key) {
                            _wrong += 1;
                            if (_first_wrong == "") _first_wrong = _key + " -> " + asset_frame_key(_R.h[_l][_c][_d][_f]);
                        }
                    }
                }
            }
        }
        assert_eq(_missing, 0, _R.id + ": every layer frame is in a manifest (first missing: " + _first + ")");
        assert_eq(_wrong, 0, _R.id + ": every rig handle resolves to its own key (first wrong: " + _first_wrong + ")");
        var _tl = _R.layers[_R.tl];
        for (var _c2 = 0; _c2 < _R.nclips; _c2++) {
            for (var _d2 = 0; _d2 < _R.ndirs; _d2++) {
                var _ak = _R.category + "/" + _tl + "/" + _R.clips[_c2] + "_" + _R.dirs[_d2];
                assert_true(asset_anim_exists(_ak), _R.id + ": timeline animation " + _ak);
                var _a = asset_anim(_ak);
                assert_eq(asset_anim_length(_a), _R.c_frames[_c2], _ak + " frame count");
                assert_near(asset_anim_fps(_a), _R.c_fps[_c2], 0.0001, _ak + " fps");
            }
        }
    }
    return true;
}
