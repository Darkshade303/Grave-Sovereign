// scr_dlg_barks (IDE folder Story) — Step 38: ambient one-liners (data/barks.json) in world-space bubbles (dlg_bark_).
// Candidates are scanned at 4 Hz around the hero. Limits (balance dialogue.*): per-NPC cooldown, a global gap, at most
// 2 bubbles, one per NPC, only in range and in view. Cooldowns are not saved. Time is gameplay time (stops when paused).
// Triggers: idle (hashed per-NPC schedule), see_player, rain, night, job_<id> (scan); combat_start, low_hp (hit and AI
// events). Event: bark_shown {npc, id}.

#macro DLG_BARK_OWNER "dlg_bark"

/// @function dlg_bark_init()
function dlg_bark_init() {
    var _c = data_bal("dialogue", {});
    global.__bark = {
        rows: [], t: 0, scan_t: 0, near: [], out: [], bubbles: [], pending: {},
        lim: dlg_bark_limiter(data_get(_c, "bark_npc_cooldown_s", 45), data_get(_c, "bark_gap_s", 4)),
        range: data_get(_c, "bark_range_tiles", 6) * TILE, max_visible: data_get(_c, "bark_max_visible", 2),
        base_s: data_get(_c, "bark_base_s", 2), per_char_s: data_get(_c, "bark_s_per_char", 0.05),
        scan_s: 1 / max(1, data_get(_c, "bark_scan_hz", 4)), idle_min: data_get(_c, "bark_idle_min_s", 20),
        idle_span: data_get(_c, "bark_idle_span_s", 25), low_hp: data_get(_c, "bark_low_hp", 0.3), us: 0
    };
    dlg_bark_load();
    evt_on("actor_damaged", DLG_BARK_OWNER, dlg_bark__on_damaged);
    evt_on("monster_aggro", DLG_BARK_OWNER, function(_p) { dlg_bark_request(_p.actor_id, "combat_start"); });
    evt_on("clock_hour_changed", DLG_BARK_OWNER, dlg_bark__on_world);
    evt_on("weather_changed", DLG_BARK_OWNER, dlg_bark__on_world);
    render_register(RenderPass.GUI, DLG_BARK_OWNER, dlg_bark__draw, 90);
}

/// @function dlg_bark_shutdown()
function dlg_bark_shutdown() {
    evt_off_owner(DLG_BARK_OWNER);
    render_unregister_owner(DLG_BARK_OWNER);
    global.__bark = undefined;
}

/// @function dlg_bark_load()
/// @returns {Real} Rows loaded
function dlg_bark_load() {
    var _B = global.__bark;
    _B.rows = [];
    var _doc = data_load_json("data/barks.json");
    if (!is_struct(_doc) || !is_array(_doc[$ "rows"])) { log_error("dlg", "data/barks.json :: - :: rows :: missing"); return 0; }
    for (var _i = 0; _i < array_length(_doc.rows); _i++) {
        var _r = _doc.rows[_i];
        var _row = { id: data_get(_r, "id", ""), trigger: data_get(_r, "trigger", []), cond: data_get(_r, "if", ""),
            lines: data_get(_r, "lines", []), priority: data_get(_r, "priority", 0), sets: data_get(_r, "sets", []), last: -1 };
        if (_row.id == "" || array_length(_row.lines) == 0) { log_error("dlg", "data/barks.json :: " + _row.id + " :: lines :: row skipped"); continue; }
        array_push(_B.rows, _row);
    }
    return array_length(_B.rows);
}

// ---- pure rules (selftests) -------------------------------------------------------------------------------------

/// @function dlg_bark_limiter(npc_cooldown_s, gap_s)
/// @returns {Struct}
function dlg_bark_limiter(_cd, _gap) { return { cd: _cd, gap: _gap, last: -1000000, by_npc: {} }; }

/// @function dlg_bark_allowed(limiter, aid, now_s)
/// @returns {Bool}
function dlg_bark_allowed(_L, _aid, _now) {
    if (_now - _L.last < _L.gap) return false;
    var _t = _L.by_npc[$ string(_aid)];
    return _t == undefined || _now - _t >= _L.cd;
}

/// @function dlg_bark_mark(limiter, aid, now_s)
function dlg_bark_mark(_L, _aid, _now) {
    _L.last = _now;
    _L.by_npc[$ string(_aid)] = _now;
}

/// @function dlg_bark_line(count, last, roll)
/// @description Any line but the previous one; roll is a uniform integer >= 0.
/// @returns {Real}
function dlg_bark_line(_n, _last, _roll) {
    if (_n <= 1) return 0;
    if (_last < 0 || _last >= _n) return _roll mod _n;
    var _i = _roll mod (_n - 1);
    return (_i >= _last) ? _i + 1 : _i;
}

/// @function dlg_bark_idle_due(aid, t0, t1, min_s, span_s)
/// @description True when this NPC's hashed idle schedule has a beat in (t0, t1].
/// @returns {Bool}
function dlg_bark_idle_due(_aid, _t0, _t1, _min, _span) {
    var _period = _min + (rng_hash(_aid, 7, 38) mod max(1, floor(_span)));
    var _phase = rng_hash(_aid, 11, 38) mod max(1, floor(_period));
    return floor((_t1 + _phase) / _period) > floor((_t0 + _phase) / _period);
}

// ---- runtime ----------------------------------------------------------------------------------------------------

function dlg_bark__speaker(_aid) {
    var _a = actor_get(_aid);
    if (_a == undefined || !_a.alive || _a.kind != ActorKind.NPC) return undefined;
    var _def = actor_def(_a.def_id);
    return (_def == undefined || _def.dialogue == "") ? undefined : _a;
}

/// @function dlg_bark_request(aid, tag)
/// @description An event wants this NPC to say something (taken at the next scan if the limits allow).
function dlg_bark_request(_aid, _tag) {
    if (dlg_bark__speaker(_aid) != undefined) global.__bark.pending[$ string(_aid)] = _tag;
}

function dlg_bark__on_damaged(_p) {
    var _a = dlg_bark__speaker(_p.target_id);
    if (_a == undefined) return;
    var _frac = actor_get_hp(_a) / max(1, actor_get_hp_max(_a));
    global.__bark.pending[$ string(_a.aid)] = (_frac <= global.__bark.low_hp) ? "low_hp" : "combat_start";
}

/// Nightfall / rain: NPCs already in range may remark on it.
function dlg_bark__on_world(_p) {
    var _B = global.__bark;
    var _tag = clock_is_night() ? "night" : "";
    var _w = weather_state();
    if (_w == "rain" || _w == "storm") _tag = "rain";
    if (_tag == "") return;
    for (var _i = 0; _i < array_length(_B.near); _i++) _B.pending[$ string(_B.near[_i])] = _tag;
}

/// @function dlg_bark_pick(aid, tags)
/// @description Highest-priority row for this NPC whose trigger meets one of the tags and whose condition holds.
/// @returns {Struct|Undefined}
function dlg_bark_pick(_aid, _tags) {
    var _B = global.__bark;
    var _a = actor_get(_aid);
    if (_a == undefined) return undefined;
    var _def = actor_def(_a.def_id);
    var _set = (_def == undefined) ? "" : _def.dialogue;
    var _best = undefined;
    for (var _i = 0; _i < array_length(_B.rows); _i++) {
        var _r = _B.rows[_i];
        if (_best != undefined && _r.priority <= _best.priority) continue;
        if (array_length(_r.sets) > 0 && !array_contains(_r.sets, _set)) continue;
        var _hit = false;
        for (var _t = 0; _t < array_length(_tags); _t++) if (array_contains(_r.trigger, _tags[_t])) _hit = true;
        if (!_hit) continue;
        if (_r.cond != "") {
            var _prev = story_ctx_actor(), _town = story_ctx_town();
            story_ctx_set(_aid, "");
            var _ok = story_expr_test(_r.cond, undefined, "bark " + _r.id);
            story_ctx_set(_prev, _town);
            if (!_ok) continue;
        }
        _best = _r;
    }
    return _best;
}

/// @function dlg_bark_show(aid, row)
/// @description Shows one line of a row over the NPC now (replacing its own bubble).
function dlg_bark_show(_aid, _row) {
    var _B = global.__bark;
    var _stream = rng_get("cosmetic");
    var _i = dlg_bark_line(array_length(_row.lines), _row.last, rng_int(_stream, 0, 1023));
    _row.last = _i;
    var _prev = story_ctx_actor(), _town = story_ctx_town();
    story_ctx_set(_aid, "");
    var _text = dlg_text(_row.lines[_i]);
    story_ctx_set(_prev, _town);
    for (var _k = array_length(_B.bubbles) - 1; _k >= 0; _k--) if (_B.bubbles[_k].aid == _aid) array_delete(_B.bubbles, _k, 1);
    while (array_length(_B.bubbles) >= _B.max_visible) array_delete(_B.bubbles, 0, 1);
    array_push(_B.bubbles, { aid: _aid, t: _B.base_s + _B.per_char_s * string_length(_text), run: ui_text_build(_text, FontSize.BODY, 168), text: _text });
    var _p = evt_scratch();
    _p.npc = _aid;
    _p[$ "id"] = _row[$ "id"];
    evt_emit("bark_shown", _p);
}

function dlg_bark__in_view(_a) {
    return abs(_a.pos_x - cam_center_x()) <= 232 && abs(_a.pos_y - cam_center_y()) <= 127;     // 480x270 view minus a margin
}

function dlg_bark__scan(_from, _to) {
    var _B = global.__bark;
    var _h = actor_player_hero();
    if (_h == undefined) return;
    var _n = actor_query_radius(actor_current_map_id(), _h.pos_x, _h.pos_y, _B.range, _B.out, 1 << ActorKind.NPC);
    var _seen = _B.near;
    var _now = [];
    for (var _i = 0; _i < _n; _i++) {
        var _a = _B.out[_i];
        var _aid = _a.aid;
        if (dlg_bark__speaker(_aid) == undefined) continue;
        array_push(_now, _aid);
        if (!dlg_bark_allowed(_B.lim, _aid, _B.t) || array_length(_B.bubbles) >= _B.max_visible || !dlg_bark__in_view(_a)) continue;
        var _tag = _B.pending[$ string(_aid)];
        var _tags = [];
        if (_tag != undefined) array_push(_tags, _tag);
        if (!array_contains(_seen, _aid)) array_push(_tags, "see_player");
        if (dlg_bark_idle_due(_aid, _from, _to, _B.idle_min, _B.idle_span)) {
            array_push(_tags, "idle");
            if (clock_is_night()) array_push(_tags, "night");
            var _w = weather_state();
            if (_w == "rain" || _w == "storm") array_push(_tags, "rain");
            var _job = actor_def(_a.def_id).job;
            if (_job != "") array_push(_tags, "job_" + _job);
        }
        if (array_length(_tags) == 0) continue;
        var _row = dlg_bark_pick(_aid, _tags);
        if (_row == undefined) continue;
        dlg_bark_mark(_B.lim, _aid, _B.t);
        dlg_bark_show(_aid, _row);
    }
    _B.near = _now;
    _B.pending = {};
}

/// @function dlg_bark_update(tick)
/// @description Once per Step; tick = gameplay is running.
function dlg_bark_update(_tick) {
    var _B = global.__bark;
    if (!_tick || dlg_active() != undefined) return;
    var _t0 = get_timer();
    _B.t += DT;
    for (var _i = array_length(_B.bubbles) - 1; _i >= 0; _i--) {
        var _b = _B.bubbles[_i];
        _b.t -= DT;
        var _a = actor_get(_b.aid);
        if (_b.t <= 0 || _a == undefined || !_a.alive || _a.map_id != actor_current_map_id()) array_delete(_B.bubbles, _i, 1);
    }
    var _prev = _B.scan_t;
    // Step 40: bubbles a scene put up still age; nobody new starts talking while it holds the hero
    if (cut_hero_locked()) { _B.us = get_timer() - _t0; return; }
    if (_B.t - _prev >= _B.scan_s) { _B.scan_t = _B.t; dlg_bark__scan(_prev, _B.t); }
    _B.us = get_timer() - _t0;
}

function dlg_bark__draw() {
    var _B = global.__bark;
    if (_B == undefined || !instance_exists(obj_game) || obj_game.state != GameState.PLAYING) return;
    if (dlg_active() != undefined || ui_top() != undefined) return;
    var _lh = font_line_h(FontSize.BODY);
    for (var _i = 0; _i < array_length(_B.bubbles); _i++) {
        var _b = _B.bubbles[_i];
        var _a = actor_get(_b.aid);
        if (_a == undefined) continue;
        var _w = _b.run.w + 16, _h = _b.run.lines * _lh + 12;
        var _x = round(render_world_to_gui_x(_a.pos_x) - _w / 2), _y = round(render_world_to_gui_y(_a.pos_y - 26) - _h);
        ui_nine_draw("dlg_bubble", "base", _x, _y, _w, _h);
        ui_text_draw_run(_b.run, _x + 8, _y + 6, ui_theme_colour("shadow"), 1);
    }
}
