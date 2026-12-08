// scr_interact (IDE folder Actors) — Step 16: the interaction framework (public prefix actor_interact_). Any world
// object offers verbs ("E: Open"): an Interactable struct (kind, map, position or followed actor, range, priority,
// enabled, verbs) lives in a per-map 64 px cell index; owners (world loader, NPCs, corpses, the door adapter below)
// register and unregister them; nothing here is saved. Verbs name a handler *id*; handlers are registered by id
// (no closures stored per object). Selection refreshes at ~20 Hz from candidates near the hero (range, front cone,
// tile line of sight, score = priority x 16 - distance, ties -> lowest id, the current target is kept unless beaten
// by >= 15 %). Instant verbs fire on press, hold verbs fill a bar; release / leaving / dodging / damage cancels.
// Completion calls the handler and emits `interact_done`. Prompt on the GUI near the target, drawn by the HUD pass
// since Step 17 part B (temporary font, TODO(step-79): UI-kit styling). Doors of Step 09 structures are registered by the adapter at the end.
// Docs: docs/systems/interaction.md.

#macro IA_OWNER        "interact"
#macro IA_KEY_OFF      32768
#macro IA_MAX_VERBS    3              // verbs listed in the prompt (more are allowed, cycled, not listed)
#macro IA_CAND_CAP     64
#macro IA_GUI_ORDER    650            // unused since Step 17 part B (the HUD draws the prompt); kept for reference

enum InteractKind { DOOR, CHEST, NPC, NODE, SHRINE, SIGN, CORPSE, GENERIC, COUNT }

/// @function Interactable()
/// @description One interaction target. Created only by actor_interact_register (fields documented there).
function Interactable() constructor {
    iid = 0; kind = InteractKind.GENERIC; map_id = ""; pos_x = 0; pos_y = 0; follow_aid = -1;
    range_px = 24; priority = 0; enabled = true; verbs = []; owner = ""; data = undefined;
    foot_x0 = 0; foot_y0 = 0; foot_x1 = -1; foot_y1 = -1;     // tile rect ignored by the LOS ray (default: own tile)
    cell_key = -1; ix_cell = -1; ix_follow = -1; alive = true;
}

// =====================================================================================
// Init / shutdown
// =====================================================================================

/// @function actor_interact_init(cfg)
/// @description Boot, after actor_init. cfg = balance `interact`.
function actor_interact_init(_cfg) {
    var _c = is_struct(_cfg) ? _cfg : {};
    global.__interact = {
        cfg: {
            range_px: data_get(_c, "range_px", 24), period: max(1, round(60 / max(1, data_get(_c, "refresh_hz", 20)))),
            cone: data_get(_c, "cone_deg", 80), near_px: data_get(_c, "near_px", 10), keep: data_get(_c, "keep_margin", 0.15),
            query_px: data_get(_c, "query_px", 64), door_px: data_get(_c, "door_scan_px", 48), cell: max(16, data_get(_c, "cell", 64)),
            msg_frames: round(data_get(_c, "message_s", 3) * 60)
        },
        by_id: ds_map_create(), next_id: 1, maps: {}, map_ids: [], followers: [], handlers: {},
        // selection + hold
        sel: -1, sel_score: 0, verb_ix: 0, frame: 0, ticks: 0, refreshes: 0,
        hold: false, hold_t: 0, hold_need: 0, hold_iid: -1, hold_vix: 0,
        cand_n: 0, cand_ids: array_create(IA_CAND_CAP, 0), cand_ok: array_create(IA_CAND_CAP, false), cand_scores: array_create(IA_CAND_CAP, 0),
        // prompt cache (strings built on change only)
        sig: -1, dirty: true, lines: array_create(IA_MAX_VERBS, ""), line_cols: array_create(IA_MAX_VERBS, c_white), line_n: 0,
        key_label: "", key_dev: -1,
        msg: "", msg_t: 0, msg_x: 0, msg_y: 0,
        vs: { label_key: "", label_text: "", reason_key: "", reason_arg: 0, available: true },     // verb state scratch
        payload: { interactable_id: 0, verb_id: "", actor_id: 0 },
        // door adapter
        door_ids: ds_map_create(), door_list: [], door_map: "", door_u: array_create(64, 0), door_d: array_create(64, 0), door_tile: [0, 0],
        // stats / debug
        debug: false, refresh_us: 0, fired: 0, cancels: 0, last_cancel: "", unknown_handlers: 0
    };
    dev_count_create(DevRes.DS);
    dev_count_create(DevRes.DS);
    actor_interact_handler_register("door", actor_interact__door_do, actor_interact__door_query);
    actor_interact_handler_register("sign", actor_interact__sign_do);
    // Step 17 part B: no own GUI pass any more; the HUD (scr_hud) calls actor_interact_draw_gui in its pass.
    log_info("interact", "init: range " + string(global.__interact.cfg.range_px) + " px, refresh every "
        + string(global.__interact.cfg.period) + " frames, cone " + string(global.__interact.cfg.cone) + " deg");
}

/// @function actor_interact_shutdown()
function actor_interact_shutdown() {
    if (!variable_global_exists("__interact") || global.__interact == undefined) return;
    var _G = global.__interact;
    for (var _i = 0; _i < array_length(_G.map_ids); _i++) {
        var _R = _G.maps[$ _G.map_ids[_i]];
        if (_R != undefined && ds_exists(_R.cells, ds_type_map)) { ds_map_destroy(_R.cells); dev_count_destroy(DevRes.DS); }
    }
    if (ds_exists(_G.by_id, ds_type_map)) { ds_map_destroy(_G.by_id); dev_count_destroy(DevRes.DS); }
    if (ds_exists(_G.door_ids, ds_type_map)) { ds_map_destroy(_G.door_ids); dev_count_destroy(DevRes.DS); }
    render_unregister_owner(IA_OWNER);
    global.__interact = undefined;
}

// =====================================================================================
// Handlers (by id; later systems register theirs: chest Step 32, shrine Step 29, npc Step 38, corpse Step 24, ...)
// =====================================================================================

/// @function actor_interact_handler_register(id, do_fn, [query_fn])
/// @description do_fn(I, verb, actor) -> String message to show ("" = none); runs on completion. query_fn(I, verb,
///              out) (optional, called while the prompt is shown; must not allocate) may set out.label_key (dynamic
///              label, e.g. Open / Close), out.reason_key (non-empty = unavailable, shown dimmed) and out.reason_arg.
function actor_interact_handler_register(_id, _do, _query = undefined) {
    global.__interact.handlers[$ _id] = { fn: _do, query: _query };
}

/// @function actor_interact_handler_exists(id)
/// @returns {Bool}
function actor_interact_handler_exists(_id) {
    return variable_struct_exists(global.__interact.handlers, _id);
}

// =====================================================================================
// Registry
// =====================================================================================

/// @function actor_interact_verb(verb_id, label_key, handler, [hold_time], [cooldown], [reason_key])
/// @description A verb record: vid (verb id), label_key (text key), handler (handler id), hold_time (s, 0 =
///              instant), cooldown (s of game time: gameplay frames, stops while paused), reason_key (non-empty =
///              unavailable, e.g. "interact.reason.locked"). cd_until (frame of the interaction clock) is runtime.
/// @returns {Struct}
function actor_interact_verb(_vid, _label_key, _handler, _hold = 0, _cooldown = 0, _reason = "") {
    return { vid: _vid, label_key: _label_key, handler: _handler, hold_time: max(0, _hold), cooldown: max(0, _cooldown),
             reason_key: _reason, cd_until: 0 };
}

/// @function actor_interact_register(kind, map_id, px, py, verbs, [opts])
/// @description Registers an interactable. kind = InteractKind; verbs = array of actor_interact_verb records (owned
///              by the interactable afterwards). opts: {range_px (default balance interact.range_px = 24), priority
///              (0), follow_aid (actor id whose position it follows; -1), owner (string, for unregister_owner), data
///              (owner payload), foot [x0, y0, x1, y1] (tile rect the LOS ray ignores; default the own tile), enabled}.
/// @returns {Real} Interactable id (iid; never reused, not saved)
function actor_interact_register(_kind, _map_id, _px, _py, _verbs, _opts = undefined) {
    var _G = global.__interact;
    var _o = is_struct(_opts) ? _opts : {};
    var _I = new Interactable();
    _I.iid = _G.next_id;
    _G.next_id += 1;
    _I.kind = clamp(_kind, 0, InteractKind.COUNT - 1);
    _I.map_id = _map_id;
    _I.pos_x = _px;
    _I.pos_y = _py;
    _I.verbs = is_array(_verbs) ? _verbs : [];
    _I.range_px = _o[$ "range_px"] ?? _G.cfg.range_px;
    _I.priority = _o[$ "priority"] ?? 0;
    _I.follow_aid = _o[$ "follow_aid"] ?? -1;
    _I.owner = _o[$ "owner"] ?? "";
    _I.data = _o[$ "data"];
    _I.enabled = _o[$ "enabled"] ?? true;
    var _ft = _o[$ "foot"];
    if (is_array(_ft) && array_length(_ft) == 4) { _I.foot_x0 = _ft[0]; _I.foot_y0 = _ft[1]; _I.foot_x1 = _ft[2]; _I.foot_y1 = _ft[3]; }
    else { _I.foot_x0 = floor(_px / TILE); _I.foot_y0 = floor(_py / TILE); _I.foot_x1 = _I.foot_x0; _I.foot_y1 = _I.foot_y0; }
    ds_map_set(_G.by_id, _I.iid, _I);
    if (_I.follow_aid >= 0) { _I.ix_follow = array_length(_G.followers); array_push(_G.followers, _I); }
    else actor_interact__cell_add(_I);
    return _I.iid;
}

/// @function actor_interact_unregister(iid)
/// @description Removes an interactable (a selection / hold on it is cancelled). Unknown ids are ignored.
function actor_interact_unregister(_iid) {
    var _G = global.__interact;
    var _I = ds_map_find_value(_G.by_id, _iid);
    if (_I == undefined) return;
    if (_G.sel == _iid) actor_interact_clear("target removed");
    if (_I.follow_aid >= 0) {
        var _n = array_length(_G.followers);
        var _last = _G.followers[_n - 1];
        _G.followers[_I.ix_follow] = _last;
        _last.ix_follow = _I.ix_follow;
        array_resize(_G.followers, _n - 1);
    } else actor_interact__cell_remove(_I);
    _I.alive = false;
    ds_map_delete(_G.by_id, _iid);
}

/// @function actor_interact_unregister_owner(owner)
/// @description Removes every interactable registered with that owner string (scene / system shutdown).
/// @returns {Real} Count removed
function actor_interact_unregister_owner(_owner) {
    var _G = global.__interact;
    var _rm = [];
    var _k = ds_map_find_first(_G.by_id);
    while (_k != undefined) {
        if (ds_map_find_value(_G.by_id, _k).owner == _owner) array_push(_rm, _k);
        _k = ds_map_find_next(_G.by_id, _k);
    }
    for (var _i = 0; _i < array_length(_rm); _i++) actor_interact_unregister(_rm[_i]);
    return array_length(_rm);
}

/// @function actor_interact_get(iid)
/// @returns {Struct|Undefined} The interactable (live reference; keep the iid, not the struct)
function actor_interact_get(_iid) {
    return ds_map_find_value(global.__interact.by_id, _iid);
}

/// @function actor_interact_count()
/// @returns {Real}
function actor_interact_count() {
    return ds_map_size(global.__interact.by_id);
}

/// @function actor_interact_set_enabled(iid, on)
function actor_interact_set_enabled(_iid, _on) {
    var _I = actor_interact_get(_iid);
    if (_I == undefined) return;
    _I.enabled = _on;
    if (!_on && global.__interact.sel == _iid) actor_interact_clear("disabled");
    global.__interact.dirty = true;
}

/// @function actor_interact_set_pos(iid, px, py)
/// @description Moves a (non-following) interactable; the cell index and its own LOS tile follow.
function actor_interact_set_pos(_iid, _px, _py) {
    var _I = actor_interact_get(_iid);
    if (_I == undefined || _I.follow_aid >= 0) return;
    actor_interact__cell_remove(_I);
    var _w = _I.foot_x1 - _I.foot_x0, _h = _I.foot_y1 - _I.foot_y0;
    _I.pos_x = _px;
    _I.pos_y = _py;
    _I.foot_x0 = floor(_px / TILE);
    _I.foot_y0 = floor(_py / TILE);
    _I.foot_x1 = _I.foot_x0 + max(0, _w);
    _I.foot_y1 = _I.foot_y0 + max(0, _h);
    actor_interact__cell_add(_I);
}

function actor_interact__mapreg(_map_id) {
    var _G = global.__interact;
    var _R = _G.maps[$ _map_id];
    if (_R == undefined) {
        _R = { cells: ds_map_create() };
        dev_count_create(DevRes.DS);
        _G.maps[$ _map_id] = _R;
        array_push(_G.map_ids, _map_id);
    }
    return _R;
}

function actor_interact__cell_add(_I) {
    var _G = global.__interact;
    var _R = actor_interact__mapreg(_I.map_id);
    var _cs = _G.cfg.cell;
    var _key = (floor(_I.pos_y / _cs) + IA_KEY_OFF) * 65536 + (floor(_I.pos_x / _cs) + IA_KEY_OFF);
    var _arr = ds_map_find_value(_R.cells, _key);
    if (_arr == undefined) { _arr = []; ds_map_set(_R.cells, _key, _arr); }
    _I.cell_key = _key;
    _I.ix_cell = array_length(_arr);
    array_push(_arr, _I);
}

function actor_interact__cell_remove(_I) {
    var _R = global.__interact.maps[$ _I.map_id];
    if (_R == undefined || _I.cell_key < 0) return;
    var _arr = ds_map_find_value(_R.cells, _I.cell_key);
    if (_arr != undefined) {
        var _n = array_length(_arr);
        var _ix = _I.ix_cell;
        if (_ix < 0 || _ix >= _n || _arr[_ix] != _I) _ix = array_get_index(_arr, _I);     // repair (should not happen)
        if (_ix >= 0) {
            var _last = _arr[_n - 1];
            _arr[_ix] = _last;
            _last.ix_cell = _ix;
            array_resize(_arr, _n - 1);
            if (_n - 1 == 0) ds_map_delete(_R.cells, _I.cell_key);
        }
    }
    _I.cell_key = -1;
    _I.ix_cell = -1;
}

// =====================================================================================
// Scoring and selection (pure parts used by the selftests)
// =====================================================================================

/// @function actor_interact_score(priority, dist_px)
/// @returns {Real} priority x 16 - distance
function actor_interact_score(_prio, _dist) {
    return _prio * 16 - _dist;
}

/// @function actor_interact_eval(I, M, ax, ay, aim_deg, facing_deg)
/// @description Candidate test for an actor at (ax, ay): enabled, in range, in front (<= cone° from the aim or the
///              4-way facing, or <= near_px away), tile LOS clear (the target's own tile / footprint ignored).
/// @returns {Real} Score, or -infinity when rejected
function actor_interact_eval(_I, _M, _ax, _ay, _aim, _face) {
    if (!_I.enabled || array_length(_I.verbs) == 0) return -infinity;
    var _C = global.__interact.cfg;
    var _dx = _I.pos_x - _ax, _dy = _I.pos_y - _ay;
    var _d = sqrt(_dx * _dx + _dy * _dy);
    if (_d > _I.range_px) return -infinity;
    if (_d > _C.near_px) {
        var _dir = point_direction(0, 0, _dx, _dy);
        if (abs(angle_difference(_dir, _aim)) > _C.cone && abs(angle_difference(_dir, _face)) > _C.cone) return -infinity;
    }
    if (!nav_los_tiles(_M, _ax, _ay, _I.pos_x, _I.pos_y, _I.foot_x0, _I.foot_y0, _I.foot_x1, _I.foot_y1)) return -infinity;
    return actor_interact_score(_I.priority, _d);
}

/// @function actor_interact_pick(n, ids, scores, cur_iid, keep_margin)
/// @description Best candidate with hysteresis: highest score, ties -> lowest id; the current target (if it is
///              still a candidate) is kept unless the best beats it by >= keep_margin x max(|its score|, 16).
/// @returns {Real} Chosen iid, or -1 (no candidate)
function actor_interact_pick(_n, _ids, _scores, _cur, _keep) {
    var _best = -1, _bs = -infinity, _cs = -infinity;
    for (var _i = 0; _i < _n; _i++) {
        var _s = _scores[_i];
        if (_s == -infinity) continue;
        if (_ids[_i] == _cur) _cs = _s;
        if (_s > _bs || (_s == _bs && _ids[_i] < _best)) { _bs = _s; _best = _ids[_i]; }
    }
    if (_best < 0) return -1;
    if (_cs != -infinity && _best != _cur && _bs - _cs < _keep * max(abs(_cs), 16)) return _cur;
    return _best;
}

// =====================================================================================
// Per frame (called by the player controller in PLAYING)
// =====================================================================================

/// @function actor_interact_update(actor)
/// @description Selection refresh at ~20 Hz, verb cycling, press / hold / release, completion, prompt signature.
///              No allocation when there is no candidate.
function actor_interact_update(_a) {
    var _G = global.__interact;
    if (_G == undefined) return;
    _G.frame += 1;
    _G.ticks += 1;                                     // interaction clock: gameplay frames (cooldowns)
    if (_G.msg_t > 0) _G.msg_t -= 1;
    var _M = world_maps_map();
    if (_M == undefined) return;
    if ((_G.frame mod _G.cfg.period) == 0) actor_interact__refresh(_a, _M);
    var _I = (_G.sel >= 0) ? ds_map_find_value(_G.by_id, _G.sel) : undefined;
    if (_I == undefined || !_I.enabled || _I.map_id != _a.map_id) {
        if (_G.sel >= 0) actor_interact_clear((_I == undefined) ? "target destroyed" : (!_I.enabled ? "disabled" : "other map"));
        _G.sig = -1;
        return;
    }
    var _nv = array_length(_I.verbs);
    if (_G.verb_ix >= _nv) _G.verb_ix = 0;
    if (_nv > 1) {
        var _step = (input_pressed("verb_next") ? 1 : 0) - (input_pressed("verb_prev") ? 1 : 0);
        if (_step != 0) {
            _G.verb_ix = (_G.verb_ix + _step + _nv) mod _nv;
            if (_G.hold) actor_interact_cancel("verb changed");
        }
    }
    var _V = _I.verbs[_G.verb_ix];
    // hold in progress
    if (_G.hold) {
        if (_G.hold_iid != _I.iid || _G.hold_vix != _G.verb_ix) actor_interact_cancel("target changed");
        else if (!input_held("interact")) actor_interact_cancel("released");
        else {
            _G.hold_t += DT;
            if (_G.hold_t >= _G.hold_need - 0.0001) {
                _G.hold = false;
                actor_interact__fire(_I, _V, _a);
            }
        }
    } else if (input_pressed("interact")) {
        actor_interact__verb_state(_I, _V);
        if (_G.vs.available) {
            if (_V.hold_time <= 0) actor_interact__fire(_I, _V, _a);
            else {
                _G.hold = true;
                _G.hold_t = 0;
                _G.hold_need = _V.hold_time;
                _G.hold_iid = _I.iid;
                _G.hold_vix = _G.verb_ix;
            }
        }
    }
    actor_interact__prompt_update(_I);
}

/// Rebuilds the candidate set around the actor and picks the target (no allocation).
function actor_interact__refresh(_a, _M) {
    var _G = global.__interact;
    var _t0 = get_timer();
    _G.refreshes += 1;
    actor_interact__doors_scan(_a);
    var _C = _G.cfg;
    var _ax = _a.pos_x, _ay = _a.pos_y;
    var _face = 270;
    switch (_a.facing) {
        case ActorFacing.RIGHT: _face = 0; break;
        case ActorFacing.UP:    _face = 90; break;
        case ActorFacing.LEFT:  _face = 180; break;
    }
    var _ids = _G.cand_ids, _ok = _G.cand_ok;
    var _scores = _G.cand_scores;
    var _n = 0;
    var _R = _G.maps[$ _a.map_id];
    if (_R != undefined) {
        var _cs = _C.cell, _q = _C.query_px;
        var _cx0 = floor((_ax - _q) / _cs), _cx1 = floor((_ax + _q) / _cs);
        var _cy0 = floor((_ay - _q) / _cs), _cy1 = floor((_ay + _q) / _cs);
        for (var _cy = _cy0; _cy <= _cy1; _cy++) {
            for (var _cx = _cx0; _cx <= _cx1; _cx++) {
                var _arr = ds_map_find_value(_R.cells, (_cy + IA_KEY_OFF) * 65536 + (_cx + IA_KEY_OFF));
                if (_arr == undefined) continue;
                for (var _i = 0; _i < array_length(_arr) && _n < IA_CAND_CAP; _i++) {
                    var _I = _arr[_i];
                    var _s = actor_interact_eval(_I, _M, _ax, _ay, _a.aim_angle, _face);
                    _ids[_n] = _I.iid;
                    _scores[_n] = _s;
                    _ok[_n] = (_s != -infinity);
                    _n += 1;
                }
            }
        }
    }
    // followers (NPCs, corpses that move): position from the actor, then the same test
    var _F = _G.followers;
    for (var _f = 0; _f < array_length(_F) && _n < IA_CAND_CAP; _f++) {
        var _J = _F[_f];
        if (_J.map_id != _a.map_id) continue;
        var _fa = actor_get(_J.follow_aid);
        if (_fa == undefined || _fa.map_id != _J.map_id) continue;
        _J.pos_x = _fa.pos_x;
        _J.pos_y = _fa.pos_y;
        _J.foot_x0 = floor(_J.pos_x / TILE); _J.foot_y0 = floor(_J.pos_y / TILE); _J.foot_x1 = _J.foot_x0; _J.foot_y1 = _J.foot_y0;
        if (abs(_J.pos_x - _ax) > _C.query_px || abs(_J.pos_y - _ay) > _C.query_px) continue;
        var _s2 = actor_interact_eval(_J, _M, _ax, _ay, _a.aim_angle, _face);
        _ids[_n] = _J.iid;
        _scores[_n] = _s2;
        _ok[_n] = (_s2 != -infinity);
        _n += 1;
    }
    _G.cand_n = _n;
    var _pick = actor_interact_pick(_n, _ids, _scores, _G.sel, _C.keep);
    if (_pick != _G.sel) {
        if (_G.hold) actor_interact_cancel((_pick < 0) ? "left range / LOS" : "target changed");
        _G.sel = _pick;
        _G.verb_ix = 0;
        _G.dirty = true;
    }
    _G.sel_score = -infinity;
    for (var _k = 0; _k < _n; _k++) if (_ids[_k] == _G.sel) _G.sel_score = _scores[_k];
    _G.refresh_us = get_timer() - _t0;
}

/// Effective state of a verb into the scratch struct vs: label (handler may change it), availability, reason.
function actor_interact__verb_state(_I, _V) {
    var _G = global.__interact;
    var _vs = _G.vs;
    _vs.label_key = _V.label_key;
    _vs.label_text = _V[$ "label_text"] ?? "";
    _vs.reason_key = _V.reason_key;
    _vs.reason_arg = 0;
    var _H = _G.handlers[$ _V.handler];
    if (_H != undefined && _H.query != undefined) _H.query(_I, _V, _vs);
    if (_vs.reason_key == "" && _V.cd_until > _G.ticks) {
        _vs.reason_key = "interact.reason.cooldown";
        _vs.reason_arg = ceil((_V.cd_until - _G.ticks) / 60);
    }
    _vs.available = (_vs.reason_key == "");
}

/// Completion: cooldown, handler (unknown -> logged once, no crash), message, `interact_done`.
function actor_interact__fire(_I, _V, _a) {
    var _G = global.__interact;
    var _iid = _I.iid;
    _V.cd_until = _G.ticks + round(_V.cooldown * 60);
    var _H = _G.handlers[$ _V.handler];
    var _msg = "";
    if (_H == undefined) {
        _G.unknown_handlers += 1;
        log_once("interact.handler." + string(_V.handler), LogLevel.WARN, "interact", "unknown handler '" + string(_V.handler) + "' (verb "
            + string(_V.vid) + " of interactable " + string(_iid) + ")");
        _msg = T("interact.msg.unknown_handler");
    } else {
        try { _msg = _H.fn(_I, _V, _a); }
        catch (_e) {
            log_error("interact", "handler '" + string(_V.handler) + "' threw: " + log_exception_text(_e));
            _msg = "";
        }
    }
    _G.fired += 1;
    _G.dirty = true;
    if (is_string(_msg) && _msg != "") actor_interact_message(_msg, _I.pos_x, _I.pos_y);
    var _p = _G.payload;
    _p.interactable_id = _iid;
    _p.verb_id = _V.vid;
    _p.actor_id = _a.aid;
    evt_emit("interact_done", _p);
}

/// @function actor_interact_message(text, wx, wy)
/// @description Shows a short message above a world point (sign text, results) for balance interact.message_s.
///              TODO(step-79): UI-kit styling (drawn through the HUD since Step 17 part B).
function actor_interact_message(_text, _wx, _wy) {
    var _G = global.__interact;
    _G.msg = _text;
    _G.msg_t = _G.cfg.msg_frames;
    _G.msg_x = _wx;
    _G.msg_y = _wy;
}

/// @function actor_interact_cancel(reason)
/// @description Cancels a hold in progress (release, dodge, damage, leaving range / LOS). No-op without a hold.
function actor_interact_cancel(_reason) {
    var _G = global.__interact;
    if (_G == undefined || !_G.hold) return;
    _G.hold = false;
    _G.hold_t = 0;
    _G.cancels += 1;
    _G.last_cancel = _reason;
}

/// @function actor_interact_clear(reason)
/// @description Drops the selection and any hold (death, map change, teleport, load).
function actor_interact_clear(_reason) {
    var _G = global.__interact;
    if (_G == undefined) return;
    actor_interact_cancel(_reason);
    _G.sel = -1;
    _G.sel_score = 0;
    _G.verb_ix = 0;
    _G.sig = -1;
    _G.dirty = true;
}

/// @function actor_interact_selected()
/// @returns {Real} Selected iid, -1 = none
function actor_interact_selected() {
    return global.__interact.sel;
}

/// @function actor_interact_labels_dirty()
/// @description The prompt strings are rebuilt (device / binding change).
function actor_interact_labels_dirty() {
    if (variable_global_exists("__interact") && global.__interact != undefined) { global.__interact.dirty = true; global.__interact.key_dev = -1; }
}

/// Prompt strings: rebuilt only when the signature (target, verb, availability, cooldown seconds, device) changes.
function actor_interact__prompt_update(_I) {
    var _G = global.__interact;
    var _dev = input_device_active();
    if (_dev != _G.key_dev) {
        _G.key_dev = _dev;
        _G.key_label = input_action_label("interact", (_dev == InputDevice.PAD) ? "pad" : "kbm");
        _G.dirty = true;
    }
    var _nv = min(IA_MAX_VERBS, array_length(_I.verbs));
    var _sig = _I.iid * 4096 + _G.verb_ix * 512;
    for (var _v = 0; _v < _nv; _v++) {
        actor_interact__verb_state(_I, _I.verbs[_v]);
        _sig += (_G.vs.available ? 0 : (1 << _v)) * 8 + _G.vs.reason_arg * (_v + 1) + string_length(_G.vs.label_key) * 64;
    }
    if (_sig == _G.sig && !_G.dirty) return;
    _G.sig = _sig;
    _G.dirty = false;
    // shift the listed window so the selected verb is visible
    var _first = clamp(_G.verb_ix - (IA_MAX_VERBS - 1), 0, max(0, array_length(_I.verbs) - IA_MAX_VERBS));
    var _n = 0;
    for (var _k = _first; _k < min(array_length(_I.verbs), _first + IA_MAX_VERBS); _k++) {
        actor_interact__verb_state(_I, _I.verbs[_k]);
        var _vs = _G.vs;
        var _txt = (_k == _G.verb_ix) ? (_G.key_label + ": ") : "    ";
        _txt += (_vs.label_text != "") ? _vs.label_text : T(_vs.label_key);
        if (!_vs.available) _txt += " (" + T(_vs.reason_key, [_vs.reason_arg]) + ")";
        _G.lines[_n] = _txt;
        _G.line_cols[_n] = !_vs.available ? c_gray : ((_k == _G.verb_ix) ? c_white : c_ltgray);
        _n += 1;
    }
    _G.line_n = _n;
}

// =====================================================================================
// Drawing (GUI): prompt near the target, hold bar, message. Called by the HUD (Step 17 part B) so the prompt
// follows HUD visibility; TODO(step-79): restyle with the UI kit (nine-slice, theme font).
// =====================================================================================

/// @function actor_interact_draw_gui()
/// @description Draws the interaction prompt, hold bar and message (PLAYING only). Called from the HUD pass.
function actor_interact_draw_gui() {
    if (dlg_active() != undefined) return;          // Step 38: no prompt under the dialogue box
    if (!variable_global_exists("__interact")) return;
    var _G = global.__interact;
    if (_G == undefined || !instance_exists(obj_game) || obj_game.state != GameState.PLAYING) return;
    var _I = (_G.sel >= 0) ? ds_map_find_value(_G.by_id, _G.sel) : undefined;
    var _has = (_I != undefined && _G.line_n > 0 && _G.sig >= 0);
    if (!_has && _G.msg_t <= 0) return;
    var _font = draw_get_font(), _col = draw_get_colour(), _al = draw_get_alpha(), _ha = draw_get_halign(), _va = draw_get_valign();
    draw_set_font(-1);
    draw_set_halign(fa_center);
    draw_set_valign(fa_bottom);
    if (_has) {
        var _gx = render_world_to_gui_x(_I.pos_x), _gy = render_world_to_gui_y(_I.pos_y - 14);
        var _lh = 14;
        var _h = _G.line_n * _lh;
        render_rect(_gx - 70, _gy - _h - 4, 140, _h + 4 + (_G.hold ? 8 : 0), c_black, 0.55);
        for (var _i = 0; _i < _G.line_n; _i++) {
            draw_set_colour(_G.line_cols[_i]);
            draw_set_alpha(1);
            draw_text(_gx, _gy - (_G.line_n - 1 - _i) * _lh, _G.lines[_i]);
        }
        if (_G.hold && _G.hold_need > 0) {
            var _k = clamp(_G.hold_t / _G.hold_need, 0, 1);
            render_rect(_gx - 60, _gy + 1, 120, 5, c_dkgray, 1);
            render_rect(_gx - 60, _gy + 1, 120 * _k, 5, c_yellow, 1);
        }
    }
    if (_G.msg_t > 0) {
        var _mx = render_world_to_gui_x(_G.msg_x), _my = render_world_to_gui_y(_G.msg_y - 30);
        draw_set_alpha(min(1, _G.msg_t / 20));
        draw_set_colour(c_black);
        draw_text(_mx + 1, _my + 1 - (_has ? _G.line_n * 14 + 6 : 0), _G.msg);
        draw_set_colour(c_aqua);
        draw_text(_mx, _my - (_has ? _G.line_n * 14 + 6 : 0), _G.msg);
    }
    draw_set_font(_font);
    draw_set_colour(_col);
    draw_set_alpha(_al);
    draw_set_halign(_ha);
    draw_set_valign(_va);
}

// =====================================================================================
// Door adapter (Step 09 structures): registers the doors near the hero as interactables, drops the far ones
// =====================================================================================

/// Doors of intact structures within door_scan_px of the actor become InteractKind.DOOR interactables (owner "door",
/// verb `door` with a dynamic Open / Close label, "Locked" when locked; key hook TODO(step-32)). Called at each
/// refresh; a map change drops them all.
function actor_interact__doors_scan(_a) {
    var _G = global.__interact;
    var _map = _a.map_id;
    if (_map != _G.door_map) {
        for (var _i = array_length(_G.door_list) - 1; _i >= 0; _i--) actor_interact_unregister(_G.door_list[_i]);
        array_resize(_G.door_list, 0);
        ds_map_clear(_G.door_ids);
        _G.door_map = _map;
    }
    if (!bld_attached()) return;
    var _r = _G.cfg.door_px;
    var _n = bld_doors_in_rect(_a.pos_x - _r, _a.pos_y - _r, _a.pos_x + _r, _a.pos_y + _r, _G.door_u, _G.door_d, 64);
    var _stamp = _G.refreshes;
    for (var _k = 0; _k < _n; _k++) {
        var _key = _G.door_u[_k] * 256 + _G.door_d[_k];
        var _iid = ds_map_find_value(_G.door_ids, _key);
        var _I = (_iid != undefined) ? ds_map_find_value(_G.by_id, _iid) : undefined;
        if (_I == undefined) {
            if (!bld_door_tile(_G.door_u[_k], _G.door_d[_k], _G.door_tile)) continue;
            var _tx = _G.door_tile[0], _ty = _G.door_tile[1];
            _iid = actor_interact_register(InteractKind.DOOR, _map, _tx * TILE + 8, _ty * TILE + 8,
                [actor_interact_verb("door", "interact.verb.open", "door")],
                { owner: "door", data: { uid: _G.door_u[_k], door: _G.door_d[_k], stamp: _stamp }, foot: [_tx, _ty, _tx, _ty] });
            ds_map_set(_G.door_ids, _key, _iid);
            array_push(_G.door_list, _iid);
        } else _I.data.stamp = _stamp;
    }
    // drop doors not seen this scan (out of range, ruined, removed structure)
    for (var _j = array_length(_G.door_list) - 1; _j >= 0; _j--) {
        var _J = ds_map_find_value(_G.by_id, _G.door_list[_j]);
        if (_J != undefined && _J.data.stamp == _stamp) continue;
        if (_J != undefined) {
            ds_map_delete(_G.door_ids, _J.data.uid * 256 + _J.data.door);
            actor_interact_unregister(_J.iid);
        }
        array_delete(_G.door_list, _j, 1);
    }
}

function actor_interact__door_query(_I, _V, _out) {
    var _st = bld_door_state(_I.data.uid, _I.data.door);
    if (_st == BLD_DOOR_OPEN) _out.label_key = "interact.verb.close";
    else if (_st < 0) _out.reason_key = "interact.reason.ruined";
}

function actor_interact__door_do(_I, _V, _a) {
    if (bld_door_state(_I.data.uid, _I.data.door) == BLD_DOOR_LOCKED) {
        var _key = bld_door_key(_I.data.uid, _I.data.door);
        if (!loot_key_try(_key)) return loot_locked_text(_key);
        bld_door_action(_I.data.uid, _I.data.door, "unlock");
    }
    var _why = bld_door_action(_I.data.uid, _I.data.door, "toggle");
    return (_why == "") ? "" : T("interact.msg.door_failed", [_why]);
}

/// Generic sign handler: data.text_key (shown as the message). Content signs (Step 42) register with it.
function actor_interact__sign_do(_I, _V, _a) {
    var _k = is_struct(_I.data) ? (_I.data[$ "text_key"] ?? "") : "";
    return (_k == "") ? "" : T(_k);
}
