// scr_cut_ops (IDE folder Story) — Step 37: the built-in ops. Each has start (returns true when already finished),
// update (true when finished) and skip (applies the end state; returns false only to stop a skip). R = CutsceneRun,
// trk = track, c = compiled command (args in c.a), st = this execution's state struct (st.begun once start ran).
// R.headless (selftests): no camera, weather, clock, autosave or sound effects; walking and waits resolve by themselves.

#macro CUT_SAY_AUTO_S    1.5      // extra seconds a line stays when nobody can press accept
#macro CUT_STUCK_S       1.5      // a walker that makes no progress this long is placed at its goal

/// @function cut_ops_register()
/// @description Boot (cut_init).
function cut_ops_register() {
    // ---- actors ---------------------------------------------------------------------------------------------
    cut_op_register("wait", { args: { s: ["number", true, 0] },
        start: function(R, trk, c, st) { return c.a.s <= 0; },
        update: function(R, trk, c, st) { return st.t >= c.a.s; },
        skip: cut_op__nothing });
    cut_op_register("move_actor", { args: { actor: ["ref", true, ""], to: ["pos", true, ""], speed: ["number", false, 40], path: ["bool", false, true] },
        start: cut_op__move_begin, update: cut_op__move_update, skip: cut_op__move_skip });
    cut_op_register("face", { args: { actor: ["ref", true, ""], to: ["string", true, "down"] },
        start: cut_op__face, skip: cut_op__face });
    cut_op_register("play_anim", { args: { actor: ["ref", true, ""], anim: ["string", true, ""], s: ["number", false, 1] },
        start: cut_op__anim_begin,
        update: function(R, trk, c, st) { if (st.t < c.a.s) return false; cut_op__anim_end(R, c); return true; },
        skip: function(R, trk, c, st) { cut_op__anim_end(R, c); return true; } });
    cut_op_register("spawn", { mutates: true,
        args: { slot: ["string", true, ""], def: ["string", true, ""], at: ["pos", true, ""], facing: ["string", false, ""], keep: ["bool", false, false], ai: ["bool", false, false] },
        start: cut_op__spawn, skip: cut_op__spawn });
    cut_op_register("despawn", { mutates: true, args: { actor: ["ref", true, ""] }, start: cut_op__despawn, skip: cut_op__despawn });
    // ---- dialogue -------------------------------------------------------------------------------------------
    cut_op_register("say", { args: { speaker: ["string", false, ""], text: ["string", true, ""], emote: ["string", false, ""] },
        start: cut_op__say_begin, update: cut_op__say_update,
        skip: function(R, trk, c, st) { if (st.begun && st.token >= 0) cut_view_say_close(st.token); return true; } });
    cut_op_register("choice", { args: { options: ["array", true, []], "default": ["number", false, 0] },
        start: cut_op__choice_begin, update: cut_op__choice_update, skip: cut_op__choice_skip });
    cut_op_register("dialogue", { mutates: true, args: { set: ["string", true, ""], node: ["string", false, ""], npc: ["ref", false, ""] },
        start: cut_op__dialogue_begin,
        update: function(R, trk, c, st) { return dlg_active() != st.conv; },
        skip: cut_op__dialogue_skip });
    // ---- presentation ---------------------------------------------------------------------------------------
    cut_op_register("camera", { args: { mode: ["string", true, "pan"], to: ["pos", false, ""], actor: ["ref", false, "$hero"], s: ["number", false, 0], zoom: ["number", false, 1], amount: ["number", false, 0.5] },
        start: cut_op__camera_begin,
        update: function(R, trk, c, st) { return st.t >= c.a.s; },
        skip: function(R, trk, c, st) { cut_op__camera_apply(R, c, 0); return true; } });
    cut_op_register("fade", { args: { to: ["number", true, 1], s: ["number", false, 0.5] },
        start: function(R, trk, c, st) { if (cut_op__shows(R)) cut_view_fade(c.a.to, c.a.s); return c.a.s <= 0; },
        update: function(R, trk, c, st) { return st.t >= c.a.s; },
        skip: function(R, trk, c, st) { if (cut_op__shows(R)) cut_view_fade(c.a.to, 0); return true; } });
    cut_op_register("letterbox", { args: { on: ["bool", true, true] },
        start: function(R, trk, c, st) { R.letterbox = c.a.on; return R.headless; },
        update: function(R, trk, c, st) { return st.t >= CUT_LB_SLIDE_S; },
        skip: function(R, trk, c, st) { R.letterbox = c.a.on; return true; } });
    cut_op_register("weather", { args: { state: ["string", true, "auto"] }, start: cut_op__weather, skip: cut_op__weather });
    cut_op_register("time", { mutates: true, args: { hm: ["string", false, ""], add_minutes: ["number", false, 0] }, start: cut_op__time, skip: cut_op__time });
    // ---- audio hooks until Step 78 --------------------------------------------------------------------------
    cut_op_register("sfx", { args: { name: ["string", true, ""] },
        start: function(R, trk, c, st) { cut_op__audio("cut_sfx", c.a.name); return true; }, skip: cut_op__nothing });
    cut_op_register("music", { args: { name: ["string", true, ""] },
        start: function(R, trk, c, st) { cut_op__audio("cut_music", c.a.name); return true; },
        skip: function(R, trk, c, st) { cut_op__audio("cut_music", c.a.name); return true; } });
    // ---- state ----------------------------------------------------------------------------------------------
    cut_op_register("set_flag", { mutates: true, args: { key: ["string", true, ""], value: ["any", false, true] }, start: cut_op__set_flag, skip: cut_op__set_flag });
    cut_op_register("set_var", { mutates: true, args: { key: ["string", true, ""], value: ["any", false, 0], expr: ["expr", false, ""] }, start: cut_op__set_var, skip: cut_op__set_var });
    cut_op_register("give_item", { mutates: true, args: { item: ["string", true, ""], count: ["number", false, 1] }, start: cut_op__give, skip: cut_op__give });
    cut_op_register("take_item", { mutates: true, args: { item: ["string", true, ""], count: ["number", false, 1] }, start: cut_op__take_item, skip: cut_op__take_item });
    cut_op_register("start_quest", { mutates: true, args: { quest: ["string", true, ""] }, start: cut_op__quest, skip: cut_op__quest });
    // ---- flow -----------------------------------------------------------------------------------------------
    cut_op_register("branch", { args: { "if": ["expr", true, ""], "then": ["cmds", false, []], "else": ["cmds", false, []] },
        start: cut_op__branch, skip: cut_op__branch });
    cut_op_register("parallel", { args: { tracks: ["array", true, []], join: ["string", false, "all"] },
        start: cut_op__parallel_begin, update: cut_op__parallel_update, skip: cut_op__parallel_skip });
    cut_op_register("call", { args: { script: ["string", true, ""], args: ["struct", false, {}] }, start: cut_op__call, skip: cut_op__call });
    cut_op_register("checkpoint", { args: { autosave: ["bool", false, false] },                  // the checkpoint is named by the command id
        start: function(R, trk, c, st) { cut__checkpoint(R, c.cid, c.a.autosave); return true; },
        skip: function(R, trk, c, st) { cut__checkpoint(R, c.cid, false); return true; } });
    cut_op_register("end", { args: {},
        start: function(R, trk, c, st) { R.finished = true; return true; },
        skip: function(R, trk, c, st) { R.finished = true; return true; } });
    // ---- interactive ----------------------------------------------------------------------------------------
    cut_op_register("wait_reach", { interactive: true,
        args: { actor: ["ref", false, "$hero"], marker: ["pos", true, ""], radius: ["number", false, 1.5], hint: ["string", false, ""], skippable: ["bool", false, true] },
        start: cut_op__reach_begin, update: cut_op__reach_update, skip: cut_op__reach_skip });
    cut_op_register("wait_defeat", { interactive: true,
        args: { targets: ["array", true, []], hint: ["string", false, ""], skippable: ["bool", false, true] },
        start: function(R, trk, c, st) { return cut_op__defeated(R, c); },
        update: cut_op__defeat_update, skip: cut_op__defeat_skip });
    cut_op_register("wait_until", { interactive: true,
        args: { cond: ["expr", true, ""], hint: ["string", false, ""], timeout: ["number", false, 0], on_timeout: ["cmds", false, []], skippable: ["bool", false, true], must_play: ["bool", false, false] },
        start: function(R, trk, c, st) { return story_expr_test(c.a.cond, cut__vars(R, trk), c.label); },
        update: cut_op__until_update, skip: cut_op__nothing });
    story_prologue_ops_register();          // Step 40: goto, card, escort, ... (scr_story_prologue_ops)
}

function cut_op__nothing(R, trk, c, st) { return true; }

/// Camera / fade / screen effects belong to the locking, visible run only.
function cut_op__shows(R) { return R.locking && !R.headless; }

// =====================================================================================
// Actors
// =====================================================================================

function cut_op__move_goal(R, c, st) {
    var _a = cut_actor(R, c.a.actor);
    if (_a == undefined) return cut__missing(R, c, "actor '" + c.a.actor + "'");
    if (!cut_pos(R, c.a.to, st)) return cut__missing(R, c, "position '" + c.a.to + "'");
    st.aid = _a.aid;
    return _a;
}

function cut_op__move_begin(R, trk, c, st) {
    var _a = cut_op__move_goal(R, c, st);
    if (_a == undefined) return true;
    cut__take(R, _a);
    st.gx = st.px; st.gy = st.py;
    st.nav = -1; st.pts = []; st.i = 0; st.best = infinity; st.stuck = 0;
    if (c.a.path && !R.headless && _a.map_id == world_maps_current_id())
        st.nav = nav_submit_px(_a.pos_x, _a.pos_y, st.gx, st.gy, { map: world_maps_map(), owner: CUT_OWNER, priority: 0, radius: _a.radius, near: true });
    return false;
}

function cut_op__move_update(R, trk, c, st) {
    var _a = actor_get(st.aid);
    if (_a == undefined || !_a.alive) { cut__missing(R, c, "actor '" + c.a.actor + "' (gone)"); return true; }
    var _tx = st.gx, _ty = st.gy;
    if (st.nav >= 0) {
        if (!nav_finished(st.nav)) return false;                // the path arrives within a few frames
        var _s = nav_status(st.nav);
        var _n = (_s == NavStatus.DONE || _s == NavStatus.PARTIAL) ? nav_result_count(st.nav) : 0;
        // copy the waypoints: nav reclaims requests that are held for long
        for (var _w = 0; _w < _n; _w++) array_push(st.pts, nav_result_x(st.nav, _w), nav_result_y(st.nav, _w));
        nav_release(st.nav);
        st.nav = -1;
    }
    var _left = array_length(st.pts) div 2;
    if (st.i < _left) { _tx = st.pts[st.i * 2]; _ty = st.pts[st.i * 2 + 1]; }
    var _d = point_distance(_a.pos_x, _a.pos_y, _tx, _ty);
    if (_d <= max(3, c.a.speed * DT)) {
        if (st.i < _left) { st.i += 1; st.best = infinity; return false; }
        cut_op__move_end(R, c, st);
        return true;
    }
    if (_d < st.best - 0.1) { st.best = _d; st.stuck = 0; }
    else {
        st.stuck += DT;
        if (st.stuck >= CUT_STUCK_S) {
            log_warn("cut", c.label + ": " + c.a.actor + " is stuck - placed at the goal");
            cut_op__move_end(R, c, st);
            return true;
        }
    }
    var _vx = (_tx - _a.pos_x) / _d, _vy = (_ty - _a.pos_y) / _d;
    if (R.headless) actor_set_pos(_a, _a.pos_x + _vx * min(_d, c.a.speed * DT), _a.pos_y + _vy * min(_d, c.a.speed * DT));
    else {
        _a.vel_x = _vx * c.a.speed;
        _a.vel_y = _vy * c.a.speed;
        if (_a.face_ctl) _a.facing = cut__facing_to(_vx, _vy);
    }
    return false;
}

/// The one end state of a walk: standing exactly on the goal.
function cut_op__move_end(R, c, st) {
    var _a = actor_get(st.aid);
    if (st.nav >= 0) { nav_release(st.nav); st.nav = -1; }
    if (_a == undefined) return;
    _a.vel_x = 0;
    _a.vel_y = 0;
    actor_set_pos(_a, st.gx, st.gy);
}

function cut_op__move_skip(R, trk, c, st) {
    if (!st.begun) {
        var _a = cut_op__move_goal(R, c, st);
        if (_a == undefined) return true;
        cut__take(R, _a);
        st.gx = st.px; st.gy = st.py; st.nav = -1;
    }
    if (st[$ "aid"] != undefined) cut_op__move_end(R, c, st);
    return true;
}

function cut_op__face(R, trk, c, st) {
    var _a = cut_actor(R, c.a.actor);
    if (_a == undefined) { cut__missing(R, c, "actor '" + c.a.actor + "'"); return true; }
    var _f = cut__facing_from_name(c.a.to);
    if (_f < 0) {
        var _t = cut_actor(R, c.a.to);
        if (_t != undefined) _f = cut__facing_to(_t.pos_x - _a.pos_x, _t.pos_y - _a.pos_y);
        else if (cut_pos(R, c.a.to, st)) _f = cut__facing_to(st.px - _a.pos_x, st.py - _a.pos_y);
        else { cut__missing(R, c, "facing target '" + c.a.to + "'"); return true; }
    }
    cut__take(R, _a);
    _a.facing = _f;
    return true;
}

function cut_op__anim_begin(R, trk, c, st) {
    var _a = cut_actor(R, c.a.actor);
    if (_a == undefined) { cut__missing(R, c, "actor '" + c.a.actor + "'"); return true; }
    cut__take(R, _a);
    if (_a.def.layered) {
        var _ci = anim_clip(_a.def.rig, c.a.anim);
        if (_ci >= 0) _a.clip_ovr = _ci;
        else log_warn("cut", c.label + ": rig " + _a.def.rig + " has no clip '" + c.a.anim + "'");
    }
    return false;
}

function cut_op__anim_end(R, c) {
    var _a = cut_actor(R, c.a.actor);
    if (_a != undefined) _a.clip_ovr = -1;
}

function cut_op__spawn(R, trk, c, st) {
    if (!cut_pos(R, c.a.at, st)) { cut__missing(R, c, "position '" + c.a.at + "'"); return true; }
    if (cut__spawn(R, c.a.slot, c.a.def, st.px, st.py, c.a.facing, c.a.keep, c.a.ai) == undefined)
        cut__missing(R, c, "actor def '" + c.a.def + "'");
    return true;
}

function cut_op__despawn(R, trk, c, st) {
    var _a = cut_actor(R, c.a.actor);
    if (_a == undefined) return true;                       // already gone: that is the end state
    if (_a.kind == ActorKind.PLAYER) { log_warn("cut", c.label + ": the hero cannot be despawned"); return true; }
    actor_destroy(_a);
    var _e = R.cast[$ c.a.actor];
    if (_e != undefined) _e.aid = -1;
    return true;
}

// =====================================================================================
// Dialogue
// =====================================================================================

/// Name shown on the plate: an actor ref gives the actor's name, anything else is a text key.
function cut_op__speaker(R, _ref) {
    if (_ref == "") return "";
    if (_ref == "$hero" && !R.headless) {
        var _n = actor_player_name();
        return (_n != "") ? _n : T("actor.hero");
    }
    var _a = cut_actor(R, _ref);
    if (_a != undefined) {
        var _key = data_get(data_row("actor_defs", _a.def_id), "name_key", "");
        return (_key != "") ? T(_key) : _a.def_id;
    }
    return T(_ref);
}

function cut_op__say_begin(R, trk, c, st) {
    var _text = dlg_text(c.a.text);
    st.auto_s = string_length(_text) / CUT_TYPE_CPS + CUT_SAY_AUTO_S;
    // an ambient line never replaces the one of the locking scene
    var _quiet = R.headless || (!R.locking && (cut_active() != undefined || dlg_active() != undefined));
    st.token = _quiet ? -1 : cut_view_say(cut_op__speaker(R, c.a.speaker), _text, c.a.emote);
    return false;
}

function cut_op__say_update(R, trk, c, st) {
    if (R.headless) return true;
    if (st.token < 0) return st.t >= st.auto_s;
    if (cut_view_say_done(st.token)) return true;
    // nobody can press accept (ambient run, or another track handed control to the player): move on by time
    if ((!R.locking || R.interactive) && st.t >= st.auto_s) { cut_view_say_close(st.token); return true; }
    return false;
}

// Step 38: a dialogue graph inside a scene. The executor keeps running while it is open.
function cut_op__dialogue_open(R, c, _headless) {
    var _a = (c.a.npc == "") ? undefined : cut_actor(R, c.a.npc);
    return dlg_start(c.a.set, { npc: (_a == undefined) ? -1 : _a.aid, node: c.a.node, source: "cut", headless: _headless, undo: R.undo });
}

function cut_op__dialogue_begin(R, trk, c, st) {
    var _unattended = R.headless || !R.locking;
    st.conv = cut_op__dialogue_open(R, c, _unattended);
    if (st.conv == undefined) return true;
    if (_unattended) { dlg_run_through(st.conv); return true; }
    return false;
}

function cut_op__dialogue_skip(R, trk, c, st) {
    var _conv = st.begun ? st[$ "conv"] : cut_op__dialogue_open(R, c, true);
    if (_conv != undefined) dlg_run_through(_conv);
    return true;
}

/// Indices of the options whose condition holds.
function cut_op__choice_open(R, trk, c) {
    var _out = [];
    var _o = c.a.options;
    for (var _i = 0; _i < array_length(_o); _i++) if (story_expr_test(_o[_i].cond, cut__vars(R, trk), c.label)) array_push(_out, _i);
    return _out;
}

function cut_op__choice_take(R, trk, c, _index) {
    cut__vars(R, trk)[$ "choice"] = _index;
    cut__push(trk, c.a.options[_index].run, cut__vars(R, trk));
}

/// The option a skip (or an unattended run) takes: `default` if available, else the first available one.
function cut_op__choice_default(R, trk, c) {
    var _open = cut_op__choice_open(R, trk, c);
    if (array_length(_open) == 0) return -1;
    var _want = (R.auto_choice >= 0) ? R.auto_choice : c.a[$ "default"];
    return array_contains(_open, _want) ? _want : _open[0];
}

function cut_op__choice_begin(R, trk, c, st) {
    st.open = cut_op__choice_open(R, trk, c);
    if (array_length(st.open) == 0) { log_warn("cut", c.label + ": no option is available"); return true; }
    if (R.headless || !R.locking) { cut_op__choice_take(R, trk, c, cut_op__choice_default(R, trk, c)); return true; }
    var _texts = [];
    for (var _i = 0; _i < array_length(st.open); _i++) array_push(_texts, dlg_text(c.a.options[st.open[_i]].text));
    st.token = cut_view_choice(_texts);
    return false;
}

function cut_op__choice_update(R, trk, c, st) {
    var _pick = cut_view_choice_result(st.token);
    if (_pick < 0) return false;
    cut_op__choice_take(R, trk, c, st.open[_pick]);
    return true;
}

function cut_op__choice_skip(R, trk, c, st) {
    if (st.begun && st[$ "token"] != undefined) cut_view_say_close(st.token);
    var _i = cut_op__choice_default(R, trk, c);
    if (_i >= 0) cut_op__choice_take(R, trk, c, _i);
    return true;
}

// =====================================================================================
// Presentation + audio hooks
// =====================================================================================

function cut_op__camera_apply(R, c, _s) {
    if (!cut_op__shows(R)) return;
    switch (c.a.mode) {
        case "pan": {
            var _p = { px: 0, py: 0 };
            if (cut_pos(R, c.a.to, _p)) cut_view_cam_pan(_p.px, _p.py, _s);
            else cut__missing(R, c, "position '" + c.a.to + "'");
            break;
        }
        case "zoom": cut_view_cam_zoom(c.a.zoom); break;
        case "shake": if (_s > 0 || c.a.s <= 0) cam_shake(c.a.amount); break;
        case "follow": {
            var _a = cut_actor(R, c.a.actor);
            if (_a != undefined) cut_view_cam_follow(_a.aid);
            else cut__missing(R, c, "actor '" + c.a.actor + "'");
            break;
        }
    }
}

function cut_op__camera_begin(R, trk, c, st) {
    cut_op__camera_apply(R, c, c.a.s);
    return R.headless || c.a.s <= 0;
}

/// Weather is a forced override until the script says "auto" again (it is not saved).
function cut_op__weather(R, trk, c, st) {
    if (R.headless) return true;
    if (c.a.state == "auto") { weather_clear_force(); return true; }
    static _names = ["clear", "cloudy", "rain", "storm", "fog", "snow", "ash"];
    var _i = array_get_index(_names, c.a.state);
    if (_i < 0) log_warn("cut", c.label + ": unknown weather '" + c.a.state + "'");
    else weather_set_force(_i);
    return true;
}

function cut_op__time(R, trk, c, st) {
    if (R.headless) return true;
    if (c.a.hm != "") {
        var _m = clock_parse_hm(c.a.hm, -1);
        if (_m < 0) { log_warn("cut", c.label + ": time must be HH:MM"); return true; }
        clock_add(clock_minutes_until_hm(_m div 60, _m mod 60));
    } else clock_add(c.a.add_minutes);
    return true;
}

function cut_op__audio(_event, _name) {
    log_info("cut", _event + " '" + _name + "' (no audio until Step 78)");        // TODO(step-78)
    var _p = evt_scratch();
    _p.name = _name;
    evt_emit(_event, _p);
}

// =====================================================================================
// State
// =====================================================================================

// Step 38: thin wrappers over the shared effect registry (scr_story_effects); behaviour unchanged.
function cut_op__set_flag(R, trk, c, st) {
    story_effect_run({ type: "flag", key: c.a.key, value: c.a.value }, story_effect_ctx(c.label, undefined, R.undo));
    return true;
}

/// key "$name" writes a run variable; any other key a saved story variable.
function cut_op__set_var(R, trk, c, st) {
    story_effect_run({ type: "var", key: c.a.key, value: c.a.value, expr: c.a.expr }, story_effect_ctx(c.label, cut__vars(R, trk), R.undo));
    return true;
}

/// Gives n of an item into the backpack (the rest drops at the hero's feet). Returns the number given.
function cut__give_items(_item, _n) {
    var _left = _n;
    while (_left > 0) {
        var _s = item_create(_item, _left);
        if (_s == undefined) break;
        _left -= _s.count;
        inv_give(_s);
    }
    return _n - _left;
}

function cut_op__give(R, trk, c, st) {
    if (!story_effect_run({ type: "give_item", item: c.a.item, count: c.a.count }, story_effect_ctx(c.label, undefined, R.undo)))
        cut__missing(R, c, "item '" + c.a.item + "'");
    return true;
}

function cut_op__take_item(R, trk, c, st) {
    story_effect_run({ type: "take_item", item: c.a.item, count: c.a.count }, story_effect_ctx(c.label, undefined, R.undo));
    return true;
}

function cut_op__quest(R, trk, c, st) {
    cut_quest_request(c.a.quest);
    return true;
}

// =====================================================================================
// Flow
// =====================================================================================

function cut_op__branch(R, trk, c, st) {
    var _yes = story_expr_test(c.a[$ "if"], cut__vars(R, trk), c.label);
    cut__push(trk, _yes ? c.a[$ "then"] : c.a[$ "else"], cut__vars(R, trk));
    return true;
}

function cut_op__parallel_make(R, trk, c, st) {
    var _l = c.a.tracks;
    st.kids = array_create(array_length(_l), undefined);
    for (var _i = 0; _i < array_length(_l); _i++) {
        var _list = _l[_i];
        if (!is_array(_list)) _list = data_get(trk.frames[array_length(trk.frames) - 1].script.tracks, _list.late, []);
        st.kids[_i] = cut__track_create(_list, cut__vars(R, trk), trk.frames[array_length(trk.frames) - 1].script);
    }
}

function cut_op__parallel_begin(R, trk, c, st) {
    cut_op__parallel_make(R, trk, c, st);
    return false;
}

function cut_op__parallel_update(R, trk, c, st) {
    var _done = 0;
    var _k = st.kids;
    var _n = array_length(_k);
    for (var _i = 0; _i < _n; _i++) {
        if (!_k[_i].done) cut__track_tick(R, _k[_i]);
        if (_k[_i].done) _done += 1;
    }
    if (R.finished) return true;
    if (c.a.join == "any" && _done > 0) {
        for (var _j = 0; _j < _n; _j++) if (!_k[_j].done) cut__drain(R, _k[_j]);      // the others reach their end state
        return true;
    }
    return _done == _n;
}

function cut_op__parallel_skip(R, trk, c, st) {
    if (!st.begun) { cut_op__parallel_make(R, trk, c, st); st.begun = true; }
    var _all = true;
    for (var _i = 0; _i < array_length(st.kids); _i++) if (!st.kids[_i].done && !cut__drain(R, st.kids[_i])) _all = false;
    return _all;
}

function cut_op__call(R, trk, c, st) {
    var _S = cut_script(c.a[$ "script"]);
    if (_S == undefined) { cut__missing(R, c, "script '" + c.a[$ "script"] + "'"); return true; }
    if (array_length(trk.frames) >= CUT_FRAMES_MAX) { log_error("cut", c.label + ": call nests too deep"); return true; }
    var _vars = util_struct_copy(c.a.args);
    cut__push(trk, _S.tracks.main, _vars, _S);
    return true;
}

// =====================================================================================
// Interactive
// =====================================================================================

function cut_op__reach_begin(R, trk, c, st) {
    var _a = cut_actor(R, c.a.actor);
    if (_a == undefined) { cut__missing(R, c, "actor '" + c.a.actor + "'"); return true; }
    if (!cut_pos(R, c.a.marker, st)) { cut__missing(R, c, "position '" + c.a.marker + "'"); return true; }
    st.aid = _a.aid;
    return false;
}

function cut_op__reach_update(R, trk, c, st) {
    var _a = actor_get(st.aid);
    if (_a == undefined) { cut__missing(R, c, "actor '" + c.a.actor + "' (gone)"); return true; }
    if (R.headless) actor_set_pos(_a, st.px, st.py);
    return point_distance(_a.pos_x, _a.pos_y, st.px, st.py) <= c.a.radius * TILE;
}

function cut_op__reach_skip(R, trk, c, st) {
    if (!st.begun && cut_op__reach_begin(R, trk, c, st)) return true;
    var _a = (st[$ "aid"] != undefined) ? actor_get(st.aid) : undefined;
    if (_a != undefined && point_distance(_a.pos_x, _a.pos_y, st.px, st.py) > c.a.radius * TILE) actor_set_pos(_a, st.px, st.py);
    return true;
}

function cut_op__defeated(R, c) {
    var _t = c.a.targets;
    for (var _i = 0; _i < array_length(_t); _i++) {
        var _a = cut_actor(R, _t[_i]);
        if (_a != undefined && _a.alive) return false;
    }
    return true;
}

function cut_op__defeat_update(R, trk, c, st) {
    if (R.headless) cut_op__defeat_skip(R, trk, c, st);
    return cut_op__defeated(R, c);
}

function cut_op__defeat_skip(R, trk, c, st) {
    var _t = c.a.targets;
    for (var _i = 0; _i < array_length(_t); _i++) {
        var _a = cut_actor(R, _t[_i]);
        if (_a != undefined && _a.kind != ActorKind.PLAYER) actor_destroy(_a);      // no corpse, loot or XP on a skip
        var _e = R.cast[$ _t[_i]];
        if (_e != undefined) _e.aid = -1;
    }
    return true;
}

function cut_op__until_update(R, trk, c, st) {
    if (R.headless || story_expr_test(c.a.cond, cut__vars(R, trk), c.label)) return true;
    if (c.a.timeout > 0 && st.t >= c.a.timeout) {
        cut__push(trk, c.a.on_timeout, cut__vars(R, trk));
        return true;
    }
    return false;
}
