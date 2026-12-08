// scr_story_greymoor_boss (IDE folder Story) — Step 42: the Crowfoot captain (telegraphed charge, rally shout) and the
// Barrow Warden (slam, skeleton adds, phase 2 bone nova). A boss keeps the normal monster brain; ai_brain skips its turn
// while a special move runs (story_greymoor_boss_hold). Fight state is a plain struct in global.__gm.S.boss (saved by `greymoor`).
// TODO(step-61): nemesis hooks. TODO(step-65): the full boss framework (and raising a boss).

/// @function story_greymoor_boss_init()
function story_greymoor_boss_init() {
    global.__gm_boss = { snap: combat__snap_new(), out: array_create(16, undefined), fast: {} };
    render_register(RenderPass.SHADOWS, GM_OWNER, story_gm__draw_telegraphs, 40);
}

/// @function story_greymoor_boss_state(aid)
/// @returns {Struct} A fresh fight record (all numbers, so it survives a save)
function story_greymoor_boss_state(_aid) {
    return { aid: _aid, phase: 1, move: "", t: 0, cd: 3, add_t: 5, rally_t: 6, tx: 0, ty: 0, dx: 0, dy: 0,
             hit: false, seen: false, base: -1, rally_left: 0 };
}

/// @function story_greymoor_boss_update(tick)
function story_greymoor_boss_update(_tick) {
    if (!_tick || cut_active()) return;
    var _all = global.__gm.S.boss;
    var _h = actor_player_hero();
    if (_h == undefined) return;
    var _names = variable_struct_get_names(_all);
    for (var _i = 0; _i < array_length(_names); _i++) {
        var _s = _all[$ _names[_i]];
        var _a = actor_get(_s.aid);
        if (_a == undefined || !_a.alive || _a.map_id != _h.map_id || _a.ai == undefined) continue;
        var _d = point_distance(_a.pos_x, _a.pos_y, _h.pos_x, _h.pos_y);
        if (!_s.seen) {
            if (_d > 150) continue;
            _s.seen = true;
            if (_names[_i] == "warden") cut_play("greymoor_warden");
            continue;
        }
        if (_names[_i] == "warden") story_gm__warden(_s, _a, _h, _d);
        else story_gm__captain(_s, _a, _h, _d);
    }
}

function story_gm__boss_of(_aid) {
    var _all = global.__gm.S.boss;
    var _names = variable_struct_get_names(_all);
    for (var _i = 0; _i < array_length(_names); _i++) if (_all[$ _names[_i]].aid == _aid) return _all[$ _names[_i]];
    return undefined;
}

/// @function story_greymoor_boss_hold(actor)
/// @description Called by ai_brain. While a boss runs a special move it stands still (or charges) instead of thinking.
/// @returns {Bool} True: skip the normal monster brain this tick
function story_greymoor_boss_hold(_a) {
    if (global.__gm == undefined) return false;
    var _s = story_gm__boss_of(_a.aid);
    if (_s == undefined || _s.move == "") return false;
    _a.vel_x = (_s.move == "charging") ? _s.dx : 0;
    _a.vel_y = (_s.move == "charging") ? _s.dy : 0;
    return true;
}

function story_gm__hit(_a, _attack, _x, _y, _r) {
    var _B = global.__gm_boss;
    var _A = combat_attack(_attack);
    if (_A == undefined) return false;
    var _mult = story_greymoor_knob("monster_dmg_mult", 1);
    combat_snapshot(_B.snap, _a, _A, _A.base * _mult);
    var _n = actor_query_radius(_a.map_id, _x, _y, _r, _B.out, ACTOR_KIND_ALL, _a.aid);
    var _any = false;
    for (var _i = 0; _i < _n; _i++) {
        var _t = _B.out[_i];
        if (actor_relation(_a, _t) != ActorRel.HOSTILE) continue;
        combat_deal(_B.snap, _t);
        _any = true;
    }
    return _any;
}

function story_gm__warden(_s, _a, _h, _d) {
    if (_s.phase == 1 && actor_get_hp(_a) < actor_get_hp_max(_a) * 0.5) {
        _s.phase = 2;
        _s.cd = 2;
    }
    if (_s.phase == 2 && global.__gm_boss.fast[$ string(_a.aid)] != true) {        // once per session (again after a load)
        global.__gm_boss.fast[$ string(_a.aid)] = true;
        stats_mod_add(_a, "move_speed", "mul", story_greymoor_knob("phase2_speed", 1.25), "greymoor:phase");
    }
    if (_s.move != "") {
        _s.t -= DT;
        if (_s.t > 0) return;
        if (_s.move == "slam") story_gm__hit(_a, "warden_slam", _s.tx, _s.ty, 32);
        else {
            story_gm__hit(_a, "warden_nova", _a.pos_x, _a.pos_y, 68);
            combat_fx_spawn_named("impact_spark", _a.pos_x, _a.pos_y, 0, _a.map_id);
        }
        _s.move = "";
        return;
    }
    if (_s.phase == 1) {
        _s.add_t -= DT;
        if (_s.add_t <= 0) {
            _s.add_t = story_greymoor_knob("adds_every_s", 20);
            story_gm__adds(_a);
        }
    }
    _s.cd -= DT;
    if (_s.cd > 0) return;
    if (_s.phase == 2 && _d < 90) {
        _s.move = "nova";
        _s.t = story_greymoor_knob("nova_telegraph_s", 1.2);
        _s.cd = story_greymoor_knob("nova_every_s", 8);
    } else if (_d < 60) {
        _s.move = "slam";
        _s.t = story_greymoor_knob("slam_telegraph_s", 0.8);
        _s.cd = story_greymoor_knob("slam_every_s", 6);
        _s.tx = _h.pos_x;
        _s.ty = _h.pos_y;
    }
}

/// Two skeletons, never more than the cap alive around the Warden.
function story_gm__adds(_a) {
    var _B = global.__gm_boss;
    var _n = actor_query_radius(_a.map_id, _a.pos_x, _a.pos_y, 320, _B.out, ACTOR_KIND_ALL, _a.aid);
    var _have = 0;
    for (var _i = 0; _i < _n; _i++) if (_B.out[_i].def_id == "skeleton") _have += 1;
    repeat (min(2, story_greymoor_knob("adds_cap", 4) - _have)) {
        var _ang = rng_range(global.rng.ai, 0, 360);
        var _k = actor_create("skeleton", _a.map_id, _a.pos_x + lengthdir_x(40, _ang), _a.pos_y + lengthdir_y(40, _ang));
        if (_k != undefined) story_greymoor_prepare(_k, 5, "");
    }
}

function story_gm__captain(_s, _a, _h, _d) {
    story_gm__rally(_s, _a);
    if (_s.move == "charge") {
        _s.t -= DT;
        if (_s.t > 0) return;
        _s.move = "charging";
        _s.t = story_greymoor_knob("charge_s", 0.45);
        _s.hit = false;
        return;
    }
    if (_s.move == "charging") {
        _s.t -= DT;
        if (!_s.hit) _s.hit = story_gm__hit(_a, "captain_charge", _a.pos_x, _a.pos_y, 16);
        if (_s.t <= 0) _s.move = "";
        return;
    }
    _s.cd -= DT;
    if (_s.cd > 0 || _d < 32 || _d > 130) return;
    var _sp = story_greymoor_knob("charge_speed", 220);
    var _dir = point_direction(_a.pos_x, _a.pos_y, _h.pos_x, _h.pos_y);
    _s.dx = lengthdir_x(_sp, _dir);
    _s.dy = lengthdir_y(_sp, _dir);
    _s.move = "charge";
    _s.t = story_greymoor_knob("charge_telegraph_s", 0.8);
    _s.cd = story_greymoor_knob("charge_every_s", 7);
}

/// "To me, Crowfoot!": nearby bandits hit harder for a while.
function story_gm__rally(_s, _a) {
    var _B = global.__gm_boss;
    var _was = _s.rally_left;
    _s.rally_left = max(0, _s.rally_left - DT);
    _s.rally_t -= DT;
    var _shout = (_s.rally_t <= 0);
    if (!_shout && !(_was > 0 && _s.rally_left == 0)) return;
    if (_shout) {
        _s.rally_t = story_greymoor_knob("rally_every_s", 15);
        _s.rally_left = story_greymoor_knob("rally_s", 8);
        hud_feed(T("greymoor.rally"), "bad");
    }
    var _m = _shout ? story_greymoor_knob("rally_mult", 1.15) : 1;
    var _n = actor_query_radius(_a.map_id, _a.pos_x, _a.pos_y, story_greymoor_knob("rally_px", 128), _B.out, ACTOR_KIND_ALL, -1);
    for (var _i = 0; _i < _n; _i++) {
        var _t = _B.out[_i];
        if (_t.def == undefined || _t.def.damage <= 0 || _t.cb == undefined || string_pos("bandit", _t.def_id) == 0 && _t.aid != _a.aid) continue;
        _t.cb.base_ovr = actor_creature_stat(_t.def.damage, _t.def.growth_dmg, stats_level(_t), _t.def.level) * _m * story_greymoor_knob("monster_dmg_mult", 1);
    }
}

/// Ground warnings: a filling circle for the slam and nova, a line for the charge.
function story_gm__draw_telegraphs() {
    if (global.__gm == undefined) return;
    var _all = global.__gm.S.boss;
    var _names = variable_struct_get_names(_all);
    var _col = draw_get_colour(), _al = draw_get_alpha();
    for (var _i = 0; _i < array_length(_names); _i++) {
        var _s = _all[$ _names[_i]];
        if (_s.move == "" || _s.move == "charging") continue;
        var _a = actor_get(_s.aid);
        if (_a == undefined || !_a.alive || _a.map_id != actor_current_map_id()) continue;
        draw_set_colour(make_colour_rgb(220, 60, 50));
        draw_set_alpha(0.35);
        if (_s.move == "charge") {
            var _len = story_greymoor_knob("charge_s", 0.45);
            draw_line_width(_a.pos_x, _a.pos_y, _a.pos_x + _s.dx * _len, _a.pos_y + _s.dy * _len, 12);
        } else {
            var _x = (_s.move == "slam") ? _s.tx : _a.pos_x;
            var _y = (_s.move == "slam") ? _s.ty : _a.pos_y;
            var _r = (_s.move == "slam") ? 30 : 68;
            draw_circle(_x, _y, _r, false);
            draw_set_alpha(0.9);
            draw_circle(_x, _y, _r, true);
        }
    }
    draw_set_colour(_col);
    draw_set_alpha(_al);
}
