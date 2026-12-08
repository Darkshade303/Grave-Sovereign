// scr_spawn_dev (IDE folder Debug) — Step 21 part B dev tools: `zones`, `zone fill|clear|respawn`, `loot`,
// `debug zones`, F3 section "spawn". Docs: docs/systems/spawning.md.

#macro SPDEV_OWNER "spawn_dev"

/// @function spawn_dev_init()
function spawn_dev_init() {
    var _id = [{ name: "id", type: "string" }];
    con_register("zones", "active spawn zones: alive/capacity, kills, respawns", spawn_dev__cmd_zones);
    con_register("zone fill", "zone fill <id>: drop its respawn timers, fill now (out of sight)", spawn_dev__cmd_fill, _id);
    con_register("zone clear", "zone clear <id>: remove its monsters (respawn timers start)", spawn_dev__cmd_clear, _id);
    con_register("zone respawn", "zone respawn <id>: make its timers due", spawn_dev__cmd_respawn, _id);
    con_register("loot", "carried crowns (alias of crowns show)", spawn_dev__cmd_loot);
    con_register("debug zones", "debug zones [on|off]: zone shapes, fill, safe zones", spawn_dev__cmd_debug,
        [{ name: "on", type: "bool", optional: true }]);
    render_register(RenderPass.WORLD_UI, SPDEV_OWNER, spawn_dev__draw);
    dev_overlay_add_section("spawn", spawn_dev__overlay_lines);
}

/// @function spawn_dev_shutdown()
function spawn_dev_shutdown() {
    render_unregister_owner(SPDEV_OWNER);
}

function spawn_dev__line(_Z) {
    var _wait = 0;
    for (var _i = 0; _i < array_length(_Z.timers); _i++) _wait += _Z.timers[_i].n;
    var _next = "";
    if (array_length(_Z.timers) > 0) _next = " next " + string(max(0, ceil(_Z.timers[0].at - global.__spawn.now))) + "s";
    return _Z.id + " " + string(_Z.living) + "/" + string(_Z.cap) + " L" + string(_Z.lo) + "-" + string(_Z.hi)
        + " kills " + string(_Z.kills) + " waiting " + string(_wait) + _next;
}

function spawn_dev__cmd_zones(_a) {
    var _S = global.__spawn;
    if (array_length(_S.active) == 0) { con_warn("no active spawn zones (PLAYING on the overworld)"); return; }
    for (var _i = 0; _i < array_length(_S.active); _i++) con_print(spawn_dev__line(_S.active[_i]));
}

function spawn_dev__zone(_a) {
    var _Z = spawn__zone(_a.id);
    if (_Z == undefined) con_error("unknown zone '" + _a.id + "' (see `zones`)");
    return _Z;
}

function spawn_dev__cmd_fill(_a) {
    var _Z = spawn_dev__zone(_a);
    if (_Z == undefined) return;
    _Z.timers = [];
    _Z.next_try = 0;
    con_ok(spawn_dev__line(_Z));
}

function spawn_dev__cmd_clear(_a) {
    var _Z = spawn_dev__zone(_a);
    if (_Z == undefined) return;
    var _S = global.__spawn;
    var _L = sim_agents_of("spawn");
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _g = _L[_i];
        if (_g.meta.zone != _Z.id) continue;
        spawn_zone_death(_Z, _g.meta.pid, _S.now, global.rng.sim, _S.cfg);
        var _m = _S.member_by[$ string(_g.aid)];
        var _ix = (_m == undefined) ? -1 : array_get_index(_S.members, _m);
        if (_ix >= 0) spawn__member_remove(_ix);
        sim_agent_remove(_g.aid, true);
    }
    con_ok(_Z.id + " cleared");
}

function spawn_dev__cmd_respawn(_a) {
    var _Z = spawn_dev__zone(_a);
    if (_Z == undefined) return;
    for (var _i = 0; _i < array_length(_Z.timers); _i++) _Z.timers[_i].at = 0;
    _Z.next_fire = 0;
    con_ok(spawn_dev__line(_Z));
}

function spawn_dev__cmd_loot(_a) {
    var _items = spawn_leftovers();
    con_print("crowns " + string(econ_gold()));
    var _k = variable_struct_get_names(_items);
    array_sort(_k, true);
    for (var _i = 0; _i < array_length(_k); _i++) con_print(item_def_name(_k[_i]) + " x" + string(_items[$ _k[_i]]));
}

function spawn_dev__cmd_debug(_a) {
    var _S = global.__spawn;
    _S.debug = _a[$ "on"] ?? !_S.debug;
    con_ok("debug zones " + (_S.debug ? "on" : "off"));
}

function spawn_dev__overlay_lines(_L, _Cc) {
    var _S = global.__spawn;
    var _rej = "";
    var _k = variable_struct_get_names(_S.rejected);
    for (var _i = 0; _i < array_length(_k); _i++) _rej += " " + _k[_i] + " " + string(_S.rejected[$ _k[_i]]);
    array_push(_L, "spawn " + string_format(_S.us / 1000, 1, 3) + " ms  active " + string(array_length(_S.active)) + "  live "
        + string(array_length(_S.members)) + "  without a body " + string(sim_source_count("spawn") - array_length(_S.members)));
    array_push(_Cc, (_S.us > 200) ? c_yellow : c_white);
    array_push(_L, "spawn attempts " + string(_S.attempts) + "  rejected" + _rej);
    array_push(_Cc, c_white);
}

function spawn_dev__draw() {
    var _S = global.__spawn;
    if (_S == undefined || !_S.debug) return;
    var _col = draw_get_colour(), _ha = draw_get_halign();
    draw_set_halign(fa_center);
    draw_set_colour(c_aqua);
    for (var _i = 0; _i < array_length(_S.safe); _i++) draw_circle(_S.safe[_i].x, _S.safe[_i].y, _S.safe[_i].r, true);
    for (var _j = 0; _j < array_length(_S.active); _j++) {
        var _Z = _S.active[_j];
        draw_set_colour(merge_colour(c_red, c_lime, clamp(_Z.living / max(1, _Z.cap), 0, 1)));
        draw_circle(_Z.x, _Z.y, _Z.r, true);
        // label at the point of the zone nearest the camera centre, so it can be read from inside
        var _lx = clamp(cam_view_x() + VIEW_W * 0.5, _Z.x - _Z.r * 0.7, _Z.x + _Z.r * 0.7);
        var _ly = clamp(cam_view_y() + 40, _Z.y - _Z.r * 0.7, _Z.y + _Z.r * 0.7);
        draw_text_transformed(_lx, _ly, spawn_dev__line(_Z), 0.5, 0.5, 0);
    }
    draw_set_colour(_col);
    draw_set_halign(_ha);
}
