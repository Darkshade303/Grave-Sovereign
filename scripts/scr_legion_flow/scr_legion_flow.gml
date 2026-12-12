// scr_legion_flow (IDE folder Magic) — Step 25: store / summon, permadeath and the Hall of the Fallen, hero death,
// map changes, commands (stance, focus, hold, recall, follow, formation) and their world markers.
// Docs: docs/systems/legion.md.

/// @function legion_stances()
/// @returns {Array<String>}
function legion_stances() {
    static _s = ["defensive", "aggressive", "support", "passive"];
    return _s;
}

/// @function legion_formations()
/// @returns {Array<String>}
function legion_formations() {
    static _f = ["loose", "column", "ring", "vanguard"];
    return _f;
}

/// @function legion_hall()
/// @returns {Array<Struct>} Hall of the Fallen, oldest first (read only)
function legion_hall() { return global.__legion.hall; }

// =====================================================================================
// Store / summon
// =====================================================================================

/// @function legion_store(entry_id)
/// @description Instant. HP is kept.
/// @returns {String} "" or unknown | not_active
function legion_store(_id) {
    var _e = legion_entry(_id);
    if (_e == undefined) return "unknown";
    if (_e.state != "active") return "not_active";
    var _a = actor_get(_e.aid);
    if (_a != undefined) {
        if (_a.alive) { _e.hp = actor_get_hp(_a); _e.hp_max = actor_get_hp_max(_a); }
        combat_fx_spawn_named("death_puff", _a.pos_x, _a.pos_y, 0, _a.map_id);
        actor_destroy(_a);
    }
    _e.aid = -1;
    _e.state = "stored";
    legion__slots();
    legion__touch();
    evt_emit("legion_stored", { entry_id: _id });
    return "";
}

/// @function legion_summon_check(entry_id)
/// @returns {String} "" or dead | unknown | not_stored | broken | limit
function legion_summon_check(_id) {
    var _h = actor_player_hero();
    if (_h == undefined || !_h.alive) return "dead";
    var _e = legion_entry(_id);
    if (_e == undefined) return "unknown";
    if (_e.state != "stored") return "not_stored";
    if (_e.broken) return "broken";
    if (legion_active_count() >= legion_active_limit(_h)) return "limit";
    return "";
}

/// @function legion_summon(entry_id)
/// @description Starts the 1 s channel; while one runs, further requests wait in line.
/// @returns {String} "" or a refusal code
function legion_summon(_id) {
    var _G = global.__legion;
    var _why = legion_summon_check(_id);
    if (_why != "") return _why;
    if (_G.summon_id == _id || array_get_index(_G.summon_q, _id) >= 0) return "";
    if (_G.summon_id < 0) { _G.summon_id = _id; _G.summon_t = 0; }
    else array_push(_G.summon_q, _id);
    return "";
}

/// @function legion_summon_instant(entry_id)
/// @description Summon without the 1 s channel (the Legion screen pauses the game, so it cannot channel).
/// @returns {String} "" or a refusal code of legion_summon_check
function legion_summon_instant(_id) {
    var _why = legion_summon_check(_id);
    if (_why != "") return _why;
    legion__summon_now(actor_player_hero(), legion_entry(_id));
    return "";
}

/// @function legion_summon_cancel()
function legion_summon_cancel() {
    var _G = global.__legion;
    _G.summon_id = -1;
    _G.summon_t = 0;
    _G.summon_q = [];
}

function legion__summon_step(_h, _dt) {
    var _G = global.__legion;
    if (_G.summon_id < 0) return;
    if ((_h.flags & ACTOR_F_STUNNED) != 0 || _h.state == ActorState.DODGE) { legion_summon_cancel(); return; }
    _G.summon_t += _dt;
    if (_G.summon_t + 0.0001 < _G.cfg.summon_s) return;
    var _id = _G.summon_id;
    _G.summon_id = -1;
    _G.summon_t = 0;
    if (legion_summon_check(_id) == "") legion__summon_now(_h, legion_entry(_id));
    while (_G.summon_id < 0 && array_length(_G.summon_q) > 0) {
        var _next = _G.summon_q[0];
        array_delete(_G.summon_q, 0, 1);
        if (legion_summon_check(_next) == "") _G.summon_id = _next;
    }
}

function legion__summon_now(_h, _e) {
    _e.state = "active";
    _e.calm = 0;
    legion__slots();
    var _ang = (_e[$ "id"] * 137) mod 360;
    var _x = _h.pos_x + lengthdir_x(global.__legion.cfg.summon_px, _ang);
    var _y = _h.pos_y + lengthdir_y(global.__legion.cfg.summon_px, _ang);
    var _a = legion__spawn(_e, _x, _y, true);
    if (_a == undefined) _a = legion__spawn(_e, _h.pos_x, _h.pos_y, true);
    if (_a == undefined) { _e.state = "stored"; return; }
    legion__touch();
    combat_fx_spawn_named("death_puff", _a.pos_x, _a.pos_y, 0, _a.map_id);
    evt_emit("legion_summoned", { entry_id: _e[$ "id"], tier_cost: legion_tier_cost(_e.tier), map_id: _h.map_id,
        pos: { x: _a.pos_x, y: _a.pos_y } });
}

// =====================================================================================
// Death (permadeath, hero death): one batch at the end of the frame's combat
// =====================================================================================

function legion__on_died(_p) {
    var _G = global.__legion;
    if (_p.aid == actor_player_aid()) { _G.hero_died = true; return; }
    var _i = legion__index_of_actor(_p.aid);
    if (_i < 0) return;
    var _cause = "";
    var _a = actor_get(_p.aid);
    if (_a != undefined && _a.cb != undefined) {
        var _k = actor_get(_a.cb.last_aid);
        if (_k != undefined && _k.def != undefined) _cause = T(_k.def.name_key);
        else _cause = string(_a.cb.last_src);
    }
    legion__queue_death(_G.entries[_i][$ "id"], _cause, _p.map_id);
}

function legion__queue_death(_id, _cause, _map) {
    var _Q = global.__legion.dead_q;
    for (var _i = 0; _i < array_length(_Q); _i++) if (_Q[_i].entry_id == _id) return;
    array_push(_Q, { entry_id: _id, cause: _cause, map_id: _map });
}

/// @function legion_resolve()
/// @description obj_game Step after combat_update: minion deaths first (permadeath + Hall record), then, if the hero
///              died, the survivors are stored. The event order within the frame does not matter.
function legion_resolve() {
    var _G = global.__legion;
    if (_G == undefined) return;
    var _Q = _G.dead_q;
    if (array_length(_Q) > 0) {
        _G.dead_q = [];
        for (var _i = 0; _i < array_length(_Q); _i++) legion__bury(_Q[_i]);
        legion__slots();
    }
    if (_G.hero_died) {
        _G.hero_died = false;
        legion_summon_cancel();
        _G.focus = -1;
        for (var _j = 0; _j < array_length(_G.entries); _j++)
            if (_G.entries[_j].state == "active") legion_store(_G.entries[_j][$ "id"]);
    }
}

function legion__bury(_d) {
    var _G = global.__legion;
    var _i = legion__index(_d.entry_id);
    if (_i < 0) return;
    var _e = _G.entries[_i];
    var _rec = { name: _e.name, species: _e.species, undead_def: _e.undead_def, level: _e.level, kills: _e.kills,
                 cause: _d.cause, date: clock_string(), map_id: _d.map_id };
    array_push(_G.hall, _rec);
    while (array_length(_G.hall) > _G.cfg.hall_cap) array_delete(_G.hall, 0, 1);
    array_delete(_G.entries, _i, 1);
    legion__touch();
    legion__limits_check();
    hud_feed(T("legion.msg.died", [_e.name]), "warn");
    evt_emit("minion_died", { entry_id: _d.entry_id, record: _rec });
}

// =====================================================================================
// Map changes
// =====================================================================================

/// Actives near the hero follow through the portal (the upkeep recreates them there); the others are stored.
function legion__on_map_leaving(_p) {
    var _G = global.__legion;
    var _h = actor_player_hero();
    if (_h == undefined) return;
    legion_summon_cancel();
    _G.focus = -1;
    for (var _i = 0; _i < array_length(_G.entries); _i++) {
        var _e = _G.entries[_i];
        if (_e.state != "active") continue;
        var _a = actor_get(_e.aid);
        if (_a == undefined || point_distance(_h.pos_x, _h.pos_y, _a.pos_x, _a.pos_y) > _G.cfg.portal_px) legion_store(_e[$ "id"]);
    }
}

function legion__on_map_entered(_p) {
    global.__legion.t = 59;          // upkeep on the next tick
}

// =====================================================================================
// Commands
// =====================================================================================

/// @function legion_command(command, [value], [entry_id])
/// @description command: stance (value = name; entry_id >= 0 sets that minion's override, "" clears it) | focus
///              (value = actor id, -1 clears) | hold (value = Bool) | recall | follow (0..2) | formation (name).
/// @returns {Bool} False if refused
function legion_command(_cmd, _v = undefined, _id = -1) {
    var _G = global.__legion;
    switch (_cmd) {
        case "stance":
            if (_id >= 0) {
                var _e = legion_entry(_id);
                if (_e == undefined || (_v != "" && array_get_index(legion_stances(), _v) < 0)) return false;
                _e.stance_override = _v;
            } else {
                if (array_get_index(legion_stances(), _v) < 0) return false;
                _G.set.stance = _v;
            }
            break;
        case "focus":
            _G.focus = _v;
            break;
        case "hold":
            _G.set.hold = (_v == true);
            legion__hold_here();
            break;
        case "recall":
            if (_G.recall_cd > 0) return false;
            var _h = actor_player_hero();
            if (_h == undefined) return false;
            _G.recall_cd = _G.cfg.recall_cd;
            _G.set.hold = false;
            _G.focus = -1;
            legion__recall(_h);
            break;
        case "follow":
            _G.set.follow = clamp(floor(_v), 0, 2);
            break;
        case "formation":
            if (array_get_index(legion_formations(), _v) < 0) return false;
            _G.set.formation = _v;
            break;
        default:
            return false;
    }
    legion__touch();
    evt_emit("legion_command", { command: _cmd, value: _v, entry_id: _id });
    return true;
}

function legion__hold_here() {
    var _E = global.__legion.entries;
    for (var _i = 0; _i < array_length(_E); _i++) {
        var _a = (_E[_i].state == "active") ? actor_get(_E[_i].aid) : undefined;
        var _m = (_a != undefined) ? ai_component(_a) : undefined;
        if (_m != undefined) { _m.hx = _a.pos_x; _m.hy = _a.pos_y; _m.target = -1; }
    }
}

function legion__recall(_h) {
    var _E = global.__legion.entries;
    for (var _i = 0; _i < array_length(_E); _i++) {
        var _a = (_E[_i].state == "active") ? actor_get(_E[_i].aid) : undefined;
        var _m = (_a != undefined && _a.alive) ? ai_component(_a) : undefined;
        if (_m == undefined) continue;
        _m.target = -1;
        if (point_distance(_a.pos_x, _a.pos_y, _h.pos_x, _h.pos_y) > global.__legion.cfg.recall_px) legion__teleport(_a, _m, _h);
    }
}

/// The actor to mark: the nearest non-friendly under the aim.
function legion__aim_target(_h) {
    var _x, _y, _r = 28;
    if (input_device_active() == InputDevice.KBM) {
        _x = render_mouse_world_x();
        _y = render_mouse_world_y() + 6;
    } else {
        _x = _h.pos_x + lengthdir_x(80, _h.aim_angle);
        _y = _h.pos_y + lengthdir_y(80, _h.aim_angle);
        _r = 64;
    }
    var _q = global.__legion.q;
    var _n = actor_query_radius(_h.map_id, _x, _y, _r, _q, ACTOR_KIND_ALL, _h.aid, true);
    var _best = -1, _bd = infinity;
    for (var _i = 0; _i < _n; _i++) {
        var _o = _q[_i];
        if (_o.kind == ActorKind.MINION || actor_relation(_h, _o) == ActorRel.FRIENDLY) continue;
        var _d = point_distance(_x, _y, _o.pos_x, _o.pos_y);
        if (_d < _bd) { _bd = _d; _best = _o.aid; }
    }
    return _best;
}

function legion__input(_h) {
    var _G = global.__legion;
    if (input_pressed("minion_stance")) {
        var _s = legion_stances();
        legion_command("stance", _s[(array_get_index(_s, _G.set.stance) + 1) mod array_length(_s)]);
        hud_feed(T("legion.msg.stance", [T("legion.stance." + _G.set.stance)]), "accent");
    }
    if (input_pressed("minion_focus")) {
        var _t = legion__aim_target(_h);
        legion_command("focus", _t);
        hud_feed(T((_t >= 0) ? "legion.msg.focus" : "legion.msg.focus_clear"), "accent");
    }
    if (input_pressed("minion_hold")) {
        legion_command("hold", !_G.set.hold);
        hud_feed(T(_G.set.hold ? "legion.msg.hold" : "legion.msg.follow"), "accent");
    }
    if (input_pressed("minion_recall")) {
        var _ok = legion_command("recall");
        hud_feed(T(_ok ? "legion.msg.recall" : "legion.msg.recall_wait"), _ok ? "accent" : "warn");
    }
    if (input_pressed("minion_distance")) {
        legion_command("follow", (_G.set.follow + 1) mod 3);
        hud_feed(T("legion.msg.distance", [T("legion.distance." + string(_G.set.follow))]), "accent");
    }
    if (input_pressed("minion_formation")) {
        var _f = legion_formations();
        legion_command("formation", _f[(array_get_index(_f, _G.set.formation) + 1) mod array_length(_f)]);
        hud_feed(T("legion.msg.formation", [T("legion.formation." + _G.set.formation)]), "accent");
    }
}

// =====================================================================================
// World markers: focus ring, summon channel, `legion debug`
// =====================================================================================

function legion__draw_world() {
    var _G = global.__legion;
    if (_G == undefined) return;
    var _h = actor_player_hero();
    if (_h == undefined) return;
    var _col = draw_get_colour(), _alpha = draw_get_alpha(), _ha = draw_get_halign();
    var _t = actor_get(_G.focus);
    if (_t != undefined && _t.alive) {
        draw_set_colour(c_red);
        draw_circle(_t.pos_x, _t.pos_y - 6, _t.hit_radius + 4, true);
    }
    if (_G.summon_id >= 0) {
        var _x = _h.pos_x - 10, _y = _h.pos_y - 30;
        render_rect(_x, _y, 20, 3, c_black, 0.7);
        render_rect(_x, _y, 20 * clamp(_G.summon_t / max(0.01, _G.cfg.summon_s), 0, 1), 3, c_aqua, 1);
    }
    // Step 55: the fallen's eyes glow (two pixels on the head; none seen from behind)
    for (var _g = 0; _g < array_length(_G.entries); _g++) {
        var _f = _G.entries[_g];
        if (_f.state != "active" || !is_struct(_f.origin) || _f.origin[$ "kind"] != "fallen") continue;
        var _b = actor_get(_f.aid);
        if (_b == undefined || !_b.alive || _b.facing == ActorFacing.UP) continue;
        var _ex = floor(_b.pos_x), _ey = floor(_b.pos_y) - 16;
        var _green = make_colour_rgb(122, 232, 140);
        if (_b.facing != ActorFacing.RIGHT) render_rect(_ex - 2, _ey, 1, 1, _green, 1);
        if (_b.facing != ActorFacing.LEFT) render_rect(_ex + 1, _ey, 1, 1, _green, 1);
    }
    if (_G.debug) {
        draw_set_alpha(0.35);
        draw_set_colour(c_aqua);
        draw_circle(_h.pos_x, _h.pos_y, legion_stance_leash(_G.set.stance, _G.cfg), true);
        draw_set_alpha(1);
        draw_set_colour(c_white);
        draw_set_halign(fa_center);
        for (var _i = 0; _i < array_length(_G.entries); _i++) {
            var _e = _G.entries[_i];
            var _a = (_e.state == "active") ? actor_get(_e.aid) : undefined;
            var _m = (_a != undefined) ? ai_component(_a) : undefined;
            if (_m == undefined) continue;
            draw_text_transformed(_a.pos_x, _a.pos_y - 30, string(_e[$ "id"]) + " " + ai_state_name(_m.state) + " "
                + legion_stance_of(_e) + ((_m.target >= 0) ? (" >" + string(_m.target)) : ""), 0.5, 0.5, 0);
        }
    }
    draw_set_colour(_col);
    draw_set_alpha(_alpha);
    draw_set_halign(_ha);
}
