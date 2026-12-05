// scr_actor_dev (IDE folder Debug) — Step 15 actor dev tools: console commands (spawn, actors, kill, inspect,
// actor churn), the soak-test churn (kill + respawn 1 actor per second), the `inspect` highlight (WORLD_UI pass) and
// the F3 overlay section "actors". Docs: docs/systems/actors.md, docs/systems/dev_tools.md.

#macro ADEV_OWNER       "actor_dev"
#macro ADEV_HILITE_FRAMES 300       // inspect highlight lasts 5 s

/// @function actor_dev_init()
function actor_dev_init() {
    global.__adev = { churn: false, churn_t: 0, churn_def: "dummy_humanoid", hilite: -1, hilite_t: 0, out: array_create(16, undefined) };
    render_register(RenderPass.WORLD_UI, ADEV_OWNER, actor_dev__draw_world_ui);
    con_register("spawn", "spawn <def> [n]: n actors on free tiles around the hero / camera", actor_dev__cmd_spawn,
        [{ name: "def", type: "string" }, { name: "n", type: "int", optional: true, def: 1 }]);
    con_register("actors", "actor counts by kind, tier and map; pool; defs", actor_dev__cmd_actors);
    con_register("kill", "kill <id|all|kind>; all spares the hero (player, npc, monster, animal)", actor_dev__cmd_kill,
        [{ name: "what", type: "string" }]);
    con_register("inspect", "inspect [id]: an actor's fields (default: nearest the mouse)", actor_dev__cmd_inspect,
        [{ name: "id", type: "int", optional: true, def: -1 }]);
    con_register("actor churn", "soak test: kill + respawn one dummy_humanoid per second (actor churn on|off)", actor_dev__cmd_churn,
        [{ name: "on", type: "bool", optional: true }]);
    con_register("actor prof", "actor prof on|off: per-phase actor timings on F3", actor_dev__cmd_prof,
        [{ name: "on", type: "bool", optional: true }]);
    con_register("spawn all", "one of every creature def in a grid around the hero / camera (QA)", actor_dev__cmd_spawn_all);
    con_register("creature clip", "creature clip <clip|off>: play a clip on every creature (howl, graze, rise ...)", actor_dev__cmd_clip,
        [{ name: "clip", type: "string" }]);
    dev_overlay_add_section("actors", actor_dev__overlay_lines);
    evt_on("actor_died", ADEV_OWNER, actor_dev__on_died);           // acceptance 3: actor_died shows in the log
}

function actor_dev__on_died(_p) {
    log_info("actor", "actor_died " + string(_p.aid) + " " + _p.def_id + " (" + _p.kind + ") on '" + _p.map_id + "' at ("
        + string(floor(_p.pos_x)) + "," + string(floor(_p.pos_y)) + ")");
}

/// @function actor_dev_shutdown()
function actor_dev_shutdown() {
    if (!variable_global_exists("__adev") || global.__adev == undefined) return;
    render_unregister_owner(ADEV_OWNER);
    evt_off_owner(ADEV_OWNER);
    global.__adev = undefined;
}

/// @function actor_dev_update()
/// @description obj_game Step after actor_update: churn (soak test) and the highlight timer.
function actor_dev_update() {
    if (!variable_global_exists("__adev") || global.__adev == undefined) return;
    var _D = global.__adev;
    if (_D.hilite_t > 0) _D.hilite_t -= 1;
    if (!_D.churn || !global.__actor.live || actor_current_map_id() == "") return;
    _D.churn_t += 1;
    if (_D.churn_t < 60) return;
    _D.churn_t = 0;
    var _l = actor_list_map(actor_current_map_id());
    var _n = array_length(_l);
    if (_n > 0) {
        var _pick = _l[rng_int(global.rng.sim, 0, _n - 1)];
        if (_pick.kind != ActorKind.PLAYER) actor_kill(_pick);
    }
    actor_dev__spawn(_D.churn_def, 1, false);
}

/// Spawn centre: the hero on the current map, else the camera centre.
function actor_dev__centre(_out) {
    var _p = actor_player();
    if (_p != undefined && _p.map_id == actor_current_map_id()) { _out[0] = _p.pos_x; _out[1] = _p.pos_y; return; }
    _out[0] = cam_center_x();
    _out[1] = cam_center_y();
}

/// Spawns n actors of a def on free spots around the centre (rings 48..320 px, `sim` stream). Returns the count.
function actor_dev__spawn(_def, _n, _report) {
    var _id = actor_current_map_id();
    var _M = global.__actor.cur_M;
    if (_id == "" || _M == undefined) { if (_report) con_error("spawn: no active map (world demo on, or map demo on)"); return 0; }
    var _D = actor_def(_def);
    if (_D == undefined) { if (_report) con_error("spawn: unknown def '" + _def + "' (" + util_str_join(actor_def_ids(), ", ") + ")"); return 0; }
    var _c = [0, 0];
    actor_dev__centre(_c);
    var _r = global.rng.sim;
    var _made = 0;
    var _pack = [];
    for (var _i = 0; _i < _n; _i++) {
        var _ok = false;
        for (var _try = 0; _try < 40 && !_ok; _try++) {
            var _ring = 48 + min(272, _try * 8 + _i * 0.5);
            var _ang = rng_range(_r, 0, 360), _dist = rng_range(_r, 16, _ring);
            var _px = _c[0] + lengthdir_x(_dist, _ang), _py = _c[1] + lengthdir_y(_dist, _ang);
            if (_px < _D.radius || _py < _D.radius || _px > _M.w * TILE - _D.radius || _py > _M.h * TILE - _D.radius) continue;
            if (!nav_circle_free(_M, _px, _py, _D.radius)) continue;
            var _new = actor_create(_def, _id, _px, _py);
            if (_new != undefined) { _made += 1; _ok = true; array_push(_pack, _new); }
        }
    }
    if (_made > 1) ai_pack_create(_pack);             // Step 21: one command = one pack (monsters only)
    if (_report) {
        if (_made == _n) con_ok("spawned " + string(_made) + " " + _def);
        else con_warn("spawned " + string(_made) + " of " + string(_n) + " " + _def + " (no free spot for the rest)");
    }
    return _made;
}

function actor_dev__cmd_spawn(_a) {
    if (_a.n < 1 || _a.n > 2000) { con_error("spawn: n must be 1..2000"); return; }
    actor_dev__spawn(_a.def, _a.n, true);
}

function actor_dev__cmd_spawn_all(_a) {
    var _id = actor_current_map_id();
    var _M = global.__actor.cur_M;
    if (_id == "" || _M == undefined) { con_error("spawn all: no active map"); return; }
    var _c = [0, 0];
    actor_dev__centre(_c);
    var _ids = actor_def_ids();
    var _list = [];
    for (var _i = 0; _i < array_length(_ids); _i++) if (actor_def(_ids[_i]).creature != "") array_push(_list, _ids[_i]);
    var _n = array_length(_list), _cols = 10, _made = 0;
    for (var _k = 0; _k < _n; _k++) {
        var _px = _c[0] + ((_k mod _cols) - (_cols - 1) * 0.5) * 44;
        var _py = _c[1] + ((_k div _cols) - (ceil(_n / _cols) - 1) * 0.5) * 40;
        if (actor_create(_list[_k], _id, _px, _py) != undefined) _made += 1;
    }
    con_ok("spawned " + string(_made) + " of " + string(_n) + " creature defs");
}

function actor_dev__cmd_clip(_a) {
    var _off = (_a.clip == "off");
    var _l = actor_list_map(actor_current_map_id());
    var _n = 0;
    for (var _i = 0; _i < array_length(_l); _i++) {
        var _act = _l[_i];
        if (_act.def.creature == "" || !_act.alive) continue;
        var _N = _act.anim;
        if (_off) { _N.ovr = false; _N.cur_ix = -1; _n += 1; continue; }
        var _dir = actor_facing_name((_act.facing == ActorFacing.LEFT) ? ActorFacing.RIGHT : _act.facing);
        var _key = "creature/" + _act.def.id + "/" + _a.clip + "_" + _dir;
        if (!asset_anim_exists(_key)) continue;
        _N.ovr = true;
        _N.flip = (_act.facing == ActorFacing.LEFT);
        _N.S.play(asset_anim(_key), false, true);          // looped for viewing
        _n += 1;
    }
    if (_n == 0) con_error("creature clip: no creature on this map has the clip '" + _a.clip + "'");
    else con_ok((_off ? "normal animation on " : "playing '" + _a.clip + "' on ") + string(_n) + " creatures");
}

function actor_dev__cmd_actors(_a) {
    var _A = global.__actor;
    var _s = "actors " + string(actor_count()) + " | by kind:";
    for (var _k = 0; _k < ActorKind.COUNT; _k++) _s += " " + actor_kind_name(_k) + " " + string(array_length(_A.kinds[_k]));
    con_print(_s);
    var _t = actor_tier_counts();
    con_print("current map '" + actor_current_map_id() + "': active " + string(_t[0]) + ", near " + string(_t[1]) + ", far " + string(_t[2])
        + " | ticked active " + string(_A.ticked_active) + ", near " + string(_A.ticked_near) + " | starvation " + string(_A.starve)
        + " | in_solid " + string(_A.in_solid));
    var _m = "by map:";
    for (var _i = 0; _i < array_length(_A.map_ids); _i++) {
        var _R = _A.maps[$ _A.map_ids[_i]];
        _m += " " + _R.id + " " + string(array_length(_R.list)) + " (chunks " + string(ds_map_size(_R.chunks)) + ", cells " + string(ds_map_size(_R.cells)) + ")";
    }
    con_print(_m);
    var _P = _A.pool;
    con_print("pool: created " + string(_P.created) + ", in use " + string(_P.in_use) + ", free " + string(util_pool_free_count(_P)) + ", peak " + string(_P.peak)
        + " | lifetime created " + string(_A.created_total) + ", destroyed " + string(_A.destroyed_total) + " | abstract ticks " + string(_A.abstract_calls));
    con_print("defs: " + util_str_join(actor_def_ids(), ", ") + " | factions: " + util_str_join(_A.fac_ids, ", ")
        + " | update " + string_format(_A.upd_us / 1000, 1, 3) + " ms, draw submit " + string_format(_A.draw_us / 1000, 1, 3)
        + " ms, query avg " + string_format(_A.query_us_avg, 1, 1) + " us");
}

/// Console kill: creatures also leave their corpse record (Step 20), like a combat death.
function actor_dev__kill(_a) {
    actor_kill(_a);
    if (_a.def.corpse >= 0 && _a.cb != undefined) combat__corpse_add(_a, stats_level(_a));
}

function actor_dev__cmd_kill(_a) {
    var _w = string_lower(_a.what);
    var _A = global.__actor;
    if (_w == "all") {
        var _n = 0;
        for (var _k = 0; _k < ActorKind.COUNT; _k++) {
            if (_k == ActorKind.PLAYER) continue;     // the hero only dies through `kill player` or its id
            var _l = _A.kinds[_k];
            for (var _i = array_length(_l) - 1; _i >= 0; _i--) if (_l[_i].alive && !_l[_i].pending) { actor_dev__kill(_l[_i]); _n += 1; }
        }
        con_ok("killed " + string(_n) + " actors");
        return;
    }
    var _kind = actor_kind_from_name(_w);
    if (_kind >= 0) {
        var _l2 = _A.kinds[_kind];
        var _m = 0;
        for (var _j = array_length(_l2) - 1; _j >= 0; _j--) if (_l2[_j].alive && !_l2[_j].pending) { actor_dev__kill(_l2[_j]); _m += 1; }
        con_ok("killed " + string(_m) + " " + _w);
        return;
    }
    var _id = real(string_digits(_w));
    if (string_digits(_w) == "" || string_digits(_w) != _w) { con_error("kill: expected an id, all or a kind (player, npc, monster, animal, minion)"); return; }
    var _act = actor_get(_id);
    if (_act == undefined) { con_error("kill: no live actor " + _w); return; }
    actor_dev__kill(_act);
    con_ok("killed " + _w + " (" + _act.def_id + ")");
}

function actor_dev__cmd_inspect(_a) {
    var _D = global.__adev;
    var _act;
    if (_a.id >= 0) _act = actor_get(_a.id);
    else _act = actor_query_nearest(actor_current_map_id(), render_mouse_world_x(), render_mouse_world_y(), 256, ACTOR_KIND_ALL, -1, false);
    if (_act == undefined) { con_error("inspect: no actor" + ((_a.id >= 0) ? " " + string(_a.id) : " near the mouse (Active / Near, 256 px)")); return; }
    _D.hilite = _act.aid;
    _D.hilite_t = ADEV_HILITE_FRAMES;
    con_print("actor " + string(_act.aid) + " '" + _act.def_id + "' kind " + actor_kind_name(_act.kind) + " map '" + _act.map_id + "' tier " + actor_tier_name(_act.tier)
        + " alive " + string(_act.alive) + " flags " + string(_act.flags) + (_act.transient ? " transient" : ""));
    con_print("pos (" + string_format(_act.pos_x, 1, 2) + ", " + string_format(_act.pos_y, 1, 2) + ") tile (" + string(floor(_act.pos_x / TILE)) + "," + string(floor(_act.pos_y / TILE))
        + ") vel (" + string_format(_act.vel_x, 1, 1) + ", " + string_format(_act.vel_y, 1, 1) + ") kb (" + string_format(_act.kb_x, 1, 1) + ", " + string_format(_act.kb_y, 1, 1)
        + ") facing " + actor_facing_name(_act.facing) + " aim " + string_format(_act.aim_angle, 1, 0));
    con_print("state " + actor_state_name(_act.state) + " (" + string_format(_act.state_time, 1, 2) + " s) | radius " + string(_act.radius) + " hit " + string(_act.hit_radius)
        + " | hp " + string(actor_get_hp(_act)) + "/" + string(actor_get_hp_max(_act)) + " mana " + string(actor_get_mana(_act)) + " stamina " + string(actor_get_stamina(_act))
        + " | speed " + string(_act.move_speed) + " pushable " + string(_act.pushable));
    con_print("faction " + actor_faction_of(_act) + ((_act.faction_override != "") ? " (override)" : "") + " | level " + string(_act.def.level)
        + " | chunk key " + string(_act.chunk_key) + " cell key " + string(_act.cell_key) + " in hash " + string(_act.in_hash)
        + " | last tick " + string(global.__actor.frame - _act.last_tick) + " frames ago, abstract " + string(_act.abstract_calls));
    var _N = _act.anim;
    if (_N.layered) {
        con_print("anim layered rig " + _act.def.rig + " clip " + anim_clip_name(_act.def.rig, _N.P.clip) + " frame " + string(_N.P.frame) + " dir " + anim_dir_name(_act.def.rig, _N.P.dir)
            + " | layers " + util_str_join(_N.layers, ", ") + " | art group " + _act.def.art_group + (actor__art_ready(_act) ? " ready" : " pending"));
    } else {
        con_print("anim sheet frame " + string(_N.S.index) + (_N.flip ? " (mirrored)" : "") + " | art group " + _act.def.art_group + (actor__art_ready(_act) ? " ready" : " pending"));
    }
    if (_act.ai != undefined && _act.ai.brain != undefined)
        con_print("brain " + _act.def.brain + " mode " + string(_act.ai.mode) + " target (" + string(floor(_act.ai.tx)) + "," + string(floor(_act.ai.ty)) + ") wait " + string_format(_act.ai.wait, 1, 2));
}

function actor_dev__cmd_churn(_a) {
    var _D = global.__adev;
    _D.churn = (_a[$ "on"] == undefined) ? !_D.churn : _a.on;
    _D.churn_t = 0;
    con_ok("actor churn " + (_D.churn ? "on (1 kill + 1 spawn per second)" : "off"));
}

function actor_dev__cmd_prof(_a) {
    var _A = global.__actor;
    _A.prof = (_a[$ "on"] == undefined) ? !_A.prof : _a.on;
    for (var _p = 0; _p < 5; _p++) { _A.pf[_p] = 0; _A.pf_avg[_p] = 0; }
    _A.pf_frames = 0;
    _A.dc_builds = 0;
    _A.dc_builds_last = 0;
    con_ok("actor prof " + (_A.prof ? "on (F3 'actors prof' line, averaged over 60 frames)" : "off"));
}

/// WORLD_UI pass: the inspected actor's body circle + hit radius.
function actor_dev__draw_world_ui() {
    var _D = global.__adev;
    if (_D == undefined || _D.hilite_t <= 0) return;
    var _a = actor_get(_D.hilite);
    if (_a == undefined || _a.map_id != actor_current_map_id()) return;
    var _col = draw_get_colour();
    var _x = floor(_a.pos_x), _y = floor(_a.pos_y);
    draw_set_colour(c_yellow);
    draw_circle(_x, _y, _a.radius, true);
    draw_set_colour(c_orange);
    draw_circle(_x, _y, _a.hit_radius, true);
    draw_set_colour(_col);
}

/// F3 overlay lines.
function actor_dev__overlay_lines(_L, _Cc) {
    if (!variable_global_exists("__actor") || global.__actor == undefined) return;
    var _A = global.__actor;
    var _t = _A.tiers;
    var _upd = dev_prof_avg_ms("actors");
    array_push(_L, "actors: A/N/F " + string(_t[0]) + "/" + string(_t[1]) + "/" + string(_t[2]) + " (all " + string(actor_count()) + ") | update "
        + string_format(_upd, 1, 3) + " ms (" + string_format(_A.upd_us / 1000, 1, 3) + ") | draw submit " + string_format(_A.draw_us / 1000, 1, 3) + " ms ("
        + string(_A.vis_n) + " drawn)");
    array_push(_Cc, (_upd > 1.5 || _A.draw_us > 1000) ? c_yellow : c_white);
    var _P = _A.pool;
    array_push(_L, "actors: queries/f " + string(_A.queries_last) + " avg " + string_format(_A.query_us_avg, 1, 1) + " us | structs created " + string(_P.created)
        + " pooled " + string(util_pool_free_count(_P)) + " | starve " + string(_A.starve) + " | in_solid " + string(_A.in_solid) + " | abstract " + string(_A.abstract_calls));
    array_push(_Cc, (_A.in_solid > 0 || _A.query_us_avg > 20) ? c_orange : c_white);
    if (_A.prof) {
        var _f = _A.pf_avg;
        array_push(_L, "actors prof (ms/frame): think+state " + string_format(_f[0] / 1000, 1, 3) + " | separation " + string_format(_f[1] / 1000, 1, 3)
            + " | collision move " + string_format(max(0, _f[2] - _f[1]) / 1000, 1, 3) + " | anim " + string_format(_f[3] / 1000, 1, 3)
            + " | layer draw " + string_format(_f[4] / 1000, 1, 3) + " (" + string_format(_A.dc_builds_last, 1, 1) + " rebuilds/f)");
        array_push(_Cc, c_aqua);
    }
}
