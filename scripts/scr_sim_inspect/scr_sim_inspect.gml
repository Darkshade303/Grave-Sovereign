// scr_sim_inspect (IDE folder Debug) — Step 45 part B: the sim inspector (64 x 64 chunk heat map, agent panel,
// speeds) and the console commands `sim inspect`, `sim fight`, `sim promote`, `simspeed`, `simrun`, `simload`,
// `simhash`. Docs: docs/systems/sim.md.

#macro SIMINS_OWNER  "sim_inspect"
#macro SIMINS_CHUNKS 64
#macro SIMINS_CELL   5
#macro SIMINS_X      8
#macro SIMINS_Y      56

/// @function sim_inspect_init()
function sim_inspect_init() {
    global.__simins = {
        open: false, mode: 0, selected: 0, pick: 0, age: 1000,
        n: array_create(SIMINS_CHUNKS * SIMINS_CHUNKS, 0), tier: array_create(SIMINS_CHUNKS * SIMINS_CHUNKS, 2),
        runs: [], buttons: []
    };
    var _labels = ["Density", "Tiers", "Pressure", "Prosperity", "x1", "x10", "x100", "Close"];
    for (var _i = 0; _i < 8; _i++) {
        array_push(global.__simins.buttons, { label: _labels[_i], run: undefined,
            bx: SIMINS_X + (_i mod 4) * 96, by: (_i < 4) ? SIMINS_Y - 24 : SIMINS_Y + SIMINS_CHUNKS * SIMINS_CELL + 6, bw: 92, bh: 20 });
    }
    render_register(RenderPass.GUI, SIMINS_OWNER, sim_inspect__draw, 860);
    con_register("sim inspect", "sim inspect: chunk heat map, agent panel and speeds (again to close)", sim_inspect__cmd_open);
    con_register("sim fight", "sim fight <id> <id>: resolve an off-screen fight between two agents", sim_inspect__cmd_fight,
        [{ name: "a", type: "int" }, { name: "b", type: "int" }]);
    con_register("sim promote", "sim promote <n>: test n body positions around the hero (none may be in a solid)", sim_inspect__cmd_promote,
        [{ name: "n", type: "int", optional: true, def: 1000 }]);
    con_register("simspeed", "simspeed <1|10|100>: world time speed, hero frozen above 1", sim_inspect__cmd_speed,
        [{ name: "x", type: "int" }]);
    con_register("simrun", "simrun <days> [seed|-1] [csv]: pass days on records only and report", sim_inspect__cmd_run,
        [{ name: "days", type: "int" }, { name: "seed", type: "int", optional: true, def: -1 }, { name: "csv", type: "string", optional: true, def: "" }]);
    con_register("simload", "simload <slot> <days>: load a slot and simrun from exactly that state", sim_inspect__cmd_load,
        [{ name: "slot", type: "string" }, { name: "days", type: "int" }]);
    con_register("simhash", "simhash: state hash of every save module", sim_inspect__cmd_hash);
}

/// @function sim_inspect_shutdown()
function sim_inspect_shutdown() {
    if (!variable_global_exists("__simins")) return;
    render_unregister_owner(SIMINS_OWNER);
}

function sim_inspect__set_open(_on) {
    var _I = global.__simins;
    if (_on == _I.open) return;
    _I.open = _on;
    _I.age = 1000;
    if (_on) input_ctx_push(InputCtx.UI, SIMINS_OWNER);
    else { input_ctx_remove(SIMINS_OWNER); sim_inspect__select(0); }
}

/// Selecting pins the agent's body so it is not removed while being watched.
function sim_inspect__select(_aid) {
    var _I = global.__simins;
    var _a = (_I.selected > 0) ? actor_get(_I.selected) : undefined;
    if (_a != undefined) sim_unpin(_a, SIM_PIN_INSPECTED);
    _I.selected = _aid;
    _a = (_aid > 0) ? actor_get(_aid) : undefined;
    if (_a != undefined) sim_pin(_a, SIM_PIN_INSPECTED);
    _I.age = 1000;
}

/// @function sim_inspect_update()
/// @description obj_game Step. Free while the inspector is closed.
function sim_inspect_update() {
    var _I = global.__simins;
    if (!_I.open) return;
    if (mouse_check_button_pressed(mb_left)) sim_inspect__click(render_win_to_gui_x(window_mouse_get_x()), render_win_to_gui_y(window_mouse_get_y()));
    if (!_I.open) return;
    _I.age += 1;
    if (_I.age >= 30) { _I.age = 0; sim_inspect__refresh(); }
}

function sim_inspect__click(_mx, _my) {
    var _I = global.__simins;
    for (var _i = 0; _i < array_length(_I.buttons); _i++) {
        var _b = _I.buttons[_i];
        if (_mx < _b.bx || _my < _b.by || _mx >= _b.bx + _b.bw || _my >= _b.by + _b.bh) continue;
        if (_i < 4) { _I.mode = _i; _I.age = 1000; }
        else if (_i < 7) sim_speed_set((_i == 4) ? 1 : ((_i == 5) ? 10 : 100));
        else sim_inspect__set_open(false);
        return;
    }
    var _cx = floor((_mx - SIMINS_X) / SIMINS_CELL), _cy = floor((_my - SIMINS_Y) / SIMINS_CELL);
    if (_cx < 0 || _cy < 0 || _cx >= SIMINS_CHUNKS || _cy >= SIMINS_CHUNKS) return;
    var _L = ds_map_find_value(actor__mapreg(WMAPS_OVERWORLD).agents, actor__key(_cx, _cy));
    if (_L == undefined) { sim_inspect__select(0); return; }
    var _ids = [];
    for (var _k = 0; _k < array_length(_L); _k++) array_push(_ids, _L[_k].aid);
    array_sort(_ids, true);
    sim_inspect__select(_ids[_I.pick mod array_length(_ids)]);     // click again: the next one in that chunk
    _I.pick += 1;
}

/// @function sim_agent_describe(agent)
/// @returns {Array<String>} The inspector panel and `sim agent` lines
function sim_agent_describe(_g) {
    var _a = _g.body ? actor_get(_g.aid) : undefined;
    var _at = [0, 0];
    sim__where(_g, _at);
    var _hpf = (_a == undefined) ? sim_agent_hpf(_g, clock_total()) : actor_get_hp(_a) / max(1, actor_get_hp_max(_a));
    var _out = [
        "#" + string(_g.aid) + " " + _g.source + " " + _g.def_id + ", level " + string(_g.level),
        _g.map_id + " tile " + string(floor(_at[0] / TILE)) + "," + string(floor(_at[1] / TILE)) + ", hp " + string(round(_hpf * 100)) + "%",
        (_a == undefined) ? "far, next look at minute " + string(_g.due) : "body, " + actor_tier_name(_a.tier)
    ];
    if (_g.source == "npc") {
        var _n = npc_get(_g.aid);
        if (_n != undefined) array_push(_out, _n.name + ", " + _n.job + " of " + _n.town);
    } else if (_g.source == "spawn") array_push(_out, "zone " + _g.meta.zone);
    var _act = _g.act;
    if (_act == undefined) array_push(_out, "no action");
    else {
        array_push(_out, "action " + _act.kind + " #" + string(_act.serial) + ", minute " + string(_act.start_min) + " -> " + string(_act.eta_min)
            + " (now " + string(clock_total()) + ")");
        var _p = _act.params;
        if (_p[$ "x1"] != undefined) array_push(_out, "to tile " + string(floor(_p.x1 / TILE)) + "," + string(floor(_p.y1 / TILE)));
    }
    return _out;
}

function sim_inspect__refresh() {
    var _I = global.__simins;
    var _S = global.__sim;
    for (var _c = 0; _c < SIMINS_CHUNKS * SIMINS_CHUNKS; _c++) { _I.n[_c] = 0; _I.tier[_c] = 2; }
    for (var _i = 0; _i < array_length(_S.list); _i++) {
        var _g = _S.list[_i];
        if (_g.map_id != WMAPS_OVERWORLD) continue;
        var _x = floor(_g.px / CHUNK_PX), _y = floor(_g.py / CHUNK_PX);
        if (_x < 0 || _y < 0 || _x >= SIMINS_CHUNKS || _y >= SIMINS_CHUNKS) continue;
        var _k = _y * SIMINS_CHUNKS + _x;
        _I.n[_k] += 1;
        if (_g.body) {
            var _a = actor_get(_g.aid);
            if (_a != undefined) _I.tier[_k] = min(_I.tier[_k], _a.tier);
        }
    }
    var _lines = ["agents " + string(sim_agent_count()) + ", bodies " + string(array_length(_S.bodies)) + ", " + clock_string()];
    if (_I.mode == 2) array_push(_lines, "monster pressure: not yet (Step 59)");
    if (_I.mode == 3) {                                          // Step 51: towns by 7-day trend (red falling, green rising)
        var _tids = town_ids();
        var _rise = 0, _fall = 0, _decl = 0;
        for (var _ti = 0; _ti < array_length(_tids); _ti++) {
            var _tr = town_pros_trend(_tids[_ti]);
            if (_tr > 0.5) _rise += 1; else if (_tr < -0.5) _fall += 1;
            if (town_pros_state(_tids[_ti]).declining) _decl += 1;
        }
        array_push(_lines, "prosperity: " + string(_rise) + " rising, " + string(_fall) + " falling, " + string(_decl) + " in decline");
    }
    var _sel = (_I.selected > 0) ? sim_agent(_I.selected) : undefined;
    if (_sel == undefined) array_push(_lines, "click a coloured square to pick an agent");
    else {
        var _d = sim_agent_describe(_sel);
        for (var _j = 0; _j < array_length(_d); _j++) array_push(_lines, _d[_j]);
    }
    _I.runs = [];
    for (var _r = 0; _r < array_length(_lines); _r++) array_push(_I.runs, ui_text_build(_lines[_r], FontSize.BODY, 0));
    for (var _b = 0; _b < array_length(_I.buttons); _b++)
        if (_I.buttons[_b].run == undefined) _I.buttons[_b].run = ui_text_build(_I.buttons[_b].label, FontSize.BODY, 0);
}

function sim_inspect__draw() {
    var _I = global.__simins;
    if (_I == undefined || !_I.open || array_length(_I.runs) == 0) return;
    var _side = SIMINS_CHUNKS * SIMINS_CELL;
    var _tx = SIMINS_X + max(_side, 384) + 12;
    var _w = 0;
    for (var _r = 0; _r < array_length(_I.runs); _r++) _w = max(_w, _I.runs[_r].w);
    render_rect(SIMINS_X - 4, SIMINS_Y - 28, max(_side, 384) + 8, _side + 60, c_black, 0.85);
    render_rect(_tx - 6, SIMINS_Y - 28, _w + 12, 12 + array_length(_I.runs) * 18, c_black, 0.85);
    for (var _y = 0; _y < SIMINS_CHUNKS; _y++) {
        for (var _x = 0; _x < SIMINS_CHUNKS; _x++) {
            var _k = _y * SIMINS_CHUNKS + _x;
            if (_I.n[_k] <= 0 || _I.mode >= 2) continue;
            var _col = (_I.mode == 0) ? merge_colour(c_blue, c_red, min(1, (_I.n[_k] - 1) / 10))
                : ((_I.tier[_k] == ActorTier.ACTIVE) ? c_lime : ((_I.tier[_k] == ActorTier.NEAR) ? c_yellow : c_gray));
            render_rect(SIMINS_X + _x * SIMINS_CELL, SIMINS_Y + _y * SIMINS_CELL, SIMINS_CELL, SIMINS_CELL, _col, 1);
        }
    }
    if (_I.mode == 3) {                                          // Step 51: the real prosperity heatmap, one cell per town
        var _tw = town_ids();
        for (var _ti = 0; _ti < array_length(_tw); _ti++) {
            var _TT = town_get(_tw[_ti]);
            var _hx = _TT.plan.centre[0] div CHUNK_TILES, _hy = _TT.plan.centre[1] div CHUNK_TILES;
            if (_hx < 0 || _hy < 0 || _hx >= SIMINS_CHUNKS || _hy >= SIMINS_CHUNKS) continue;
            var _hc = merge_colour(c_red, c_lime, clamp(0.5 + town_pros_trend(_tw[_ti]) / 8, 0, 1));
            render_rect(SIMINS_X + _hx * SIMINS_CELL, SIMINS_Y + _hy * SIMINS_CELL, SIMINS_CELL, SIMINS_CELL, _hc, 1);
        }
    }
    var _A = global.__actor;
    if (_A.cur_map == WMAPS_OVERWORLD)
        render_rect(SIMINS_X + floor(_A.ref_x / CHUNK_PX) * SIMINS_CELL, SIMINS_Y + floor(_A.ref_y / CHUNK_PX) * SIMINS_CELL, SIMINS_CELL, SIMINS_CELL, c_white, 1);
    var _sel = (_I.selected > 0) ? sim_agent(_I.selected) : undefined;
    if (_sel != undefined && _sel.map_id == WMAPS_OVERWORLD)
        render_rect(SIMINS_X + floor(_sel.px / CHUNK_PX) * SIMINS_CELL, SIMINS_Y + floor(_sel.py / CHUNK_PX) * SIMINS_CELL, SIMINS_CELL, SIMINS_CELL, c_fuchsia, 1);
    var _speed = global.__simcu.rate;
    for (var _i = 0; _i < array_length(_I.buttons); _i++) {
        var _b = _I.buttons[_i];
        if (_b.run == undefined) continue;
        var _on = (_i == _I.mode) || (_i == 4 && _speed == 1) || (_i == 5 && _speed == 10) || (_i == 6 && _speed == 100);
        render_rect(_b.bx, _b.by, _b.bw, _b.bh, _on ? make_colour_rgb(110, 90, 40) : make_colour_rgb(50, 50, 60), 1);
        ui_text_draw_run(_b.run, _b.bx + (_b.bw - _b.run.w) div 2, _b.by + 3, c_white);
    }
    for (var _t = 0; _t < array_length(_I.runs); _t++) ui_text_draw_run(_I.runs[_t], _tx, SIMINS_Y - 22 + _t * 18, c_white);
}

// ----- console -----

function sim_inspect__cmd_open(_args) {
    sim_inspect__set_open(!global.__simins.open);
    con_ok("sim inspector " + (global.__simins.open ? "open (close the console to use it)" : "closed"));
}

function sim_inspect__cmd_fight(_args) {
    var _res = sim_fight_resolve([_args.a], [_args.b]);
    if (_res == undefined) { con_error("both ids must be living agents (see `sim agent`)"); return; }
    sim_fight_apply(_res);
    for (var _i = 0; _i < array_length(_res.hp_loss); _i++)
        con_print("#" + string(_res.hp_loss[_i].id) + " lost " + string(round(_res.hp_loss[_i].loss * 100)) + "%");
    con_ok("winner side " + ((_res.winner == 0) ? "#" + string(_args.a) : "#" + string(_args.b)) + ", " + string(array_length(_res.casualties))
        + " dead (agents with a body are not touched)");
}

function sim_inspect__cmd_promote(_args) {
    if (!world_maps_active() || actor_player_hero() == undefined) { con_error("in the world only"); return; }
    var _h = actor_player_hero();
    var _M = world_maps_map();
    var _g = new SimAgent();
    _g.def_id = NPC_DEF;
    var _n = clamp(_args.n, 1, 10000), _bad = 0, _none = 0, _tried = 0;
    for (var _i = 0; _i < _n; _i++) {
        var _px = _h.pos_x + (rng_hash01(_i, 1, SIM_SALT) - 0.5) * 1200;
        var _py = _h.pos_y + (rng_hash01(_i, 2, SIM_SALT) - 0.5) * 1200;
        if (!map_chunk_resident(_M, floor(_px / CHUNK_PX), floor(_py / CHUNK_PX))) continue;
        _tried += 1;
        var _s = sim_spot(_g, _px, _py, _h.pos_x, _h.pos_y);
        if (_s == undefined) _none += 1;
        else if (!nav_circle_free(_M, _s[0], _s[1], actor_def(NPC_DEF).radius)) _bad += 1;
    }
    var _line = string(_tried) + " positions, " + string(_bad) + " inside solids, " + string(_none) + " without a free spot";
    if (_bad == 0) con_ok(_line); else con_error(_line);
}

function sim_inspect__cmd_speed(_args) {
    sim_speed_set(_args.x);
    con_ok("sim speed x" + string(global.__simcu.rate));
}

function sim_inspect__cmd_run(_args) {
    var _why = sim_run_start(_args.days, _args.seed, string_lower(_args.csv) == "csv");
    if (_why != "") con_error("simrun: " + _why);
    else con_ok("simrun " + string(_args.days) + " days started (close the console to watch the bar)");
}

function sim_inspect__cmd_load(_args) {
    if (_args.days < 1 || _args.days > 1000) { con_error("days must be 1..1000"); return; }
    sim_run_after_load(_args.slot, _args.days, -1, false);
    con_ok("loading slot " + _args.slot + ", then simrun " + string(_args.days) + " days");
}

function sim_inspect__cmd_hash(_args) {
    if (!save_game_active()) { con_error("no game in progress"); return; }
    npc_presence_register_all();
    var _parts = [];
    var _h = save_state_hash(_parts);
    for (var _i = 0; _i < array_length(_parts); _i++) con_print(_parts[_i][0] + " " + string(_parts[_i][1]));
    con_ok("state hash " + string(_h));
}
