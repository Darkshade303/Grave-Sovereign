// scr_world_fasttravel (IDE folder World) — Step 36: fast travel between activated Grave Shrines (prefix world_travel_).
// Only from a shrine the hero stands at (fast_travel.shrine_range_tiles), unless fast_travel.from_anywhere. Refusals are
// checked in a fixed order (world_travel_refusal) and spend nothing: travel lock, combat, not at a shrine, target
// unknown / the same shrine, cannot pay, wanted. Cost: crowns max(gold_min, ceil(d x gold_per_tile)) or souls
// max(soul_min, ceil(d / tiles_per_soul)); free under free_under_tiles. Time: ceil(d x minutes_per_tile) game minutes
// through the Step 12 warp. Sequence: fade out -> warp -> move (map_enter / world_teleport) -> fade in -> autosave.
// Travel locks: a named set with reason keys that story steps lock and unlock (saved by the `worldmap` module).
// Events: fast_travel_started / fast_travel_done {from, to}. Docs: docs/systems/worldmap.md.

#macro WTRAVEL_OWNER   "fast_travel"
#macro WTRAVEL_FADE_S  0.35

enum TravelPhase { OFF, OUT, WARP, MOVE, IN }

/// @function world_travel_init()
/// @description Boot, before world_disc_init (the `worldmap` module calls the lock export / import).
function world_travel_init() {
    var _c = data_bal("fast_travel", {});
    global.__wtravel = {
        cfg: {
            anywhere: data_get(_c, "from_anywhere", false) == true, range: data_get(_c, "shrine_range_tiles", 6),
            free_under: data_get(_c, "free_under_tiles", 60), gold_per: data_get(_c, "gold_per_tile", 0.2),
            gold_min: data_get(_c, "gold_min", 5), per_soul: max(1, data_get(_c, "tiles_per_soul", 100)),
            soul_min: data_get(_c, "soul_min", 1), min_per: data_get(_c, "minutes_per_tile", 0.1), combat_s: data_get(_c, "combat_s", 10)
        },
        locks: {}, phase: TravelPhase.OFF, t: 0, alpha: 0, from: "", to: "", tx: 0, ty: 0, map_id: "", name: "",
        minutes: 0, moved: false, wait: 0, ctx: false, run: undefined, count: 0, out: array_create(16, undefined)
    };
    render_register(RenderPass.GUI, WTRAVEL_OWNER, world_travel__draw, 870);
    evt_on("load_finished", WTRAVEL_OWNER, world_travel__on_reset);
    evt_on("save_new_game_started", WTRAVEL_OWNER, world_travel__on_reset);
}

/// @function world_travel_shutdown()
function world_travel_shutdown() {
    if (!variable_global_exists("__wtravel") || global.__wtravel == undefined) return;
    render_unregister_owner(WTRAVEL_OWNER);
    evt_off_owner(WTRAVEL_OWNER);
    global.__wtravel = undefined;
}

/// @function world_travel_cfg()
/// @returns {Struct} Shared tunables (read only)
function world_travel_cfg() { return global.__wtravel.cfg; }

// =====================================================================================
// Locks
// =====================================================================================

/// @function world_travel_lock_add(key, reason_key)
/// @description Blocks fast travel until the same key is removed. reason_key = the text shown on refusal.
function world_travel_lock_add(_key, _reason_key) {
    global.__wtravel.locks[$ _key] = _reason_key;
}

/// @function world_travel_lock_remove(key)
/// @returns {Bool} True if the lock was set
function world_travel_lock_remove(_key) {
    var _L = global.__wtravel.locks;
    if (!variable_struct_exists(_L, _key)) return false;
    variable_struct_remove(_L, _key);
    return true;
}

/// @function world_travel_locked()
/// @returns {Bool} Any lock is set
function world_travel_locked() {
    return variable_struct_names_count(global.__wtravel.locks) > 0;
}

/// @function world_travel_lock_keys()
/// @returns {Array<String>} Set locks, sorted
function world_travel_lock_keys() {
    var _k = variable_struct_get_names(global.__wtravel.locks);
    array_sort(_k, true);
    return _k;
}

/// @function world_travel_lock_reason()
/// @returns {String} Text of the first lock's reason (sorted by key), else the generic locked text
function world_travel_lock_reason() {
    var _k = world_travel_lock_keys();
    if (array_length(_k) == 0) return "";
    var _r = global.__wtravel.locks[$ _k[0]];
    return (is_string(_r) && data_text_has(_r)) ? T(_r) : T("travel.reason.locked");
}

/// @function world_travel_locks_export()
/// @returns {Struct} {key: reason_key} copy for the save
function world_travel_locks_export() {
    return util_struct_copy(global.__wtravel.locks);
}

/// @function world_travel_locks_import(data)
function world_travel_locks_import(_d) {
    var _T = global.__wtravel;
    _T.locks = {};
    if (!is_struct(_d)) return;
    var _k = variable_struct_get_names(_d);
    for (var _i = 0; _i < array_length(_k); _i++) if (is_string(_d[$ _k[_i]])) _T.locks[$ _k[_i]] = _d[$ _k[_i]];
}

// =====================================================================================
// Cost + rules (pure)
// =====================================================================================

/// @function world_travel_cost_gold(distance_tiles)
/// @returns {Real} Crowns (0 under the free distance)
function world_travel_cost_gold(_d) {
    var _C = global.__wtravel.cfg;
    if (_d < _C.free_under) return 0;
    return max(_C.gold_min, ceil(_d * _C.gold_per - 0.0001));
}

/// @function world_travel_cost_souls(distance_tiles)
/// @returns {Real} Souls (0 under the free distance)
function world_travel_cost_souls(_d) {
    var _C = global.__wtravel.cfg;
    if (_d < _C.free_under) return 0;
    return max(_C.soul_min, ceil(_d / _C.per_soul - 0.0001));
}

/// @function world_travel_minutes(distance_tiles)
/// @returns {Real} Game minutes the journey takes
function world_travel_minutes(_d) {
    return max(0, ceil(_d * global.__wtravel.cfg.min_per - 0.0001));
}

/// @function world_travel_refusal(ctx)
/// @description The fixed refusal order. ctx = {locked, combat, at_shrine, known, same, can_pay, wanted} (Bool).
/// @returns {String} "" or "locked" | "combat" | "not_at_shrine" | "unknown" | "same" | "poor" | "wanted"
function world_travel_refusal(_c) {
    if (_c.locked) return "locked";
    if (_c.combat) return "combat";
    if (!_c.at_shrine) return "not_at_shrine";
    if (!_c.known) return "unknown";
    if (_c.same) return "same";
    if (!_c.can_pay) return "poor";
    if (_c.wanted) return "wanted";
    return "";
}

// =====================================================================================
// Live state
// =====================================================================================

/// @function world_travel_wanted()
/// @returns {Bool} Wanted: a bounty and heat >= 25 in the jurisdiction the hero stands in (Step 52)
function world_travel_wanted() { return variable_global_exists("__crime") && global.__crime != undefined && crime_wanted(); }

/// @function world_travel_in_combat()
/// @description A hostile targets the hero, or damage dealt / taken in the last fast_travel.combat_s seconds.
/// @returns {Bool}
function world_travel_in_combat() {
    var _T = global.__wtravel;
    if (save_in_combat()) return true;
    var _h = actor_player_hero();
    if (_h == undefined) return false;
    if (_h.cb != undefined && _h.cb.in_combat_t < _T.cfg.combat_s) return true;
    var _n = actor_query_radius(_h.map_id, _h.pos_x, _h.pos_y, 640, _T.out, ACTOR_KIND_ALL, _h.aid, true, _h.aid, 1 << ActorRel.HOSTILE);
    for (var _i = 0; _i < _n; _i++) {
        var _m = ai_component(_T.out[_i]);
        if (_m != undefined && _m.target == _h.aid) return true;
    }
    return false;
}

/// @function world_travel_from_shrine()
/// @returns {Struct|Undefined} The activated shrine the hero stands at (within range)
function world_travel_from_shrine() {
    var _h = actor_player_hero();
    if (_h == undefined) return undefined;
    var _s = world_shrine_nearest(_h.map_id, _h.pos_x, _h.pos_y, global.__wtravel.cfg.range * TILE);
    return (_s != undefined && _s.activated) ? _s : undefined;
}

/// @function world_travel_distance(target_id)
/// @description Tiles from the departure shrine (or the hero with from_anywhere) to the target shrine. Between two
///              different maps (dev shrines only) the free distance is used.
/// @returns {Real}
function world_travel_distance(_to) {
    var _t = world_shrine_get(_to);
    var _h = actor_player_hero();
    if (_t == undefined || _h == undefined) return 0;
    var _s = world_travel_from_shrine();
    var _map = (_s != undefined) ? _s.map_id : _h.map_id;
    if (_map != _t.map_id) return global.__wtravel.cfg.free_under;
    var _x = (_s != undefined) ? _s.x : _h.pos_x, _y = (_s != undefined) ? _s.y : _h.pos_y;
    return point_distance(_x, _y, _t.x, _t.y) / TILE;
}

/// @function world_travel_check(target_id, [currency])
/// @description Why travel to a shrine is refused now. currency "gold", "souls" or "" (either one is enough).
/// @returns {String} "" if it is allowed, else the refusal code (world_travel_refusal, or "busy")
function world_travel_check(_to, _currency = "") {
    var _h = actor_player_hero();
    if (_h == undefined || !_h.alive || world_travel_busy() || world_shrine_busy() || actor_death_active() || clock_warp_active()) return "busy";
    var _t = world_shrine_get(_to);
    var _from = world_travel_from_shrine();
    var _d = world_travel_distance(_to);
    var _gold = econ_can_afford(world_travel_cost_gold(_d));
    var _souls = (soul_count() >= world_travel_cost_souls(_d));
    var _pay = (_currency == "gold") ? _gold : ((_currency == "souls") ? _souls : (_gold || _souls));
    return world_travel_refusal({
        locked: world_travel_locked(), combat: world_travel_in_combat(),
        at_shrine: global.__wtravel.cfg.anywhere || _from != undefined,
        known: _t != undefined && _t.activated, same: _from != undefined && _from.id == _to,
        can_pay: _pay, wanted: world_travel_wanted()
    });
}

/// @function world_travel_reason_text(code, [currency])
/// @returns {String} Player text of a refusal code
function world_travel_reason_text(_code, _currency = "") {
    if (_code == "") return "";
    if (_code == "locked") return world_travel_lock_reason();
    if (_code == "poor" && _currency != "") return T("travel.reason." + _currency);
    return T("travel.reason." + _code);
}

// =====================================================================================
// The journey
// =====================================================================================

/// @function world_travel_busy()
/// @returns {Bool} A journey is running (input locked, saving refused)
function world_travel_busy() {
    return variable_global_exists("__wtravel") && global.__wtravel != undefined && global.__wtravel.phase != TravelPhase.OFF;
}

/// @function world_travel_begin(target_id, currency, [force])
/// @description Pays and starts the journey. currency "gold" or "souls". force (dev `ftravel -f`) skips the rules and
///              the price.
/// @returns {String} "" if it started, else the reason (player text); nothing is spent on refusal
function world_travel_begin(_to, _currency, _force = false) {
    var _T = global.__wtravel;
    var _t = world_shrine_get(_to);
    var _h = actor_player_hero();
    if (_t == undefined || _h == undefined || !_h.alive || _T.phase != TravelPhase.OFF || clock_warp_active()) return T("travel.reason.busy");
    var _d = world_travel_distance(_to);
    var _from = world_travel_from_shrine();
    if (!_force) {
        var _why = world_travel_check(_to, _currency);
        if (_why != "") return world_travel_reason_text(_why, _currency);
        if (_currency == "souls") {
            var _s = world_travel_cost_souls(_d);
            if (_s > 0 && !soul_spend(_s)) return T("travel.reason.souls");
        } else {
            var _g = world_travel_cost_gold(_d);
            if (_g > 0 && !econ_spend(_g, "fast_travel")) return T("travel.reason.gold");
        }
    }
    _T.from = (_from != undefined) ? _from.id : "";
    _T.to = _to;
    _T.map_id = _t.map_id;
    _T.tx = _t.x;
    _T.ty = _t.y + 16;                       // beside the shrine (its own tile is solid)
    _T.name = _t.name;
    _T.minutes = world_travel_minutes(_d);
    _T.phase = TravelPhase.OUT;
    _T.t = 0;
    _T.alpha = 0;
    _T.moved = false;
    _T.wait = 0;
    _T.count += 1;
    if (!_T.ctx) { input_ctx_push(InputCtx.CUTSCENE, WTRAVEL_OWNER); _T.ctx = true; }
    actor_set_invuln(_h, 30);                // ended explicitly on arrival
    var _p = evt_scratch();
    _p.from = _T.from;
    _p.to = _to;
    evt_emit("fast_travel_started", _p);
    log_info("travel", "fast travel " + _T.from + " -> " + _to + ": " + string(floor(_d)) + " tiles, " + string(_T.minutes) + " min");
    return "";
}

/// @function world_travel_update()
/// @description obj_game Step (every state): runs the journey.
function world_travel_update() {
    var _T = global.__wtravel;
    if (_T.phase == TravelPhase.OFF) return;
    var _h = actor_player_hero();
    if (_h == undefined || !_h.alive) { world_travel__end(false); return; }
    if (obj_game.state == GameState.PAUSED) return;
    switch (_T.phase) {
        case TravelPhase.OUT:
            _T.t += DT;
            _T.alpha = clamp(_T.t / WTRAVEL_FADE_S, 0, 1);
            if (_T.t + 0.0001 < WTRAVEL_FADE_S) break;
            if (_T.minutes > 0 && !sim_catch_up(_T.minutes, "travel")) log_warn("travel", "the catch-up did not start");
            _T.phase = TravelPhase.WARP;
            break;
        case TravelPhase.WARP:
            _T.alpha = 1;
            if (!sim_catch_up_active()) _T.phase = TravelPhase.MOVE;
            break;
        case TravelPhase.MOVE:
            world_travel__move(_h);
            break;
        case TravelPhase.IN:
            _T.t += DT;
            _T.alpha = clamp(1 - _T.t / WTRAVEL_FADE_S, 0, 1);
            if (_T.t + 0.0001 >= WTRAVEL_FADE_S) world_travel__end(true);
            break;
    }
}

/// Same steps as the Step 29 respawn: change map if needed, teleport, wait until the hero followed the focus.
function world_travel__move(_h) {
    var _T = global.__wtravel;
    if (world_maps_busy() || world_job_active() || !world_maps_active()) return;
    if (!_T.moved) {
        if (world_maps_current_id() != _T.map_id) {
            var _why = map_enter(_T.map_id, (_T.map_id == WMAPS_OVERWORLD) ? WMAPS_RETURN : "");
            if (_why != "") { log_error("travel", "map_enter " + _T.map_id + " refused: " + _why); world_travel__end(false); }
            return;
        }
        if (world_teleport(floor(_T.tx / TILE), floor(_T.ty / TILE)) != "") return;
        world_set_focus(_T.tx, _T.ty);
        _T.moved = true;
        _T.wait = 0;
        return;
    }
    _T.wait += 1;
    var _ok = _h.map_id == world_maps_current_id() && point_distance(_h.pos_x, _h.pos_y, _T.tx, _T.ty) < 24;
    if (!_ok && _T.wait > 90) {
        log_warn("travel", "the hero did not follow the focus - placed directly");
        if (_h.map_id != world_maps_current_id()) actor_set_map(_h, world_maps_current_id(), _T.tx, _T.ty); else actor_set_pos(_h, _T.tx, _T.ty);
        _ok = true;
    }
    if (!_ok) return;
    cam_snap(_h.pos_x, _h.pos_y);
    actor_interact_clear("fast_travel");
    _T.phase = TravelPhase.IN;
    _T.t = 0;
}

function world_travel__end(_arrived) {
    var _T = global.__wtravel;
    if (_T.ctx) { input_ctx_remove(WTRAVEL_OWNER); _T.ctx = false; }
    if (!_arrived) sim_catch_up_cancel();
    _T.phase = TravelPhase.OFF;
    _T.alpha = 0;
    var _h = actor_player_hero();
    if (_h != undefined && _h.alive) actor_set_invuln(_h, 1);
    if (!_arrived) return;
    var _p = evt_scratch();
    _p.from = _T.from;
    _p.to = _T.to;
    evt_emit("fast_travel_done", _p);
    ui_toast(T("travel.arrived", [_T.name]), "good");
    save_autosave_request("travel");
}

function world_travel__on_reset(_p) {
    var _T = global.__wtravel;
    if (_T.phase == TravelPhase.OFF) return;
    if (_T.ctx) { input_ctx_remove(WTRAVEL_OWNER); _T.ctx = false; }
    _T.phase = TravelPhase.OFF;
    _T.alpha = 0;
}

function world_travel__draw() {
    var _T = global.__wtravel;
    if (_T == undefined || _T.phase == TravelPhase.OFF) return;
    var _gw = render_gui_w(), _gh = render_gui_h();
    render_rect(0, 0, _gw, _gh, c_black, _T.alpha);
    if (_T.alpha < 0.6) return;
    if (_T.run == undefined) _T.run = ui_text_build(T("travel.travelling"), FontSize.TITLE, 0);
    ui_text_draw_run(_T.run, floor((_gw - _T.run.w) / 2), floor(_gh * 0.45), ui_theme_colour("text"), _T.alpha, 0, 0, UiFx.SHADOW, ui_theme_colour("shadow"));
}
