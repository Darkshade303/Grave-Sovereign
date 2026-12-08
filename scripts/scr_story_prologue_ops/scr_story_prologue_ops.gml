// scr_story_prologue_ops (IDE folder Story) — Step 40: the scene ops of the prologue scripts. Registered by
// cut_ops_register (before the scripts compile). Same contract as scr_cut_ops; headless runs (selftests) never touch
// the hero, world, clock or screen. `extra: true` keeps them out of the Step 37 "test scenes use every op" check.
//   goto {map, at}            move world, hero and camera; the scene's spawned actors stay behind
//   card {text, s}            a centred text card
//   set_prop {at, prop}       place ("" = remove) a prop on the current map
//   pose {actor, anim}        hold a rig clip ("" releases it)
//   escort {actors, on}       they walk with the hero (the slot "haldane" leads)
//   throwers {actors, on}     they pelt the hero (scr_story_pelting)
//   jeer {actors}             one of them shouts
//   road_walk {stop, speed}   walk the hero along march_stop_<stop>_1..
//   warp {day, hm}            clock forward to day (counted from the prologue's first) at hm
//   grudge {entry} · trait · injure
//   throwers {..., gauntlet}  Step 41: the Mournvale damage numbers (more ops: header of scr_story_gauntlet)

/// @function story_prologue_ops_register()
function story_prologue_ops_register() {
    // a scene's free part must not take control back while a line is still on screen
    story_expr_register("talking", 0, 0, function(_a) { return dlg_active() != undefined; });
    cut_op_register("goto", { extra: true, mutates: true, args: { map: ["string", true, ""], at: ["pos", true, ""] },
        start: story_prologue__op_goto,
        update: function(R, trk, c, st) { return !world_job_active() && !world_maps_busy(); },
        skip: function(R, trk, c, st) { if (!st.begun) story_prologue__op_goto(R, trk, c, st); return true; } });
    cut_op_register("card", { extra: true, args: { text: ["string", true, ""], s: ["number", false, 4] },
        start: story_prologue__op_card,
        update: function(R, trk, c, st) { if (st.t < c.a.s) return false; story_prologue__card_close(st); return true; },
        skip: function(R, trk, c, st) { story_prologue__card_close(st); return true; } });
    cut_op_register("set_prop", { extra: true, mutates: true, args: { at: ["pos", true, ""], prop: ["string", false, ""] },
        start: story_prologue__op_prop, skip: story_prologue__op_prop });
    cut_op_register("pose", { extra: true, args: { actor: ["ref", true, ""], anim: ["string", false, ""] },
        start: story_prologue__op_pose, skip: story_prologue__op_pose });
    cut_op_register("escort", { extra: true, args: { actors: ["array", true, []], on: ["bool", false, true] },
        start: story_prologue__op_escort, skip: story_prologue__op_escort });
    story_gauntlet_ops_register();          // Step 41
    story_raid_ops_register();
    story_tutorial_ops_register();
    cut_op_register("throwers", { extra: true, args: { actors: ["array", true, []], on: ["bool", false, true], gauntlet: ["bool", false, false] },
        start: story_prologue__op_throwers, skip: story_prologue__op_throwers });
    cut_op_register("jeer", { extra: true, args: { actors: ["array", true, []] },
        start: story_prologue__op_jeer, skip: cut_op__nothing });
    cut_op_register("road_walk", { extra: true, args: { stop: ["number", true, 1], speed: ["number", false, 28] },
        start: story_prologue__op_road_begin, update: story_prologue__op_road_update, skip: story_prologue__op_road_skip });
    cut_op_register("warp", { extra: true, mutates: true, args: { day: ["number", true, 0], hm: ["string", true, ""] },
        start: story_prologue__op_warp,
        update: function(R, trk, c, st) { return !clock_warp_active(); },
        skip: story_prologue__op_warp_skip });
    cut_op_register("grudge", { extra: true, mutates: true, args: { entry: ["string", true, ""] },
        start: function(R, trk, c, st) { story_grudge_add(c.a.entry); return true; },
        skip: function(R, trk, c, st) { story_grudge_add(c.a.entry); return true; } });
    cut_op_register("trait", { extra: true, mutates: true, args: {},
        start: function(R, trk, c, st) { story_prologue__take_trait(R.headless); return true; },
        skip: function(R, trk, c, st) { story_prologue__take_trait(R.headless); return true; } });
    cut_op_register("injure", { extra: true, mutates: true, args: {},
        start: function(R, trk, c, st) { story_prologue__injure(R.headless); return true; },
        skip: function(R, trk, c, st) { story_prologue__injure(R.headless); return true; } });
}

/// Moves world, hero and camera. Returns true when a chunk warm-up job started.
function story_prologue__place(_map, _px, _py, _facing, _skipping) {
    var _h = actor_player_hero();
    if (_h == undefined) return false;
    if (_map != world_maps_current_id()) {
        nav_map_leaving();                      // map_leaving itself would end the running scene
        if (_map == "overworld") world_maps_set_return(_px, _py, _facing);
        var _why = world_maps_switch_now(_map);
        if (_why != "") {
            log_warn("prologue", "cannot enter " + _map + ": " + _why);
            return false;
        }
    }
    var _job = false;
    if (_map == "overworld" && !map_chunk_resident(world_maps_map(), floor(_px / CHUNK_PX), floor(_py / CHUNK_PX))) {
        if (_skipping) global.__prologue.warm = true;       // a skip runs many ops at once: warm up afterwards
        else _job = world_teleport(_px / TILE, _py / TILE) == "";
    }
    if (_h.map_id != _map) actor_set_map(_h, _map, _px, _py);
    else actor_set_pos(_h, _px, _py);
    _h.vel_x = 0;
    _h.vel_y = 0;
    var _f = cut__facing_from_name(_facing);
    if (_f >= 0) _h.facing = _f;
    world_set_focus(_px, _py, (_f >= 0) ? _facing : "down");
    cut_view_cam_release();
    cam_snap(_px, _py);
    return _job;
}

/// A new place: the scene's own actors stay behind.
function story_prologue__op_goto(R, trk, c, st) {
    story_prologue__clear_scene();
    for (var _i = array_length(R.slots) - 1; _i >= 0; _i--) {
        var _e = R.cast[$ R.slots[_i]];
        if (!_e.spawned || _e.keep || _e.aid < 0) continue;
        var _a = actor_get(_e.aid);
        if (_a != undefined) actor_destroy(_a);
        _e.aid = -1;
    }
    R.marker_map = c.a.map;
    if (!cut_pos(R, c.a.at, st)) {
        cut__missing(R, c, "position '" + c.a.at + "'");
        return true;
    }
    if (R.headless) {                       // selftests: the stand-in hero travels too, or later walks never arrive
        var _h = cut_actor(R, "$hero");
        if (_h != undefined) actor_set_pos(_h, st.px, st.py);
        return true;
    }
    R.map_id = c.a.map;
    return !story_prologue__place(c.a.map, st.px, st.py, cut__marker_facing(R, c.a.at), R.skipping);
}

function story_prologue__op_card(R, trk, c, st) {
    st.token = -1;
    if (R.headless) return true;
    var _S = global.__prologue;
    _S.card_token += 1;
    st.token = _S.card_token;
    _S.card = { run: ui_text_build(dlg_text(c.a.text), FontSize.TITLE, min(460, render_gui_w() - 48)), token: st.token };
    return c.a.s <= 0;
}

function story_prologue__card_close(st) {
    var _S = global.__prologue;
    var _t = st[$ "token"];
    if (_t != undefined && _S.card != undefined && _S.card.token == _t) _S.card = undefined;
}

function story_prologue__op_prop(R, trk, c, st) {
    if (R.headless || R.map_id != world_maps_current_id()) return true;
    if (!cut_pos(R, c.a.at, st)) {
        cut__missing(R, c, "position '" + c.a.at + "'");
        return true;
    }
    var _id = (c.a.prop == "") ? 0 : map_prop_id(c.a.prop);
    map_set_object(world_maps_map(), floor(st.px / TILE), floor(st.py / TILE), _id);
    return true;
}

function story_prologue__op_pose(R, trk, c, st) {
    if (R.headless) return true;
    var _a = cut_actor(R, c.a.actor);
    if (_a == undefined || !_a.def.layered) return true;
    cut__take(R, _a);
    _a.clip_ovr = (c.a.anim == "") ? -1 : anim_clip(_a.def.rig, c.a.anim);
    return true;
}

function story_prologue__op_escort(R, trk, c, st) {
    if (R.headless) return true;
    var _S = global.__prologue;
    _S.escort = [];
    if (!c.a.on) return true;
    static _off = [[18, 0], [30, -8], [30, 8]];     // [px behind the prisoner, px to the side]
    _S.trail = [];
    var _g = 0;
    for (var _i = 0; _i < array_length(c.a.actors); _i++) {
        var _a = cut_actor(R, c.a.actors[_i]);
        if (_a == undefined) continue;
        var _lead = (c.a.actors[_i] == "haldane");
        var _o = _off[_g mod array_length(_off)];
        if (!_lead) _g += 1;
        array_push(_S.escort, { aid: _a.aid, lead: _lead, back: _o[0], side: _o[1] });
    }
    var _h = actor_player_hero();
    if (_h != undefined) {
        _S.dir_x = (_h.facing == ActorFacing.RIGHT) ? 1 : ((_h.facing == ActorFacing.LEFT) ? -1 : 0);
        _S.dir_y = (_h.facing == ActorFacing.DOWN) ? 1 : ((_h.facing == ActorFacing.UP) ? -1 : 0);
    }
    return true;
}

function story_prologue__op_throwers(R, trk, c, st) {
    if (R.headless) return true;
    if (!c.a.on) {
        story_pelt_clear();
        return true;
    }
    story_pelt_gauntlet(c.a.gauntlet);
    for (var _i = 0; _i < array_length(c.a.actors); _i++) {
        var _a = cut_actor(R, c.a.actors[_i]);
        if (_a != undefined) story_pelt_add(_a.aid);
    }
    return true;
}

function story_prologue__op_jeer(R, trk, c, st) {
    if (R.headless) return true;
    var _ids = [];
    for (var _i = 0; _i < array_length(c.a.actors); _i++) {
        var _a = cut_actor(R, c.a.actors[_i]);
        if (_a != undefined) array_push(_ids, _a.aid);
    }
    story_pelt_jeer(_ids);
    return true;
}

/// Next waypoint march_stop_<stop>_<i> into st; false after the last one.
function story_prologue__road_next(R, c, st) {
    st.i += 1;
    st.best = infinity;
    st.stuck = 0;
    return cut_pos(R, "marker:march_stop_" + string(c.a.stop) + "_" + string(st.i), st);
}

function story_prologue__op_road_begin(R, trk, c, st) {
    st.i = 0;
    if (R.headless) return true;
    var _h = cut_actor(R, "$hero");
    if (_h == undefined) return true;
    cut__take(R, _h);
    return !story_prologue__road_next(R, c, st);
}

function story_prologue__op_road_update(R, trk, c, st) {
    var _h = cut_actor(R, "$hero");
    if (_h == undefined) return true;
    var _d = point_distance(_h.pos_x, _h.pos_y, st.px, st.py);
    if (_d < st.best - 0.1) { st.best = _d; st.stuck = 0; }
    else st.stuck += DT;
    if (_d <= 4 || st.stuck >= CUT_STUCK_S) {
        if (st.stuck >= CUT_STUCK_S) actor_set_pos(_h, st.px, st.py);
        if (story_prologue__road_next(R, c, st)) return false;
        _h.vel_x = 0;
        _h.vel_y = 0;
        return true;
    }
    _h.vel_x = (st.px - _h.pos_x) / _d * c.a.speed;
    _h.vel_y = (st.py - _h.pos_y) / _d * c.a.speed;
    _h.facing = cut__facing_to(_h.vel_x, _h.vel_y);
    return false;
}

/// The next `goto` places the hero; only the walking stops.
function story_prologue__op_road_skip(R, trk, c, st) {
    if (R.headless) return true;
    var _h = cut_actor(R, "$hero");
    if (_h != undefined) {
        _h.vel_x = 0;
        _h.vel_y = 0;
    }
    return true;
}

/// Minutes from now to day0 + day at hm (0 when already past).
function story_prologue__warp_left(c) {
    var _t = (story_var_get("prologue.day0") + c.a.day) * CLOCK_DAY + clock_parse_hm(c.a.hm, 720);
    return max(0, _t - clock_total());
}

function story_prologue__op_warp(R, trk, c, st) {
    if (R.headless) return true;
    var _m = story_prologue__warp_left(c);
    if (_m <= 0) return true;
    if (R.skipping) {
        sim_catch_up_now(_m, "march");
        return true;
    }
    return !sim_catch_up(_m, "march");
}

function story_prologue__op_warp_skip(R, trk, c, st) {
    if (R.headless) return true;
    if (st.begun) sim_catch_up_cancel();
    var _m = story_prologue__warp_left(c);
    if (_m > 0) sim_catch_up_now(_m, "march");
    return true;
}
