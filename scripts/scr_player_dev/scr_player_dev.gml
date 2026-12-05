// scr_player_dev (IDE folder Debug) — Step 16 dev tools for the player controller and the interaction framework:
// `testobjects [clear]` (chest hold 1 s, sign, Examine/Take object, lever with a 3 s cooldown, a sign behind a
// temporary wall), `speedtest` (walk east 5 s, prints px/s), `debug interact [on|off]` (ranges + LOS rays),
// `footsteps [on|off]` (log every footstep), F3 section "player". Docs: docs/systems/player.md, interaction.md.

#macro PDEV_OWNER       "player_dev"
#macro PDEV_TEST_OWNER  "testobjects"

/// @function actor_player_dev_init()
function actor_player_dev_init() {
    global.__pdev = { wall: [], wall_map: "", rays: [] };
    actor_interact_handler_register("dev_chest", actor_pdev__chest_do, actor_pdev__chest_query);
    actor_interact_handler_register("dev_examine", actor_pdev__examine_do);
    actor_interact_handler_register("dev_take", actor_pdev__take_do, actor_pdev__take_query);
    actor_interact_handler_register("dev_lever", actor_pdev__lever_do);
    con_register("testobjects", "testobjects [clear]: chest, sign, Examine/Take, lever, sign behind a wall",
        actor_pdev__cmd_testobjects, [{ name: "what", type: "string", optional: true, def: "" }]);
    con_register("speedtest", "walk east for 5 s and print px/s (PLAYING, open ground)", actor_pdev__cmd_speedtest);
    con_register("debug interact", "draw interaction ranges and LOS rays (debug interact on|off)", actor_pdev__cmd_debug,
        [{ name: "on", type: "bool", optional: true }]);
    con_register("footsteps", "log every footstep event with its surface (footsteps on|off)", actor_pdev__cmd_footsteps,
        [{ name: "on", type: "bool", optional: true }]);
    render_register(RenderPass.WORLD_UI, PDEV_OWNER, actor_pdev__draw_world_ui, 60);
    dev_overlay_add_section("player", actor_pdev__overlay_lines);
}

/// @function actor_player_dev_shutdown()
function actor_player_dev_shutdown() {
    if (!variable_global_exists("__pdev") || global.__pdev == undefined) return;
    actor_pdev__clear();
    render_unregister_owner(PDEV_OWNER);
    global.__pdev = undefined;
}

// =====================================================================================
// testobjects
// =====================================================================================

function actor_pdev__cmd_testobjects(_a) {
    if (_a.what == "clear") { con_ok("testobjects: removed " + string(actor_pdev__clear()) + " objects"); return; }
    var _h = actor_player_hero();
    var _M = world_maps_map();
    if (_h == undefined || _M == undefined) { con_error("testobjects: no hero (PLAYING with the world loaded)"); return; }
    actor_pdev__clear();
    var _map = _h.map_id;
    var _hx = floor(_h.pos_x / TILE), _hy = floor(_h.pos_y / TILE);
    var _px = function(_t) { return _t * TILE + 8; };
    var _n = 0;
    // chest: hold 1 s (Step 32 replaces it with real chests)
    actor_interact_register(InteractKind.CHEST, _map, _px(_hx + 2), _px(_hy),
        [actor_interact_verb("open", "interact.verb.open", "dev_chest", 1)], { owner: PDEV_TEST_OWNER, priority: 1, data: { opened: false } });
    // sign: instant
    actor_interact_register(InteractKind.SIGN, _map, _px(_hx - 2), _px(_hy),
        [actor_interact_verb("read", "interact.verb.read", "sign")], { owner: PDEV_TEST_OWNER, data: { text_key: "interact.test.sign_text" } });
    // two verbs: Examine / Take (wheel / verb_next / verb_prev)
    actor_interact_register(InteractKind.GENERIC, _map, _px(_hx), _px(_hy + 2),
        [actor_interact_verb("examine", "interact.verb.examine", "dev_examine"), actor_interact_verb("take", "interact.verb.take", "dev_take")],
        { owner: PDEV_TEST_OWNER, data: { taken: false } });
    // lever: 3 s cooldown
    actor_interact_register(InteractKind.GENERIC, _map, _px(_hx), _px(_hy - 2),
        [actor_interact_verb("pull", "interact.verb.pull", "dev_lever", 0, 3)], { owner: PDEV_TEST_OWNER });
    _n = 4;
    // a 5-tile temporary wall 5 tiles east (cliff terrain, not journaled: never saved; `testobjects clear` restores it)
    var _D = global.__pdev;
    var _cliff = map_terrain_id("cliff");
    if (_cliff >= 0) {
        _D.wall_map = _map;
        for (var _y = _hy - 2; _y <= _hy + 2; _y++) {
            var _ox = _hx + 5;
            array_push(_D.wall, [_ox, _y, map_get_terrain(_M, _ox, _y)]);
            map_set_terrain(_M, _ox, _y, _cliff, true);
        }
        // sign right behind it (range 40 px so only the wall, not the distance, hides it from the west side)
        actor_interact_register(InteractKind.SIGN, _map, _px(_hx + 6), _px(_hy),
            [actor_interact_verb("read", "interact.verb.read", "sign")],
            { owner: PDEV_TEST_OWNER, range_px: 40, data: { text_key: "interact.test.wall_sign_text" } });
        _n += 1;
    } else con_warn("testobjects: no `cliff` terrain - wall sign skipped");
    con_ok("testobjects: " + string(_n) + " objects around tile " + string(_hx) + "," + string(_hy)
        + " (chest E, sign W, Examine/Take S, lever N, wall + hidden sign 5-6 tiles E)");
}

/// Removes the test objects and restores the wall tiles. Returns the number of interactables removed.
function actor_pdev__clear() {
    var _D = global.__pdev;
    var _n = actor_interact_unregister_owner(PDEV_TEST_OWNER);
    var _M = world_maps_map();
    if (array_length(_D.wall) > 0 && _M != undefined && world_maps_current_id() == _D.wall_map) {
        for (var _i = 0; _i < array_length(_D.wall); _i++) map_set_terrain(_M, _D.wall[_i][0], _D.wall[_i][1], _D.wall[_i][2], true);
    }
    _D.wall = [];
    return _n;
}

function actor_pdev__chest_query(_I, _V, _out) {
    if (_I.data.opened) _out.reason_key = "interact.reason.empty";
}
function actor_pdev__chest_do(_I, _V, _a) {
    _I.data.opened = true;
    return T("interact.test.chest_opened");
}
function actor_pdev__examine_do(_I, _V, _a) {
    return T("interact.test.examine_text");
}
function actor_pdev__take_query(_I, _V, _out) {
    if (_I.data.taken) _out.reason_key = "interact.reason.taken";
}
function actor_pdev__take_do(_I, _V, _a) {
    _I.data.taken = true;
    return T("interact.test.take_text");
}
function actor_pdev__lever_do(_I, _V, _a) {
    return T("interact.test.lever_text");
}

// =====================================================================================
// speedtest / debug / footsteps
// =====================================================================================

function actor_pdev__cmd_speedtest(_a) {
    var _h = actor_player_hero();
    if (_h == undefined) { con_error("speedtest: no hero (PLAYING)"); return; }
    var _P = global.__pc;
    _P.st_total = 300;
    _P.st_frames = 300;
    _P.st_x0 = _h.pos_x;
    _P.st_y0 = _h.pos_y;
    con_ok("speedtest: walking east for 5 s (close the console to let the game run)");
}

function actor_pdev__cmd_debug(_a) {
    var _G = global.__interact;
    _G.debug = (_a[$ "on"] == undefined) ? !_G.debug : _a.on;
    con_ok("debug interact " + (_G.debug ? "on (circles = ranges, rays green = clear / red = blocked)" : "off"));
}

function actor_pdev__cmd_footsteps(_a) {
    var _P = global.__pc;
    _P.foot_log = (_a[$ "on"] == undefined) ? !_P.foot_log : _a.on;
    con_ok("footsteps log " + (_P.foot_log ? "on (log category player)" : "off"));
}

/// WORLD_UI: interaction ranges (cyan, selected yellow) and LOS rays (green clear / red blocked) near the hero.
function actor_pdev__draw_world_ui() {
    var _G = global.__interact;
    if (_G == undefined || !_G.debug || !instance_exists(obj_game) || obj_game.state != GameState.PLAYING) return;
    var _h = actor_player_hero();
    var _M = world_maps_map();
    if (_h == undefined || _M == undefined) return;
    var _col = draw_get_colour(), _al = draw_get_alpha();
    draw_set_alpha(0.8);
    var _q = _G.cfg.query_px * 2;
    var _k = ds_map_find_first(_G.by_id);
    while (_k != undefined) {
        var _I = ds_map_find_value(_G.by_id, _k);
        _k = ds_map_find_next(_G.by_id, _k);
        if (_I.map_id != _h.map_id || abs(_I.pos_x - _h.pos_x) > _q || abs(_I.pos_y - _h.pos_y) > _q) continue;
        draw_set_colour((_I.iid == _G.sel) ? c_yellow : (_I.enabled ? c_aqua : c_gray));
        draw_circle(_I.pos_x, _I.pos_y, _I.range_px, true);
        var _clear = nav_los_tiles(_M, _h.pos_x, _h.pos_y, _I.pos_x, _I.pos_y, _I.foot_x0, _I.foot_y0, _I.foot_x1, _I.foot_y1);
        draw_set_colour(_clear ? c_lime : c_red);
        draw_line(_h.pos_x, _h.pos_y, _I.pos_x, _I.pos_y);
    }
    draw_set_colour(_col);
    draw_set_alpha(_al);
}

/// F3 section: position, velocity, speed, facing, aim, stamina, invulnerability, selection + score, last footstep.
function actor_pdev__overlay_lines(_L, _Cc) {
    if (!variable_global_exists("__pc") || global.__pc == undefined) return;
    var _P = global.__pc;
    var _h = actor_player_hero();
    if (_h == undefined) {
        array_push(_L, "player: no hero (" + ((_P.aid < 0) ? "spawns in PLAYING" : ("id " + string(_P.aid) + " gone")) + ")");
        array_push(_Cc, c_gray);
        return;
    }
    var _C = _P.C;
    var _sp = point_distance(0, 0, _h.vel_x, _h.vel_y);
    var _src = (_C.aim_src == PcAim.MOUSE) ? "mouse" : ((_C.aim_src == PcAim.STICK) ? "stick" : "move");
    array_push(_L, "player: id " + string(_h.aid) + " pos " + string_format(_h.pos_x, 1, 1) + "," + string_format(_h.pos_y, 1, 1)
        + " (tile " + string(floor(_h.pos_x / TILE)) + "," + string(floor(_h.pos_y / TILE)) + ") vel " + string_format(_h.vel_x, 1, 1) + ","
        + string_format(_h.vel_y, 1, 1) + " speed " + string_format(_sp, 1, 1) + " px/s | " + actor_state_name(_h.state)
        + " facing " + actor_facing_name(_h.facing) + " aim " + string(round(_C.aim)) + " (" + _src + ")");
    array_push(_Cc, c_white);
    var _G = global.__interact;
    var _sel = (_G.sel >= 0) ? actor_interact_get(_G.sel) : undefined;
    array_push(_L, "player: stamina " + string_format(actor_get_stamina(_h), 1, 1) + "/" + string(actor_get_stamina_max(_h))
        + " | invuln " + (actor_is_invuln(_h) ? "YES" : "no") + (_C.dodging ? " | ROLL " + string_format(_C.dodge_t, 1, 2) + " s" : "")
        + " | interact " + ((_sel == undefined) ? "-" : (string(_sel.iid) + " " + string(_sel.owner) + " score " + string_format(_G.sel_score, 1, 1)))
        + " cands " + string(_G.cand_n) + " (" + string_format(_G.refresh_us / 1000, 1, 3) + " ms) | footstep " + _P.foot_surface
        + " #" + string(_P.foot_count) + " | unstick " + string(_P.unstick_count));
    array_push(_Cc, actor_is_invuln(_h) ? c_yellow : c_white);
}
