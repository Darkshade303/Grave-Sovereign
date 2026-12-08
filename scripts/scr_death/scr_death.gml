// scr_death (IDE folder Actors) — Step 29: the hero's death and respawn (prefix actor_death_). On the player's
// `actor_died` (flagged in the listener, handled in actor_death_update right after legion_resolve):
//   * the world fades to a washed-out grey over balance death.fade_s (1.2 s); the dead hero lies on its last frame and
//     input is already off (actor_player_update skips a dead hero); monsters drop their aggro (ai_release_target); the
//     negative statuses ended with the body; Step 25 stored the legion (verified here, never duplicated);
//   * the death count (every mode), a Soul Fracture (modes with fractures_max > 0) and, if the mode says so, the end of
//     the run are recorded by data_rules; the carried crowns are split: floor(carried x pct) leave the purse (econ_) and become
//     the Remains (world_remains_create) at the place you fell, or at the last grounded walkable position (sampled every
//     balance death.sample_s) when the fall was instant / out of bounds;
//   * the death screen (scr_ui_death) names the region, the respawn shrine and the Remains; buttons: Respawn, Load last
//     save (not in Ironman), Quit to menu; a run that ended shows the run-over screen instead (TODO(step-82): memorial);
//   * Respawn fades to black, moves the world to the respawn shrine (across maps allowed) or, with none activated, to the
//     new-game start (TODO(step-42)), revives the hero at full health / mana / stamina with balance death.protect_s (3 s) of
//     spawn protection and snaps the camera, then fades in.
// Phases: DeathPhase. The console `die` goes through the normal death path, `revive` stays a dev tool. Events:
// hero_died {map_id, pos_x, pos_y, gold_lost, remains_id, deaths, fracture, run_over}, hero_respawned {shrine_id, map_id,
// pos_x, pos_y}. Docs: docs/systems/death_and_rules.md.

#macro DEATH_OWNER    "death"

enum DeathPhase { NONE, FADE, SCREEN, OUT, MOVE, IN, OVER }

/// @function actor_death_init()
/// @description Boot, after combat_init, actor_player_init, legion_init, data_rules_init, world_remains_init and world_shrine_init.
function actor_death_init() {
    global.__death = {
        phase: DeathPhase.NONE, t: 0, pending: false,
        fade_s: data_bal("death.fade_s", 1.2), out_s: data_bal("death.respawn_fade_s", 0.5),
        protect_s: data_bal("death.protect_s", 3.0), sample_s: data_bal("death.sample_s", 1.0),
        // last grounded walkable position (sampled while alive)
        gx: 0, gy: 0, gmap: "", gt: 0, g_ok: false,
        info: undefined, screen: undefined,
        target: undefined, moved: false, wait: 0,
        deaths_seen: 0, respawns: 0,
        intercepts: [],
        grey: make_colour_rgb(70, 70, 78)
    };
    evt_on("actor_died", DEATH_OWNER, actor_death__on_died);
    evt_on("load_finished", DEATH_OWNER, actor_death__on_reset);
    evt_on("save_new_game_started", DEATH_OWNER, actor_death__on_reset);
    render_register(RenderPass.GUI, DEATH_OWNER, actor_death__draw_grey, 480);
    render_register(RenderPass.GUI, DEATH_OWNER, actor_death__draw_black, 870);
    hud_provider_set("death", actor_death__prov_hud);
    log_info("death", "init: fade " + string(global.__death.fade_s) + " s, protection " + string(global.__death.protect_s) + " s");
}

/// @function actor_death_add_intercept(owner, fn)
/// @description Step 37: fn() is asked when the hero dies; true = "handled" and this flow (screen, Remains, respawn,
///              death count) does not run. The handler must revive the hero itself.
function actor_death_add_intercept(_owner, _fn) {
    array_push(global.__death.intercepts, { owner: _owner, fn: _fn });
}

/// @function actor_death_shutdown()
function actor_death_shutdown() {
    if (!variable_global_exists("__death") || global.__death == undefined) return;
    render_unregister_owner(DEATH_OWNER);
    evt_off_owner(DEATH_OWNER);
    global.__death = undefined;
}

// =====================================================================================
// Pure maths
// =====================================================================================

/// @function actor_death_penalty_of(gold, option_id)
/// @description Pure: the death penalty of a setting applied to carried gold: {held (into the Remains), kept (stays with
///              the hero), pct, days}. Normal 50 % / 3 days, light 25 % / 5, harsh 75 % / 2 (balance death.penalty).
/// @returns {Struct}
function actor_death_penalty_of(_gold, _option) {
    var _p = data_rules_penalty_of(_option);
    var _g = max(0, floor(_gold));
    var _held = world_remains_held(_g, _p.pct);
    return { held: _held, kept: _g - _held, pct: _p.pct, days: _p.days };
}

// =====================================================================================
// Reads
// =====================================================================================

/// @function actor_death_phase()
/// @returns {Real} DeathPhase
function actor_death_phase() { return global.__death.phase; }

/// @function actor_death_active()
/// @returns {Bool} A death sequence runs (fade, screen, respawn) or one is waiting to start; saving is refused meanwhile
function actor_death_active() {
    return variable_global_exists("__death") && global.__death != undefined && (global.__death.phase != DeathPhase.NONE || global.__death.pending);
}

/// @function actor_death_info()
/// @returns {Struct|Undefined} What the death screen shows: {region, shrine, has_shrine, gold_lost, remains, deaths, fracture, fractures, fractures_max, run_over}
function actor_death_info() { return global.__death.info; }

// =====================================================================================
// Death
// =====================================================================================

function actor_death__on_died(_p) {
    var _D = global.__death;
    if (_p.aid != actor_player_aid() || _D.phase != DeathPhase.NONE) return;
    _D.pending = true;                                      // handled in actor_death_update, after the legion stored its minions
}

/// @function actor_death_update()
/// @description obj_game Step after legion_resolve (every state; the sequence only advances in PLAYING).
function actor_death_update() {
    var _D = global.__death;
    if (_D == undefined) return;
    var _h = actor_player_hero();
    if (_D.phase == DeathPhase.NONE && !_D.pending) { actor_death__sample(_h); return; }
    if (_D.pending) {
        _D.pending = false;
        if (_D.phase == DeathPhase.NONE && _h != undefined && !_h.alive) {
            for (var _i = 0; _i < array_length(_D.intercepts); _i++) if (_D.intercepts[_i].fn()) return;     // Step 37
            actor_death__begin(_h);
        }
        return;
    }
    if (obj_game.state != GameState.PLAYING) return;
    switch (_D.phase) {
        case DeathPhase.FADE:
            _D.t += DT;
            if (_D.t + 0.0001 >= _D.fade_s) {
                if (data_rules_run_over()) { _D.phase = DeathPhase.OVER; _D.screen = ui_run_over_screen(); ui_push(_D.screen); }
                else { _D.phase = DeathPhase.SCREEN; _D.screen = ui_death_screen(); ui_push(_D.screen); }
            }
            break;
        case DeathPhase.OUT:
            _D.t += DT;
            if (_D.t + 0.0001 >= _D.out_s) { _D.phase = DeathPhase.MOVE; _D.moved = false; _D.wait = 0; _D.t = 0; }
            break;
        case DeathPhase.MOVE:
            actor_death__move_step(_h);
            break;
        case DeathPhase.IN:
            _D.t += DT;
            if (_D.t + 0.0001 >= _D.out_s) { _D.phase = DeathPhase.NONE; _D.t = 0; }
            break;
    }
}

/// While alive and grounded: the last walkable position, once per balance death.sample_s.
function actor_death__sample(_h) {
    var _D = global.__death;
    if (_h == undefined || !_h.alive || !world_maps_active() || world_job_active() || _h.map_id != world_maps_current_id()) return;
    _D.gt += DT;
    if (_D.gt < _D.sample_s) return;
    _D.gt = 0;
    if (_h.state == ActorState.DODGE) return;
    var _M = world_maps_map();
    if (_M == undefined) return;
    if (!actor_death__spot_ok(_M, _h.pos_x, _h.pos_y, _h.radius)) return;
    _D.gx = _h.pos_x; _D.gy = _h.pos_y; _D.gmap = _h.map_id; _D.g_ok = true;
}

/// A spot the hero could stand on: inside the map, not solid, not water.
function actor_death__spot_ok(_M, _x, _y, _r) {
    var _tx = floor(_x / TILE), _ty = floor(_y / TILE);
    if (_tx < 0 || _ty < 0 || _tx >= _M.w || _ty >= _M.h) return false;
    if ((map_get_flags(_M, _tx, _ty) & (MAP_F_SOLID | MAP_F_WATER)) != 0) return false;
    return nav_circle_free(_M, _x, _y, _r);
}

/// The sequence starts: record, penalty, Remains, aggro, legion check, event, fade.
function actor_death__begin(_h) {
    var _D = global.__death;
    var _map = _h.map_id, _x = _h.pos_x, _y = _h.pos_y;
    var _M = (world_maps_active() && _map == world_maps_current_id()) ? world_maps_map() : undefined;
    var _spot = "fell";
    if (_M == undefined || !actor_death__spot_ok(_M, _x, _y, _h.radius)) {
        if (_D.g_ok && _D.gmap == _map) { _x = _D.gx; _y = _D.gy; _spot = "last grounded spot"; }
    }
    var _region = T(world_maps_location_key());
    var _rec = data_rules_record_death();
    _D.deaths_seen += 1;
    // the carried crowns
    var _gold = econ_gold();
    var _pen = actor_death_penalty_of(_gold, data_rules_get("death_penalty"));
    var _remains_id = -1;
    if (world_remains_active()) world_remains_clear("forfeit");             // dying again forfeits the old Remains
    if (_pen.held > 0) {
        econ_spend(_pen.held, "death");
        var _R = world_remains_create(_map, _x, _y, _pen.held, _pen.days);
        if (_R != undefined) _remains_id = _R.id;
    }
    ai_release_target(_h.aid);
    actor_interact_clear("dead");
    // Step 25 stored the legion when the hero died; make sure (never duplicates: legion_store ignores stored ones)
    var _left = 0;
    var _E = legion_entries();
    for (var _i = 0; _i < array_length(_E); _i++) if (_E[_i].state == "active") { legion_store(_E[_i][$ "id"]); _left += 1; }
    if (_left > 0) log_warn("death", string(_left) + " minion(s) were still active after the hero died - stored now");
    // what the death screen shows
    var _sp = world_shrine_respawn_point();
    var _rm = world_remains_get();
    _D.info = { region: _region, shrine: (_sp != undefined) ? _sp.name : "", has_shrine: _sp != undefined,
                gold_lost: _pen.held, remains: _rm, deaths: _rec.deaths, fracture: _rec.fracture, fractures: _rec.fractures,
                fractures_max: data_rules_fractures_max(), run_over: _rec.run_over, remains_here: (_rm != undefined && _rm.map_id == _map),
                remains_days: _pen.days };
    _D.phase = DeathPhase.FADE;
    _D.t = 0;
    var _p = evt_scratch();
    _p.map_id = _map; _p.pos_x = _x; _p.pos_y = _y; _p.gold_lost = _pen.held; _p.remains_id = _remains_id;
    _p.deaths = _rec.deaths; _p.fracture = _rec.fracture; _p.run_over = _rec.run_over;
    evt_emit("hero_died", _p);
    log_info("death", "hero died at " + string(floor(_x / TILE)) + "," + string(floor(_y / TILE)) + " on " + _map + " (" + _spot + "): death #"
        + string(_rec.deaths) + ", " + string(_pen.held) + " of " + string(_gold) + " crowns into the Remains"
        + (_rec.fracture ? ", Soul Fracture " + string(_rec.fractures) + "/" + string(data_rules_fractures_max()) : "") + (_rec.run_over ? ", RUN OVER" : ""));
    if (_rec.fracture) hud_feed(T("death.feed_fracture", [_rec.fractures, data_rules_fractures_max()]), "bad");
}

// =====================================================================================
// Respawn
// =====================================================================================

/// @function actor_death_target()
/// @description Where Respawn leads: the activated respawn shrine, else the awakening / the start.
/// @returns {Struct} {shrine_id, name, map_id, x, y (px, where the hero stands), new_game}
function actor_death_target() {
    var _s = world_shrine_respawn_point();
    if (_s != undefined) return { shrine_id: _s.id, name: _s.name, map_id: _s.map_id, x: _s.x, y: _s.y + 16, new_game: false };
    var _st = world_maps_start_point();
    if (story_flag_get("prologue.complete") == true) {             // Step 42: until a shrine is active, the awakening
        var _m = world_marker(WMAPS_OVERWORLD, "awakening");
        if (_m != undefined) _st = { x: (_m.x + 0.5) * TILE, y: (_m.y + 0.5) * TILE };
    }
    return { shrine_id: "", name: T("death.shrine_none"), map_id: WMAPS_OVERWORLD, x: _st.x, y: _st.y, new_game: true };
}

/// @function actor_death_respawn()
/// @description The Respawn button: closes the death screen and starts the black fade (only on the death screen).
/// @returns {Bool}
function actor_death_respawn() {
    var _D = global.__death;
    if (_D.phase != DeathPhase.SCREEN) return false;
    if (_D.screen != undefined) { ui_pop(_D.screen); _D.screen = undefined; }
    _D.target = actor_death_target();
    _D.phase = DeathPhase.OUT;
    _D.t = 0;
    return true;
}

/// @function actor_death_load_last()
/// @description The "Load last save" button: queues a load of the newest valid slot (autosave included).
/// @returns {Bool} False when there is no save (toast)
function actor_death_load_last() {
    var _D = global.__death;
    if (data_rules_ironman()) return false;
    var _sl = save_continue();
    if (_sl == "") { ui_toast(T("death.load_none"), "warn"); return false; }
    if (_D.screen != undefined) { ui_pop(_D.screen); _D.screen = undefined; }
    return true;                                            // load_finished resets the death state
}

/// @function actor_death_quit()
/// @description Quit to menu from the death / run-over screen: ends the session.
function actor_death_quit() {
    var _D = global.__death;
    if (_D.screen != undefined) { ui_pop(_D.screen); _D.screen = undefined; }
    actor_death_reset("quit");
    ui_menu_to_main();
}

/// MOVE phase helper: the hero stands (within 24 px) on the target of the current map.
function actor_death__pos_ok(_h, _t) {
    return _h != undefined && _h.map_id == world_maps_current_id() && point_distance(_h.pos_x, _h.pos_y, _t.x, _t.y) < 24;
}

function actor_death__move_step(_h) {
    var _D = global.__death;
    var _T = _D.target;
    if (_T == undefined) { actor_death_reset("no target"); return; }
    if (world_maps_busy() || world_job_active() || !world_maps_active()) return;
    if (!_D.moved) {
        if (world_maps_current_id() != _T.map_id) {
            var _why = map_enter(_T.map_id, (_T.map_id == WMAPS_OVERWORLD) ? WMAPS_RETURN : "");
            if (_why != "") { log_error("death", "respawn: map_enter " + _T.map_id + " refused: " + _why); _D.moved = true; }
            return;
        }
        var _w = world_teleport(floor(_T.x / TILE), floor(_T.y / TILE));
        if (_w != "") { log_warn("death", "respawn: teleport refused (" + _w + ") - retrying"); return; }
        world_set_focus(_T.x, _T.y);                          // the exact spot (teleport centres on the tile)
        _D.moved = true;
        _D.wait = 0;
        return;
    }
    _D.wait += 1;
    if (_h == undefined) return;
    if (!actor_death__pos_ok(_h, _T) && _D.wait > 90) {
        // the hero did not follow the focus (it should within a frame or two): place it directly
        log_warn("death", "respawn: the hero did not follow the focus - placed directly");
        if (_h.map_id != world_maps_current_id()) actor_set_map(_h, world_maps_current_id(), _T.x, _T.y); else actor_set_pos(_h, _T.x, _T.y);
    }
    if (actor_death__pos_ok(_h, _T)) actor_death__revive(_h, _T);
}

function actor_death__revive(_h, _T) {
    var _D = global.__death;
    combat_revive();                                       // alive, idle, full health / mana / stamina
    stats_heal_full(_h);
    actor_set_invuln(_h, _D.protect_s);
    actor_interact_clear("respawn");
    cam_snap(_h.pos_x, _h.pos_y);
    _D.phase = DeathPhase.IN;
    _D.t = 0;
    _D.respawns += 1;
    var _p = evt_scratch();
    _p.shrine_id = _T.shrine_id; _p.map_id = _h.map_id; _p.pos_x = _h.pos_x; _p.pos_y = _h.pos_y;
    evt_emit("hero_respawned", _p);
    ui_toast(T("death.toast_respawned", [_T.name]), "text");
    log_info("death", "respawned at " + _T.name + " (" + string(floor(_h.pos_x / TILE)) + "," + string(floor(_h.pos_y / TILE)) + "), protected " + string(_D.protect_s) + " s");
}

// =====================================================================================
// Reset, HUD provider, drawing
// =====================================================================================

/// @function actor_death_reset(reason)
/// @description Ends any death sequence without a respawn (new game, load, console `revive`, quit). Pops the screen.
function actor_death_reset(_reason = "") {
    var _D = global.__death;
    if (_D == undefined) return;
    if (_D.screen != undefined) { ui_pop(_D.screen); _D.screen = undefined; }
    _D.phase = DeathPhase.NONE;
    _D.t = 0;
    _D.pending = false;
    _D.info = undefined;
    _D.target = undefined;
    _D.moved = false;
    _D.g_ok = false;
    _D.gt = 0;
}

function actor_death__on_reset(_p) {
    actor_death_reset("load");
}

function actor_death__prov_hud(_V) {
    _V.fr_max = data_rules_fractures_max();
    _V.fr_n = data_rules_fractures();
    var _a = world_remains_arrow();
    _V.rm_show = _a.show; _V.rm_x = _a.x; _V.rm_y = _a.y; _V.rm_ang = _a.ang; _V.rm_tiles = _a.tiles; _V.rm_far = _a.far;
}

/// GUI order 480: the washed-out grey of the fade and of the death screen (it keeps the world visible under the dim).
function actor_death__draw_grey() {
    var _D = global.__death;
    if (_D == undefined) return;
    var _a = 0;
    switch (_D.phase) {
        case DeathPhase.FADE: _a = 0.72 * clamp(_D.t / max(0.01, _D.fade_s), 0, 1); break;
        case DeathPhase.SCREEN:
        case DeathPhase.OVER:
        case DeathPhase.OUT: _a = 0.72; break;
    }
    if (_a > 0) render_rect(0, 0, render_gui_w(), render_gui_h(), _D.grey, _a);
}

/// GUI order 870: the black fade of the respawn (out, the move, in).
function actor_death__draw_black() {
    var _D = global.__death;
    if (_D == undefined) return;
    var _a = 0;
    switch (_D.phase) {
        case DeathPhase.OUT: _a = clamp(_D.t / max(0.01, _D.out_s), 0, 1); break;
        case DeathPhase.MOVE: _a = 1; break;
        case DeathPhase.IN: _a = 1 - clamp(_D.t / max(0.01, _D.out_s), 0, 1); break;
    }
    if (_a > 0) render_rect(0, 0, render_gui_w(), render_gui_h(), c_black, _a);
}
