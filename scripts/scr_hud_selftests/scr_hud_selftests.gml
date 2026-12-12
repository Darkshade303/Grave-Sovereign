/// scr_hud_selftests — Step 17 part B: HUD pure helpers, layout at the four logical GUI sizes, steady-state HUD
/// update without text builds, settings.json round trip + normalisation, character-creation rules, slot texts and
/// focus reachability / bounds of every Part B screen.

/// @function selftest_register_hud()
function selftest_register_hud() {
    selftest_register("hud.banner_timeline", selftest_hud_banner_timeline);
    selftest_register("hud.level_colour", selftest_hud_level_colour);
    selftest_register("hud.cooldown_text", selftest_hud_cooldown_text);
    selftest_register("hud.feed_merge", selftest_hud_feed_merge);
    selftest_register("hud.layout_sizes", selftest_hud_layout_sizes);
    selftest_register("hud.zero_alloc", selftest_hud_zero_alloc);
    selftest_register("ui.settings_normalize", selftest_ui_settings_normalize);
    selftest_register("ui.settings_roundtrip", selftest_ui_settings_roundtrip);
    selftest_register("ui.charcreate_name", selftest_ui_charcreate_name);
    selftest_register("ui.charcreate_model", selftest_ui_charcreate_model);
    selftest_register("ui.slot_text", selftest_ui_slot_text);
    selftest_register("ui.menu_focus", selftest_ui_menu_focus);
    selftest_register("ui.title_xform", selftest_ui_title_xform);
}

function selftest_hud_banner_timeline() {
    assert_eq(hud_banner_alpha(-1, 0.4, 2.5, 0.6), 0, "before the start");
    assert_near(hud_banner_alpha(0.2, 0.4, 2.5, 0.6), 0.5, 0.0001, "half way through the fade-in");
    assert_eq(hud_banner_alpha(1.0, 0.4, 2.5, 0.6), 1, "hold");
    assert_near(hud_banner_alpha(2.9, 0.4, 2.5, 0.6), 1, 0.0001, "end of the hold");
    assert_near(hud_banner_alpha(3.2, 0.4, 2.5, 0.6), 0.5, 0.0001, "half way through the fade-out");
    assert_eq(hud_banner_alpha(3.6, 0.4, 2.5, 0.6), 0, "gone");
    assert_eq(hud_banner_alpha(0, 0, 1, 0), 1, "no fade-in");
    return true;
}

function selftest_hud_level_colour() {
    var _cases = [[6, "bad"], [5, "bad"], [4, "warn"], [2, "warn"], [1, "text"], [0, "text"], [-2, "text"], [-3, "good"],
                  [-5, "good"], [-6, "muted"]];
    for (var _i = 0; _i < array_length(_cases); _i++)
        assert_eq(hud_level_colour_token(_cases[_i][0]), _cases[_i][1], "diff " + string(_cases[_i][0]));
    return true;
}

function selftest_hud_cooldown_text() {
    assert_eq(hud_cd_seconds(0), 0, "ready");
    assert_eq(hud_cd_seconds(0.5), 0, "under a second: sweep only");
    assert_eq(hud_cd_seconds(1), 0, "exactly 1 s: sweep only");
    assert_eq(hud_cd_seconds(1.01), 2, "ceil");
    assert_eq(hud_cd_seconds(2.2), 3, "ceil 2");
    assert_eq(hud_cd_seconds(3), 3, "whole");
    return true;
}

function selftest_hud_feed_merge() {
    var _F = hud_feed_create(8);
    hud_feed_push(_F, "a", "text", 5, false);
    hud_feed_push(_F, "a", "text", 5, false);
    hud_feed_push(_F, "a", "text", 5, false);
    assert_eq(_F.n, 1, "duplicates merge into one line");
    assert_eq(_F.count[0], 3, "count 3");
    hud_feed_tick(_F, 3, 4);
    hud_feed_push(_F, "a", "text", 5, false);
    assert_eq(_F.t[0], 0, "a merge restarts the timer");
    var _more = ["b", "c", "d", "e", "f"];
    for (var _i = 0; _i < 5; _i++) hud_feed_push(_F, _more[_i], "good", 5, false);
    assert_eq(_F.n, 5, "max 5 lines");
    assert_eq(_F.base[0], "b", "the oldest line went");
    assert_eq(_F.base[4], "f", "newest last");
    assert_eq(_F.col[1], "good", "colour token kept");
    hud_feed_tick(_F, 1, 4);
    assert_eq(_F.n, 5, "still alive after 1 s");
    hud_feed_tick(_F, 3.5, 4);
    assert_eq(_F.n, 0, "all expired after 4 s");
    return true;
}

function selftest_hud_layout_sizes() {
    var _sizes = [[640, 360], [960, 540], [1280, 720], [1440, 810]];
    var _L = hud_layout_create();
    for (var _k = 0; _k < array_length(_sizes); _k++) {
        var _gw = _sizes[_k][0], _gh = _sizes[_k][1];
        hud_layout(_gw, _gh, _L);
        var _rects = [_L.vitals, _L.buffs, _L.taint, _L.minions, _L.hotbar, _L.xp, _L.minimap, _L.clock, _L.quest, _L.crowns,
                      _L.target, _L.banner, _L.feed, _L.save];
        var _names = ["vitals", "buffs", "taint", "minions", "hotbar", "xp", "minimap", "clock", "quest", "crowns", "target",
                      "banner", "feed", "save"];
        var _at = " at " + string(_gw) + "x" + string(_gh);
        for (var _i = 0; _i < array_length(_rects); _i++) {
            var _r = _rects[_i];
            assert_true(_r[2] > 0 && _r[3] > 0, _names[_i] + " has a size" + _at);
            assert_true(_r[0] >= 0 && _r[1] >= 0 && _r[0] + _r[2] <= _gw && _r[1] + _r[3] <= _gh, _names[_i] + " inside the screen" + _at);
            for (var _j = _i + 1; _j < array_length(_rects); _j++) {
                var _q = _rects[_j];
                var _hit = _r[0] < _q[0] + _q[2] && _q[0] < _r[0] + _r[2] && _r[1] < _q[1] + _q[3] && _q[1] < _r[1] + _r[3];
                assert_true(!_hit, _names[_i] + " / " + _names[_j] + " do not overlap" + _at);
            }
        }
        assert_true(_L.feed[2] >= 120, "feed keeps a readable width" + _at);
    }
    return true;
}

/// Steady HUD frames (hudtest values, fixed dt 0) build no text runs after the warm-up.
function selftest_hud_zero_alloc() {
    var _H = global.__hud;
    var _was_test = _H.test, _was_on = _H.on;
    try {
        _H.on = true;
        hud_test(true);
        hud_update(GameState.PLAYING, 0);
        hud_update(GameState.PLAYING, 0);
        assert_true(_H.shown, "shown in hudtest");
        var _st0 = ui_text_stats();
        for (var _f = 0; _f < 30; _f++) hud_update(GameState.PLAYING, 0);
        var _st1 = ui_text_stats();
        assert_eq(_st1.runs_made, _st0.runs_made, "no runs built in steady frames");
        assert_eq(_H.F.n, 0, "no feed lines at t = 0");
    } finally {
        hud_test(_was_test);
        _H.on = _was_on;
        hud_update(GameState.BOOT, 0);            // hides again, toasts back down
    }
    return true;
}

function selftest_ui_settings_normalize() {
    var _d = ui_settings_normalize(undefined);
    assert_eq(_d.video.window_scale, 0, "default window: auto");
    assert_eq(_d.video.gui_scale, 0, "default gui: auto");
    assert_eq(_d.video.fullscreen, false, "default windowed");
    var _s = ui_settings_normalize({ video: { window_scale: 1, gui_scale: 9, fullscreen: "yes" } });
    assert_eq(_s.video.window_scale, 0, "1x window refused (2..4 or auto)");
    assert_eq(_s.video.gui_scale, 4, "gui scale clamped");
    assert_eq(_s.video.fullscreen, false, "a string is not a bool");
    var _t = ui_settings_normalize({ video: { window_scale: 3.7, gui_scale: 2, fullscreen: true } });
    assert_eq(_t.video.window_scale, 3, "floored");
    assert_eq(_t.video.gui_scale, 2, "gui 2");
    assert_eq(_t.video.fullscreen, true, "fullscreen");
    assert_eq(ui_settings_cycle([0, 2, 3, 4], 4, 1), 0, "cycle wraps forward");
    assert_eq(ui_settings_cycle([0, 2, 3, 4], 0, -1), 4, "cycle wraps back");
    assert_eq(ui_settings_cycle([0, 2, 3, 4], 7, 1), 2, "unknown value starts at the first");
    return true;
}

function selftest_ui_settings_roundtrip() {
    var _dir = game_save_id + SAVE_ST_DIR;
    if (!directory_exists(_dir)) directory_create(_dir);
    var _p = _dir + "settings_st.json";
    var _files = [_p, _p + ".bak", _p + ".tmp"];
    for (var _i = 0; _i < 3; _i++) if (file_exists(_files[_i])) file_delete(_files[_i]);
    try {
        var _r0 = ui_settings_load(_p);
        assert_eq(_r0.source, "defaults", "no file: defaults");
        var _a = ui_settings_normalize({ video: { window_scale: 3, gui_scale: 2, fullscreen: true } });
        assert_true(ui_settings_write_atomic(_p, ui_settings_encode(_a)), "first write");
        assert_true(!file_exists(_p + ".tmp"), "no temp file left");
        var _r1 = ui_settings_load(_p);
        assert_eq(_r1.source, "file", "read back from the file");
        assert_eq(_r1.s.video.window_scale, 3, "window 3");
        assert_eq(_r1.s.video.gui_scale, 2, "gui 2");
        assert_eq(_r1.s.video.fullscreen, true, "fullscreen");
        var _b = ui_settings_normalize({ video: { window_scale: 4, gui_scale: 0, fullscreen: false } });
        assert_true(ui_settings_write_atomic(_p, ui_settings_encode(_b)), "second write");
        assert_true(file_exists(_p + ".bak"), "the old file is kept as .bak");
        assert_true(ui_settings_write_atomic(_p, "not json {"), "a damaged file (simulated)");
        log_set_expected(true);
        var _r2 = ui_settings_load(_p);
        log_set_expected(false);
        assert_eq(_r2.source, "backup", "damaged file: the .bak is used");
        assert_eq(_r2.s.video.window_scale, 4, "backup values");
    } finally {
        log_set_expected(false);
        for (var _k = 0; _k < 3; _k++) if (file_exists(_files[_k])) file_delete(_files[_k]);
    }
    return true;
}

function selftest_ui_charcreate_name() {
    assert_eq(ui_charcreate_name_clean("  Bob  "), "Bob", "trimmed");
    assert_true(ui_charcreate_name_ok("Bob"), "plain name");
    assert_true(!ui_charcreate_name_ok(""), "empty refused");
    assert_true(!ui_charcreate_name_ok("   "), "blank refused");
    assert_true(!ui_charcreate_name_ok("[c=bad]X"), "markup refused");
    assert_eq(ui_charcreate_name_clean("[c=bad]X"), "c=bad]X", "the [ is dropped");
    assert_true(ui_charcreate_name_ok("Zoë"), "accented letter the font has");
    assert_true(ui_charcreate_name_ok("Abcdefghijklmnop"), "16 characters");
    assert_true(!ui_charcreate_name_ok("Abcdefghijklmnopq"), "17 characters refused");
    assert_eq(string_length(ui_charcreate_name_clean("Abcdefghijklmnopq")), 16, "cut to 16");
    assert_eq(ui_charcreate_seed_value(""), 0, "blank seed = random");
    assert_eq(ui_charcreate_seed_value("123"), 123, "typed seed");
    assert_eq(ui_charcreate_seed_value("12a3"), 123, "digits only");
    assert_eq(ui_charcreate_seed_value("99999999999"), SAVE_SEED_MAX, "clamped to 2^31 - 1");
    assert_eq(ui_charcreate_seed_value("0"), 1, "0 typed -> 1");
    return true;
}

function selftest_ui_charcreate_model() {
    var _M = ui_charcreate_model();
    assert_eq(array_length(ui_charcreate_list(_M, "sex")), 2, "male and female");
    assert_eq(array_length(ui_charcreate_list(_M, "build")), 3, "3 builds");
    assert_eq(array_length(ui_charcreate_list(_M, "hair_style")), 14, "14 male hair styles");
    assert_eq(array_length(ui_charcreate_list(_M, "face")), 23, "23 male faces");
    assert_eq(array_length(ui_charcreate_list(_M, "makeup")), 0, "no make-up for a male character");
    assert_eq(array_length(ui_charcreate_list(_M, "outfit")), 3, "3 outfits per sex");
    var _L = ui_charcreate_look(_M);
    assert_true(array_get_index(_L.layers, "outfit_start_m_tunic_average") >= 0, "default outfit");
    assert_true(array_get_index(_L.layers, "hair_shoulder") >= 0, "default hair style");
    assert_eq(_L.profile.makeup, "none", "male profile has no make-up");
    assert_eq(_L.tints.skin, asset_tint_colour("#f7dcc0"), "default skin tint");
    _M.ix.beard = 3;
    assert_true(array_get_index(ui_charcreate_look(_M).layers, "hair_beard_full") >= 0, "beard layer");
    _M.ix.sex = 1;
    var _F = ui_charcreate_look(_M);
    assert_true(array_get_index(_F.layers, "outfit_start_f_dress_average") >= 0, "female outfit");
    assert_eq(_F.profile.beard, "none", "no beard on a female character");
    assert_eq(array_length(ui_charcreate_list(_M, "beard")), 0, "beards are not offered");
    assert_eq(array_length(ui_charcreate_list(_M, "hair_style")), 14, "14 female hair styles");
    assert_eq(array_length(ui_charcreate_list(_M, "face")), 23, "23 female faces");
    assert_true(array_length(ui_charcreate_list(_M, "makeup")) > 1 && array_length(ui_charcreate_list(_M, "beauty")) > 1, "make-up and beauty marks");
    var _male_hair = ui_charcreate_list(ui_charcreate_model(), "hair_style");
    var _female_hair = ui_charcreate_list(_M, "hair_style");
    for (var _a = 0; _a < array_length(_male_hair); _a++) {
        for (var _b = 0; _b < array_length(_female_hair); _b++) assert_true(_male_hair[_a].id != _female_hair[_b].id, "hair belongs to one sex");
    }
    // every combination of the choices that pick art has its layers and portrait frames
    var _layers = anim_rig_layers("humanoid");
    var _keys = ui_charcreate_keys();
    var _bad = "";
    for (var _s = 0; _s < 2; _s++) {
        _M.ix.sex = _s;
        for (var _k = 0; _k < array_length(_keys); _k++) {
            if (_keys[_k] == "sex") continue;
            var _keep = _M.ix[$ _keys[_k]];
            var _n = array_length(ui_charcreate_list(_M, _keys[_k]));
            for (var _i = 0; _i < _n; _i++) {
                _M.ix[$ _keys[_k]] = _i;
                var _look = ui_charcreate_look(_M);
                for (var _l = 0; _l < array_length(_look.layers); _l++) {
                    if (array_get_index(_layers, _look.layers[_l]) < 0) _bad += _look.layers[_l] + " ";
                }
                var _parts = ui_portrait_parts(_M.app, _look.profile);
                for (var _p = 0; _p < array_length(_parts); _p++) {
                    if (asset_frame_status(_parts[_p].h) == 2) _bad += asset_frame_key(_parts[_p].h) + " ";
                }
            }
            _M.ix[$ _keys[_k]] = _keep;
        }
    }
    assert_eq(_bad, "", "missing creator art");
    return true;
}

function selftest_ui_slot_text() {
    var _ok = { slot: "1", code: "ok", ok: true, which: ".sav", reason: "",
        header: { hero_name: "Ash", level: 3, location: "no.such.key", timestamp_iso: "2026-12-05T10:20:30", playtime_s: 3725,
                  mode: "normal", world_seed: 42 } };
    var _t = ui_menu_slot_text(_ok);
    assert_true(string_pos("Ash", _t) > 0, "hero name");
    assert_true(string_pos("2026-12-05 10:20", _t) > 0, "timestamp without seconds");
    assert_true(string_pos("1:02:05", _t) > 0, "playtime");
    assert_true(string_pos("42", _t) > 0, "seed");
    assert_true(string_pos("\n", _t) > 0, "two lines");
    _ok.header.hero_name = "";
    assert_true(string_pos(T("ui.slots.nameless"), ui_menu_slot_text(_ok)) > 0, "old save: nameless");
    var _bak = { slot: "2", code: "ok", ok: true, which: ".bak", reason: "", header: _ok.header };
    assert_true(string_pos(".bak", ui_menu_slot_text(_bak)) > 0, "loaded from the backup is shown");
    assert_eq(ui_menu_slot_text({ slot: "2", code: "empty", ok: false, header: undefined, which: "", reason: "" }),
        T("ui.slots.empty", [T("ui.slots.slot", ["2"])]), "empty");
    assert_eq(ui_menu_slot_text({ slot: "auto", code: "corrupt", ok: false, header: undefined, which: "", reason: "x" }),
        T("ui.slots.corrupt", [T("ui.slots.autosave")]), "corrupt autosave");
    assert_eq(ui_menu_slot_text({ slot: "3", code: "newer", ok: false, header: undefined, which: "", reason: "x" }),
        T("ui.slots.newer", [T("ui.slots.slot", ["3"])]), "newer version");
    return true;
}

/// Every Part B screen, built without being pushed, at the smallest and largest logical sizes: all shown widgets
/// inside the screen, focusable widgets do not overlap, every enabled focusable reachable from the first by
/// directional navigation (no dead ends).
function selftest_ui_menu_focus() {
    var _alive0 = global.__ui.widgets_alive;
    var _sizes = [[640, 360], [1440, 810]];
    var _mk = [ui_menu_main_screen, ui_menu_pause_screen, ui_settings_screen, ui_charcreate_screen];
    var _slots = [false, true];
    var _screens = [];
    for (var _i = 0; _i < array_length(_mk); _i++) array_push(_screens, _mk[_i]());
    for (var _j = 0; _j < 2; _j++) array_push(_screens, ui_menu_slots_screen(_slots[_j]));
    for (var _s = 0; _s < array_length(_screens); _s++) {
        var _S = _screens[_s];
        _S.on_push(_S);
        for (var _k = 0; _k < array_length(_sizes); _k++) {
            var _gw = _sizes[_k][0], _gh = _sizes[_k][1];
            _S.dirty = true;
            ui__layout_screen(_S, _gw, _gh);
            var _at = _S.name + " at " + string(_gw) + "x" + string(_gh);
            selftest__hud_bounds(_S.root, _gw, _gh, _at);
            selftest__hud_reach(_S, _at);
        }
        ui__free_tree(_S.root);
    }
    assert_eq(global.__ui.widgets_alive, _alive0, "widgets freed");
    return true;
}

function selftest__hud_bounds(_w, _gw, _gh, _at) {
    if (!_w.shown) return;
    if (_w.ww > 0 && _w.wh > 0)
        assert_true(_w.wx >= 0 && _w.wy >= 0 && _w.wx + _w.ww <= _gw && _w.wy + _w.wh <= _gh,
            ui_kind_name(_w.kind) + " '" + string_copy(_w.text, 1, 20) + "' inside, " + _at);
    for (var _i = 0; _i < array_length(_w.children); _i++) selftest__hud_bounds(_w.children[_i], _gw, _gh, _at);
}

function selftest__hud_reach(_S, _at) {
    var _F = [];
    for (var _i = 0; _i < array_length(_S.focusables); _i++) if (_S.focusables[_i].enabled && ui__visible_in_tree(_S.focusables[_i])) array_push(_F, _S.focusables[_i]);
    var _n = array_length(_F);
    assert_true(_n >= 1, "focusables, " + _at);
    for (var _a = 0; _a < _n; _a++) for (var _b = _a + 1; _b < _n; _b++) {
        var _p = _F[_a], _q = _F[_b];
        var _hit = _p.wx < _q.wx + _q.ww && _q.wx < _p.wx + _p.ww && _p.wy < _q.wy + _q.wh && _q.wy < _p.wy + _p.wh;
        assert_true(!_hit, "focusables do not overlap, " + _at);
    }
    var _seen = array_create(_n, false);
    var _queue = [0];
    _seen[0] = true;
    var _cnt = 1;
    while (array_length(_queue) > 0) {
        var _cur = _F[_queue[0]];
        array_delete(_queue, 0, 1);
        for (var _d = 0; _d < 4; _d++) {
            var _t = ui_focus_target(_S, _cur, _d);
            if (_t == undefined) continue;
            var _ti = array_get_index(_F, _t);
            if (_ti >= 0 && !_seen[_ti]) { _seen[_ti] = true; _cnt += 1; array_push(_queue, _ti); }
        }
    }
    assert_eq(_cnt, _n, "every focusable reachable from the first, " + _at);
}
