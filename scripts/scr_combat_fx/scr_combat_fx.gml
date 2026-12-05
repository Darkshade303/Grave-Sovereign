// scr_combat_fx (IDE folder Combat) — Step 19: what combat shows. Damage numbers (GUI layer, Step 17 font, pooled cap
// combat.numbers.cap: rise 24 GUI px over 0.7 s then fade; colour by type; crits TITLE + "!"; DoT ticks merged per
// actor per second by the combat tick), pooled sprite effects (vfx.json rows, Step 23 compatible), corpse drawing
// (last death frame), the DPS meter, `debug combat` hit shapes, the "You died" text, the F3 `combat` line and
// combat_update (projectiles + effects + timers, profiled as "combat"). Docs: docs/systems/combat.md §5, §10.

#macro COMBAT_NUM_ORDER    440          // GUI pass: under the HUD (450) and the menus (500)

/// @function combat_fx_init(C)
function combat_fx_init(_C) {
    var _n = _C.cfg.num_cap;
    _C.n_live = array_create(_n, false); _C.n_wx = array_create(_n, 0); _C.n_wy = array_create(_n, 0); _C.n_age = array_create(_n, 0);
    _C.n_col = array_create(_n, c_white); _C.n_kind = array_create(_n, 0); _C.n_run = array_create(_n, undefined);
    _C.n_nc = array_create(_n, undefined); _C.n_ncc = array_create(_n, undefined); _C.n_next = 0; _C.n_count = 0;
    for (var _i = 0; _i < _n; _i++) {
        _C.n_nc[_i] = ui_text_num_create(FontSize.BODY);
        _C.n_ncc[_i] = ui_text_num_create(FontSize.TITLE, "!");
    }
    _C.run_immune = undefined;
    var _f = _C.cfg.fx_cap;
    _C.e_live = array_create(_f, false); _C.e_x = array_create(_f, 0); _C.e_y = array_create(_f, 0); _C.e_map = array_create(_f, "");
    _C.e_col = array_create(_f, c_white); _C.e_oy = array_create(_f, 0); _C.e_P = array_create(_f, undefined); _C.e_next = 0; _C.e_n = 0;
    for (var _j = 0; _j < _f; _j++) _C.e_P[_j] = new AnimPlayer();
    _C.e_drawer = rq_drawer_register("combat_fx", combat__draw_effect);
    _C.c_drawer = rq_drawer_register("combat_corpse", combat__draw_corpse);
    // DPS meter: 1 s buckets over 5 s
    _C.dps_b = array_create(5, 0); _C.dps_i = 0; _C.dps_t = 0; _C.dps_total = 0; _C.dps_max = 0; _C.dps_hits = 0; _C.dps_crits = 0;
    _C.dps_lines = ["", ""]; _C.dps_refresh = 0; _C.dps_runs = [undefined, undefined];
    _C.dead_run = undefined; _C.dead_hint = undefined;
    render_register(RenderPass.ENTITIES, COMBAT_OWNER, combat__submit_fx, 21);
    render_register(RenderPass.WORLD_UI, COMBAT_OWNER, combat__draw_debug, 30);
    render_register(RenderPass.GUI, COMBAT_OWNER, combat__draw_gui, COMBAT_NUM_ORDER);
    dev_overlay_add_section("combat", combat__overlay_lines);
}

/// @function combat_fx_shutdown()
function combat_fx_shutdown() {
    render_unregister_owner(COMBAT_OWNER);
}

/// Drops numbers and effects (load, new game).
/// @function combat_fx_clear()
function combat_fx_clear() {
    var _C = global.__combat;
    for (var _i = 0; _i < _C.cfg.num_cap; _i++) _C.n_live[_i] = false;
    for (var _j = 0; _j < _C.cfg.fx_cap; _j++) _C.e_live[_j] = false;
    _C.n_count = 0; _C.e_n = 0;
}

// =====================================================================================
// Per frame (obj_game Step after actor_update, while actors tick)
// =====================================================================================

/// @function combat_update(tick)
/// @description Projectiles, effects, number ages, debug shape timers, DPS buckets. Profiled as "combat"
///              (budget combat.budget_ms with 50 fighters + 100 projectiles). Runs only while actors tick: pause,
///              menus and the Character screen hold projectiles, effects and numbers.
function combat_update(_tick) {
    var _C = global.__combat;
    if (_C == undefined || !_tick) return;
    dev_prof_begin("combat");
    var _t0 = get_timer();
    var _cur = actor_current_map_id();
    combat_projectiles_update(_cur, (_cur != "" && world_maps_active()) ? world_maps_map() : undefined);
    // effects
    if (_C.e_n > 0) {
        for (var _j = 0; _j < _C.cfg.fx_cap; _j++) {
            if (!_C.e_live[_j]) continue;
            var _P = _C.e_P[_j];
            _P.advance(_P.rate);
            if (_P.finished) { _C.e_live[_j] = false; _C.e_n -= 1; }
        }
    }
    // numbers
    if (_C.n_count > 0) {
        var _life = _C.cfg.num_life;
        for (var _i = 0; _i < _C.cfg.num_cap; _i++) {
            if (!_C.n_live[_i]) continue;
            _C.n_age[_i] += DT;
            if (_C.n_age[_i] >= _life) { _C.n_live[_i] = false; _C.n_count -= 1; }
        }
    }
    // debug shapes
    if (_C.debug) for (var _s = 0; _s < _C.sh_n; _s++) if (_C.sh_t[_s] > 0) _C.sh_t[_s] -= DT;
    // DPS buckets (1 s)
    _C.dps_t += DT;
    if (_C.dps_t >= 1) {
        _C.dps_t -= 1;
        _C.dps_i = (_C.dps_i + 1) mod 5;
        _C.dps_b[_C.dps_i] = 0;
    }
    _C.dps_refresh -= 1;
    if (_C.dps_on && _C.dps_refresh <= 0) { _C.dps_refresh = 15; combat__dps_build(); }
    _C.upd_us = get_timer() - _t0;
    _C.upd_avg = _C.upd_avg * 0.95 + _C.upd_us * 0.05;
    _C.upd_max = max(_C.upd_max * 0.999, _C.upd_us);
    dev_prof_end("combat");
}

// =====================================================================================
// Damage numbers
// =====================================================================================

/// @function combat_fx_number(actor, value, type, crit, kind)
/// @description kind 0 = damage of `type` (colour by type), 1 = "Immune" (grey), 2 = heal (green). Oldest slot is
///              reused when the pool is full. The run is built on spawn (number caches: on change only).
function combat_fx_number(_a, _v, _type, _crit, _kind) {
    var _C = global.__combat;
    if (_a == undefined || _a.map_id != actor_current_map_id()) return;
    var _i = _C.n_next;
    _C.n_next = (_i + 1) mod _C.cfg.num_cap;
    if (!_C.n_live[_i]) _C.n_count += 1;
    _C.n_live[_i] = true;
    _C.n_age[_i] = 0;
    _C.n_wx[_i] = _a.pos_x + ((_C.n_next mod 3) - 1) * 3;     // small spread so stacked numbers stay readable
    _C.n_wy[_i] = _a.pos_y - 22;
    _C.n_kind[_i] = _kind;
    if (_kind == 1) {
        if (_C.run_immune == undefined) _C.run_immune = ui_text_build(T("combat.immune"), FontSize.BODY, 0);
        _C.n_run[_i] = _C.run_immune;
        _C.n_col[_i] = _C.col_immune;
    } else {
        _C.n_col[_i] = (_kind == 2) ? _C.col_heal : _C.type_col[clamp(_type, 0, COMBAT_TYPES - 1)];
        _C.n_run[_i] = _crit ? ui_text_num_set(_C.n_ncc[_i], max(0, round(_v))) : ui_text_num_set(_C.n_nc[_i], max(0, round(_v)));
    }
}

/// @function combat_fx_number_count()
/// @returns {Real}
function combat_fx_number_count() { return global.__combat.n_count; }

// =====================================================================================
// Effects (pooled AnimPlayers; vfx.json rows)
// =====================================================================================

/// @function combat_fx_spawn(vfx, x, y, angle, [map_id])
/// @description vfx = compiled row (or undefined: nothing). {dir} rows pick the direction of the angle. Feet-level
///              position; the row's offset applies at draw. Oldest slot reused when full. Effects for another map
///              than the current one are dropped (selftest map, off-map fights).
function combat_fx_spawn(_V, _x, _y, _ang, _map = "") {
    if (_V == undefined) return;
    if (_map != "" && _map != actor_current_map_id()) return;
    var _C = global.__combat;
    var _j = _C.e_next;
    _C.e_next = (_j + 1) mod _C.cfg.fx_cap;
    if (!_C.e_live[_j]) _C.e_n += 1;
    _C.e_live[_j] = true;
    _C.e_x[_j] = _x + _V.ox;
    _C.e_y[_j] = _y;
    _C.e_map[_j] = actor_current_map_id();
    _C.e_col[_j] = _V.col;
    var _P = _C.e_P[_j];
    _P.play(_V.anim[_V.dirs ? combat_face_of(_ang) : 0], true, true);
    _P.rate = _V.fps_rate;
    _C.e_oy[_j] = _V.oy;                   // vertical draw offset above the feet point
}

/// @function combat_fx_spawn_named(id, x, y, angle, [map_id])
function combat_fx_spawn_named(_id, _x, _y, _ang, _map = "") {
    combat_fx_spawn(global.__combat.vfx[$ _id], _x, _y, _ang, _map);
}

/// @function combat_fx_count()
/// @returns {Real}
function combat_fx_count() { return global.__combat.e_n; }

/// ENTITIES pass: effects (sorted just in front of their feet point) and corpses (behind living actors).
function combat__submit_fx() {
    var _C = global.__combat;
    if (_C == undefined) return;
    var _q = render_rq();
    var _cur = actor_current_map_id();
    var _vx = cam_view_x() - 32, _vy = cam_view_y() - 32, _vw = VIEW_W + 64, _vh = VIEW_H + 64;
    if (_C.e_n > 0) {
        for (var _j = 0; _j < _C.cfg.fx_cap; _j++) {
            if (!_C.e_live[_j] || _C.e_map[_j] != _cur) continue;
            var _x = _C.e_x[_j], _y = _C.e_y[_j];
            if (_x < _vx || _y < _vy || _x > _vx + _vw || _y > _vy + _vh) continue;
            rq_submit(_q, _y + 2, 0, _C.e_drawer, _j);
        }
    }
    var _cap = _C.cfg.corpse_cap;
    for (var _c = 0; _c < _C.c_n; _c++) {
        var _k = (_C.c_head + _c) mod _cap;
        if (_C.c_map[_k] != _cur) continue;
        if (_C.c_look[_k] == undefined) {                       // Step 20: sheet creatures with a corpse sprite
            var _Dc = actor_def(_C.c_def[_k]);
            if (_Dc == undefined || _Dc.corpse < 0) continue;
        }
        var _cx = _C.c_x[_k], _cy = _C.c_y[_k];
        if (_cx < _vx || _cy < _vy || _cx > _vx + _vw || _cy > _vy + _vh) continue;
        if (_C.c_victim[_k] >= 0 && actor_get(_C.c_victim[_k]) != undefined) continue;   // still playing its death clip
        rq_submit(_q, _cy - 1, 0, _C.c_drawer, _k);
    }
}

function combat__draw_effect(_j) {
    var _C = global.__combat;
    var _P = _C.e_P[_j];
    _P.draw(floor(_C.e_x[_j]), floor(_C.e_y[_j] + _C.e_oy[_j]), false, _C.e_col[_j], 1, 1);
}

function combat__draw_corpse(_k) {
    var _C = global.__combat;
    if (_C.c_look[_k] == undefined) { asset_draw(_C.c_fr[_k], floor(_C.c_x[_k]), floor(_C.c_y[_k])); return; }
    anim_draw(_C.c_look[_k], _C.c_ci[_k], _C.c_di[_k], _C.c_fr[_k], floor(_C.c_x[_k]), floor(_C.c_y[_k]));
}

// =====================================================================================
// DPS meter (hero + legion damage)
// =====================================================================================

/// @function combat_fx_dps_add(amt, crit, dot)
function combat_fx_dps_add(_amt, _crit, _dot) {
    var _C = global.__combat;
    _C.dps_b[_C.dps_i] += _amt;
    _C.dps_total += _amt;
    if (!_dot) {
        _C.dps_hits += 1;
        if (_crit) _C.dps_crits += 1;
        _C.dps_max = max(_C.dps_max, _amt);
    }
}

/// @function combat_dps_reset()
function combat_dps_reset() {
    var _C = global.__combat;
    for (var _i = 0; _i < 5; _i++) _C.dps_b[_i] = 0;
    _C.dps_total = 0; _C.dps_max = 0; _C.dps_hits = 0; _C.dps_crits = 0; _C.dps_refresh = 0;
}

/// @function combat_dps_5s()
/// @returns {Real} Damage per second over the last 5 s (rolling)
function combat_dps_5s() {
    var _C = global.__combat;
    var _s = 0;
    for (var _i = 0; _i < 5; _i++) _s += _C.dps_b[_i];
    return _s / 5;
}

function combat__dps_build() {
    var _C = global.__combat;
    var _cr = (_C.dps_hits > 0) ? (100 * _C.dps_crits / _C.dps_hits) : 0;
    var _l = T("combat.dps_line", [string_format(combat_dps_5s(), 1, 1), string(round(_C.dps_total)), string(round(_C.dps_max)), string_format(_cr, 1, 1)]);
    if (_l != _C.dps_lines[1]) { _C.dps_lines[1] = _l; _C.dps_runs[1] = ui_text_build(_l, FontSize.BODY, 0); }
    if (_C.dps_runs[0] == undefined) _C.dps_runs[0] = ui_text_build(T("combat.dps_title"), FontSize.BODY, 0);
}

// =====================================================================================
// Drawing: GUI (numbers, DPS, "You died"), WORLD_UI (debug shapes)
// =====================================================================================

function combat__draw_gui() {
    var _C = global.__combat;
    if (_C == undefined) return;
    var _sh = ui_theme_colour("shadow");
    if (_C.n_count > 0) {
        var _life = _C.cfg.num_life, _fade = max(0.01, _C.cfg.num_fade), _rise = _C.cfg.num_rise;
        for (var _i = 0; _i < _C.cfg.num_cap; _i++) {
            if (!_C.n_live[_i]) continue;
            var _r = _C.n_run[_i];
            if (_r == undefined) continue;
            var _age = _C.n_age[_i];
            var _u = clamp(_age / _life, 0, 1);
            var _gx = render_world_to_gui_x(_C.n_wx[_i]);
            var _gy = render_world_to_gui_y(_C.n_wy[_i]) - _rise * (1 - (1 - _u) * (1 - _u));    // ease-out rise
            var _al = clamp((_life - _age) / _fade, 0, 1);
            ui_text_draw_run(_r, floor(_gx - _r.w / 2), floor(_gy - _r.h), _C.n_col[_i], _al, 0, 0, UiFx.OUTLINE, _sh);
        }
    }
    if (_C.dps_on && _C.dps_runs[1] != undefined) {
        var _x = 8, _y = floor(render_gui_h() * 0.45);
        ui_text_draw_run(_C.dps_runs[0], _x, _y, ui_theme_colour("accent"), 1, 0, 0, UiFx.SHADOW, _sh);
        ui_text_draw_run(_C.dps_runs[1], _x, _y + 13, ui_theme_colour("text"), 1, 0, 0, UiFx.SHADOW, _sh);
    }
    if (_C.hero_dead) {
        if (_C.dead_run == undefined) {
            _C.dead_run = ui_text_build(T("combat.you_died"), FontSize.TITLE, 0);
            _C.dead_hint = ui_text_build(T("combat.you_died_hint"), FontSize.BODY, 0);
        }
        var _gw = render_gui_w(), _gh = render_gui_h();
        ui_text_draw_run(_C.dead_run, floor((_gw - _C.dead_run.w) / 2), floor(_gh * 0.4), ui_theme_colour("bad"), 1, 0, 0, UiFx.OUTLINE, _sh);
        ui_text_draw_run(_C.dead_hint, floor((_gw - _C.dead_hint.w) / 2), floor(_gh * 0.4) + 22, ui_theme_colour("muted"), 1, 0, 0, UiFx.SHADOW, _sh);
    }
}

function combat__draw_debug() {
    var _C = global.__combat;
    if (_C == undefined || !_C.debug) return;
    var _col = draw_get_colour(), _al = draw_get_alpha();
    draw_set_alpha(0.8);
    for (var _s = 0; _s < _C.sh_n; _s++) {
        if (_C.sh_t[_s] <= 0) continue;
        var _x = _C.sh_x[_s], _y = _C.sh_y[_s], _ang = _C.sh_ang[_s], _a = _C.sh_a[_s], _b = _C.sh_b[_s];
        draw_set_colour(c_red);
        switch (_C.sh_kind[_s]) {
            case CombatShape.ARC:
                var _h = _b * 0.5;
                var _steps = 8;
                var _px = _x, _py = _y;
                for (var _k = 0; _k <= _steps; _k++) {
                    var _aa = _ang - _h + _b * _k / _steps;
                    var _qx = _x + lengthdir_x(_a, _aa), _qy = _y + lengthdir_y(_a, _aa);
                    draw_line(_px, _py, _qx, _qy);
                    _px = _qx; _py = _qy;
                }
                draw_line(_px, _py, _x, _y);
                break;
            case CombatShape.RECT:
                var _ux = lengthdir_x(1, _ang), _uy = lengthdir_y(1, _ang), _w = _b * 0.5;
                var _x0 = _x - _uy * _w, _y0 = _y + _ux * _w, _x1 = _x + _uy * _w, _y1 = _y - _ux * _w;
                draw_line(_x0, _y0, _x1, _y1);
                draw_line(_x1, _y1, _x1 + _ux * _a, _y1 + _uy * _a);
                draw_line(_x1 + _ux * _a, _y1 + _uy * _a, _x0 + _ux * _a, _y0 + _uy * _a);
                draw_line(_x0 + _ux * _a, _y0 + _uy * _a, _x0, _y0);
                break;
            case CombatShape.CIRCLE:
                draw_circle(_x + lengthdir_x(_b, _ang), _y + lengthdir_y(_b, _ang), _a, true);
                break;
        }
    }
    // hit radii of nearby actors + live projectiles
    var _h2 = actor_player_hero();
    if (_h2 != undefined) {
        var _q = _C.q_out;
        var _n = actor_query_radius(_h2.map_id, _h2.pos_x, _h2.pos_y, 160, _q, ACTOR_KIND_ALL, -1, true);
        draw_set_colour(c_yellow);
        for (var _i = 0; _i < _n; _i++) draw_circle(_q[_i].pos_x, _q[_i].pos_y, _q[_i].hit_radius, true);
    }
    draw_set_colour(c_aqua);
    for (var _p = 0; _p < _C.cfg.proj_cap; _p++) if (_C.p_live[_p]) draw_circle(_C.p_x[_p], _C.p_y[_p], _C.p_def[_p].radius, true);
    draw_set_colour(_col);
    draw_set_alpha(_al);
}

/// F3 section: update ms, pools, hits, queries.
function combat__overlay_lines(_L, _Cc) {
    if (!variable_global_exists("__combat") || global.__combat == undefined) return;
    var _C = global.__combat;
    var _ms = dev_prof_avg_ms("combat");
    array_push(_L, "combat: " + string_format(_ms, 1, 3) + " ms (max " + string_format(_C.upd_max / 1000, 1, 3) + ") | proj " + string(_C.p_live_n) + "/"
        + string(_C.cfg.proj_cap) + " free " + string(_C.p_free_n) + " | fx " + string(_C.e_n) + " | numbers " + string(_C.n_count)
        + " | corpses " + string(_C.c_n) + " | hits " + string(_C.hits) + " dots " + string(_C.dots) + " kills " + string(_C.kills)
        + (_C.god ? " | GOD" : ""));
    array_push(_Cc, (_ms > _C.cfg.budget_ms) ? c_yellow : c_white);
}
