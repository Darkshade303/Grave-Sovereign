// scr_player (IDE folder Actors) — Step 16: the player controller. The hero is an ordinary Actor (def `hero`, kind
// player, faction player); this module owns it: spawn at the start spot, 8-direction analog movement with
// acceleration, continuous aim (mouse / right stick / movement) with 4-way facing hysteresis, dodge roll (stamina,
// cooldown, input buffer, i-frames through the public invulnerability timer), stamina regen, optional sprint,
// footsteps from the walk clip's frame events, world focus + camera follow with look-ahead, snapping on teleport /
// map change / new game, the PAUSED overlay and the F1 controls help, and the `player` save module.
// Pure logic (actor_pc_step) works on a control struct + an input struct so selftests run without a keyboard.
// Docs: docs/systems/player.md (interaction framework: scr_interact, docs/systems/interaction.md).

#macro PC_OWNER        "player"
#macro PC_GUI_ORDER    700

enum PcAim { MOVE, MOUSE, STICK }

// =====================================================================================
// Init / shutdown
// =====================================================================================

/// @function actor_player_init(cfg, cam_cfg)
/// @description Boot, after actor_init (defs), save_init and world_init. cfg = balance `player`, cam_cfg = balance
///              `camera`. Registers the save module `player`, the GUI pass (pause / help) and the camera follow speed.
function actor_player_init(_cfg, _cam) {
    var _c = is_struct(_cfg) ? _cfg : {};
    var _k = is_struct(_cam) ? _cam : {};
    var _cfgs = actor_pc_cfg(_c);
    global.__pc = {
        cfg: _cfgs,
        look_px: data_get(_k, "lookahead_px", 24), look_mouse_px: max(1, data_get(_k, "lookahead_mouse_px", 120)),
        aid: -1,                          // the hero's actor id (saved by the `player` module)
        C: actor_pc_create(_cfgs),        // control state of the live hero
        inp: actor_pc_input_create(),     // input sampled this frame (reused)
        last_fx: -1, last_fy: -1,         // the focus the player set last frame (a different focus = the world moved us)
        spawn_logged: false, spawn_how: "", wait_frames: 0,
        hp_last: -1, unstick_count: 0, jumps: 0,
        // footsteps (payload reused: footstep cannot nest)
        foot_p: { actor_id: 0, surface: "", pos_x: 0, pos_y: 0 }, foot_surface: "-", foot_count: 0, foot_log: false,
        // character (Step 17 part B): name saved by the `player` module; pending look / name from character creation
        name: "", pending_look: undefined, pending_name: "", profile: undefined,
        // overlays (strings built on change, never in Draw)
        help_on: false, help_lines: [], gui_dev: -1,
        // dev: speedtest (synthetic straight walk)
        st_frames: 0, st_x0: 0, st_y0: 0, st_total: 0
    };
    cam_set_follow_k(1 / max(0.01, data_get(_k, "player_follow_s", 0.12)));
    save_register("player", 1, actor_pc__save_module, actor_pc__load_module, actor_pc__migrate_module, 140, ["actors"]);
    save_register_fixup("player", actor_pc__fixup_module);
    save_header_provider("hero_name", function() { return global.__pc.name; });   // Step 17 part B: slot lists
    render_register(RenderPass.GUI, PC_OWNER, actor_pc__draw_gui, PC_GUI_ORDER);
    evt_on("input_device_changed", PC_OWNER, actor_pc__on_device_changed);
    log_info("player", "init: walk " + string(_cfgs.walk_speed) + " px/s, dodge " + string(_cfgs.dodge_px) + " px / "
        + string(_cfgs.dodge_cost) + " stamina, camera follow " + string(data_get(_k, "player_follow_s", 0.12)) + " s");
}

/// @function actor_player_set_pending(name, look)
/// @description Step 17 part B (character creation): name and look {layers, tints (colours)} for the hero of the
///              NEXT new game. Call before save_new_game (the `player` reset takes the name, the spawn takes the look).
function actor_player_set_pending(_name, _look) {
    var _P = global.__pc;
    _P.pending_name = is_string(_name) ? _name : "";
    _P.pending_look = is_struct(_look) ? _look : undefined;
}

/// @function actor_player_profile()
/// @returns {Struct|Undefined} The creator choices of this hero (ids; undefined for older saves). Read only.
function actor_player_profile() {
    return global.__pc.profile;
}

/// @function actor_player_name()
/// @returns {String} The hero's name ("" for saves made before Step 17 part B)
function actor_player_name() {
    return global.__pc.name;
}

/// @function actor_player_shutdown()
function actor_player_shutdown() {
    if (!variable_global_exists("__pc") || global.__pc == undefined) return;
    render_unregister_owner(PC_OWNER);
    evt_off_owner(PC_OWNER);
    global.__pc = undefined;
}

/// @function actor_pc_cfg(balance)
/// @description Tunables from balance `player` (defaults = design numbers).
/// @returns {Struct}
function actor_pc_cfg(_c) {
    return {
        walk_speed: data_get(_c, "walk_speed", 80), accel_frames: max(1, data_get(_c, "accel_frames", 4)),
        stop_frames: max(1, data_get(_c, "stop_frames", 3)), aim_mouse_s: data_get(_c, "aim_mouse_s", 2),
        aim_hyst: data_get(_c, "aim_hysteresis_deg", 10), aim_origin_dy: data_get(_c, "aim_origin_dy", -8),
        dodge_px: data_get(_c, "dodge_px", 48), dodge_cost: data_get(_c, "dodge_cost", 20),
        dodge_cd: data_get(_c, "dodge_cooldown_s", 0.15), dodge_dur: 4 / 12,
        if_start: data_get(_c, "iframe_start_s", 0.05), if_end: data_get(_c, "iframe_end_s", 0.25),
        stam_max: data_get(_c, "stamina_max", 100), stam_regen: data_get(_c, "stamina_regen", 20),
        stam_delay: data_get(_c, "stamina_delay_s", 0.8),
        sprint_on: data_get(_c, "sprint_enabled", false) == true, sprint_mult: data_get(_c, "sprint_mult", 1.5),
        sprint_cost: data_get(_c, "sprint_cost", 10),
        search_tiles: data_get(_c, "start_search_tiles", 32), unstick_tiles: data_get(_c, "unstick_tiles", 8)
    };
}

// =====================================================================================
// Pure controller (no globals, no input, no actor): selftests drive it with synthetic input
// =====================================================================================

/// @function actor_pc_create(cfg)
/// @description Control state of one player body (velocity, aim, roll, stamina).
/// @returns {Struct}
function actor_pc_create(_cfg) {
    return {
        cfg: _cfg,
        vx: 0, vy: 0,                                     // velocity this frame (px/s)
        face: ActorFacing.DOWN, aim: 270, aim_src: PcAim.MOVE, aim_k: 0,     // aim_k = look-ahead share 0..1
        dodging: false, dodge_t: 0, dodge_dur: _cfg.dodge_dur, dodge_ux: 0, dodge_uy: 1, dodge_prev: 0, dodge_cd: 0,
        dodge_started: false, dodge_ended: false, consume_dodge: false, refused: false, refused_count: 0, post_roll: false,
        iframe: false, iframe_began: false,
        stam: _cfg.stam_max, stam_max: _cfg.stam_max, stam_idle: 999, sprinting: false,
        stam_regen: -1,                                   // Step 18: the body's stamina_regen stat (< 0 = cfg.stam_regen)
        cost_mult: 1                                      // Step 40: dodge_cost_mult stat
    };
}

/// @function actor_pc_input_create()
/// @description One frame of controller input. mx/my = move axes (any magnitude; clamped to 1), dodge = buffered
///              press, stick_x/y = right stick (aim), mouse_recent = mouse used within aim_mouse_s, ptr_x/y = cursor
///              in world px, rooted / stunned = body flags.
/// @returns {Struct}
function actor_pc_input_create() {
    return { mx: 0, my: 0, sprint: false, dodge: false, stick_x: 0, stick_y: 0, mouse_recent: false, ptr_x: 0, ptr_y: 0,
             rooted: false, stunned: false };
}

/// @function actor_pc_reset(C)
/// @description Stops all motion (teleport, map change, new hero). Stamina is kept.
function actor_pc_reset(_C) {
    _C.vx = 0; _C.vy = 0;
    _C.dodging = false; _C.dodge_t = 0; _C.dodge_prev = 0;
    _C.dodge_started = false; _C.dodge_ended = false; _C.consume_dodge = false; _C.refused = false;
    _C.iframe = false; _C.iframe_began = false; _C.sprinting = false; _C.post_roll = false;
}

/// @function actor_pc_face_of(angle, current, hysteresis_deg)
/// @description 4-way facing from a continuous angle (GM degrees, 0 = right, 90 = up): the current facing is kept
///              while the angle is within 45° + hysteresis of its centre.
/// @returns {Real} ActorFacing
function actor_pc_face_of(_ang, _cur, _hyst) {
    var _centre = 270;
    switch (_cur) {
        case ActorFacing.RIGHT: _centre = 0; break;
        case ActorFacing.UP:    _centre = 90; break;
        case ActorFacing.LEFT:  _centre = 180; break;
    }
    if (abs(angle_difference(_ang, _centre)) <= 45 + _hyst) return _cur;
    var _a = ((_ang mod 360) + 360) mod 360;
    if (_a >= 315 || _a < 45) return ActorFacing.RIGHT;
    if (_a < 135) return ActorFacing.UP;
    if (_a < 225) return ActorFacing.LEFT;
    return ActorFacing.DOWN;
}

/// @function actor_pc_step(C, inp, px, py, speed_mult)
/// @description One Step (DT) of the controller. Writes C.vx/vy (the body's velocity for this frame), C.aim (continuous
///              aim angle), C.aim_src / aim_k, C.face (4-way, hysteresis; the roll direction while rolling), stamina,
///              and per-frame flags: dodge_started, dodge_ended, consume_dodge (the buffered press was used or refused),
///              refused (not enough stamina), iframe (inside 0.05..0.25 s after the roll start), iframe_began.
///              Movement: magnitude <= 1 (keyboard diagonals = straight speed), accelerates by walk/accel_frames per
///              frame (full speed in 4 frames), brakes by walk/stop_frames (stops in 3). Rooted: no move, no roll;
///              stunned: no move, no roll, no turning.
function actor_pc_step(_C, _I, _px, _py, _mult) {
    var _cfg = _C.cfg;
    var _dt = DT;
    _C.dodge_started = false;
    _C.dodge_ended = false;
    _C.consume_dodge = false;
    _C.refused = false;
    _C.iframe_began = false;
    if (_C.dodge_cd > 0) _C.dodge_cd = max(0, _C.dodge_cd - _dt);
    var _mx = _I.mx, _my = _I.my;
    var _m = sqrt(_mx * _mx + _my * _my);
    if (_m > 1) { _mx /= _m; _my /= _m; _m = 1; }
    if (_m < 0.001) { _mx = 0; _my = 0; _m = 0; }
    var _held = _I.rooted || _I.stunned;
    if (_held) { _mx = 0; _my = 0; _m = 0; }

    // aim: right stick > recent mouse > movement > keep
    if (!_I.stunned) {
        var _sm = sqrt(_I.stick_x * _I.stick_x + _I.stick_y * _I.stick_y);
        if (_sm > 0.001) {
            _C.aim = point_direction(0, 0, _I.stick_x, _I.stick_y);
            _C.aim_src = PcAim.STICK;
            _C.aim_k = min(1, _sm);
        } else if (_I.mouse_recent) {
            var _oy = _py + _cfg.aim_origin_dy;
            _C.aim = point_direction(_px, _oy, _I.ptr_x, _I.ptr_y);
            _C.aim_src = PcAim.MOUSE;
            _C.aim_k = -1;                               // the caller scales by the cursor distance
        } else if (_m > 0) {
            _C.aim = point_direction(0, 0, _mx, _my);
            _C.aim_src = PcAim.MOVE;
            _C.aim_k = 0;
        } else {
            _C.aim_src = PcAim.MOVE;
            _C.aim_k = 0;
        }
    }

    // roll start (buffered press; refused below the cost; kept buffered during a roll / cooldown)
    if (_I.dodge && !_C.dodging && _C.dodge_cd <= 0.0001 && !_held) {
        _C.consume_dodge = true;
        if (_C.stam < _cfg.dodge_cost * _C.cost_mult) {
            _C.refused = true;
            _C.refused_count += 1;
        } else {
            var _ux, _uy;
            if (_m > 0.1) { _ux = _mx / _m; _uy = _my / _m; }
            else {
                switch (_C.face) {
                    case ActorFacing.RIGHT: _ux = 1;  _uy = 0;  break;
                    case ActorFacing.LEFT:  _ux = -1; _uy = 0;  break;
                    case ActorFacing.UP:    _ux = 0;  _uy = -1; break;
                    default:                _ux = 0;  _uy = 1;
                }
            }
            _C.dodging = true;
            _C.dodge_t = 0;
            _C.dodge_prev = 0;
            _C.dodge_ux = _ux;
            _C.dodge_uy = _uy;
            _C.dodge_started = true;
            _C.stam -= _cfg.dodge_cost * _C.cost_mult;
            _C.stam_idle = 0;
        }
    }

    _C.sprinting = false;
    if (_C.dodging) {
        // ease-out over the clip length: distance(t) = L * (1 - (1 - t/T)^2); velocity = this frame's share / DT
        var _el = _C.dodge_t;                             // time since the start at this frame's beginning
        var _T = max(_dt, _C.dodge_dur);
        var _u = clamp((_el + _dt) / _T, 0, 1);
        var _d = _cfg.dodge_px * (1 - (1 - _u) * (1 - _u));
        var _stp = _d - _C.dodge_prev;
        _C.dodge_prev = _d;
        _C.vx = _C.dodge_ux * _stp / _dt;
        _C.vy = _C.dodge_uy * _stp / _dt;
        var _was = _C.iframe;
        _C.iframe = (_el >= _cfg.if_start - 0.0001) && (_el < _cfg.if_end - 0.0001);
        _C.iframe_began = _C.iframe && !_was;
        _C.dodge_t = _el + _dt;
        _C.face = actor_pc_face_of(point_direction(0, 0, _C.dodge_ux, _C.dodge_uy), _C.face, 0);
        if (_C.dodge_t >= _T - 0.0001) {
            _C.dodging = false;
            _C.dodge_ended = true;
            _C.dodge_cd = _cfg.dodge_cd;
            _C.iframe = false;
            _C.post_roll = true;                          // next frame leaves the roll at walking speed (no stall)
        }
    } else {
        _C.iframe = false;
        var _full = _cfg.walk_speed * _mult;
        if (_cfg.sprint_on && _I.sprint && _m > 0 && _C.stam > 0) {
            _C.sprinting = true;
            _full *= _cfg.sprint_mult;
            _C.stam = max(0, _C.stam - _cfg.sprint_cost * _dt);
            _C.stam_idle = 0;
        }
        var _tx = _mx * _full, _ty = _my * _full;
        if (_C.post_roll) { _C.post_roll = false; _C.vx = _tx; _C.vy = _ty; }
        var _dx = _tx - _C.vx, _dy = _ty - _C.vy;
        var _dl = sqrt(_dx * _dx + _dy * _dy);
        var _rate = (_m > 0) ? (_full / _cfg.accel_frames) : (_cfg.walk_speed * _mult / _cfg.stop_frames);
        if (_dl <= _rate + 0.0001) { _C.vx = _tx; _C.vy = _ty; }
        else { _C.vx += _dx / _dl * _rate; _C.vy += _dy / _dl * _rate; }
        if (!_I.stunned) _C.face = actor_pc_face_of(_C.aim, _C.face, _cfg.aim_hyst);
    }

    // stamina: regen after stam_delay seconds without use
    _C.stam_idle += _dt;
    if (_C.stam_idle >= _cfg.stam_delay - 0.0001 && _C.stam < _C.stam_max) _C.stam = min(_C.stam_max, _C.stam + ((_C.stam_regen >= 0) ? _C.stam_regen : _cfg.stam_regen) * _dt);
}

// =====================================================================================
// Live hero (obj_game Step: actor_player_update in PLAYING before actor_update, post-update after it)
// =====================================================================================

/// @function actor_player_aid()
/// @returns {Real} The hero's actor id (-1 = none yet)
function actor_player_aid() {
    return (variable_global_exists("__pc") && global.__pc != undefined) ? global.__pc.aid : -1;
}

/// @function actor_player_hero()
/// @returns {Struct|Undefined} The hero actor (undefined while it does not exist)
function actor_player_hero() {
    if (!variable_global_exists("__pc") || global.__pc == undefined || global.__pc.aid < 0) return undefined;
    return actor_get(global.__pc.aid);
}

/// @function actor_player_control()
/// @returns {Struct} The live control struct (read only: velocity, aim, roll, stamina)
function actor_player_control() {
    return global.__pc.C;
}

/// @function actor_player_update()
/// @description PLAYING, after input and before world_update / actor_update: spawns the hero if needed, follows the
///              world when it moved the focus (teleport, map change, load), samples input, runs the controller, writes
///              the hero's velocity / facing / aim / state / stamina, then the interaction framework.
function actor_player_update() {
    var _P = global.__pc;
    if (_P == undefined) return;
    if (!world_maps_active() || world_job_active()) return;
    var _a = actor_get(_P.aid);
    if (_a == undefined) {
        _a = actor_pc__spawn_hero();
        if (_a == undefined) return;
    }
    actor_pc__follow_world(_a);
    var _C = _P.C;
    if (!_a.alive) {
        actor_pc_reset(_C);
        _a.vel_x = 0;
        _a.vel_y = 0;
        actor_interact_clear("dead");
        return;
    }
    // Step 37: a cutscene drives the hero (it writes velocity / facing itself)
    if (cut_hero_locked()) {
        actor_pc_reset(_C);
        _C.face = _a.facing;
        _P.hp_last = -1;
        actor_interact_clear("cutscene");
        return;
    }
    // input -> controller
    var _I = _P.inp;
    if (_P.st_frames > 0) {                       // `speedtest`: synthetic straight walk east
        _I.mx = 1; _I.my = 0; _I.dodge = false; _I.sprint = false;
    } else {
        _I.mx = input_x("move");
        _I.my = input_y("move");
        _I.dodge = input_buffered("dodge");
        _I.sprint = input_held("sprint");
    }
    _I.stick_x = input_x("aim");
    _I.stick_y = input_y("aim");
    _I.mouse_recent = (input_device_active() == InputDevice.KBM) && !render_mouse_outside()
        && input_mouse_idle_frames() <= _C.cfg.aim_mouse_s * 60;
    _I.ptr_x = render_mouse_world_x();
    _I.ptr_y = render_mouse_world_y();
    _I.rooted = (_a.flags & ACTOR_F_ROOTED) != 0;
    _I.stunned = (_a.flags & ACTOR_F_STUNNED) != 0;
    _C.stam = actor_get_stamina(_a);
    _C.stam_max = actor_get_stamina_max(_a);
    _C.stam_regen = actor_get_stat(_a, "stamina_regen");     // Step 18: Agility perks / modifiers
    // Step 40: the Survivor's Instinct trait; shackles forbid rolling, running, fighting and casting
    _C.cost_mult = actor_get_stat(_a, "dodge_cost_mult");
    var _bound = story_prologue_shackled();
    if (_bound) { _I.dodge = false; _I.sprint = false; }
    var _cm = _bound ? 1 : combat_hero_pre(_a, _I);          // Step 19: primary buffer, x0.35 while attacking, no roll in windup
    var _walk = _bound ? story_prologue_walk_mult(_C.cfg.walk_speed) : actor_get_move_mult(_a) * spell_hero_move_mult(_a);   // Step 22
    actor_pc_step(_C, _I, _a.pos_x, _a.pos_y, _walk * _cm);
    actor_set_stamina(_a, _C.stam);
    if (_C.consume_dodge) input_consume("dodge");
    if (_C.refused) {
        // Step 17 part B: HUD feedback (stamina bar flashes, feed line); TODO(step-78): sound
        hud_flash_bar("stamina");
        hud_feed(T("player.no_stamina"), "warn");
    }
    _a.vel_x = _C.vx;
    _a.vel_y = _C.vy;
    _a.facing = _C.face;
    _a.aim_angle = _C.aim;
    if (_C.dodge_started) {
        actor_set_state(_a, ActorState.DODGE);
        actor_interact_cancel("dodge");
    }
    if (_C.iframe_began) actor_set_invuln(_a, _C.cfg.if_end - _C.cfg.if_start - 0.0001);
    if (_C.dodge_ended && _a.state == ActorState.DODGE) actor_set_state(_a, ActorState.IDLE);
    if (!_bound) {
        spell_hero_input(_a, _C);                             // Step 22: hotbar casts, cancel
        combat_hero_post(_a, _C);                             // Step 19: combo swings (a roll cancels the recovery)
    }
    // damage cancels a hold (Step 19 deals damage; any hp drop counts)
    var _hp = actor_get_hp(_a);
    if (_P.hp_last >= 0 && _hp < _P.hp_last) actor_interact_cancel("damage");
    _P.hp_last = _hp;
    actor_interact_update(_a);
}

/// @function actor_player_post_update()
/// @description After actor_update (the hero moved): pushes it out of a solid if needed, sets the world focus, the
///              roof-fade / door tracked point and the camera target (look-ahead toward the aim); speedtest timing.
function actor_player_post_update() {
    var _P = global.__pc;
    if (_P == undefined || !world_maps_active() || world_job_active()) return;
    var _a = actor_get(_P.aid);
    if (_a == undefined || _a.map_id != world_maps_current_id()) return;
    actor_pc__follow_world(_a);      // a teleport while the sim holds (console open): follow it, do not undo it
    actor_pc__unstick(_a);
    world_set_focus(_a.pos_x, _a.pos_y, actor_facing_name(_a.facing));
    _P.last_fx = world_focus_x();
    _P.last_fy = world_focus_y();
    bld_set_tracked(_a.pos_x, _a.pos_y, true);
    var _M = world_maps_map();
    cam_set_bounds(0, 0, _M.w * TILE, _M.h * TILE);        // clamp to the map (cheap; maps change under us)
    // camera: look-ahead toward the aim (mouse: by cursor distance; stick: by deflection; movement: none)
    var _C = _P.C;
    var _k = _C.aim_k;
    if (_k < 0) _k = clamp(point_distance(_a.pos_x, _a.pos_y, render_mouse_world_x(), render_mouse_world_y()) / _P.look_mouse_px, 0, 1);
    cam_set_target(_a.pos_x + lengthdir_x(_P.look_px * _k, _C.aim), _a.pos_y + lengthdir_y(_P.look_px * _k, _C.aim));
    if (_P.st_frames > 0) {
        _P.st_frames -= 1;
        if (_P.st_frames == 0) {
            var _dist = _a.pos_x - _P.st_x0;
            var _s = _dist / max(0.0001, _P.st_total / 60);
            con_ok("speedtest: " + string_format(_dist, 1, 1) + " px in " + string(_P.st_total) + " frames = " + string_format(_s, 1, 2)
                + " px/s (target " + string(_C.cfg.walk_speed * actor_get_move_mult(_a)) + "; a wall shortens it)");
            log_info("player", "speedtest " + string_format(_s, 1, 2) + " px/s");
        }
    }
}

/// The world moved the focus (teleport, portal / map change, load) or changed the map: the hero follows, the camera
/// snaps, motion stops, the interaction selection clears.
function actor_pc__follow_world(_a) {
    var _P = global.__pc;
    var _cur = world_maps_current_id();
    var _fx = world_focus_x(), _fy = world_focus_y();
    var _jump = false;
    if (_a.map_id != _cur) {
        actor_set_map(_a, _cur, _fx, _fy);
        _jump = true;
    } else if (_P.last_fx >= 0 && (_fx != _P.last_fx || _fy != _P.last_fy)) {
        actor_set_pos(_a, _fx, _fy);
        _jump = true;
    }
    if (!_jump) return;
    _P.jumps += 1;
    actor_pc_reset(_P.C);
    _a.vel_x = 0;
    _a.vel_y = 0;
    if (_a.state == ActorState.DODGE) actor_set_state(_a, ActorState.IDLE);
    actor_interact_clear("teleport");
    cam_snap(_a.pos_x, _a.pos_y);
    _P.last_fx = _fx;
    _P.last_fy = _fy;
    log_info("player", "hero follows the world to " + _cur + " tile " + string(floor(_fx / TILE)) + "," + string(floor(_fy / TILE)));
}

/// Hero inside a solid (a door closed on it, a structure was placed): nearest free tile within unstick_tiles, logged.
function actor_pc__unstick(_a) {
    var _P = global.__pc;
    var _M = world_maps_map();
    if (_M == undefined || nav_circle_free(_M, _a.pos_x, _a.pos_y, _a.radius)) return;
    var _spot = actor__nudge(_M, _a.pos_x, _a.pos_y, _a.radius, _P.cfg.unstick_tiles);
    if (_spot == undefined) {
        log_once("player.stuck." + string(floor(_a.pos_x / TILE)) + "." + string(floor(_a.pos_y / TILE)), LogLevel.WARN, "player",
            "hero inside a solid with no free tile within " + string(_P.cfg.unstick_tiles) + " tiles");
        return;
    }
    log_info("player", "hero was inside a solid at tile " + string(floor(_a.pos_x / TILE)) + "," + string(floor(_a.pos_y / TILE))
        + " -> moved to " + string(floor(_spot[0] / TILE)) + "," + string(floor(_spot[1] / TILE)));
    actor_set_pos(_a, _spot[0], _spot[1]);
    _P.unstick_count += 1;
}

/// Creates the hero at the world focus (new game: Mournvale), else the first free tile near Mournvale.
/// Waits while the focus chunk is not resident. Logs which spot was used.
function actor_pc__spawn_hero() {
    var _P = global.__pc;
    var _M = world_maps_map();
    var _cur = world_maps_current_id();
    if (_M == undefined) return undefined;
    var _fx = world_focus_x(), _fy = world_focus_y();
    if (!map_chunk_resident(_M, floor(_fx / CHUNK_PX), floor(_fy / CHUNK_PX))) {
        _P.wait_frames += 1;
        if (_P.wait_frames == 120) log_warn("player", "hero spawn waits for the focus chunk to stream in");
        return undefined;
    }
    var _D = actor_def("hero");
    if (_D == undefined) { log_once("player.nodef", LogLevel.ERROR, "player", "no `hero` def in data/actor_defs.json: no player"); return undefined; }
    var _r = _D.radius;
    var _how = "";
    var _px = _fx, _py = _fy;
    var _st = world_settlement("mournvale");
    var _at_start = (_cur == WMAPS_OVERWORLD) && is_struct(_st) && floor(_fx / TILE) == data_get(_st, "x", -1) && floor(_fy / TILE) == data_get(_st, "y", -1);
    var _label = _at_start ? "Mournvale (new game start)" : ("the current focus on " + _cur);
    if (nav_circle_free(_M, _px, _py, _r)) _how = _label;
    else {
        var _sp = actor__nudge(_M, _px, _py, _r, 4);
        if (_sp != undefined) { _px = _sp[0]; _py = _sp[1]; _how = _label + " (nudged to a free tile)"; }
    }
    if (_how == "" && _cur == WMAPS_OVERWORLD) {
        var _S = world_settlement("mournvale");
        if (_S != undefined) {
            var _mx = world_tile_center_px(_S.x), _my = world_tile_center_px(_S.y);
            var _sp2 = actor__nudge(_M, _mx, _my, _r, _P.cfg.search_tiles);
            if (_sp2 != undefined) { _px = _sp2[0]; _py = _sp2[1]; _how = "first walkable tile near Mournvale (the start spot was blocked)"; }
        }
    }
    if (_how == "") {
        log_once("player.nospot", LogLevel.ERROR, "player", "no free tile for the hero near the focus or Mournvale");
        return undefined;
    }
    var _opts = { no_nudge: true, facing: ActorFacing.DOWN };
    if (is_struct(_P.pending_look)) _opts.look = _P.pending_look;      // Step 17 part B: character creation
    var _a = actor_create("hero", _cur, _px, _py, _opts);
    if (_a == undefined) return undefined;
    _P.pending_look = undefined;
    actor_pc__adopt(_a);
    world_set_focus(_px, _py, "down");
    _P.last_fx = world_focus_x();
    _P.last_fy = world_focus_y();
    cam_snap(_px, _py);
    _P.spawn_how = _how;
    log_info("player", "hero " + string(_a.aid) + " created at tile " + string(floor(_px / TILE)) + "," + string(floor(_py / TILE)) + " on " + _cur + ": " + _how);
    return _a;
}

/// Takes control of an existing hero actor (spawn or load): controller-owned facing, frame events, roll length.
function actor_pc__adopt(_a) {
    var _P = global.__pc;
    _P.aid = _a.aid;
    _P.wait_frames = 0;
    _P.hp_last = -1;
    _a.face_ctl = true;
    _a.on_frame_event = actor_pc__on_frame_event;
    var _C = _P.C;
    actor_pc_reset(_C);
    _C.face = _a.facing;
    _C.dodge_cd = 0;
    _C.stam_idle = 999;
    // roll duration = the dodge clip's length (4 frames @ 12 fps = 0.33 s); fallback from the cfg
    var _dur = _P.cfg.dodge_dur;
    var _D = _a.def;
    if (_D.layered) {
        var _ci = _D.clip[ActorState.DODGE];
        var _fr = anim_clip_frames(_D.rig, _ci), _fps = anim_clip_fps(_D.rig, _ci);
        if (_ci >= 0 && _fr > 0 && _fps > 0 && _D.clip_name[ActorState.DODGE] != _D.clip_name[ActorState.IDLE]) _dur = _fr / _fps;
    }
    _C.dodge_dur = _dur;
    // Step 18: stamina is saved by the `stats` module (no longer restored to max here)
}

// =====================================================================================
// Footsteps (rig frame event -> bus `footstep`)
// =====================================================================================

/// The hero's on_frame_event: `footstep` -> terrain under the `feet` anchor -> `footstep` {actor_id, surface, pos_x,
/// pos_y} (reused payload).
function actor_pc__on_frame_event(_a, _name, _frame) {
    if (_name == "hit") { combat_swing_event(_a); return; }   // Step 19: the staff is fully extended
    if (_name != "footstep") return;
    var _P = global.__pc;
    var _M = world_maps_map();
    if (_P == undefined || _M == undefined || _a.map_id != world_maps_current_id()) return;
    var _N = _a.anim;
    var _fx = _a.pos_x, _fy = _a.pos_y;
    if (_N != undefined && _N.layered && _N.look != undefined) {
        var _Pl = _N.P;
        _fx += anim_anchor_x(_N.look, _Pl.clip, _Pl.dir, _Pl.frame, "feet");
        _fy += anim_anchor_y(_N.look, _Pl.clip, _Pl.dir, _Pl.frame, "feet");
    }
    var _surf = map_terrain_footstep(map_get_terrain(_M, floor(_fx / TILE), floor(_fy / TILE)));
    if (_surf == "") _surf = "default";
    _P.foot_surface = _surf;
    _P.foot_count += 1;
    var _p = _P.foot_p;
    _p.actor_id = _a.aid;
    _p.surface = _surf;
    _p.pos_x = _fx;
    _p.pos_y = _fy;
    evt_emit("footstep", _p);
    if (_P.foot_log) log_info("player", "footstep " + _surf + " at " + string(floor(_fx)) + "," + string(floor(_fy)));
}

// =====================================================================================
// Save module `player` (v1, order 140, after actors): the hero's actor id + name (Step 17 part B, optional field).
// Stamina is not saved (Step 18).
// =====================================================================================

function actor_pc__save_module() {
    var _o = { format: 1, aid: global.__pc.aid, name: global.__pc.name };    // name: Step 17 part B (absent = "")
    if (global.__pc.profile != undefined) _o.profile = util_struct_copy(global.__pc.profile);
    return _o;
}

function actor_pc__load_module(_d, _bufs) {
    var _P = global.__pc;
    _P.aid = -1;                                   // new game (undefined): the hero spawns at the start when PLAYING runs
    _P.last_fx = -1;
    _P.last_fy = -1;
    // name: a new game takes the name chosen in character creation (pending), a load takes the saved one
    _P.name = (_d == undefined) ? _P.pending_name : "";
    _P.pending_name = "";
    // a new game takes the creator choices from the pending look, a load the saved ones
    _P.profile = (_d == undefined && is_struct(_P.pending_look)) ? _P.pending_look[$ "profile"] : undefined;
    if (_d != undefined && is_struct(_d) && is_struct(_d[$ "profile"])) _P.profile = util_struct_copy(_d.profile);
    if (_d != undefined) _P.pending_look = undefined;
    if (_d != undefined && is_struct(_d) && is_numeric(_d[$ "aid"])) _P.aid = _d.aid;
    if (_d != undefined && is_struct(_d) && is_string(_d[$ "name"])) _P.name = _d.name;
    actor_interact_clear("load");
}

function actor_pc__migrate_module(_d, _from, _bufs) {
    return _d;
}

/// After `actors` recreated everyone: adopt the saved hero; a missing one (old save, unknown def) is created again
/// at the saved focus when PLAYING runs. A save without the module adopts the first player-kind actor.
function actor_pc__fixup_module() {
    var _P = global.__pc;
    var _a = (_P.aid >= 0) ? actor_get(_P.aid) : undefined;
    if (_a == undefined) _a = actor_player();
    if (_a != undefined && _a.kind == ActorKind.PLAYER) {
        actor_pc__adopt(_a);
        log_info("player", "load: hero " + string(_a.aid) + " adopted");
    } else {
        if (_P.aid >= 0) log_warn("player", "load: hero " + string(_P.aid) + " missing - a new one spawns at the saved spot");
        _P.aid = -1;
    }
}

// =====================================================================================
// Controls help overlay (F1; GUI, temporary font, TODO(step-79): restyle with the UI kit). The PAUSED veil moved to the
// Step 17 pause menu, the stamina message to the HUD.
// =====================================================================================

/// @function actor_player_ui_update(state)
/// @description PLAYING / PAUSED: F1 toggles the controls help; strings are rebuilt on toggle / device change only.
function actor_player_ui_update(_state) {
    var _P = global.__pc;
    if (_P == undefined) return;
    if (input_pressed("help")) {
        _P.help_on = !_P.help_on;
        if (_P.help_on) actor_pc__build_help();
    }
}

function actor_pc__on_device_changed(_p) {
    var _P = global.__pc;
    if (_P.help_on) actor_pc__build_help();
    actor_interact_labels_dirty();
}

function actor_pc__dev_name() {
    return (input_device_active() == InputDevice.PAD) ? "pad" : "kbm";
}

/// Controls help: every action with its keyboard / mouse and gamepad binding, from input.json (+ overrides).
function actor_pc__build_help() {
    var _P = global.__pc;
    var _L = [T("player.help_title"), T("player.help_kbm") + "  |  " + T("player.help_pad"), ""];
    var _ids = input_action_ids();
    var _un = T("player.unbound");
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _id = _ids[_i];
        if (_id == "ui_nav" || _id == "ui_accept" || _id == "ui_back" || _id == "ui_tab_prev" || _id == "ui_tab_next") continue;
        var _k = input_action_label(_id, "kbm"), _g = input_action_label(_id, "pad");
        var _key = "input.action." + _id;
        array_push(_L, (data_text_has(_key) ? T(_key) : _id) + ":  " + ((_k == "") ? _un : _k) + "  |  " + ((_g == "") ? _un : _g));
    }
    array_push(_L, "");
    array_push(_L, T("player.help_hint", [input_action_label("help", "kbm")]));
    _P.help_lines = _L;
}

/// GUI pass: the controls help panel. Reads prebuilt strings only.
function actor_pc__draw_gui() {
    var _P = global.__pc;
    if (_P == undefined || !instance_exists(obj_game)) return;
    var _st = obj_game.state;
    var _show_help = _P.help_on && (_st == GameState.PLAYING || _st == GameState.PAUSED);
    if (!_show_help) return;
    var _font = draw_get_font(), _col = draw_get_colour(), _al = draw_get_alpha(), _ha = draw_get_halign(), _va = draw_get_valign();
    draw_set_font(-1);
    var _gw = render_gui_w(), _gh = render_gui_h();
    if (_show_help) {
        var _n = array_length(_P.help_lines);
        var _lh = 14;
        var _w = 420, _h = _n * _lh + 16;
        var _x0 = (_gw - _w) div 2, _y0 = max(8, (_gh - _h) div 2);
        render_rect(_x0, _y0, _w, _h, c_black, 0.8);
        render_rect_outline(_x0, _y0, _w, _h, c_gray, 1);
        draw_set_halign(fa_left);
        draw_set_valign(fa_top);
        draw_set_alpha(1);
        for (var _i = 0; _i < _n; _i++) {
            draw_set_colour((_i == 0) ? c_yellow : ((_i == 1) ? c_ltgray : c_white));
            draw_text(_x0 + 10, _y0 + 8 + _i * _lh, _P.help_lines[_i]);
        }
    }
    draw_set_font(_font);
    draw_set_colour(_col);
    draw_set_alpha(_al);
    draw_set_halign(_ha);
    draw_set_valign(_va);
}
