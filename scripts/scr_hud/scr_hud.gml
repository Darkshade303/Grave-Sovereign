/// scr_hud — Step 17 part B: the in-game HUD (prefix hud_).
/// Reads a provider table every frame into one preallocated value struct V; dummy providers now, real ones from
/// Steps 18 (vitals max / xp / level), 19 (buffs, target), 22 (hotbar cooldowns), 25 (minions), 29 (taint).
/// Layout (hud_layout, pure, logical GUI px): top-left name + HP/Mana/Stamina + buff row; bottom-centre hotbar + XP
/// bar + level; left minion frames; top-right minimap (scr_hud_minimap) + clock / date / weather; top-centre
/// target frame and region banner; bottom-left notification feed; bottom-right saving indicator; quest
/// tracker (scr_quest_ui); interaction prompt (scr_interact, drawn in this pass). Budget: update + draw ≤ 0.8 ms,
/// zero per-frame allocation (strings / runs rebuilt on change only). Tunables: ui_theme.json `hud`.

#macro HUD_OWNER        "hud"
#macro HUD_GUI_ORDER    450      // below the UI screens (500): menus draw over the HUD
#macro HUD_TOP_ORDER    790      // saving indicator, just below the toasts (800)
#macro HUD_HOT_N        8
#macro HUD_BUFF_MAX     8
#macro HUD_STATUS_MAX   4
#macro HUD_FEED_CAP     8
#macro HUD_MINION_W     112         // Step 25 part B: full minion frame 112 x 19 (portrait 16, name + level, hp bar, stance icon)
#macro HUD_MINION_H     19
#macro HUD_MINION_PITCH 20
#macro HUD_MINION_PITCH_C 13        // compact frame 64 x 12 above legion.hud_compact_above minions
#macro HUD_FEED_BIG_W   960         // from this GUI width the feed uses the TITLE font (owner: feed too small)

/// @function hud_init()
/// @description Boot, after ui_init (theme, kit, text). Passes, listeners, overlay section, caches.
function hud_init() {
    var _cfg = data_get(global.__ui.theme, "hud", {});
    var _bn = data_get(_cfg, "banner", {}), _fd = data_get(_cfg, "feed", {}), _tg = data_get(_cfg, "target", {}), _si = data_get(_cfg, "save_indicator", {});
    var _H = {
        cfg: {
            margin: data_get(_cfg, "margin", 8), bar_w: data_get(_cfg, "bar_w", 120), minimap: data_get(_cfg, "minimap", 80),
            minions_max: min(12, data_get(_cfg, "minions_max", 12)),
            b_in: data_get(_bn, "fade_in_s", 0.4), b_hold: data_get(_bn, "hold_s", 2.5), b_out: data_get(_bn, "fade_out_s", 0.6),
            f_max: min(HUD_FEED_CAP, data_get(_fd, "max", 5)), f_life: data_get(_fd, "life_s", 4), f_fade: data_get(_fd, "fade_s", 0.4), f_w: data_get(_fd, "max_w", 180),
            t_after: data_get(_tg, "fade_after_s", 4), t_fade: data_get(_tg, "fade_s", 0.5),
            s_min: data_get(_si, "min_s", 1.0), s_done: data_get(_si, "done_s", 1.5)
        },
        on: true, hide: {}, hp_label: undefined, test: false, test_t: 0, shown: false, dt: 0,
        providers: {}, order: ["vitals", "xp", "buffs", "target", "hotbar", "minions", "taint", "death", "cast"],
        V: hud_values_create(),
        L: hud_layout_create(), lw: -1, lh: -1,
        // caches (runs rebuilt on change only)
        nc_hp: ui_text_num_create(FontSize.SMALL), nc_mana: ui_text_num_create(FontSize.SMALL), nc_st: ui_text_num_create(FontSize.SMALL),
        nc_lv: undefined, lv_val: -1, lv_run: undefined,
        name_txt: undefined, name_run: undefined,
        nc_cd: array_create(HUD_HOT_N, undefined), nc_slv: array_create(HUD_HOT_N, undefined), nc_stack: array_create(HUD_BUFF_MAX, undefined),
        key_runs: array_create(HUD_HOT_N, undefined), key_dev: -1, cast_key: "", cast_run: undefined,
        clock_min: -1, clock_run: undefined, date_key: -1, date_run: undefined, wx_icons: [],
        flash_st: 0,
        // Step 35: crowns row under the clock; flash = seconds left of the gain / spend highlight
        gold_val: -1, gold_run: undefined, gold_delta_run: undefined, gold_flash: 0, gold_up: true, h_coin: -1,
        h_taint: -1, h_dis_lit: -1, h_dis_dim: -1, h_fr_ok: -1, h_fr_cr: -1,      // Step 29: icons of the art set `death`
        nc_rm: undefined, rm_word: undefined, rm_far_run: undefined,
        mn_txt: array_create(12, ""), mn_run: array_create(12, undefined), mn_part: array_create(8, 0),    // minion frame text runs
        // target frame
        tg: { aid: -1, touch: -1000, name_run: undefined, name_aid: -2, lvl: 0, col: c_white },
        // region banner
        bn: { t: -1, name_run: undefined, band_run: undefined },
        // feed
        F: hud_feed_create(HUD_FEED_CAP),
        // saving indicator: 0 idle, 1 saving, 2 saved, 3 failed
        sv: { st: 0, t: 0, ok: true, done: false, run_saving: undefined, run_saved: undefined, run_failed: undefined },
        toast_lifted: false,
        ring_t: -1, ring_life: 1.0,             // Step 18: level-up ring (seconds since; -1 off)
        upd_us: 0, draw_us: 0, us_avg: 0
    };
    _H.nc_rm = ui_text_num_create(FontSize.BODY);
    for (var _i = 0; _i < HUD_HOT_N; _i++) _H.nc_cd[_i] = ui_text_num_create(FontSize.SMALL);
    for (var _k = 0; _k < HUD_HOT_N; _k++) _H.nc_slv[_k] = ui_text_num_create(FontSize.BODY);     // Step 22: spell level
    for (var _j = 0; _j < HUD_BUFF_MAX; _j++) _H.nc_stack[_j] = ui_text_num_create(FontSize.SMALL);
    _H.nc_lv = ui_text_num_create(FontSize.SMALL);
    global.__hud = _H;
    hud__runs_build();
    hud_provider_set("vitals", hud__prov_vitals);       // Step 18: the stats record (through the actor accessors)
    hud_provider_set("xp", hud__prov_xp);               // Step 18: hero XP / level
    hud_provider_set("buffs", hud__prov_buffs);         // TODO(step-19): buffs / debuffs
    hud_provider_set("target", hud__prov_target);       // TODO(step-19): combat targeting (console `target` for now)
    hud_provider_set("hotbar", hud__prov_hotbar);       // TODO(step-22): skill cooldowns + icons
    hud_provider_set("minions", hud__prov_minions);     // TODO(step-25): the legion
    hud_provider_set("taint", hud__prov_taint);         // replaced by stats_taint_init (Step 29)
    hud_provider_set("death", hud__prov_death);         // replaced by actor_death_init (Step 29): fractures + the Remains arrow
    evt_on("region_changed", HUD_OWNER, hud__on_region);
    evt_on("currency_changed", HUD_OWNER, hud__on_currency);    // Step 35
    evt_on("save_started", HUD_OWNER, hud__on_save_started);
    evt_on("save_finished", HUD_OWNER, hud__on_save_finished);
    evt_on("save_failed", HUD_OWNER, hud__on_save_failed);
    evt_on("level_up", HUD_OWNER, hud__on_level_up);            // Step 18
    evt_on("xp_gained", HUD_OWNER, hud__on_xp_gained);
    evt_on("attr_milestone", HUD_OWNER, hud__on_attr_milestone);
    render_register(RenderPass.WORLD_UI, HUD_OWNER, hud__draw_level_ring, 900);   // Step 18: level-up ring on the hero
    render_register(RenderPass.GUI, HUD_OWNER, hud_draw, HUD_GUI_ORDER);
    render_register(RenderPass.GUI, HUD_OWNER, hud_draw_top, HUD_TOP_ORDER);
    dev_overlay_add_section("hud", hud__overlay_lines);
}

/// @function hud_shutdown()
function hud_shutdown() {
    if (!variable_global_exists("__hud") || global.__hud == undefined) return;
    evt_off_owner(HUD_OWNER);
    render_unregister_owner(HUD_OWNER);
    global.__hud = undefined;
}

/// @function hud_values_create()
/// @description The value struct providers fill every frame (preallocated arrays; providers set counts).
/// @returns {Struct}
function hud_values_create() {
    var _V = {
        hp: 0, hp_max: 1, mana: 0, mana_max: 1, st: 0, st_max: 1, xp: 0, xp_max: 1, level: 1, taint: 0, taint_band: 0, disguise: 0, conceal: 0,
        fr_max: 0, fr_n: 0, rm_show: false, rm_x: 0, rm_y: 0, rm_ang: 0, rm_tiles: 0, rm_far: false,
        buff_n: 0, buff_icon: array_create(HUD_BUFF_MAX, -1), buff_stacks: array_create(HUD_BUFF_MAX, 0),
        buff_frac: array_create(HUD_BUFF_MAX, 1), buff_bad: array_create(HUD_BUFF_MAX, false),
        hot_icon: array_create(HUD_HOT_N, -1), hot_cd: array_create(HUD_HOT_N, 0), hot_cd_max: array_create(HUD_HOT_N, 1),
        hot_gcd: 0, hot_level: array_create(HUD_HOT_N, 0), hot_nomana: array_create(HUD_HOT_N, false), hot_pulse: array_create(HUD_HOT_N, 0),   // Step 22 / 27
        hot_count: array_create(HUD_HOT_N, -1),     // Step 31: item slots (-1 = not an item)
        cast_id: "", cast_frac: 0, cast_flash: 0,
        minion_n: 0, minion_frac: array_create(12, 1), minion_icon: array_create(12, -1),
        minion_txt: array_create(12, ""), minion_stance: array_create(12, -1),      // Step 25 part B: portrait frame, "Name  L12", stance icon
        tg_aid: -1, tg_name: "", tg_level: 1, tg_frac: 1, tg_status_n: 0, tg_status: array_create(HUD_STATUS_MAX, -1)
    };
    return _V;
}

/// @function hud_provider_set(name, fn)
/// @description Replaces a provider: fn(V) writes its fields of the value struct (no allocation). Names: vitals,
///              xp, buffs, target, hotbar, minions, taint. undefined = the field group stays at its last values.
function hud_provider_set(_name, _fn) {
    global.__hud.providers[$ _name] = _fn;
}

/// @function hud_set_visible(on)
function hud_set_visible(_on) {
    global.__hud.on = _on;
}

/// @function hud_set_hidden(elements)
/// @description Step 37 (cutscenes): hides elements until called with []. Names: all, vitals, taint, buffs, minions,
///              minimap, crowns, quest, target, banner, hotbar, feed.
function hud_set_hidden(_elements) {
    var _h = {};
    for (var _i = 0; _i < array_length(_elements); _i++) _h[$ _elements[_i]] = true;
    global.__hud.hide = _h;
}

/// @function hud_set_hp_label(text_key)
/// @description Step 41: while set, the vitals show only the health bar, labelled with this text ("Dignity"), below
///              the letterbox. "" restores.
function hud_set_hp_label(_key) {
    var _H = global.__hud;
    if (_H != undefined) _H.hp_label = (_key == "") ? undefined : ui_text_build(T(_key), FontSize.BODY, 0);
}

/// @function hud_test(on)
/// @description `hudtest`: animated fake values for every element (overrides the providers while on).
function hud_test(_on) {
    var _H = global.__hud;
    _H.test = _on;
    _H.test_t = 0;
    if (!_on) { _H.tg.aid = -1; _H.tg.touch = -1000; }
}

// =====================================================================================
// Pure helpers (selftests)
// =====================================================================================

/// @function hud_banner_alpha(t, fade_in, hold, fade_out)
/// @returns {Real} 0..1 (0 before the start and after the end)
function hud_banner_alpha(_t, _in, _hold, _out) {
    if (_t < 0) return 0;
    if (_t < _in) return (_in > 0) ? _t / _in : 1;
    if (_t < _in + _hold) return 1;
    if (_t < _in + _hold + _out) return (_out > 0) ? 1 - (_t - _in - _hold) / _out : 0;
    return 0;
}

/// @function hud_level_colour_token(diff)
/// @description Target level colour by (target level − hero level): ≥5 bad, ≥2 warn, ≥−2 text, ≥−5 good, else muted.
/// @returns {String} Theme colour token
function hud_level_colour_token(_d) {
    if (_d >= 5) return "bad";
    if (_d >= 2) return "warn";
    if (_d >= -2) return "text";
    if (_d >= -5) return "good";
    return "muted";
}

/// @function hud_cd_seconds(cd)
/// @returns {Real} Whole seconds to print on a hotbar slot (ceil), 0 = no number (cooldown ≤ 1 s)
function hud_cd_seconds(_cd) {
    return (_cd > 1) ? ceil(_cd) : 0;
}

/// @function hud_layout_create()
/// @returns {Struct} Rect fields [x, y, w, h] for every HUD area (filled by hud_layout)
function hud_layout_create() {
    return { vitals: [0, 0, 0, 0], buffs: [0, 0, 0, 0], taint: [0, 0, 0, 0], fractures: [0, 0, 0, 0], minions: [0, 0, 0, 0], hotbar: [0, 0, 0, 0],
             xp: [0, 0, 0, 0], minimap: [0, 0, 0, 0], clock: [0, 0, 0, 0], crowns: [0, 0, 0, 0], quest: [0, 0, 0, 0], target: [0, 0, 0, 0],
             banner: [0, 0, 0, 0], feed: [0, 0, 0, 0], save: [0, 0, 0, 0], slot: 28, gap: 2, names: [] };
}

/// @function hud_layout(gw, gh, out, [cfg])
/// @description Fills out (hud_layout_create) for a logical GUI size. Pure arithmetic; no allocation.
function hud_layout(_gw, _gh, _L, _c = undefined) {
    if (_c == undefined) _c = global.__hud.cfg;
    var _m = _c.margin;
    var _s = global.__ui.kit.slot_size;
    var _g = 2;
    _L.slot = _s;
    _L.gap = _g;
    hud__rect(_L.vitals, _m, _m, _c.bar_w, 12 + 3 * 12);
    hud__rect(_L.buffs, _m, _m + 12 + 3 * 12 + 2, HUD_BUFF_MAX * 14, 16);
    hud__rect(_L.taint, _m + _c.bar_w + 4, _m + 12, 28, 20);              // Step 29: taint icon + band bar, Disguise mask beside it
    hud__rect(_L.fractures, _m + _c.bar_w + 4, _m, 39, 12);
    var _my0 = _L.buffs[1] + _L.buffs[3] + 6;
    hud__rect(_L.minions, _m, _my0, HUD_MINION_W, _c.minions_max * HUD_MINION_PITCH_C);     // full frames (<= 6) or compact (> 6)
    var _hw = HUD_HOT_N * _s + (HUD_HOT_N - 1) * _g;
    hud__rect(_L.xp, floor((_gw - _hw) / 2), _gh - _m - 4, _hw, 4);
    hud__rect(_L.hotbar, _L.xp[0], _L.xp[1] - 3 - _s, _hw, _s);
    var _mm = _c.minimap;
    hud__rect(_L.minimap, _gw - _m - _mm, _m, _mm, _mm);
    hud__rect(_L.clock, _L.minimap[0], _m + _mm + 2, _mm, 24);
    hud__rect(_L.crowns, _L.minimap[0], _L.clock[1] + _L.clock[3] + 2, _mm, 13);       // Step 35
    var _qy = _L.crowns[1] + _L.crowns[3] + 4;                                          // Step 39: quest tracker
    hud__rect(_L.quest, _gw - _m - QUEST_TRACK_W, _qy, QUEST_TRACK_W, min(200, _gh - _m - 18 - _qy));
    var _tw = 150;
    hud__rect(_L.target, floor((_gw - _tw) / 2), _m, _tw, 30);
    var _bw = min(260, _gw - 2 * (_L.vitals[0] + _L.vitals[2] + 24));
    hud__rect(_L.banner, floor((_gw - _bw) / 2), _L.target[1] + _L.target[3] + 6, _bw, 30);
    var _fh = _c.f_max * ((_gw >= HUD_FEED_BIG_W) ? 20 : 13);
    hud__rect(_L.feed, _m, _L.hotbar[1] + _s - _fh, min(_c.f_w, _L.hotbar[0] - _m - 8), _fh);
    hud__rect(_L.save, _gw - _m - 72, _gh - _m - 14, 72, 14);
}

/// @function hud_minion_compact_above()
/// @returns {Real} Frames switch to the compact form above this many minions (balance legion.hud_compact_above)
function hud_minion_compact_above() {
    return data_get(data_bal("legion", {}), "hud_compact_above", 6);
}

/// A w x w crop of the top of a creature frame (head and chest) at x, y; nothing for a missing frame.
function hud__draw_portrait(_h, _x, _y, _w, _P) {
    if (_h < 0) return;
    if (asset_frame_part(_h, _P) != 0) return;
    var _fw = _P[3];
    draw_sprite_part_ext(_P[0], 0, _P[1] + max(0, (_fw - _w) div 2), _P[2], min(_fw, _w), _w, _x, _y, 1, 1, c_white, 1);
}

function hud__rect(_r, _x, _y, _w, _h) {
    _r[@ 0] = _x; _r[@ 1] = _y; _r[@ 2] = _w; _r[@ 3] = _h;
}

/// @function hud_feed_create(cap)
/// @returns {Struct} A feed: {n, cap, base[], count[], t[], col[], run[]}
function hud_feed_create(_cap) {
    return { n: 0, cap: _cap, base: array_create(_cap, ""), count: array_create(_cap, 0), t: array_create(_cap, 0),
             col: array_create(_cap, "text"), run: array_create(_cap, undefined) };
}

/// @function hud_feed_push(feed, text, token, max, [build])
/// @description Adds a line; a live line with the same text merges ("text ×N", timer restarted). Over max the oldest
///              line goes. build = build the text runs (false in selftests without a font). Event-driven only.
/// @returns {Real} The line index
function hud_feed_push(_F, _text, _tok, _max, _build = true) {
    for (var _i = 0; _i < _F.n; _i++) {
        if (_F.base[_i] == _text) {
            _F.count[_i] += 1;
            _F.t[_i] = 0;
            if (_build) _F.run[_i] = ui_text_build(T("ui.hud.feed_count", [_text, _F.count[_i]]), hud__feed_font(), 0);
            return _i;
        }
    }
    _max = clamp(_max, 1, _F.cap);
    while (_F.n >= _max) hud__feed_remove(_F, 0);
    var _k = _F.n;
    _F.base[_k] = _text;
    _F.count[_k] = 1;
    _F.t[_k] = 0;
    _F.col[_k] = _tok;
    _F.run[_k] = _build ? ui_text_build(_text, hud__feed_font(), 0) : undefined;
    _F.n += 1;
    return _k;
}

function hud__feed_font() {
    return (render_gui_w() >= HUD_FEED_BIG_W) ? FontSize.TITLE : FontSize.BODY;
}

function hud__feed_remove(_F, _i) {
    for (var _k = _i; _k < _F.n - 1; _k++) {
        _F.base[_k] = _F.base[_k + 1]; _F.count[_k] = _F.count[_k + 1]; _F.t[_k] = _F.t[_k + 1];
        _F.col[_k] = _F.col[_k + 1]; _F.run[_k] = _F.run[_k + 1];
    }
    _F.n -= 1;
    _F.base[_F.n] = "";
    _F.run[_F.n] = undefined;
}

/// @function hud_feed_tick(feed, dt, life)
/// @description Ages the lines and drops the expired ones. No allocation.
function hud_feed_tick(_F, _dt, _life) {
    for (var _i = _F.n - 1; _i >= 0; _i--) {
        _F.t[_i] += _dt;
        if (_F.t[_i] >= _life) hud__feed_remove(_F, _i);
    }
}

// =====================================================================================
// Public feedback API
// =====================================================================================

/// @function hud_feed(text, [colour_token])
/// @description Notification feed line (pickups, XP, warnings); duplicates merge.
function hud_feed(_text, _tok = "text") {
    if (!variable_global_exists("__hud") || global.__hud == undefined) return;
    var _H = global.__hud;
    hud_feed_push(_H.F, _text, _tok, _H.cfg.f_max, true);
}

/// @function hud_feed_clear()
/// @description Removes every notification line (the selftest runner calls it: tests push real notices).
function hud_feed_clear() {
    if (!variable_global_exists("__hud") || global.__hud == undefined) return;
    var _F = global.__hud.F;
    while (_F.n > 0) hud__feed_remove(_F, _F.n - 1);
}

/// @function hud_flash_bar(which)
/// @description Flashes a bar frame (only "stamina" for now: refused roll / sprint).
function hud_flash_bar(_which) {
    if (!variable_global_exists("__hud") || global.__hud == undefined) return;
    if (_which == "stamina") global.__hud.flash_st = 0.6;
}

/// @function hud_target_set(aid)
/// @description Shows the target frame for an actor (−1 hides it). Also the "touch" that restarts the fade timer.
function hud_target_set(_aid) {
    var _H = global.__hud;
    _H.tg.aid = _aid;
    _H.tg.touch = (_aid >= 0) ? current_time / 1000 : -1000;
}

// =====================================================================================
// Update (obj_game Step, every state; real time)
// =====================================================================================

/// @function hud_update(state, [dt])
/// @description Every frame from obj_game Step. dt < 0 = real frame time (selftests pass a fixed dt).
function hud_update(_state, _dt_in = -1) {
    var _H = global.__hud;
    if (_H == undefined) return;
    var _t0 = get_timer();
    var _dt = (_dt_in >= 0) ? _dt_in : min(0.1, delta_time / 1000000);
    _H.dt = _dt;
    var _show = _H.on && (_state == GameState.PLAYING || _state == GameState.PAUSED) && (_H.test || actor_player_aid() >= 0);
    if (_show != _H.shown) {
        _H.shown = _show;
        ui_toast_set_bottom(_show ? _H.cfg.margin + 20 : 8);
    }
    // timers that run whatever is shown
    var _sv = _H.sv;
    if (_sv.st != 0) {
        _sv.t += _dt;
        if (_sv.st == 1 && _sv.done && _sv.t >= _H.cfg.s_min) { _sv.st = _sv.ok ? 2 : 3; _sv.t = 0; }
        else if ((_sv.st == 2 && _sv.t >= _H.cfg.s_done) || (_sv.st == 3 && _sv.t >= _H.cfg.s_done * 2)) _sv.st = 0;
    }
    if (!_show) { _H.upd_us = get_timer() - _t0; return; }
    var _gw = render_gui_w(), _gh = render_gui_h();
    if (_gw != _H.lw || _gh != _H.lh) { _H.lw = _gw; _H.lh = _gh; hud_layout(_gw, _gh, _H.L, _H.cfg); }
    var _paused = (_state == GameState.PAUSED);
    if (!_paused) {
        hud_feed_tick(_H.F, _dt, _H.cfg.f_life);
        if (_H.bn.t >= 0) { _H.bn.t += _dt; if (_H.bn.t > _H.cfg.b_in + _H.cfg.b_hold + _H.cfg.b_out) _H.bn.t = -1; }
        if (_H.flash_st > 0) _H.flash_st -= _dt;
        if (_H.gold_flash > 0) _H.gold_flash -= _dt;
        if (_H.ring_t >= 0) { _H.ring_t += _dt; if (_H.ring_t > _H.ring_life) _H.ring_t = -1; }
        hud_minimap_update(_dt);                                  // Step 36: zoom keys, enemy dots
    }
    // values
    var _V = _H.V;
    if (_H.test) { if (!_paused) _H.test_t += _dt; hud__prov_test(_V, _H.test_t); }
    else {
        var _ord = _H.order;
        for (var _i = 0; _i < array_length(_ord); _i++) {
            var _fn = _H.providers[$ _ord[_i]];
            if (_fn != undefined) _fn(_V);
        }
    }
    // change-driven runs
    var _dev = input_device_active();
    if (_dev != _H.key_dev) { _H.key_dev = _dev; hud__key_runs(); }
    var _nm = actor_player_name();
    if (_H.test && _nm == "") _nm = T("ui.slots.nameless");
    if (_nm != _H.name_txt) { _H.name_txt = _nm; _H.name_run = (_nm == "") ? undefined : ui_text_build(_nm, FontSize.SMALL, 0); }
    if (_V.level != _H.lv_val) { _H.lv_val = _V.level; _H.lv_run = ui_text_build(T("ui.hud.level", [_V.level]), FontSize.SMALL, 0); }
    var _mn = clock_minute_of_day();
    if (_mn != _H.clock_min) {
        _H.clock_min = _mn;
        _H.clock_run = ui_text_build(util_str_pad_left(string(_mn div 60), 2, "0") + ":" + util_str_pad_left(string(_mn mod 60), 2, "0"), FontSize.BODY, 0);
    }
    var _dk = clock_day_index();
    if (_dk != _H.date_key) {
        _H.date_key = _dk;
        _H.date_run = ui_text_build(T("ui.hud.date", [T("ui.hud.season." + clock_season_name()), clock_day()]), FontSize.SMALL, 0);
    }
    var _gold = econ_gold();
    if (_gold != _H.gold_val) { _H.gold_val = _gold; _H.gold_run = ui_text_build(string(_gold), FontSize.BODY, 0); }
    // target frame source
    var _tg = _H.tg;
    if (_V.tg_aid != _tg.name_aid) {
        _tg.name_aid = _V.tg_aid;
        _tg.name_run = (_V.tg_aid < 0 && _V.tg_name == "") ? undefined : ui_text_build(_V.tg_name, FontSize.SMALL, 0);
        _tg.lvl = -999;
    }
    var _ld = _V.tg_level - _V.level;
    if (_ld != _tg.lvl) { _tg.lvl = _ld; _tg.col = ui_theme_colour(hud_level_colour_token(_ld)); }
    _H.upd_us = get_timer() - _t0;
}

function hud__runs_build() {
    var _H = global.__hud;
    _H.sv.run_saving = ui_text_build(T("ui.hud.saving"), FontSize.SMALL, 0);
    _H.sv.run_saved = ui_text_build(T("ui.hud.saved"), FontSize.SMALL, 0);
    _H.sv.run_failed = ui_text_build(T("ui.hud.save_failed"), FontSize.SMALL, 0);
    _H.clock_min = -1;
    _H.date_key = -1;
    _H.lv_val = -1;
    _H.name_txt = undefined;
    _H.key_dev = -1;
    _H.tg.name_aid = -2;
    _H.h_taint = asset_frame("status/icon/taint"); _H.h_dis_lit = asset_frame("status/icon/disguise_lit"); _H.h_dis_dim = asset_frame("status/icon/disguise_dim");
    _H.h_fr_ok = asset_frame("status/icon/fracture_whole"); _H.h_fr_cr = asset_frame("status/icon/fracture_cracked");
    _H.h_coin = ui_icon("coin");
    _H.gold_val = -1;
    _H.rm_word = ui_text_build(T("remains.name"), FontSize.BODY, 0);
    _H.rm_far_run = ui_text_build(T("death.arrow_far"), FontSize.BODY, 0);
    _H.wx_icons = array_create(WeatherState.COUNT, -1);
    for (var _i = 0; _i < WeatherState.COUNT; _i++) _H.wx_icons[_i] = ui_icon("weather_" + weather_state_name(_i));
}

function hud__key_runs() {
    var _H = global.__hud;
    var _dev = (_H.key_dev == InputDevice.PAD) ? "pad" : "kbm";
    for (var _i = 0; _i < HUD_HOT_N; _i++) {
        var _lb = input_action_label("hotbar_" + string(_i + 1), _dev);
        _H.key_runs[_i] = (_lb == "") ? undefined : ui_text_build(_lb, FontSize.SMALL, 0);
    }
}

// =====================================================================================
// Providers (dummies, tagged with their owning step) + hudtest
// =====================================================================================

function hud__prov_vitals(_V) {               // Step 18: values and maxima from the stats record
    var _a = actor_player_hero();
    if (_a == undefined) return;
    _V.hp = actor_get_hp(_a); _V.hp_max = max(1, actor_get_hp_max(_a));
    _V.mana = actor_get_mana(_a); _V.mana_max = max(1, actor_get_mana_max(_a));
    _V.st = actor_get_stamina(_a); _V.st_max = max(1, actor_get_stamina_max(_a));
}

function hud__prov_xp(_V) {                   // Step 18: hero XP into the level / XP to the next (full at the cap)
    var _a = actor_player_hero();
    if (_a == undefined) { _V.xp = 0; _V.xp_max = 1; _V.level = 1; return; }
    _V.level = stats_level(_a);
    var _next = stats_xp_next(_V.level);
    if (_next <= 0) { _V.xp = 1; _V.xp_max = 1; }
    else { _V.xp = stats_xp(_a); _V.xp_max = _next; }
}

function hud__prov_buffs(_V) {                // TODO(step-19): buffs and debuffs
    _V.buff_n = 0;
}

function hud__prov_target(_V) {               // TODO(step-19): combat targeting; console `target <actor_id>` until then
    var _tg = global.__hud.tg;
    var _a = (_tg.aid >= 0) ? actor_get(_tg.aid) : undefined;
    if (_a == undefined || !_a.alive) { _V.tg_aid = -1; _V.tg_name = ""; return; }
    if (_V.tg_aid != _a.aid) {
        var _D = actor_def(_a.def_id);
        _V.tg_name = (_D != undefined) ? T(_D.name_key) : "?";
        _V.tg_level = stats_level(_a);           // Step 18: the record's level (def level for monsters)
    }
    _V.tg_aid = _a.aid;
    _V.tg_frac = clamp(actor_get_hp(_a) / max(1, actor_get_hp_max(_a)), 0, 1);
    _V.tg_status_n = 0;
}

function hud__prov_hotbar(_V) {               // TODO(step-22): skills on the hotbar, cooldowns
    for (var _i = 0; _i < HUD_HOT_N; _i++) { _V.hot_icon[_i] = -1; _V.hot_cd[_i] = 0; }
}

function hud__prov_minions(_V) {              // replaced by legion_init (Step 25)
    _V.minion_n = 0;
}

function hud__prov_taint(_V) {                // replaced by stats_taint_init (Step 29)
    _V.taint = 0; _V.taint_band = 0; _V.disguise = 0; _V.conceal = 0;
}

function hud__prov_death(_V) {                // replaced by actor_death_init (Step 29)
    _V.fr_max = 0; _V.fr_n = 0; _V.rm_show = false;
}

/// hudtest: every element animated (sines of the test clock; no allocation).
function hud__prov_test(_V, _t) {
    var _H = global.__hud;
    _V.hp_max = 120; _V.hp = 60 + 60 * sin(_t * 0.9);
    _V.mana_max = 80; _V.mana = 40 + 40 * sin(_t * 1.3 + 1);
    _V.st_max = 100; _V.st = 50 + 50 * sin(_t * 2.1 + 2);
    _V.xp_max = 100; _V.xp = (_t * 12) mod 100; _V.level = 3 + floor(_t / 8.333);
    _V.taint = max(0, sin(_t * 0.4)) * 100;
    _V.taint_band = clamp(floor(_V.taint / 25), 0, 3);
    _V.disguise = (floor(_t / 4) mod 2) * 60;
    _V.fr_max = 3; _V.fr_n = floor(_t / 6) mod 4;
    _V.rm_show = false;
    _V.buff_n = 4;
    static _bi = ["shield", "heart", "skull", "star"];
    for (var _b = 0; _b < 4; _b++) {
        _V.buff_icon[_b] = ui_icon(_bi[_b]);
        _V.buff_stacks[_b] = (_b == 1) ? 1 + (floor(_t) mod 5) : ((_b == 3) ? 3 : 1);
        _V.buff_frac[_b] = 1 - frac(_t / (4 + _b * 2));
        _V.buff_bad[_b] = (_b == 2);
    }
    static _hi = ["sword", "skull", "soul", "mana", "shield", "heart", "eye", "star"];
    for (var _i = 0; _i < HUD_HOT_N; _i++) {
        _V.hot_icon[_i] = ui_icon(_hi[_i]);
        _V.hot_cd_max[_i] = 2 + _i;
        _V.hot_cd[_i] = max(0, _V.hot_cd_max[_i] - ((_t + _i * 0.7) mod (_V.hot_cd_max[_i] + 1.5)));
    }
    _V.minion_n = 2 + (floor(_t / 2) mod 11);
    for (var _m = 0; _m < 12; _m++) {
        _V.minion_frac[_m] = 0.5 + 0.5 * sin(_t + _m);
        _V.minion_icon[_m] = -1;
        _V.minion_txt[_m] = "Test " + string(_m + 1) + "  L" + string(10 + _m);
        _V.minion_stance[_m] = ui_icon("skull");
    }
    // target: touched for 3 s every 10 s (then fades after fade_after_s)
    var _ph = _t mod 10;
    if (_ph < 3) _H.tg.touch = current_time / 1000;
    _V.tg_aid = 1000000;               // fake id
    _V.tg_name = T("ui.hud.test_target");
    _V.tg_level = 3 + (floor(_t / 10) mod 4) * 2;
    _V.tg_frac = 0.5 + 0.5 * cos(_t * 0.7);
    _V.tg_status_n = 2;
    _V.tg_status[0] = ui_icon("skull"); _V.tg_status[1] = ui_icon("hourglass");
    // feed: one line every 0.75 s (XP merges)
    var _k = floor(_t / 0.75);
    if (_k != floor((_t - _H.dt) / 0.75)) {
        if (_k mod 3 == 0) hud_feed(T("ui.hud.test_feed_item"));
        else if (_k mod 3 == 1) hud_feed(T("ui.hud.xp", [5]), "good");
        else hud_feed(T("ui.hud.test_feed_gold", [_k mod 7]), "warn");
    }
}

// =====================================================================================
// Events
// =====================================================================================

// Step 18: progression feedback (hero only). TODO(step-78): level-up / milestone sounds.
function hud__on_level_up(_p) {
    var _H = global.__hud;
    if (_H == undefined || _p.actor_id != actor_player_aid()) return;
    ui_toast(T("stats.msg.level_up", [_p.level]), "good", 4);
    hud_feed(T("stats.msg.level_up_points", [_p.attr_points, _p.skill_points]), "good");
    if (_p.title_id != "") ui_toast(T("stats.msg.title", [stats_title_name(_p.title_id)]), "accent", 5);
    _H.ring_t = 0;
}

function hud__on_xp_gained(_p) {
    if (global.__hud == undefined || _p.actor_id != actor_player_aid()) return;
    hud_feed(T("stats.msg.xp", [_p.amount]), "muted");
}

function hud__on_attr_milestone(_p) {
    if (global.__hud == undefined || _p.actor_id != actor_player_aid()) return;
    var _an = T("stats.attr." + _p.attr);
    if (_p.perk_id != "") ui_toast(T("stats.msg.perk", [_an, T("stats.perk." + _p.perk_id)]), "accent", 5);
    else hud_feed(T("stats.msg.milestone", [_an, _p.k * stats_registry().ms_every]), "good");
}

/// WORLD_UI pass: an expanding ring on the hero for ring_life seconds after a level-up.
function hud__draw_level_ring() {
    var _H = global.__hud;
    if (_H == undefined || _H.ring_t < 0) return;
    var _a = actor_player_hero();
    if (_a == undefined) return;
    var _f = clamp(_H.ring_t / max(0.01, _H.ring_life), 0, 1);
    var _ca = draw_get_alpha(), _cc = draw_get_colour();
    draw_set_alpha(1 - _f);
    draw_set_colour(ui_theme_colour("accent"));
    var _r = 6 + _f * 18;
    draw_circle(_a.pos_x, _a.pos_y - 6, _r, true);
    draw_circle(_a.pos_x, _a.pos_y - 6, _r + 1, true);
    draw_set_alpha(_ca);
    draw_set_colour(_cc);
}

function hud__on_currency(_p) {
    var _H = global.__hud;
    _H.gold_flash = 1.2;
    _H.gold_up = (_p.delta > 0);
    _H.gold_delta_run = ui_text_build(((_p.delta > 0) ? "+" : "") + string(_p.delta), FontSize.BODY, 0);
}

function hud__on_region(_p) {
    var _H = global.__hud;
    if (_H == undefined || !is_string(_p[$ "name_key"]) || _p.name_key == "") return;
    if (_p[$ "kind"] != "region") return;
    _H.bn.name_run = ui_text_build(T(_p.name_key), FontSize.TITLE, 0);
    var _lo = _p[$ "level_min"] ?? 0, _hi = _p[$ "level_max"] ?? 0;
    _H.bn.band_run = (_lo <= 0 && _hi <= 0) ? undefined
        : ui_text_build((_lo == _hi) ? T("ui.hud.band_one", [_lo]) : T("ui.hud.band", [_lo, _hi]), FontSize.SMALL, 0);
    _H.bn.t = 0;
}

function hud__on_save_started(_p) {
    var _sv = global.__hud.sv;
    _sv.st = 1; _sv.t = 0; _sv.done = false; _sv.ok = true;
}

function hud__on_save_finished(_p) {
    var _sv = global.__hud.sv;
    if (_sv.st != 1) { _sv.st = 1; _sv.t = 0; }
    _sv.done = true;
    _sv.ok = _p[$ "ok"] ?? true;
}

function hud__on_save_failed(_p) {
    var _sv = global.__hud.sv;
    if (_sv.st == 1) { _sv.done = true; _sv.ok = false; return; }   // save_finished(false) follows / followed
    _sv.st = 3; _sv.t = 0;                                             // refused before it started
}

// =====================================================================================
// Drawing
// =====================================================================================

/// @function hud_draw()
/// @description GUI pass (order 450). Reads only prebuilt runs and the value struct.
function hud_draw() {
    var _H = global.__hud;
    if (_H == undefined || !_H.shown || _H.lw < 0) return;
    var _t0 = get_timer();
    var _L = _H.L, _V = _H.V;
    var _sh = ui_theme_colour("shadow"), _tx = ui_theme_colour("text"), _mu = ui_theme_colour("muted");
    var _hide = _H.hide;                                    // Step 37: elements a cutscene hides
    if (_hide[$ "all"] != undefined) return;
    // --- vitals (top-left)
    if (_hide[$ "vitals"] == undefined) {
        var _x = _L.vitals[0], _y = _L.vitals[1], _bw = _L.vitals[2];
        if (_H.hp_label != undefined) {                     // Step 41: "Dignity"
            _y = max(_y, cut_view_bar() + 4);
            ui_text_draw_run(_H.hp_label, _x, _y, _tx, 1, 0, 0, UiFx.OUTLINE, _sh);
            hud__bar(_x, _y + font_line_h(FontSize.BODY) + 2, _bw, _V.hp, _V.hp_max, "hp", undefined, 1);
        } else {
        if (_H.name_run != undefined) ui_text_draw_run(_H.name_run, _x, _y, _tx, 1, 0, 0, UiFx.SHADOW, _sh);
        _y += 12;
        hud__bar(_x, _y, _bw, _V.hp, _V.hp_max, "hp", ui_text_num_set2(_H.nc_hp, _V.hp, _V.hp_max), 1);
        hud__bar(_x, _y + 12, _bw, _V.mana, _V.mana_max, "mana", ui_text_num_set2(_H.nc_mana, _V.mana, _V.mana_max), 1);
        var _fl = (_H.flash_st > 0 && (floor(_H.flash_st * 10) mod 2 == 0)) ? 0.45 : 1;
        hud__bar(_x, _y + 24, _bw, _V.st, _V.st_max, "stamina", ui_text_num_set2(_H.nc_st, _V.st, _V.st_max), _fl);
        }
    }
    // --- taint meter (hidden at 0, coloured by band) + Disguise mask (dim / lit) + Soul Fractures + the Remains arrow (Step 29)
    if (_hide[$ "taint"] == undefined) {
        hud__draw_taint(_H, _V, _L);
    }
    // --- buffs
    if (_hide[$ "buffs"] == undefined) {
        var _bx = _L.buffs[0], _by = _L.buffs[1];
        for (var _b = 0; _b < _V.buff_n; _b++) {
            var _ix = _bx + _b * 14;
            render_rect(_ix - 1, _by - 1, 14, 14, _V.buff_bad[_b] ? ui_theme_colour("bad") : ui_theme_colour("shadow"), 0.6);
            if (_V.buff_icon[_b] >= 0) asset_draw(_V.buff_icon[_b], _ix, _by, false, c_white, 1, 1);
            render_rect(_ix, _by + 13, floor(12 * clamp(_V.buff_frac[_b], 0, 1)), 1, ui_theme_colour("accent"), 1);   // duration pip
            if (_V.buff_stacks[_b] > 1) {
                var _sr = ui_text_num_set(_H.nc_stack[_b], _V.buff_stacks[_b]);
                ui_text_draw_run(_sr, _ix + 13 - _sr.w, _by + 5, _tx, 1, 0, 0, UiFx.OUTLINE, _sh);
            }
        }
    }
    // --- minions (left): full frames up to balance legion.hud_compact_above, then compact ones (Step 25 part B)
    if (_hide[$ "minions"] == undefined) {
        var _mx = _L.minions[0], _my = _L.minions[1];
        var _mn = min(_V.minion_n, _H.cfg.minions_max);
        var _full = (_mn <= hud_minion_compact_above());
        for (var _m = 0; _m < _mn; _m++) {
            var _yy = _my + _m * (_full ? HUD_MINION_PITCH : HUD_MINION_PITCH_C);
            var _pw = _full ? 16 : 12;
            if (_full) {
                ui_nine_draw("panel_glass", "base", _mx, _yy, HUD_MINION_W, HUD_MINION_H, 0.8);
                if (_V.minion_txt[_m] != _H.mn_txt[_m]) {
                    _H.mn_txt[_m] = _V.minion_txt[_m];
                    _H.mn_run[_m] = ui_text_build(_V.minion_txt[_m], FontSize.BODY, 0);
                }
                ui_text_draw_run(_H.mn_run[_m], _mx + 19, _yy + 1, _tx, 1, 0, 0, UiFx.SHADOW, _sh);
                hud__draw_portrait(_V.minion_icon[_m], _mx + 1, _yy + 1, _pw, _H.mn_part);
                ui_bar_draw(_mx + 19, _yy + 13, 76, _V.minion_frac[_m], "soul", true, 1);
                if (_V.minion_stance[_m] >= 0) asset_draw(_V.minion_stance[_m], _mx + HUD_MINION_W - 14, _yy + 3, false, c_white, 1, 1);
            } else {
                ui_nine_draw("panel_glass", "base", _mx, _yy, 64, 12, 0.8);
                hud__draw_portrait(_V.minion_icon[_m], _mx, _yy, _pw, _H.mn_part);
                ui_bar_draw(_mx + 14, _yy + 4, 36, _V.minion_frac[_m], "soul", true, 1);
                if (_V.minion_stance[_m] >= 0) asset_draw(_V.minion_stance[_m], _mx + 51, _yy, false, c_white, 1, 1);
            }
        }
    }
    // --- minimap frame + clock / date / weather (top-right)
    if (_hide[$ "minimap"] == undefined) {
        var _mm = _L.minimap;
        hud_minimap_draw(_mm[0], _mm[1], _mm[2], _mm[3]);                                 // Step 36
        var _ck = _L.clock;
        if (_H.clock_run != undefined) ui_text_draw_run(_H.clock_run, _ck[0], _ck[1], _tx, 1, 0, 0, UiFx.SHADOW, _sh);
        var _wi = weather_state_id();
        if (_wi >= 0 && _wi < array_length(_H.wx_icons) && _H.wx_icons[_wi] >= 0) asset_draw(_H.wx_icons[_wi], _ck[0] + _ck[2] - 12, _ck[1], false, c_white, 1, 1);
        if (_H.date_run != undefined) ui_text_draw_run(_H.date_run, _ck[0], _ck[1] + 13, _mu, 1, 0, 0, UiFx.SHADOW, _sh);
    }
    if (_hide[$ "quest"] == undefined) quest_ui_draw_tracker(_L.quest);     // Step 39
    // --- crowns (under the clock): green after a gain, red after spending, with the amount beside it (Step 35)
    if (_hide[$ "crowns"] == undefined) {
        var _cr = _L.crowns;
        if (_H.h_coin >= 0) asset_draw(_H.h_coin, _cr[0], _cr[1], false, c_white, 1, 1);
        if (_H.gold_run != undefined) {
            var _gc = (_H.gold_flash > 0) ? ui_theme_colour(_H.gold_up ? "good" : "bad") : _tx;
            ui_text_draw_run(_H.gold_run, _cr[0] + 15, _cr[1], _gc, 1, 0, 0, UiFx.SHADOW, _sh);
            if (_H.gold_flash > 0 && _H.gold_delta_run != undefined) {
                ui_text_draw_run(_H.gold_delta_run, _cr[0] - _H.gold_delta_run.w - 4, _cr[1], _gc, clamp(_H.gold_flash * 2, 0, 1), 0, 0, UiFx.SHADOW, _sh);
            }
        }
    }
    // --- target frame (top-centre)
    if (_hide[$ "target"] == undefined) {
        hud__draw_target(_H, _V, _L);
    }
    // --- region banner
    if (_hide[$ "banner"] == undefined) {
        if (_H.bn.t >= 0 && _H.bn.name_run != undefined) {
            var _ba = hud_banner_alpha(_H.bn.t, _H.cfg.b_in, _H.cfg.b_hold, _H.cfg.b_out);
            var _bn = _L.banner;
            ui_text_draw_run(_H.bn.name_run, _bn[0], _bn[1], ui_theme_colour("title"), _ba, 0.5, _bn[2], UiFx.OUTLINE, _sh);
            if (_H.bn.band_run != undefined) ui_text_draw_run(_H.bn.band_run, _bn[0], _bn[1] + 18, _mu, _ba, 0.5, _bn[2], UiFx.SHADOW, _sh);
        }
    }
    // --- hotbar + XP (bottom-centre)
    if (_hide[$ "hotbar"] == undefined) {
        hud__draw_hotbar(_H, _V, _L);
    }
    // --- feed (bottom-left, newest at the bottom)
    if (_hide[$ "feed"] == undefined) {
        var _F = _H.F, _fd = _L.feed;
        var _fy = _fd[1] + _fd[3];
        var _lh = (_fd[3] >= _H.cfg.f_max * 20) ? 20 : 13;
        for (var _f = _F.n - 1; _f >= 0; _f--) {
            var _r = _F.run[_f];
            if (_r == undefined) continue;
            _fy -= _lh;
            if (_fy < _fd[1]) break;
            var _age = _F.t[_f];
            var _fa = clamp(min(_age / _H.cfg.f_fade, (_H.cfg.f_life - _age) / _H.cfg.f_fade), 0, 1);
            ui_text_draw_run(_r, _fd[0], _fy, ui_theme_colour(_F.col[_f]), _fa, 0, 0, UiFx.SHADOW, _sh);
        }
    }
    // --- interaction prompt (Step 16 module; PLAYING only)
    actor_interact_draw_gui();
    _H.draw_us = get_timer() - _t0;
    _H.us_avg = _H.us_avg * 0.95 + (_H.draw_us + _H.upd_us) * 0.05;
}

/// Hover text over the taint icon, the disguise mask and the suspicion pips (what they mean, the numbers behind them).
function hud__taint_tip(_H, _V, _tl, _mx, _my) {
    var _txt;
    if (_mx >= _tl[0] + 29) {
        var _sn = global.__crime.sn;
        _txt = T("law.hud.susp", [T("law.hud.conceal." + string(clamp(_V.conceal, 0, 3))), _sn.t_susp, _sn.t_alert, _sn.t_expose]);
    } else if (_mx >= _tl[0] + 15) {
        _txt = (_V.disguise > 0) ? T("law.hud.dis_on", [round(_V.disguise)]) : T("law.hud.dis_off");
    } else {
        _txt = (_V.taint > 0) ? T("law.hud.taint", [round(_V.taint), stats_taint_band_name(_V.taint_band)]) : T("law.hud.taint_clean");
    }
    if ((_H[$ "tip_key"] ?? "") != _txt) { _H.tip_key = _txt; _H.tip_run = ui_text_build(_txt, FontSize.BODY, 190); }
    var _r = _H.tip_run;
    var _w = _r.w + 10, _h = _r.h + 6;
    var _x = clamp(_mx + 10, 2, max(2, render_gui_w() - _w - 2)), _y = _my + 16;
    ui_nine_draw("panel_glass", "base", _x, _y, _w, _h, 0.95);
    ui_text_draw_run(_r, _x + 5, _y + 3, ui_theme_colour("text"), 1);
}

/// Step 29: taint icon + band bar (hidden at 0), the Disguise mask beside it, Soul Fracture gems, the Remains edge arrow.
function hud__draw_taint(_H, _V, _L) {
    static _bands = ["good", "accent", "warn", "bad"];
    var _tl = _L.taint;
    if (_V.taint > 0) {
        var _col = ui_theme_colour(_bands[clamp(_V.taint_band, 0, 3)]);
        asset_draw(_H.h_taint, _tl[0], _tl[1], false, _col, 1, 1);
        render_rect(_tl[0], _tl[1] + 14, 14, 4, ui_theme_colour("shadow"), 0.8);
        render_rect(_tl[0] + 1, _tl[1] + 15, floor(12 * clamp(_V.taint / 100, 0, 1)), 2, _col, 1);
    }
    var _on = _V.disguise > 0;
    asset_draw(_on ? _H.h_dis_lit : _H.h_dis_dim, _tl[0] + 16, _tl[1], false, c_white, _on ? 1 : 0.55, 1);
    if (_V.taint > 0 || _on || _V.conceal > 0) {                           // Step 52: concealment, four pips (hidden / suspicious / alerted / exposed)
        var _col2 = ui_theme_colour(_bands[clamp(_V.conceal, 0, 3)]);
        for (var _p = 0; _p < 4; _p++) render_rect(_tl[0] + 30, _tl[1] + 9 - _p * 3, 4, 2, (_p <= _V.conceal) ? _col2 : ui_theme_colour("shadow"), (_p <= _V.conceal) ? 1 : 0.6);
    }
    var _mx = render_win_to_gui_x(window_mouse_get_x()), _my = render_win_to_gui_y(window_mouse_get_y());
    if (_mx >= _tl[0] && _mx < _tl[0] + 36 && _my >= _tl[1] - 2 && _my < _tl[1] + 20) hud__taint_tip(_H, _V, _tl, _mx, _my);
    if (_V.fr_max > 0) {
        var _fr = _L.fractures;
        for (var _f = 0; _f < min(_V.fr_max, 3); _f++) asset_draw((_f < _V.fr_n) ? _H.h_fr_cr : _H.h_fr_ok, _fr[0] + _f * 13, _fr[1], false, c_white, 1, 1);
    }
    if (_V.rm_show) {
        var _gw = render_gui_w(), _gh = render_gui_h();
        var _sh = ui_theme_colour("shadow"), _ac = ui_theme_colour("accent");
        if (_V.rm_far) {
            if (_H.rm_far_run != undefined) ui_text_draw_run(_H.rm_far_run, floor((_gw - _H.rm_far_run.w) / 2), floor(_gh * 0.2), _ac, 0.9, 0, 0, UiFx.SHADOW, _sh);
        } else {
            var _x = _V.rm_x, _y = _V.rm_y, _a = _V.rm_ang;
            draw_set_colour(_ac);
            draw_primitive_begin(pr_trianglelist);
            draw_vertex(_x + lengthdir_x(8, _a), _y + lengthdir_y(8, _a));
            draw_vertex(_x + lengthdir_x(6, _a + 140), _y + lengthdir_y(6, _a + 140));
            draw_vertex(_x + lengthdir_x(6, _a - 140), _y + lengthdir_y(6, _a - 140));
            draw_primitive_end();
            draw_set_colour(c_white);
            global.__ui.draws += 1;
            var _nr = ui_text_num_set(_H.nc_rm, _V.rm_tiles);
            var _w = _H.rm_word.w + 4 + _nr.w;
            var _tx = clamp(floor(_x - _w / 2), 4, _gw - 4 - _w);
            var _ty = (_y < _gh / 2) ? _y + 10 : _y - 24;
            ui_text_draw_run(_H.rm_word, _tx, _ty, _ac, 1, 0, 0, UiFx.OUTLINE, _sh);
            ui_text_draw_run(_nr, _tx + _H.rm_word.w + 4, _ty, ui_theme_colour("text"), 1, 0, 0, UiFx.OUTLINE, _sh);
        }
    }
}

function hud__bar(_x, _y, _w, _v, _max, _fill, _run, _alpha) {
    ui_bar_draw(_x, _y, _w, _v / max(1, _max), _fill, false, _alpha);
    if (_run != undefined) ui_text_draw_run(_run, _x, _y + 1, ui_theme_colour("text"), 1, 0.5, _w, UiFx.OUTLINE, ui_theme_colour("shadow"));
}

function hud__draw_target(_H, _V, _L) {
    var _tg = _H.tg;
    if (_V.tg_aid < 0 || _tg.name_run == undefined) return;
    var _age = current_time / 1000 - _tg.touch;
    var _a = (_age <= _H.cfg.t_after) ? 1 : clamp(1 - (_age - _H.cfg.t_after) / max(0.01, _H.cfg.t_fade), 0, 1);
    if (_a <= 0) return;
    var _r = _L.target;
    ui_nine_draw("panel_glass", "base", _r[0], _r[1], _r[2], _r[3], 0.85 * _a);
    ui_text_draw_run(_tg.name_run, _r[0] + 4, _r[1] + 3, _tg.col, _a, 0, 0, UiFx.SHADOW, ui_theme_colour("shadow"));
    var _lr = ui_text_num_set(_H.nc_lv, _V.tg_level);
    ui_text_draw_run(_lr, _r[0] + _r[2] - 4 - _lr.w, _r[1] + 3, _tg.col, _a, 0, 0, UiFx.SHADOW, ui_theme_colour("shadow"));
    ui_bar_draw(_r[0] + 4, _r[1] + 15, _r[2] - 8 - _V.tg_status_n * 13, _V.tg_frac, "enemy", false, _a);
    for (var _s = 0; _s < _V.tg_status_n; _s++) {
        if (_V.tg_status[_s] >= 0) asset_draw(_V.tg_status[_s], _r[0] + _r[2] - 4 - (_V.tg_status_n - _s) * 13 + 1, _r[1] + 14, false, c_white, _a, 1);
    }
}

function hud__draw_hotbar(_H, _V, _L) {
    var _hb = _L.hotbar;
    var _s = _L.slot, _g = _L.gap;
    var _sh = ui_theme_colour("shadow");
    var _fr = ui_slot_frame("empty");
    for (var _i = 0; _i < HUD_HOT_N; _i++) {
        var _x = _hb[0] + _i * (_s + _g), _y = _hb[1];
        if (_fr >= 0) asset_draw(_fr, _x, _y, false, c_white, 1, 1);
        else ui_nine_draw("panel_glass", "base", _x, _y, _s, _s, 1);
        var _ic = _V.hot_icon[_i];
        if (_ic >= 0) {
            // the missing-art placeholder is anchored at its feet (8, 15), real icons at their top-left corner
            var _miss = (asset_frame_status(_ic) == 2);
            asset_draw(_ic, _x + floor((_s - asset_frame_w(_ic)) / 2) + (_miss ? 8 : 0), _y + floor((_s - asset_frame_h(_ic)) / 2) + (_miss ? 15 : 0), false, c_white, 1, 1);
        }
        if (_V.hot_nomana[_i]) render_rect(_x + 2, _y + 2, _s - 4, _s - 4, c_blue, 0.45);
        if (_V.hot_pulse[_i] > 0) render_rect_outline(_x - 1, _y - 1, _s + 2, _s + 2, ui_theme_colour("title"), clamp(_V.hot_pulse[_i], 0, 1) * (0.55 + 0.45 * sin(current_time * 0.015)));   // Step 27: level-up pulse (TODO(step-79) reduce motion)
        if (_V.hot_gcd > 0 && _V.hot_level[_i] > 0 && _V.hot_cd[_i] <= 0) hud__sweep(_x + _s / 2, _y + _s / 2, _s / 2 - 2, clamp(_V.hot_gcd, 0, 1), _sh);
        var _cd = _V.hot_cd[_i];
        if (_cd > 0) {
            hud__sweep(_x + _s / 2, _y + _s / 2, _s / 2 - 2, clamp(_cd / max(0.01, _V.hot_cd_max[_i]), 0, 1), _sh);
            var _sec = hud_cd_seconds(_cd);
            if (_sec > 0) {
                var _cr = ui_text_num_set(_H.nc_cd[_i], _sec);
                ui_text_draw_run(_cr, _x, _y + floor(_s / 2) - 4, ui_theme_colour("text"), 1, 0.5, _s, UiFx.OUTLINE, _sh);
            }
        }
        var _kr = _H.key_runs[_i];
        if (_kr != undefined) ui_text_draw_run(_kr, _x + 2, _y + 1, ui_theme_colour("muted"), 1, 0, 0, UiFx.OUTLINE, _sh);
        if (_V.hot_count[_i] >= 0) {                                  // Step 31: item count, greyed at 0
            if (_V.hot_count[_i] == 0) render_rect(_x + 2, _y + 2, _s - 4, _s - 4, c_black, 0.6);
            var _ir = ui_text_num_set(_H.nc_slv[_i], _V.hot_count[_i]);
            ui_text_draw_run(_ir, _x + _s - 2 - _ir.w, _y + _s - 10, ui_theme_colour((_V.hot_count[_i] == 0) ? "bad" : "text"), 1, 0, 0, UiFx.OUTLINE, _sh);
        }
        if (_V.hot_level[_i] > 0) {                                   // spell level, bottom-right
            var _lr2 = ui_text_num_set(_H.nc_slv[_i], _V.hot_level[_i]);
            ui_text_draw_run(_lr2, _x + _s - 2 - _lr2.w, _y + _s - 10, ui_theme_colour("text"), 1, 0, 0, UiFx.OUTLINE, _sh);
        }
    }
    // Step 22: cast bar above the hotbar (red flash on a forced interrupt)
    var _bw = 8 * _s + 7 * _g;
    if (_V.cast_id != "") {
        ui_bar_draw(_hb[0], _hb[1] - 16, _bw, _V.cast_frac, "xp", false, 1);
        if (_H.cast_key != _V.cast_id) { _H.cast_key = _V.cast_id; _H.cast_run = ui_text_build(spell_name(_V.cast_id), FontSize.BODY, 0); }
        ui_text_draw_run(_H.cast_run, _hb[0], _hb[1] - 29, ui_theme_colour("text"), 1, 0.5, _bw, UiFx.OUTLINE, _sh);
    }
    if (_V.cast_flash > 0) render_rect(_hb[0], _hb[1] - 16, _bw, 8, c_red, clamp(_V.cast_flash * 2.5, 0, 1));
    var _xp = _L.xp;
    ui_bar_draw(_xp[0], _xp[1], _xp[2], _V.xp / max(1, _V.xp_max), "xp", true, 1);
    if (_H.lv_run != undefined) ui_text_draw_run(_H.lv_run, _xp[0] - 4 - _H.lv_run.w, _xp[1] - 5, ui_theme_colour("text"), 1, 0, 0, UiFx.SHADOW, _sh);
}

/// Cooldown sweep: a dark pie for the remaining fraction, clockwise from 12 o'clock (trianglefan, no allocation).
function hud__sweep(_cx, _cy, _r, _frac, _col) {
    if (_frac <= 0) return;
    var _steps = max(2, ceil(24 * _frac));
    var _a0 = 90, _span = 360 * _frac;
    draw_primitive_begin(pr_trianglefan);
    draw_vertex_colour(_cx, _cy, _col, 0.6);
    for (var _k = 0; _k <= _steps; _k++) {
        var _ang = _a0 - _span * (_k / _steps);
        draw_vertex_colour(_cx + lengthdir_x(_r, _ang), _cy + lengthdir_y(_r, _ang), _col, 0.6);
    }
    draw_primitive_end();
    global.__ui.draws += 1;
}

/// @function hud_draw_top()
/// @description Saving indicator (order 790: above the screens, below toasts). Shown in every state.
function hud_draw_top() {
    var _H = global.__hud;
    if (_H == undefined || _H.sv.st == 0) return;
    var _sv = _H.sv;
    var _run = (_sv.st == 1) ? _sv.run_saving : ((_sv.st == 2) ? _sv.run_saved : _sv.run_failed);
    if (_run == undefined) return;
    var _gw = render_gui_w(), _gh = render_gui_h(), _m = _H.cfg.margin;
    var _a = (_sv.st == 1) ? 1 : clamp((((_sv.st == 2) ? _H.cfg.s_done : _H.cfg.s_done * 2) - _sv.t) / 0.4, 0, 1);
    var _ic = ui_icon((_sv.st == 1) ? "hourglass" : ((_sv.st == 2) ? "check" : "exclaim"));
    var _w = _run.w + 18;
    var _x = _gw - _m - _w, _y = _gh - _m - 14;
    ui_nine_draw("panel_glass", "base", _x - 3, _y - 1, _w + 6, 14, 0.85 * _a);
    if (_ic >= 0) asset_draw(_ic, _x, _y, false, c_white, _a * ((_sv.st == 1) ? (0.6 + 0.4 * sin(current_time / 150)) : 1), 1);
    var _col = ui_theme_colour((_sv.st == 3) ? "bad" : ((_sv.st == 2) ? "good" : "text"));
    ui_text_draw_run(_run, _x + 16, _y + 2, _col, _a, 0, 0, UiFx.SHADOW, ui_theme_colour("shadow"));
}

/// F3 section.
function hud__overlay_lines(_lines, _cols) {
    var _H = global.__hud;
    if (_H == undefined) return;
    var _ms = _H.us_avg / 1000;
    array_push(_lines, "hud: " + (_H.shown ? "on" : "off") + (_H.test ? " (hudtest)" : "") + ", upd+draw "
        + string_format(_ms, 1, 3) + " ms (budget 0.8), feed " + string(_H.F.n) + ", target " + string(_H.V.tg_aid)
        + ", save " + string(_H.sv.st));
    array_push(_cols, (_ms > 0.8) ? c_orange : c_white);
}
