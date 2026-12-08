// scr_story_greymoor (IDE folder Story) — Step 42: the Greymoor Marches. data/greymoor.json holds zone overrides and
// run-time placements (npc, pack, prop, gate, portal, structure, station, shrine) written by
// tools/worldgen/scenes/build_greymoor.py. The overworld file is never changed. Save module `greymoor` (order 175):
// spawned packs, placed structures, boss fight state. Boss moves: scr_story_greymoor_boss. Docs: docs/systems/greymoor.md.

#macro GM_OWNER     "greymoor"
#macro GM_NEAR_PX   640         // placements become real when the hero is this close (overworld)

/// @function story_greymoor_words()
/// @description Boot, before quest_init: the expression words the Greymoor quests use.
function story_greymoor_words() {
    story_expr_register("spell_known", 1, 1, function(_a) { return spell_knows(string(_a[0])); });
    story_expr_register("spell_on_hotbar", 1, 1, function(_a) {
        for (var _i = 0; _i < SPELL_SLOTS; _i++) if (spell_hotbar_get(_i) == string(_a[0])) return true;
        return false;
    });
    story_expr_register("unspent_points", 0, 0, function(_a) {
        var _h = actor_player_hero();
        return (_h == undefined) ? 0 : stats_attr_points(_h);
    });
    story_expr_register("legion_count", 0, 0, function(_a) { return array_length(legion_entries()); });
}

/// @function story_greymoor_init()
/// @description Boot, after quest_init, story_tutorial_init, actor_interact_init, craft_world_init, world_shrine_init.
function story_greymoor_init() {
    data_register_type("greymoor", "data/greymoor.json", story_gm__validate);
    global.__gm = {
        S: story_gm__fresh(),
        built: false, map: "", rows: [], zones: {}, drawer: rq_drawer_register("greymoor_prop", story_gm__draw_one),
        tick: 0, handles: {}, blocked: {}, rat_t: 0, shrines_added: false
    };
    actor_interact_handler_register("gm_enter", story_gm__do_enter);
    actor_interact_handler_register("gm_unlock", story_gm__do_unlock);
    actor_interact_handler_register("gm_stash", function(_I, _V, _a) { ui_inv_open(inv_stash(_I.data)); });
    save_register("greymoor", 1, story_gm__save, story_gm__load, story_gm__migrate, 175);
    render_register(RenderPass.ENTITIES, GM_OWNER, story_gm__submit, 23);
    evt_on("load_finished", GM_OWNER, story_gm__on_reset);
    evt_on("save_new_game_started", GM_OWNER, story_gm__on_new);
    evt_on("actor_killed", GM_OWNER, story_gm__on_killed);
    evt_on("legion_stored", GM_OWNER, function(_p) { if (actor_player_hero() != undefined && quest_state("whispers") == "active") story_flag_set("greymoor.legion_stored", true); });
    evt_on("legion_summoned", GM_OWNER, function(_p) { if (quest_state("whispers") == "active") story_flag_set("greymoor.legion_summoned", true); });
    story_greymoor_boss_init();
}

function story_gm__fresh() {
    return { spawned: {}, placed: {}, boss: {} };
}

function story_gm__validate(_row, _errs) {
    data_check(_row, "kind", "string", true, _errs);
}

/// @function story_greymoor_knob(name, default)
/// @returns {Real} balance.json `greymoor.<name>`
function story_greymoor_knob(_name, _def) {
    return data_bal("greymoor." + _name, _def);
}

/// @function story_greymoor_zone(zone_id)
/// @returns {Struct|Undefined} The zone override row (species, levels, cap)
function story_greymoor_zone(_id) {
    var _r = data_row("greymoor", _id);
    return (_r != undefined && _r.kind == "zone") ? _r : undefined;
}

/// @function story_greymoor_in_region()
/// @returns {Bool} The hero is still a Greymoor-level character (the xp / crowns / drop knobs apply)
function story_greymoor_in_region() {
    var _h = actor_player_hero();
    return _h != undefined && stats_level(_h) <= story_greymoor_knob("level_max", 10);
}

/// @function story_greymoor_xp(amount)
function story_greymoor_xp(_xp) {
    return story_greymoor_in_region() ? max(1, round(_xp * story_greymoor_knob("xp_mult", 1))) : _xp;
}

// =====================================================================================
// Update
// =====================================================================================

/// @function story_greymoor_update(tick)
/// @description obj_game Step. Rebuilds the placements on a map change, then makes nearby ones real (4 Hz).
function story_greymoor_update(_tick) {
    var _G = global.__gm;
    if (_G == undefined || !world_loaded() || !world_maps_active()) return;
    if (!_G.shrines_added) story_gm__shrines();
    var _map = world_maps_current_id();
    if (!_G.built || _G.map != _map) story_gm__build(_map);
    story_greymoor_boss_update(_tick);
    _G.tick += 1;
    if (_G.tick < 15) return;
    _G.tick = 0;
    var _h = actor_player_hero();
    if (_h == undefined || _h.map_id != _map || story_prologue_calm()) return;
    for (var _i = 0; _i < array_length(_G.rows); _i++) {
        var _r = _G.rows[_i];
        if (_map == WMAPS_OVERWORLD && point_distance(_h.pos_x, _h.pos_y, _r.x * TILE, _r.y * TILE) > GM_NEAR_PX) continue;
        switch (_r.kind) {
            case "npc":       story_gm__npc(_r); break;
            case "pack":      story_gm__pack(_r); break;
            case "structure": story_gm__structure(_r); break;
        }
    }
    story_gm__block();
    story_gm__rat(0.25 * _tick);
}

/// Content shrines exist on every map, so a respawn there works before the map is first entered.
function story_gm__shrines() {
    var _ids = data_ids("greymoor");
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _r = data_row("greymoor", _ids[_i]);
        if (_r.kind == "shrine")
            world_shrine_add_fixed(_r.id, T(_r.name), _r.map, (_r.x + 0.5) * TILE, (_r.y + 0.5) * TILE, "greymoor_marches");
    }
    global.__gm.shrines_added = true;
}

/// Registers this map's interactables, lights and stations.
function story_gm__build(_map) {
    var _G = global.__gm;
    actor_interact_unregister_owner(GM_OWNER);
    light_remove_owner(GM_OWNER);
    _G.rows = [];
    _G.blocked = {};
    var _ids = data_ids("greymoor");
    array_sort(_ids, true);
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _r = data_row("greymoor", _ids[_i]);
        if (_r.kind == "zone") continue;
        if (_r.map != _map) continue;
        array_push(_G.rows, _r);
        var _px = (_r.x + 0.5) * TILE, _py = (_r.y + 1) * TILE - 2;
        switch (_r.kind) {
            case "portal":
                actor_interact_register(InteractKind.SHRINE, _map, _px, _py,
                    [actor_interact_verb("enter", _r.label, "gm_enter")], { owner: GM_OWNER, data: _r.id, range_px: 28, priority: 1 });
                break;
            case "gate":
                if (story_flag_get(_r.flag) != true)
                    actor_interact_register(InteractKind.SHRINE, _map, _px + (_r.width - 1) * TILE * 0.5, _py,
                        [actor_interact_verb("unlock", "greymoor.verb.unlock", "gm_unlock")], { owner: GM_OWNER, data: _r.id, range_px: 36 });
                break;
            case "stash":
                actor_interact_register(InteractKind.CHEST, _map, _px, _py, [actor_interact_verb("stash", "greymoor.verb.stash", "gm_stash")],
                    { owner: GM_OWNER, data: "stash:" + _r.map });
                break;
            case "station":
                craft_station_ensure("gm:" + _r.id, _r.type, 1, _map, (_r.x + craft_station_width(_r.type) * 0.5) * TILE, _py);
                break;
            case "prop":
                if (data_get(_r, "light", 0) > 0) light_add(GM_OWNER, _px, _py - 8, _r.light, make_colour_rgb(255, 170, 90), 1, 0.15);
                break;
        }
    }
    _G.built = true;
    _G.map = _map;
}

function story_gm__npc(_r) {
    var _list = actor_list_map(_r.map);
    for (var _i = 0; _i < array_length(_list); _i++) {
        var _a = _list[_i];
        if (_a.def_id == _r[$ "def"] && _a.alive && !_a.pending) {
            actor_set_invuln(_a, 3600);                 // essential: static NPCs cannot die (TODO(step-55))
            return;
        }
    }
    var _n = actor_create(_r[$ "def"], _r.map, (_r.x + 0.5) * TILE, (_r.y + 1) * TILE - 2);
    if (_n != undefined) actor_set_invuln(_n, 3600);
}

/// A pack appears once per save. Ambient animals (`respawn`) come back when all of them are gone.
function story_gm__pack(_r) {
    var _S = global.__gm.S;
    var _have = _S.spawned[$ _r.id];
    if (_have != undefined) {
        if (!data_get(_r, "respawn", false)) return;
        for (var _k = 0; _k < array_length(_have); _k++) if (actor_get(_have[_k]) != undefined) return;
        var _h = actor_player_hero();
        if (point_distance(_h.pos_x, _h.pos_y, _r.x * TILE, _r.y * TILE) < 400) return;
    }
    var _boss = data_get(_r, "boss", "");
    if (_boss == "warden" && story_flag_get("greymoor.warden_dead") == true) return;
    var _aids = [];
    for (var _i = 0; _i < array_length(_r.defs); _i++) {
        var _a = actor_create(_r.defs[_i], _r.map, (_r.x + 0.5 + (_i mod 3) - ((array_length(_r.defs) > 1) ? 1 : 0)) * TILE,
            (_r.y + 1 + (_i div 3)) * TILE - 2);
        if (_a == undefined) continue;
        story_greymoor_prepare(_a, data_get(_r, "level", 1), _boss);
        array_push(_aids, _a.aid);
    }
    if (array_length(_aids) == 0) return;               // art or ground not ready: try again
    _S.spawned[$ _r.id] = _aids;
    if (_boss != "") _S.boss[$ _boss] = story_greymoor_boss_state(_aids[0]);
}

/// @function story_greymoor_prepare(actor, level, boss)
/// @description Level, health knobs for a Greymoor monster.
function story_greymoor_prepare(_a, _lv, _boss) {
    spawn_apply_level(_a, _lv);
    var _m = story_greymoor_knob("monster_hp_mult", 1) * ((_boss == "warden") ? story_greymoor_knob("warden_hp_mult", 1) : 1);
    if (_m != 1) stats_mod_add(_a, "hp_max", "mul", _m, "greymoor:hp");
    stats_heal_full(_a);
}

function story_gm__structure(_r) {
    var _S = global.__gm.S;
    if (_S.placed[$ _r.id] == true) return;
    var _h = actor_player_hero();
    // never appear on top of the hero
    if (point_distance(_h.pos_x, _h.pos_y, (_r.x + 2) * TILE, (_r.y + 2) * TILE) < 96) return;
    var _M = world_maps_map();
    if (!map_chunk_resident(_M, _r.x >> 5, _r.y >> 5)) return;
    if (bld_place(_r.structure, _r.x, _r.y) < 0)
        log_once("gm.bld." + _r.id, LogLevel.WARN, "greymoor", "structure '" + _r.structure + "' did not fit at " + string(_r.x) + "," + string(_r.y));
    _S.placed[$ _r.id] = true;
}

/// Solid props and closed gates block their tiles (cost byte only: nothing is journalled or baked).
function story_gm__block() {
    var _G = global.__gm;
    var _M = world_maps_map();
    if (_M == undefined) return;
    for (var _i = 0; _i < array_length(_G.rows); _i++) {
        var _r = _G.rows[_i];
        var _w = 0;
        if (_r.kind == "prop" && data_get(_r, "solid", false)) _w = 1;
        else if (_r.kind == "gate") _w = _r.width;
        if (_w == 0) continue;
        var _open = (_r.kind == "gate" && story_flag_get(_r.flag) == true);
        for (var _k = 0; _k < _w; _k++) {
            var _tx = _r.x + _k, _ty = _r.y;
            if (!map_chunk_resident(_M, _tx >> 5, _ty >> 5)) continue;
            var _b = _M.c_buf[(_ty >> 5) * _M.cw + (_tx >> 5)];
            if (_b == -1) continue;
            var _o = ((_ty & 31) << 5) | (_tx & 31);
            var _key = _r.id + ":" + string(_k);
            var _blocked = (buffer_peek(_b, MAP_OFF_COST + _o, buffer_u8) == MAP_COST_BLOCKED);
            if (_open) {
                var _old = _G.blocked[$ _key];
                if (_old != undefined && _blocked) {
                    buffer_poke(_b, MAP_OFF_COST + _o, buffer_u8, _old[0]);
                    buffer_poke(_b, MAP_OFF_FLAGS + _o, buffer_u8, _old[1]);
                }
            } else if (!_blocked) {
                _G.blocked[$ _key] = [buffer_peek(_b, MAP_OFF_COST + _o, buffer_u8), buffer_peek(_b, MAP_OFF_FLAGS + _o, buffer_u8)];
                buffer_poke(_b, MAP_OFF_COST + _o, buffer_u8, MAP_COST_BLOCKED);
                buffer_poke(_b, MAP_OFF_FLAGS + _o, buffer_u8, buffer_peek(_b, MAP_OFF_FLAGS + _o, buffer_u8) | MAP_F_SOLID_O);
            }
        }
    }
}

/// Safety net for "raise your first minion": no corpse nearby for a while = a lone rat turns up.
function story_gm__rat(_dt) {
    var _G = global.__gm;
    if (_dt <= 0 || quest_stage("whispers") != "first" || world_maps_current_id() != WMAPS_OVERWORLD) { _G.rat_t = 0; return; }
    var _h = actor_player_hero();
    if (combat_corpse_find(_h.map_id, _h.pos_x, _h.pos_y, 480, _h.pos_x, _h.pos_y) >= 0) { _G.rat_t = 0; return; }
    _G.rat_t += _dt;
    if (_G.rat_t < story_greymoor_knob("hint_delay_s", 180)) return;
    _G.rat_t = 0;
    var _ang = rng_range(global.rng.ai, 0, 360);
    var _a = actor_create("giant_rat", _h.map_id, _h.pos_x + lengthdir_x(25 * TILE, _ang), _h.pos_y + lengthdir_y(25 * TILE, _ang));
    if (_a == undefined) return;
    story_greymoor_prepare(_a, 2, "");
    hud_feed(T("greymoor.rat_hint"));
}

// =====================================================================================
// Interactions and events
// =====================================================================================

function story_gm__do_enter(_I, _V, _a) {
    var _r = data_row("greymoor", _I.data);
    if (_r == undefined) return;
    var _sign = data_get(_r, "sign", "");
    if (_sign != "") ui_toast(T(_sign), "text", 3);
    map_enter(_r.target, "door");
}

function story_gm__do_unlock(_I, _V, _a) {
    var _r = data_row("greymoor", _I.data);
    if (_r == undefined) return;
    if (!loot_key_try(_r.key)) { ui_toast(T("greymoor.gate.locked"), "bad", 2); return; }
    story_flag_set(_r.flag, true);
    ui_toast(T("greymoor.gate.opened"), "good", 3);
    global.__gm.tick = 14;
}

function story_gm__on_killed(_p) {
    if (_p.def_id == "crowfoot_captain") {
        story_flag_set("greymoor.camp_cleared", true);
        hud_feed(T("greymoor.camp_cleared"), "good");
    } else if (_p.def_id == "barrow_warden") {
        story_flag_set("greymoor.warden_dead", true);
        hud_feed(T("greymoor.warden_dead"), "good");
        evt_emit("boss_defeated", { id: "barrow_warden" });
    }
}

// =====================================================================================
// Drawing
// =====================================================================================

function story_gm__submit() {
    var _G = global.__gm;
    if (_G == undefined || !_G.built || actor_current_map_id() != _G.map) return;
    var _vx = cam_view_x() - 48, _vy = cam_view_y() - 48, _vw = VIEW_W + 96, _vh = VIEW_H + 112;
    var _q = render_rq();
    for (var _i = 0; _i < array_length(_G.rows); _i++) {
        var _r = _G.rows[_i];
        if (data_get(_r, "sprite", "") == "") continue;
        if (_r.kind == "gate" && story_flag_get(_r.flag) == true) continue;
        var _px = _r.x * TILE, _py = (_r.y + 1) * TILE - 2;
        if (_px < _vx || _py < _vy || _px > _vx + _vw || _py > _vy + _vh) continue;
        rq_submit(_q, _py, 0, _G.drawer, _i);
    }
}

function story_gm__draw_one(_i) {
    var _G = global.__gm;
    var _r = _G.rows[_i];
    var _h = _G.handles[$ _r.sprite];
    if (_h == undefined) { _h = asset_frame(_r.sprite); _G.handles[$ _r.sprite] = _h; }
    var _n = (_r.kind == "gate") ? _r.width : 1;
    for (var _k = 0; _k < _n; _k++) asset_draw(_h, (_r.x + _k + 0.5) * TILE, (_r.y + 1) * TILE - 2);
}

// =====================================================================================
// Save module `greymoor`
// =====================================================================================

function story_gm__save() {
    return { format: 1, spawned: global.__gm.S.spawned, placed: global.__gm.S.placed, boss: global.__gm.S.boss };
}

function story_gm__load(_d, _bufs) {
    var _S = story_gm__fresh();
    if (is_struct(_d)) {
        if (is_struct(_d[$ "spawned"])) _S.spawned = _d.spawned;
        if (is_struct(_d[$ "placed"])) _S.placed = _d.placed;
        if (is_struct(_d[$ "boss"])) _S.boss = _d.boss;
    }
    global.__gm.S = _S;
}

function story_gm__migrate(_d, _from, _bufs) {
    return _d;
}

function story_gm__on_new(_p) {
    global.__gm.S = story_gm__fresh();
    story_gm__on_reset(_p);
}

function story_gm__on_reset(_p) {
    global.__gm.built = false;
    global.__gm.rat_t = 0;
}
