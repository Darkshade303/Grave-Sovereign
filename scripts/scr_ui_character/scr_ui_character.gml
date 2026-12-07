/// scr_ui_character (IDE folder UI) — Step 18 Character screen (action `character`, C; pauses the game).
/// Left: portrait (the hero's look, idle), name, level, title, XP bar, unspent points, spell tier. Centre: the six
/// attributes with − / + (Shift = ±5), pending until Confirm; Reset clears pending; Esc / B / C closes and discards.
/// Each row: invested (+pending), a milestone progress bar and the next perk. Right: derived stats by group
/// (Resources, Offence, Defence, Magic, Legion) with green / red deltas of the pending points (stats_preview).
/// Tooltips: attribute descriptions + per-point effects; stat names + which attributes feed them. Text: T().

#macro UI_CHAR_NAME_W   72
#macro UI_CHAR_VAL_W    52
#macro UI_CHAR_STAT_W   128     // derived stat name column (BODY font)
#macro UI_CHAR_SVAL_W   104     // value + pending delta, right-aligned
#macro UI_CHAR_LIST_H   300     // derived list height (scrolls)
#macro UI_CHAR_ROW_H    13      // derived stat row height (BODY line 10 + padding)
#macro UI_CHAR_SCALE    2

/// @function ui_character_init()
/// @description Boot, after ui_init and stats_init. Nothing to register (the screen is built on open).
function ui_character_init() {
    global.__uichar = { opened: 0, force_step: 0 };     // force_step > 0: fixed − / + step (selftests)
}

/// @function ui_character_toggle()
/// @description C: opens the Character screen over PLAYING (only when no other screen is open and a hero exists),
///              or closes it (pending points discarded).
function ui_character_toggle() {
    var _S = ui_find_screen("character");
    if (_S != undefined) { ui_pop(_S); return; }
    if (ui_top() != undefined) return;
    if (actor_player_hero() == undefined) return;
    ui_push(ui_character_screen());
}

/// @function ui_character_screen()
/// @returns {Struct} A new Character screen (modal, pauses the game)
function ui_character_screen() {
    var _S = new UiScreen("character", { modal: true, pauses_game: true, dim: true });
    _S.data = ui_character_model();
    _S.on_push = ui_character__build;
    _S.on_update = ui_character__update;
    _S.on_pop = ui_character__on_pop;
    global.__uichar.opened += 1;
    return _S;
}

/// @function ui_character_model()
/// @description The screen model: pending points, preview arrays, widget handles. No widgets.
/// @returns {Struct}
function ui_character_model() {
    var _n = stats_count();
    return {
        aid: actor_player_aid(), pend: array_create(STATS_ATTR_N, 0), pend_ver: 0,
        cur: array_create(_n, 0), prv: array_create(_n, 0), zero: array_create(STATS_ATTR_N, 0), pinv: array_create(STATS_ATTR_N, 0),
        // change signature (refresh only when one differs)
        s_rc: -1, s_lv: -1, s_xp: -1, s_ap: -1, s_pv: -1, s_gen: -1,
        look: undefined, player: undefined, face: undefined,
        // widgets
        name_l: undefined, level_l: undefined, title_l: undefined, xp_bar: undefined, xp_l: undefined, pts_l: undefined, spts_l: undefined, tier_l: undefined,
        a_val: array_create(STATS_ATTR_N, undefined), a_minus: array_create(STATS_ATTR_N, undefined), a_plus: array_create(STATS_ATTR_N, undefined),
        a_bar: array_create(STATS_ATTR_N, undefined), a_perk: array_create(STATS_ATTR_N, undefined), a_row: array_create(STATS_ATTR_N, undefined),
        confirm_b: undefined, reset_b: undefined,
        d_ix: [], d_val: []
    };
}

function ui_character__hero(_M) {
    var _a = actor_get(_M.aid);
    return (_a != undefined && stats_record(_a) != undefined) ? _a : undefined;
}

function ui_character__build(_S) {
    var _M = _S.data;
    var _h = ui_character__hero(_M);
    var _G = stats_registry();
    var _P = ui_box(_S.root, UiLayout.HSTACK, "panel_stone", 14, 12);
    ui_set_anchor(_P, 0.5, 0.5);
    // ---------------- left: portrait + identity
    var _L = ui_box(_P, UiLayout.VSTACK, "", 4, 0);
    ui_label(_L, T("ui.char.title"), FontSize.TITLE, "title");
    var _pv = ui_box(_L, UiLayout.NONE, "panel_glass", 0, 0);
    ui_set_size(_pv, 80, 88);
    _pv.data = _M;
    var _profile = actor_player_profile();
    var _app = (_profile == undefined) ? undefined : data_load_json("data/appearance.json");
    _M.face = is_struct(_app) ? ui_portrait_parts(_app, _profile) : undefined;
    _pv.on_draw = function(_w, _x, _y) {
        var _m = _w.data;
        if (_m.face != undefined) ui_portrait_draw(_m.face, _w.wx + (_w.ww - 64) div 2, _w.wy + (_w.wh - 72) div 2, 1);
        else if (_m.player != undefined) anim_player_draw(_m.player, _w.wx + _w.ww / 2, _w.wy + _w.wh - 8, 1, UI_CHAR_SCALE);
    };
    var _nm = actor_player_name();
    _M.name_l = ui_label(_L, (_nm == "") ? T("actor.hero") : _nm, FontSize.BODY, "text");
    _M.level_l = ui_label(_L, "", FontSize.BODY, "accent");
    _M.title_l = ui_label(_L, "", FontSize.BODY, "muted");
    _M.xp_bar = ui_bar(_L, "xp", 0, false, 120);
    _M.xp_l = ui_label(_L, "", FontSize.BODY, "text");
    _M.pts_l = ui_label(_L, "", FontSize.BODY, "good");
    _M.spts_l = ui_label(_L, "", FontSize.BODY, "text");
    _M.tier_l = ui_label(_L, "", FontSize.BODY, "muted");
    // ---------------- centre: attributes
    var _C = ui_box(_P, UiLayout.VSTACK, "", 7, 0);
    ui_label(_C, T("ui.char.attributes"), FontSize.BODY, "title");
    for (var _i = 0; _i < STATS_ATTR_N; _i++) {
        var _row = ui_box(_C, UiLayout.VSTACK, "", 2, 0);
        var _top = ui_box(_row, UiLayout.HSTACK, "", 3, 0);
        var _nl = ui_label(_top, T(_G.attr_name_key[_i]), FontSize.BODY, "text");
        ui_set_size(_nl, UI_CHAR_NAME_W, 0);
        _M.a_val[_i] = ui_label(_top, "", FontSize.BODY, "text");
        ui_set_size(_M.a_val[_i], UI_CHAR_VAL_W, 0);
        var _mi = ui_button(_top, "-", ui_character__on_minus);
        _mi.data = _i;
        _mi.tooltip = T("ui.char.tip_minus");
        var _pl = ui_button(_top, "+", ui_character__on_plus);
        _pl.data = _i;
        _pl.tooltip = ui_character__attr_tip(_i);
        _M.a_minus[_i] = _mi;
        _M.a_plus[_i] = _pl;
        var _bot = ui_box(_row, UiLayout.HSTACK, "", 4, 0);
        _M.a_bar[_i] = ui_bar(_bot, "xp", 0, true, UI_CHAR_NAME_W);
        _M.a_perk[_i] = ui_label(_bot, "", FontSize.BODY, "muted");
        _M.a_row[_i] = _row;
        _row.tooltip = ui_character__attr_tip(_i);
    }
    var _btn = ui_box(_C, UiLayout.HSTACK, "", 6, 0);
    _M.confirm_b = ui_button(_btn, T("ui.char.confirm"), ui_character__on_confirm);
    _M.reset_b = ui_button(_btn, T("ui.char.reset"), ui_character__on_reset);
    ui_button(_btn, T("ui.char.close"), function(_w) { ui_pop(_w.screen); });
    // ---------------- right: derived stats by group
    var _R = ui_box(_P, UiLayout.VSTACK, "", 4, 0);
    ui_label(_R, T("ui.char.derived"), FontSize.BODY, "title");
    var _sc = ui_scroll(_R, 0, 2);
    ui_set_size(_sc, UI_CHAR_STAT_W + UI_CHAR_SVAL_W + 4 + 2 * 2 + UI_SB_W, UI_CHAR_LIST_H);
    var _zebra = 0;
    var _groups = ["resources", "offence", "defence", "magic", "legion"];
    _M.d_ix = [];
    _M.d_val = [];
    for (var _g = 0; _g < array_length(_groups); _g++) {
        var _list = [];
        for (var _s = STATS_ATTR_N; _s < _G.n; _s++) if (_G.group[_s] == _groups[_g]) array_push(_list, _s);
        if (array_length(_list) == 0) continue;
        array_sort(_list, function(_x, _y) { var _r = stats_registry(); return (_r.order[_x] - _r.order[_y]) != 0 ? (_r.order[_x] - _r.order[_y]) : (_x - _y); });
        if (_g > 0) ui_spacer(_sc, 1, 6);
        ui_label(_sc, T("stats.group." + _groups[_g]), FontSize.BODY, "accent");
        for (var _k = 0; _k < array_length(_list); _k++) {
            var _ix = _list[_k];
            var _rw = ui_box(_sc, UiLayout.HSTACK, "", 4, 1);
            ui_set_size(_rw, 0, UI_CHAR_ROW_H);
            _rw.focusable = true;
            _rw.tooltip = ui_character__stat_tip(_ix);
            _rw.data = _zebra;
            _zebra = 1 - _zebra;
            // striped rows (every other one) behind the text + focus outline: easier to follow a name to its value
            _rw.on_draw_bg = function(_w, _x, _y) {
                if (_w.data == 1) render_rect(_x, _y, _w.ww, _w.wh, ui_theme_colour("row_hover"), 1);
            };
            _rw.on_draw = function(_w, _x, _y) {
                if (_w.focused) render_rect_outline(_x, _y, _w.ww, _w.wh, ui_theme_colour("focus"), 1);
            };
            var _sl = ui_label(_rw, T(_G.name_key[_ix]), FontSize.BODY, "text");
            ui_set_size(_sl, UI_CHAR_STAT_W, 0);
            var _vl = ui_label(_rw, "", FontSize.BODY, "text");
            _vl.halign = 1;
            ui_set_size(_vl, UI_CHAR_SVAL_W, 0);
            array_push(_M.d_ix, _ix);
            array_push(_M.d_val, _vl);
        }
    }
    // portrait: the hero's current look, idle, facing down
    if (_h != undefined && _h.anim != undefined && _h.anim.layered && _h.def != undefined) {
        var _rig = _h.def.rig;
        _M.look = _h.anim.look;                      // worn gear included (Step 33)
        _M.player = anim_player_create(_M.look);
        anim_player_play(_M.player, anim_clip(_rig, "idle"));
        anim_player_set_dir(_M.player, max(0, anim_dir(_rig, "down")));
    }
    ui_character__refresh(_S, true);
}

function ui_character__on_pop(_S) {
    // pending points are discarded with the model; the preview look / player are plain structs (no resources)
    var _M = _S.data;
    _M.player = undefined;
    _M.look = undefined;
}

/// Shift (keyboard) or a held shoulder button: ±5.
function ui_character__step() {
    if (global.__uichar.force_step > 0) return global.__uichar.force_step;
    return (keyboard_check(vk_shift) || input_held("ui_tab_next")) ? 5 : 1;
}

function ui_character__on_plus(_w) {
    var _M = _w.screen.data;
    var _h = ui_character__hero(_M);
    if (_h == undefined) return;
    var _i = _w.data;
    var _G = stats_registry();
    var _left = stats_attr_points(_h);
    for (var _k = 0; _k < STATS_ATTR_N; _k++) _left -= _M.pend[_k];
    var _room = _G.attr_cap - stats_invested(_h, _i) - _M.pend[_i];
    var _n = min(ui_character__step(), _left, _room);
    if (_n <= 0) return;
    _M.pend[_i] += _n;
    _M.pend_ver += 1;
}

function ui_character__on_minus(_w) {
    var _M = _w.screen.data;
    var _i = _w.data;
    var _n = min(ui_character__step(), _M.pend[_i]);
    if (_n <= 0) return;
    _M.pend[_i] -= _n;
    _M.pend_ver += 1;
}

function ui_character__on_confirm(_w) {
    var _M = _w.screen.data;
    var _h = ui_character__hero(_M);
    if (_h == undefined) return;
    if (stats_commit(_h, _M.pend)) {
        for (var _i = 0; _i < STATS_ATTR_N; _i++) _M.pend[_i] = 0;
        _M.pend_ver += 1;
    }
}

function ui_character__on_reset(_w) {
    var _M = _w.screen.data;
    for (var _i = 0; _i < STATS_ATTR_N; _i++) _M.pend[_i] = 0;
    _M.pend_ver += 1;
}

/// Per frame (real time, the game is paused): portrait animation, refresh on change only.
function ui_character__update(_S, _dt) {
    var _M = _S.data;
    if (_M.player != undefined) anim_player_update(_M.player);
    var _h = ui_character__hero(_M);
    if (_h == undefined) { ui_pop(_S); return; }
    ui_character__refresh(_S, false);
}

/// Rebuilds the texts when the record (recompute count, level, XP, points, registry) or the pending points changed.
function ui_character__refresh(_S, _force) {
    var _M = _S.data;
    var _h = ui_character__hero(_M);
    if (_h == undefined) return;
    var _R = stats_record(_h);
    var _G = stats_registry();
    if (global.__legion != undefined) legion__command_sync(_h);     // Command steps -> active_minions (it was only refreshed on a summon)
    stats_val(_h, 0);                       // flushes a pending recompute / expiry so the counter is current
    if (!_force && _R.recomputes == _M.s_rc && _R.level == _M.s_lv && _R.xp == _M.s_xp && _R.ap == _M.s_ap
        && _M.pend_ver == _M.s_pv && _G.gen == _M.s_gen) return;
    _M.s_rc = _R.recomputes; _M.s_lv = _R.level; _M.s_xp = _R.xp; _M.s_ap = _R.ap; _M.s_pv = _M.pend_ver; _M.s_gen = _G.gen;
    if (array_length(_M.cur) != _G.n) { _M.cur = array_create(_G.n, 0); _M.prv = array_create(_G.n, 0); }
    // pending can exceed what is left after a reload / respec: clamp
    var _left = _R.ap;
    for (var _c = 0; _c < STATS_ATTR_N; _c++) {
        _M.pend[_c] = clamp(_M.pend[_c], 0, max(0, min(_left, _G.attr_cap - _R.inv[_c])));
        _left -= _M.pend[_c];
    }
    // identity
    ui_widget_set_text(_M.level_l, T("ui.char.level", [_R.level]));
    var _tid = stats_title(_h);
    ui_widget_set_text(_M.title_l, (_tid == "") ? T("ui.char.no_title") : stats_title_name(_tid));
    var _next = stats_xp_next(_R.level);
    ui_bar_set(_M.xp_bar, (_next > 0) ? _R.xp / _next : 1, true);
    ui_widget_set_text(_M.xp_l, (_next > 0) ? T("ui.char.xp", [_R.xp, _next]) : T("ui.char.xp_max"));
    var _pend_n = 0;
    for (var _p = 0; _p < STATS_ATTR_N; _p++) _pend_n += _M.pend[_p];
    ui_widget_set_text(_M.pts_l, T("ui.char.attr_points", [_R.ap - _pend_n]));
    ui_widget_set_text(_M.spts_l, T("ui.char.skill_points", [_R.sp]));
    ui_widget_set_text(_M.tier_l, T("ui.char.spell_tier", [stats_spell_tier_cap(_h)]));
    // attributes
    for (var _i = 0; _i < STATS_ATTR_N; _i++) {
        var _inv = _R.inv[_i], _pd = _M.pend[_i];
        _M.pinv[_i] = _inv + _pd;
        ui_widget_set_text(_M.a_val[_i], string(_inv) + ((_pd > 0) ? (" [c=good]+" + string(_pd) + "[/c]") : ""));
        ui_widget_set_enabled(_M.a_minus[_i], _pd > 0);
        ui_widget_set_enabled(_M.a_plus[_i], (_R.ap - _pend_n) > 0 && _inv + _pd < _G.attr_cap);
        var _tot = _inv + _pd;
        ui_bar_set(_M.a_bar[_i], (_tot >= _G.attr_cap) ? 1 : ((_tot mod _G.ms_every) / _G.ms_every), true);
        var _pk = stats_next_perk(_h, _i, _tot);
        ui_widget_set_text(_M.a_perk[_i], (_pk == undefined) ? T("ui.char.all_perks") : T("ui.char.next_perk", [T(_pk.name_key), _pk.at]));
    }
    ui_widget_set_enabled(_M.confirm_b, _pend_n > 0);
    ui_widget_set_enabled(_M.reset_b, _pend_n > 0);
    // derived: committed values vs the preview of committed + pending
    for (var _s = 0; _s < _G.n; _s++) _M.cur[_s] = stats_val(_h, _s);
    if (_pend_n > 0) {
        stats_preview(_h, _M.pinv, _M.prv);
        // active minions follow Command through a fixed modifier the preview does not see: add the pending steps
        var _ia = stats_index("active_minions");
        if (_ia >= 0 && global.__legion != undefined) {
            var _ls = global.__legion.cfg.limit_steps;
            _M.prv[_ia] += legion_command_steps(_M.pinv[5], _ls) - legion_command_steps(stats_attr_value(_h, 5), _ls);
        }
    }
    for (var _d = 0; _d < array_length(_M.d_ix); _d++) {
        var _ix = _M.d_ix[_d];
        var _v = _M.cur[_ix];
        var _txt = stats_format_value(_ix, _v);
        if (_pend_n > 0) {
            var _dv = _M.prv[_ix] - _v;
            if (abs(_dv) > 0.00001) _txt += " [c=" + ((_dv > 0) ? "good" : "bad") + "]" + stats_format_delta(_ix, _dv) + "[/c]";
        }
        ui_widget_set_text(_M.d_val[_d], _txt);
    }
}

/// Tooltip of an attribute: description, then every per-point effect ("+1.5% Physical damage per point").
function ui_character__attr_tip(_i) {
    var _G = stats_registry();
    var _t = (_G.attr_desc_key[_i] != "") ? T(_G.attr_desc_key[_i]) : "";
    for (var _e = 0; _e < _G.e_n; _e++) {
        if (_G.e_attr[_e] != _i) continue;
        _t += "\n" + ui_character__effect_text(_e);
    }
    var _ms = _G.ms_stats[_i];
    if (array_length(_ms) > 0) _t += "\n" + T("stats.tip.milestone", [_G.ms_every]);
    return _t;
}

/// Tooltip of a derived stat: name, then the attributes that feed it.
function ui_character__stat_tip(_ix) {
    var _G = stats_registry();
    var _t = T(_G.name_key[_ix]);
    for (var _e = 0; _e < _G.e_n; _e++) {
        if (_G.e_stat[_e] != _ix) continue;
        _t += "\n" + T("stats.tip.fed_by", [T(_G.attr_name_key[_G.e_attr[_e]])]) + " " + ui_character__effect_text(_e);
    }
    return _t;
}

/// One effect line: "+0.4% Movement speed per point (cap +40%)", "+1 Legion capacity every 2 points".
function ui_character__effect_text(_e) {
    var _G = stats_registry();
    var _st = _G.e_stat[_e];
    var _per = _G.e_per[_e] * (_G.e_pct[_e] ? _G.base[_st] : 1);
    var _amt = stats_format_delta(_st, _per);
    var _txt = (_G.e_every[_e] > 1) ? T("stats.tip.every", [_amt, T(_G.name_key[_st]), _G.e_every[_e]])
                                    : T("stats.tip.per_point", [_amt, T(_G.name_key[_st])]);
    if (_G.e_cap[_e] > 0) _txt += " " + T("stats.tip.cap", [stats_format_delta(_st, _G.e_cap[_e])]);
    return _txt;
}
