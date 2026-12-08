// scr_shrine (IDE folder World) — Step 29: Grave Shrines (prefix world_shrine_). The 40 `shrine` rows of world_meta
// (kind grave_shrine, one or more per region) become a runtime registry {id, name, map_id, pos, region, activated}; the
// art (prop `grave_shrine`, activated glow overlay) is drawn y-sorted by this module. Each shrine is an interactable with the
// verbs Activate (hold 1 s; also sets the respawn point; later "Attune"), Rest, Save (not listed in Ironman) and Fast travel
// (opens the world map, Step 36). Rest (until dawn or +1 / +4 / +8 h): refused with an awake hostile within 320 px; it fades out,
// advances the clock through a Step 12 warp (events in order, <= 8 ms per frame), fully heals the hero and the legion,
// clears negative statuses, fast-forwards the spawn timers, emits `shrine_rested` {hours} and autosaves.
// Activate and Rest fire the autosave trigger of Step 06. The activated list {id, name, map_id, pos, region} is exposed
// for the fast-travel map (Step 36). Save module `shrines` (order 150): activated ids, respawn id, dev shrines.
// Events: shrine_activated, shrine_rested. Docs: docs/systems/death_and_rules.md.

#macro SHRINE_OWNER   "shrine"

/// @function world_shrine_init()
/// @description Boot, after actor_interact_init, asset_init, save_init, data_rules_init and world_init.
function world_shrine_init() {
    global.__shrine = {
        built: false, list: [], by_id: {}, iid: {},
        act: {}, respawn: "", extra: [], test_n: 0, fixed: [],
        hold: data_bal("death.shrine_hold_s", 1.0), range: data_bal("death.shrine_range_px", 28),
        rest_px: data_bal("death.rest_hostile_px", 320),
        rest_h: [data_bal("death.rest_hours_a", 1), data_bal("death.rest_hours_b", 4), data_bal("death.rest_hours_c", 8)],
        h_base: asset_frame("prop/grave_shrine/base"), h_glow: asset_anim("fx/shrine_glow/loop"),
        drawer: rq_drawer_register("death_shrine", world_shrine__draw_one),
        out: array_create(8, undefined), host_t: -10000, host_v: false,
        rest: { phase: 0, t: 0, minutes: 0, hours: 0, id: "", alpha: 0, ctx: false, run: undefined, count: 0 },
        activations: 0, poke_t: 0
    };
    actor_interact_handler_register("shrine_activate", world_shrine__do_activate, world_shrine__q_activate);
    actor_interact_handler_register("shrine_rest", world_shrine__do_rest, world_shrine__q_rest);
    actor_interact_handler_register("shrine_save", world_shrine__do_save, world_shrine__q_save);
    actor_interact_handler_register("shrine_travel", world_shrine__do_travel, world_shrine__q_travel);
    save_register("shrines", 1, world_shrine__save, world_shrine__load, world_shrine__migrate, 150);
    render_register(RenderPass.ENTITIES, SHRINE_OWNER, world_shrine__submit, 22);
    render_register(RenderPass.GUI, SHRINE_OWNER, world_shrine__draw_gui, 860);
    evt_on("load_finished", SHRINE_OWNER, world_shrine__on_reset);
    evt_on("save_new_game_started", SHRINE_OWNER, world_shrine__on_reset);
    log_info("shrine", "init: hold " + string(global.__shrine.hold) + " s, rest refused within " + string(global.__shrine.rest_px) + " px of a hostile");
}

/// @function world_shrine_shutdown()
function world_shrine_shutdown() {
    if (!variable_global_exists("__shrine") || global.__shrine == undefined) return;
    render_unregister_owner(SHRINE_OWNER);
    evt_off_owner(SHRINE_OWNER);
    global.__shrine = undefined;
}

// =====================================================================================
// Registry
// =====================================================================================

/// Builds the registry from world_meta (+ dev shrines) once the world is loaded, applies the activated set and
/// registers the interactables. Cheap (40 rows).
function world_shrine__build() {
    var _S = global.__shrine;
    _S.list = [];
    _S.by_id = {};
    var _meta = world_meta();
    var _rows = is_struct(_meta) ? data_get(_meta, "shrines", []) : [];
    var _per = {};
    for (var _i = 0; _i < array_length(_rows); _i++) {
        var _r = _rows[_i];
        var _reg = data_get(_r, "region", "");
        _per[$ _reg] = (_per[$ _reg] ?? 0) + 1;
        var _s = world_shrine__make(data_get(_r, "id", "shrine_" + string(_i)), WMAPS_OVERWORLD, world_tile_center_px(data_get(_r, "x", 0)),
            world_tile_center_px(data_get(_r, "y", 0)), _reg, data_get(_r, "level", 1), false);
        _s.name = T("shrine.name", [(_reg == "") ? T("shrine.kind") : T("world.region." + _reg), _per[$ _reg]]);
        world_shrine__add(_s);
    }
    for (var _f = 0; _f < array_length(_S.fixed); _f++) {          // Step 42: content shrines on other maps (not saved)
        var _y = _S.fixed[_f];
        var _fs = world_shrine__make(_y.id, _y.map_id, _y.x, _y.y, _y.region, 1, false);
        _fs.name = _y.name;
        world_shrine__add(_fs);
    }
    for (var _e = 0; _e < array_length(_S.extra); _e++) {
        var _x = _S.extra[_e];
        var _t = world_shrine__make(_x.id, _x.map_id, _x.x, _x.y, _x.region, 1, true);
        _t.name = _x.name;
        world_shrine__add(_t);
    }
    _S.built = true;
    world_shrine__register_all();
    log_info("shrine", "registry: " + string(array_length(_S.list)) + " shrines (" + string(array_length(_S.extra)) + " dev), "
        + string(variable_struct_names_count(_S.act)) + " activated, respawn '" + _S.respawn + "'");
}

function world_shrine__make(_id, _map, _x, _y, _region, _level, _test) {
    return { id: _id, name: _id, map_id: _map, x: _x, y: _y, tx: floor(_x / TILE), ty: floor(_y / TILE), region: _region,
             level: _level, test: _test, activated: false };
}

function world_shrine__add(_s) {
    var _S = global.__shrine;
    _s.activated = (_S.act[$ _s.id] == true);
    array_push(_S.list, _s);
    _S.by_id[$ _s.id] = _s;
}

/// (Re)registers one interactable per shrine. The Save verb is not listed in Ironman.
function world_shrine__register_all() {
    var _S = global.__shrine;
    actor_interact_unregister_owner(SHRINE_OWNER);
    _S.iid = {};
    var _iron = data_rules_ironman();
    for (var _i = 0; _i < array_length(_S.list); _i++) {
        var _s = _S.list[_i];
        var _vs = [actor_interact_verb("activate", "shrine.verb.activate", "shrine_activate", _S.hold),
                   actor_interact_verb("rest", "shrine.verb.rest", "shrine_rest")];
        if (!_iron) array_push(_vs, actor_interact_verb("save", "shrine.verb.save", "shrine_save"));
        array_push(_vs, actor_interact_verb("travel", "shrine.verb.travel", "shrine_travel"));
        _S.iid[$ _s.id] = actor_interact_register(InteractKind.SHRINE, _s.map_id, _s.x, _s.y, _vs,
            { range_px: _S.range, priority: 2, owner: SHRINE_OWNER, data: _s.id });
    }
}

/// @function world_shrine_update()
/// @description obj_game Step (every state): builds the registry when the world is ready and runs the Rest sequence.
function world_shrine_update() {
    var _S = global.__shrine;
    if (_S == undefined) return;
    if (!_S.built && world_loaded()) world_shrine__build();
    if (_S.rest.phase != 0) world_shrine__rest_step();
    _S.poke_t += 1;
    if (_S.built && _S.poke_t >= 30) { _S.poke_t = 0; world_shrine__block_tiles(); }
}

/// Makes each shrine's tile solid (cost byte 255 + MAP_F_SOLID_O) in the resident chunk buffers, bypassing the tile journal
/// (nothing is saved or baked). Re-applied twice a second because chunks are rebuilt when they stream in again.
function world_shrine__block_tiles() {
    var _S = global.__shrine;
    if (!world_maps_active()) return;
    var _M = world_maps_map();
    var _cur = world_maps_current_id();
    if (_M == undefined) return;
    for (var _i = 0; _i < array_length(_S.list); _i++) {
        var _s = _S.list[_i];
        if (_s.map_id != _cur || _s.tx < 0 || _s.ty < 0 || _s.tx >= _M.w || _s.ty >= _M.h) continue;
        if (!map_chunk_resident(_M, _s.tx >> 5, _s.ty >> 5)) continue;
        var _b = _M.c_buf[(_s.ty >> 5) * _M.cw + (_s.tx >> 5)];
        if (_b == -1) continue;
        var _o = ((_s.ty & 31) << 5) | (_s.tx & 31);
        if (buffer_peek(_b, MAP_OFF_COST + _o, buffer_u8) == MAP_COST_BLOCKED) continue;
        buffer_poke(_b, MAP_OFF_COST + _o, buffer_u8, MAP_COST_BLOCKED);
        buffer_poke(_b, MAP_OFF_FLAGS + _o, buffer_u8, buffer_peek(_b, MAP_OFF_FLAGS + _o, buffer_u8) | MAP_F_SOLID_O);
    }
}

/// @function world_shrine_count()
/// @returns {Real}
function world_shrine_count() { return array_length(global.__shrine.list); }

/// @function world_shrine_list()
/// @returns {Array<Struct>} Every shrine {id, name, map_id, x, y, tx, ty, region, level, test, activated} (read only)
function world_shrine_list() { return global.__shrine.list; }

/// @function world_shrine_get(id)
/// @returns {Struct|Undefined}
function world_shrine_get(_id) { return global.__shrine.by_id[$ _id]; }

/// @function world_shrine_activated_list()
/// @description The activated shrines for the fast-travel map (Step 36): [{id, name, map_id, pos {x, y}, region}], a new array.
/// @returns {Array<Struct>}
function world_shrine_activated_list() {
    var _out = [];
    var _L = global.__shrine.list;
    for (var _i = 0; _i < array_length(_L); _i++)
        if (_L[_i].activated) array_push(_out, { id: _L[_i].id, name: _L[_i].name, map_id: _L[_i].map_id, pos: { x: _L[_i].x, y: _L[_i].y }, region: _L[_i].region });
    return _out;
}

/// @function world_shrine_respawn_point()
/// @returns {Struct|Undefined} The shrine the hero respawns at (activated + chosen), undefined = none yet
function world_shrine_respawn_point() {
    var _S = global.__shrine;
    var _s = _S.by_id[$ _S.respawn];
    return (_s != undefined && _s.activated) ? _s : undefined;
}

/// @function world_shrine_nearest(map_id, x, y, max_px)
/// @returns {Struct|Undefined} The closest shrine on a map within max_px
function world_shrine_nearest(_map, _x, _y, _max) {
    var _L = global.__shrine.list;
    var _best = undefined, _bd = _max;
    for (var _i = 0; _i < array_length(_L); _i++) {
        if (_L[_i].map_id != _map) continue;
        var _d = point_distance(_x, _y, _L[_i].x, _L[_i].y);
        if (_d <= _bd) { _bd = _d; _best = _L[_i]; }
    }
    return _best;
}

/// @function world_shrine_add_fixed(id, name, map_id, x, y, region)
/// @description A shrine placed by content (Step 42). Only its activation is saved.
function world_shrine_add_fixed(_id, _name, _map, _x, _y, _region) {
    var _S = global.__shrine;
    for (var _i = 0; _i < array_length(_S.fixed); _i++) if (_S.fixed[_i][$ "id"] == _id) return;
    array_push(_S.fixed, { id: _id, name: _name, map_id: _map, x: _x, y: _y, region: _region });
    if (_S.built) world_shrine__build();
}

/// @function world_shrine_add_test(map_id, x, y, [region])
/// @description Console `shrine add`: a dev shrine at a map position (saved with the game). Returns its record.
/// @returns {Struct}
function world_shrine_add_test(_map, _x, _y, _region = "") {
    var _S = global.__shrine;
    _S.test_n += 1;
    var _id = "test_" + string(_S.test_n);
    var _name = T("shrine.name_test", [_S.test_n]);
    array_push(_S.extra, { id: _id, map_id: _map, x: _x, y: _y, region: _region, name: _name });
    if (_S.built) world_shrine__build();
    return _S.by_id[$ _id];
}

// =====================================================================================
// Activate / respawn point
// =====================================================================================

/// @function world_shrine_activate(id, [quiet])
/// @description Activates a shrine (first time: toast + VFX + autosave) and makes it the respawn point. Emits
///              `shrine_activated` {id, name, map_id, pos_x, pos_y, region, first}.
/// @returns {Bool} True when it was not activated before
function world_shrine_activate(_id, _quiet = false) {
    var _S = global.__shrine;
    var _s = _S.by_id[$ _id];
    if (_s == undefined) return false;
    var _first = !_s.activated;
    _s.activated = true;
    _S.act[$ _id] = true;
    _S.respawn = _id;
    if (_first) _S.activations += 1;
    var _p = evt_scratch();
    _p[$ "id"] = _id; _p.name = _s.name; _p.map_id = _s.map_id; _p.pos_x = _s.x; _p.pos_y = _s.y; _p.region = _s.region; _p.first = _first;
    evt_emit("shrine_activated", _p);
    if (!_quiet) {
        combat_fx_spawn_named("soul_wisp", _s.x, _s.y - 10, 0, _s.map_id);
        combat_fx_spawn_named("death_puff", _s.x, _s.y + 4, 0, _s.map_id);
        if (_first) ui_toast(T("shrine.toast_activated", [_s.name]), "good");
        save_autosave_request("shrine");
    }
    log_info("shrine", (_first ? "activated " : "attuned ") + _id + " (" + _s.name + ")");
    return _first;
}

function world_shrine__do_activate(_I, _V, _a) {
    var _s = world_shrine_get(_I.data);
    if (_s == undefined) return "";
    var _first = world_shrine_activate(_s.id);
    return T(_first ? "shrine.msg.activated" : "shrine.msg.attuned", [_s.name]);
}

function world_shrine__q_activate(_I, _V, _out) {
    var _s = world_shrine_get(_I.data);
    if (_s == undefined) return;
    if (_s.activated) {
        _out.label_key = "shrine.verb.attune";
        if (global.__shrine.respawn == _s.id) _out.reason_key = "shrine.reason.attuned";
    }
}

// =====================================================================================
// Rest
// =====================================================================================

/// @function world_shrine_hostile_near(hero)
/// @description True when an awake hostile (alive, hostile to the hero, Active or Near tier) is within the Rest radius.
///              The answer is cached for 250 ms (the prompt asks every frame).
/// @returns {Bool}
function world_shrine_hostile_near(_h) {
    var _S = global.__shrine;
    if (current_time - _S.host_t < 250) return _S.host_v;
    _S.host_t = current_time;
    _S.host_v = false;
    if (_h != undefined) _S.host_v = (actor_query_radius(_h.map_id, _h.pos_x, _h.pos_y, _S.rest_px, _S.out, ACTOR_KIND_ALL, _h.aid, true, _h.aid, 1 << ActorRel.HOSTILE) > 0);
    return _S.host_v;
}

function world_shrine__q_rest(_I, _V, _out) {
    var _s = world_shrine_get(_I.data);
    if (_s == undefined) return;
    if (!_s.activated) _out.reason_key = "shrine.reason.inactive";
    else if (world_shrine_busy() || actor_death_active()) _out.reason_key = "shrine.reason.dead";
    else if (world_shrine_hostile_near(actor_player_hero())) _out.reason_key = "shrine.reason.hostile";
}

function world_shrine__do_rest(_I, _V, _a) {
    var _s = world_shrine_get(_I.data);
    if (_s == undefined) return "";
    if (world_shrine_hostile_near(_a)) return T("shrine.msg.rest_refused");
    ui_push(ui_rest_screen(_s.id));
    return "";
}

function world_shrine__q_save(_I, _V, _out) {
    var _s = world_shrine_get(_I.data);
    if (_s == undefined) return;
    if (!_s.activated) _out.reason_key = "shrine.reason.inactive";
    else if (save_in_combat()) _out.reason_key = "shrine.reason.combat";
}

function world_shrine__do_save(_I, _V, _a) {
    if (data_rules_ironman()) return T("shrine.reason.ironman");
    if (save_quicksave()) return T("shrine.msg.saved");
    return T("shrine.msg.save_refused", [save_can_save()]);
}

function world_shrine__q_travel(_I, _V, _out) {
    var _s = world_shrine_get(_I.data);
    if (_s == undefined) return;
    if (!_s.activated) _out.reason_key = "shrine.reason.inactive";
}

/// Step 36: the world map in travel mode (the map shows why a journey is refused).
function world_shrine__do_travel(_I, _V, _a) {
    var _s = world_shrine_get(_I.data);
    if (_s != undefined && _s.activated) ui_push(ui_worldmap_screen(_s.id));
    return "";
}

/// @function world_shrine_rest_minutes(option)
/// @description Minutes of a Rest option: a whole number of hours (1 / 4 / 8) or -1 = until the next dawn (at least 1).
/// @returns {Real}
function world_shrine_rest_minutes(_hours) {
    if (_hours > 0) return floor(_hours) * 60;
    var _d = (clock_dawn_min() - clock_minute_of_day() + CLOCK_DAY) mod CLOCK_DAY;
    return (_d == 0) ? CLOCK_DAY : _d;
}

/// @function world_shrine_rest_options()
/// @returns {Array<Real>} The hour options (balance death.rest_hours_a/b/c)
function world_shrine_rest_options() {
    return global.__shrine.rest_h;
}

/// @function world_shrine_rest_begin(shrine_id, hours)
/// @description Starts a Rest: hours > 0, or -1 = until dawn. Refused (reason) when the hero is dead, a Rest runs,
///              the shrine is not activated, an awake hostile is near or the world is busy.
/// @returns {String} "" if it started, else the reason (T() text)
function world_shrine_rest_begin(_id, _hours) {
    var _S = global.__shrine;
    var _s = _S.by_id[$ _id];
    var _h = actor_player_hero();
    if (_s == undefined || _h == undefined || !_h.alive || _S.rest.phase != 0 || actor_death_active() || clock_warp_active()) return T("shrine.reason.dead");
    if (!_s.activated) return T("shrine.reason.inactive");
    _S.host_t = -10000;
    if (world_shrine_hostile_near(_h)) return T("shrine.msg.rest_refused");
    var _R = _S.rest;
    _R.minutes = world_shrine_rest_minutes(_hours);
    _R.hours = _R.minutes / 60;
    _R[$ "id"] = _id;
    _R.phase = 1;
    _R.t = 0;
    _R.alpha = 0;
    _R.count += 1;
    if (!_R.ctx) { input_ctx_push(InputCtx.CUTSCENE, "shrine_rest"); _R.ctx = true; }
    actor_set_invuln(_h, _R.minutes / 60 + 5);                 // generous: ended explicitly
    log_info("shrine", "rest at " + _id + ": " + string(_R.minutes) + " min");
    return "";
}

/// @function world_shrine_busy()
/// @returns {Bool} A Rest is running (input is locked, saving refused)
function world_shrine_busy() {
    return variable_global_exists("__shrine") && global.__shrine != undefined && global.__shrine.rest.phase != 0;
}

function world_shrine__rest_step() {
    var _S = global.__shrine;
    var _R = _S.rest;
    var _h = actor_player_hero();
    if (_h == undefined || !_h.alive) { world_shrine__rest_end(false); return; }
    if (obj_game.state != GameState.PLAYING && _R.phase != 2) return;      // the pause menu holds the fade
    switch (_R.phase) {
        case 1:                                                // fade out
            _R.t += DT;
            _R.alpha = clamp(_R.t / 0.35, 0, 1);
            if (_R.t + 0.0001 >= 0.35) {
                if (!clock_warp_begin(_R.minutes)) { world_shrine__rest_end(false); return; }
                _R.phase = 2;
            }
            break;
        case 2:                                                // the clock warps (Step 12: slices, events in order)
            _R.alpha = 1;
            if (!clock_warp_active()) world_shrine__rest_finish(_h);
            break;
        case 3:                                                // fade in
            _R.t += DT;
            _R.alpha = clamp(1 - _R.t / 0.35, 0, 1);
            if (_R.t + 0.0001 >= 0.35) world_shrine__rest_end(true);
            break;
    }
}

/// The warp is over: restore the hero and the legion, catch the world up, autosave.
function world_shrine__rest_finish(_h) {
    var _S = global.__shrine;
    var _R = _S.rest;
    stats_heal_full(_h);
    combat_status_clear_debuffs(_h);
    legion_rest_heal();
    spawn_fast_forward(_R.minutes / max(0.0001, clock_scale()));
    // TODO(step-45): sim catch-up for the elapsed minutes runs here: sim_catch_up(_R.minutes, "rest")
    var _p = evt_scratch();
    _p.hours = _R.hours; _p.minutes = _R.minutes; _p.shrine_id = _R.id;
    evt_emit("shrine_rested", _p);
    save_autosave_request("rest");
    ui_toast(T("shrine.msg.rested", [floor(_R.hours * 10) / 10]), "good");
    _R.phase = 3;
    _R.t = 0;
}

function world_shrine__rest_end(_done) {
    var _R = global.__shrine.rest;
    if (_R.ctx) { input_ctx_pop("shrine_rest"); _R.ctx = false; }
    if (!_done && clock_warp_active()) clock_warp_cancel();
    _R.phase = 0;
    _R.alpha = 0;
    var _h = actor_player_hero();
    if (_h != undefined && _h.alive) actor_set_invuln(_h, 0.5);
}

/// A load / new game ends any Rest and rebuilds the interactables (the Ironman rule may differ).
function world_shrine__on_reset(_p) {
    var _S = global.__shrine;
    if (_S.rest.phase != 0) world_shrine__rest_end(false);
    _S.built = false;                                       // rebuilt next frame (activated set, dev shrines, Ironman verbs)
}

// =====================================================================================
// Drawing: the shrine (y-sorted) and the Rest fade (GUI)
// =====================================================================================

function world_shrine__submit() {
    var _S = global.__shrine;
    if (_S == undefined || !_S.built) return;
    var _cur = actor_current_map_id();
    var _vx = cam_view_x() - 32, _vy = cam_view_y() - 48, _vw = VIEW_W + 64, _vh = VIEW_H + 96;
    var _q = render_rq();
    for (var _i = 0; _i < array_length(_S.list); _i++) {
        var _s = _S.list[_i];
        if (_s.map_id != _cur || _s.x < _vx || _s.y < _vy || _s.x > _vx + _vw || _s.y > _vy + _vh) continue;
        rq_submit(_q, _s.y + 6, 0, _S.drawer, _i);
    }
}

function world_shrine__draw_one(_i) {
    var _S = global.__shrine;
    var _s = _S.list[_i];
    asset_draw(_S.h_base, _s.x, _s.y + 6);
    if (_s.activated) {
        var _f = asset_anim_frame_at(_S.h_glow, current_time / 1000 + _i * 0.37);
        if (_f >= 0) asset_draw(_f, _s.x, _s.y + 6);
    }
}

function world_shrine__draw_gui() {
    var _S = global.__shrine;
    if (_S == undefined || _S.rest.phase == 0) return;
    var _R = _S.rest;
    render_rect(0, 0, render_gui_w(), render_gui_h(), c_black, _R.alpha);
    if (_R.phase == 2 || (_R.phase == 1 && _R.alpha > 0.6)) {
        if (_R.run == undefined) _R.run = ui_text_build(T("shrine.rest.resting"), FontSize.TITLE, 0);
        var _gw = render_gui_w(), _gh = render_gui_h();
        ui_text_draw_run(_R.run, floor((_gw - _R.run.w) / 2), floor(_gh * 0.45), ui_theme_colour("text"), min(1, _R.alpha), 0, 0, UiFx.SHADOW, ui_theme_colour("shadow"));
        if (_R.phase == 2) {
            var _bw = min(200, _gw - 40);
            ui_bar_draw(floor((_gw - _bw) / 2), floor(_gh * 0.45) + 22, _bw, clock_warp_progress(), "xp", false, 1);
        }
    }
}

// =====================================================================================
// Save module `shrines` (order 150): {format 1, activated [ids], respawn, test_n, extra [{id, map_id, x, y, region, name}]}
// =====================================================================================

function world_shrine__save() {
    var _S = global.__shrine;
    var _act = variable_struct_get_names(_S.act);
    array_sort(_act, true);
    var _ex = [];
    for (var _i = 0; _i < array_length(_S.extra); _i++) array_push(_ex, util_struct_copy(_S.extra[_i]));
    return { format: 1, activated: _act, respawn: _S.respawn, test_n: _S.test_n, extra: _ex };
}

function world_shrine__load(_d, _bufs) {
    var _S = global.__shrine;
    _S.act = {}; _S.respawn = ""; _S.extra = []; _S.test_n = 0;
    _S.built = false;
    if (!is_struct(_d)) return;
    var _a = _d[$ "activated"];
    if (is_array(_a)) for (var _i = 0; _i < array_length(_a); _i++) if (is_string(_a[_i])) _S.act[$ _a[_i]] = true;
    _S.respawn = is_string(_d[$ "respawn"]) ? _d.respawn : "";
    _S.test_n = is_numeric(_d[$ "test_n"]) ? max(0, floor(_d.test_n)) : 0;
    var _e = _d[$ "extra"];
    if (is_array(_e)) {
        for (var _j = 0; _j < array_length(_e); _j++) {
            var _x = _e[_j];
            if (!is_struct(_x) || !is_string(_x[$ "id"]) || !is_string(_x[$ "map_id"]) || !is_numeric(_x[$ "x"]) || !is_numeric(_x[$ "y"])) continue;
            array_push(_S.extra, { id: _x.id, map_id: _x.map_id, x: _x.x, y: _x.y, region: is_string(_x[$ "region"]) ? _x.region : "",
                                   name: is_string(_x[$ "name"]) ? _x.name : _x.id });
        }
    }
}

function world_shrine__migrate(_d, _from, _bufs) {
    return _d;
}
