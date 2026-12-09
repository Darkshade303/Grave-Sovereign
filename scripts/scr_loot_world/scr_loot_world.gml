/// scr_loot_world (IDE folder Items) — Step 32 world items (plain structs, no instances), pickup and magnetism, the
/// kill -> loot hook, corpse loot, the loot filter and the save module `loot`. Rolling: scr_loot_tables.
/// Budget: <= 0.5 ms per frame with 300 items (not measured). Docs: docs/systems/loot.md.

#macro LOOT_OWNER "loot"

/// A fresh state (selftests swap a private one in).
function loot__state_new() {
    return { items: [], next_id: 1, corpse: {}, filter: "common" };
}

/// @function loot_init()
/// @description Boot, after inv_init, combat_init, corpse_init, actor_interact_init, save_init and loot_tables_init.
function loot_init() {
    global.__loot = {
        S: loot__state_new(), tick: 0, quiet: false,
        drawer: rq_drawer_register("loot_item", loot__draw_item),
        full_until: 0
    };
    actor_interact_handler_register("loot_pickup", loot__do_pickup);
    render_register(RenderPass.ENTITIES, LOOT_OWNER, loot__submit, 24);
    render_register(RenderPass.GUI, LOOT_OWNER, loot__draw_labels, 5);
    save_register("loot", 1, loot__save, loot__load, undefined, 156, ["inv", "corpses"]);
    save_register_fixup("loot", loot__fixup);
}

/// @function loot_world_items()
/// @returns {Array<Struct>} Live world items (read only)
function loot_world_items() { return global.__loot.S.items; }

/// @function loot_world_count()
/// @returns {Real}
function loot_world_count() { return array_length(global.__loot.S.items); }

/// @function loot_filter_get()
/// @returns {String}
function loot_filter_get() { return global.__loot.S.filter; }

/// @function loot_filter_set(rarity)
/// @returns {Bool} False for an unknown rarity
function loot_filter_set(_r) {
    if (!array_contains(loot_rarity_ids(), _r)) return false;
    global.__loot.S.filter = _r;
    return true;
}

/// @function loot_despawn_seconds(rarity, quest, dropped)
/// @returns {Real} Real seconds, -1 = never
function loot_despawn_seconds(_rarity, _quest, _dropped) {
    if (_quest) return -1;
    var _o = loot_rarity_order(_rarity);
    if (_o >= 3) return -1;
    if (_dropped) return data_bal("loot.despawn_dropped_s", 1800);
    return data_bal("loot.despawn_s." + loot_rarity_ids()[_o], (_o == 0) ? 120 : ((_o == 1) ? 240 : 600));
}

/// True for items the cap may never remove.
function loot__protected(_w) {
    return _w.stack != undefined && (loot_rarity_order(_w.stack.rarity) >= 3 || _w.quest || inv_is_locked(_w.stack));
}

/// Over the cap: the oldest item of the lowest rarity goes (never Epic+, quest or locked ones).
function loot__cull() {
    var _S = global.__loot.S;
    var _cap = data_bal("loot.world_cap", 300);
    var _map = _S.items[array_length(_S.items) - 1].map_id;
    var _n = 0, _best = -1, _bo = 99;
    for (var _i = 0; _i < array_length(_S.items); _i++) {        // array order = age order
        var _w = _S.items[_i];
        if (_w.map_id != _map) continue;
        _n += 1;
        if (loot__protected(_w)) continue;
        var _o = (_w.stack == undefined) ? 0 : loot_rarity_order(_w.stack.rarity);
        if (_o < _bo) { _bo = _o; _best = _i; }
    }
    if (_n > _cap && _best >= 0) loot__remove(_best);
}

/// Removes by array index.
function loot__remove(_i) {
    var _S = global.__loot.S;
    var _w = _S.items[_i];
    if (_w.iid >= 0) actor_interact_unregister(_w.iid);
    array_delete(_S.items, _i, 1);
}

/// @function loot_world_add(stack, map_id, x, y, [dropped], [gold], [toss])
/// @description Puts a stack (or a gold pile: stack undefined) on the ground. The stack is taken over, not copied.
/// @returns {Struct} The world item
function loot_world_add(_stack, _map, _x, _y, _dropped = false, _gold = 0, _toss = false) {
    var _S = global.__loot.S;
    var _def = (_stack == undefined) ? undefined : item_def(_stack.def_id);
    var _quest = (_def != undefined && _def.type == "quest");
    var _w = {
        wid: _S.next_id, stack: _stack, gold: _gold, map_id: _map, px: _x, py: _y, vx: 0, vy: 0, toss: 0,
        ttl: loot_despawn_seconds((_stack == undefined) ? "common" : _stack.rarity, _quest, _dropped),
        quest: _quest, dropped: _dropped, iid: -1, run: undefined
    };
    _S.next_id += 1;
    if (_toss) {
        var _a = (rng_next(rng_get("cosmetic")) / RNG_2POW32) * 360;
        var _d = 8 + (rng_next(rng_get("cosmetic")) / RNG_2POW32) * 14;
        _w.toss = data_bal("loot.toss_s", 0.35);
        _w.vx = lengthdir_x(_d, _a) / _w.toss;
        _w.vy = lengthdir_y(_d, _a) / _w.toss;
    }
    array_push(_S.items, _w);
    loot__cull();
    return _w;
}

/// @function loot_spill(result, map_id, x, y)
/// @description A roll result bursts onto the ground around a point.
function loot_spill(_res, _map, _x, _y) {
    if (_res.gold > 0) loot_world_add(undefined, _map, _x, _y, false, _res.gold, true);
    for (var _i = 0; _i < array_length(_res.stacks); _i++) loot_world_add(_res.stacks[_i], _map, _x, _y, false, 0, true);
}

/// @function loot_clear()
function loot_clear() {
    var _S = global.__loot.S;
    for (var _i = array_length(_S.items) - 1; _i >= 0; _i--) loot__remove(_i);
    _S.corpse = {};
}

// ---- notifications ----------------------------------------------------------------------------------------------

/// @function loot_notify(stack, n)
/// Feed line per unit (the feed merges equal lines into "name x N"); Epic+ also a toast.
function loot_notify(_stack, _n) {
    if (global.__loot.quiet) return;
    var _name = item_name(_stack);
    var _o = loot_rarity_order(_stack.rarity);
    var _tok = (_o == 0) ? "text" : "rar_" + _stack.rarity;
    repeat (min(_n, 99)) hud_feed(_name, _tok);
    if (_o >= 3) ui_toast(_name, "good", 3);
}

function loot__gold(_amount) {
    econ_add(max(1, round(_amount * econ_loot_gold_mult())), "loot");        // Step 50: the inflation guard may trim loot gold
    if (!global.__loot.quiet) hud_feed(T("ui.hud.loot_gold", [_amount]));
}

// ---- pickup -----------------------------------------------------------------------------------------------------

/// True when the item flies to the hero by itself (gold and stackables at or above the filter, never player drops).
function loot__auto(_w, _filter_order) {
    if (_w.dropped || _w.toss > 0) return false;
    if (_w.stack == undefined) return true;
    if (loot_rarity_order(_w.stack.rarity) < _filter_order) return false;
    return item_stack_max(_w.stack) > 1;
}

/// @returns {Bool} True when the item left the ground
function loot__take(_i) {
    var _S = global.__loot.S;
    var _w = _S.items[_i];
    if (_w.stack == undefined) {
        loot__gold(_w.gold);
        loot__remove(_i);
        return true;
    }
    var _before = _w.stack.count;
    var _def_id = _w.stack.def_id;
    var _copy = item_clone(_w.stack);
    var _left = inv_add(inv_backpack(), _w.stack);
    if (_left >= _before) return false;
    loot_notify(_copy, _before - _left);
    evt_emit("item_picked_up", { def_id: _def_id, count: _before - _left, source: _w.dropped ? "dropped" : "loot" });
    if (_left > 0) { _w.stack.count = _left; return false; }
    loot__remove(_i);
    return true;
}

function loot__index_of(_wid) {
    var _a = global.__loot.S.items;
    for (var _i = 0; _i < array_length(_a); _i++) if (_a[_i].wid == _wid) return _i;
    return -1;
}

function loot__do_pickup(_I, _V, _a) {
    var _i = loot__index_of(_I.data);
    if (_i < 0) return "";
    return loot__take(_i) ? "" : T("inv.msg.full");
}

/// @function loot_update(tick)
/// @description obj_game Step after corpse_update. Near items every frame; timers and prompts for the rest once a second.
function loot_update(_tick) {
    if (!_tick) return;
    var _L = global.__loot;
    var _S = _L.S;
    _L.tick += 1;
    var _second = (_L.tick mod 60 == 0);
    if (_second) loot__corpse_check();
    var _n = array_length(_S.items);
    if (_n == 0) return;
    var _h = actor_player_hero();
    var _map = actor_current_map_id();
    var _active = data_bal("loot.update_px", 400);
    var _contact = data_bal("loot.pickup_px", 14);
    var _magnet = data_bal("loot.magnet_px", 48);
    var _fo = loot_rarity_order(_S.filter);
    for (var _i = _n - 1; _i >= 0; _i--) {
        var _w = _S.items[_i];
        if (_second && _w.ttl >= 0) {
            _w.ttl -= 1;
            if (_w.ttl < 0 || _w.ttl == 0) { loot__remove(_i); continue; }
        }
        if (_h == undefined || _w.map_id != _map) continue;
        var _d = point_distance(_h.pos_x, _h.pos_y, _w.px, _w.py);
        if (_d > _active) continue;
        if (_w.toss > 0) {
            _w.px += _w.vx * DT;
            _w.py += _w.vy * DT;
            _w.toss -= DT;
            continue;
        }
        if (_h.alive && loot__auto(_w, _fo) && _d <= _magnet) {
            if (_w.stack != undefined && !loot__fits(_w.stack)) {
                if (_d <= _contact && current_time >= _L.full_until) {
                    ui_toast(T("inv.msg.full"), "bad", 2);
                    _L.full_until = current_time + 3000;
                }
            } else if (_d <= _contact) {
                loot__take(_i);
                continue;
            } else {
                var _step = min(_d, data_bal("loot.magnet_speed", 140) * DT);
                var _dir = point_direction(_w.px, _w.py, _h.pos_x, _h.pos_y);
                _w.px += lengthdir_x(_step, _dir);
                _w.py += lengthdir_y(_step, _dir);
                continue;
            }
        }
        // prompt for everything that does not come by itself
        var _want = (_d <= 48 && _w.stack != undefined && !loot__auto(_w, _fo));
        if (_want && _w.iid < 0) {
            var _v = actor_interact_verb("pickup", "inv.verb.pickup", "loot_pickup");
            _v.label_text = T("loot.verb.pickup", { name: item_name(_w.stack) });
            _w.iid = actor_interact_register(InteractKind.GENERIC, _w.map_id, _w.px, _w.py, [_v], { owner: LOOT_OWNER, data: _w.wid });
        } else if (!_want && _w.iid >= 0) {
            actor_interact_unregister(_w.iid);
            _w.iid = -1;
        }
    }
}

/// Room for at least one unit in the backpack?
function loot__fits(_stack) {
    var _c = inv_backpack();
    if (inv_first_free(_c) >= 0) return true;
    for (var _i = 0; _i < _c.capacity; _i++) {
        var _t = _c.slots[_i];
        if (_t != undefined && item_can_merge(_t, _stack) && _t.count < item_stack_max(_t)) return true;
    }
    return false;
}

// ---- drawing ----------------------------------------------------------------------------------------------------

function loot__visible(_w, _map) {
    return _w.map_id == _map && _w.px > cam_view_x() - 32 && _w.px < cam_view_x() + VIEW_W + 32
        && _w.py > cam_view_y() - 32 && _w.py < cam_view_y() + VIEW_H + 64;
}

function loot__submit() {
    var _a = global.__loot.S.items;
    var _map = actor_current_map_id();
    for (var _i = 0; _i < array_length(_a); _i++) {
        var _w = _a[_i];
        if (loot__visible(_w, _map)) rq_submit(render_rq(), _w.py, 0, global.__loot.drawer, _i);
    }
}

function loot__draw_item(_i) {
    static _gold = [-1, -1, -1];
    static _glow = {};
    static _beam = {};
    var _a = global.__loot.S.items;
    if (_i >= array_length(_a)) return;
    var _w = _a[_i];
    var _hop = (_w.toss > 0) ? sin(pi * clamp(_w.toss / max(0.01, data_bal("loot.toss_s", 0.35)), 0, 1)) * 8 : 0;
    if (_w.stack == undefined) {
        var _g = (_w.gold < 20) ? 0 : ((_w.gold < 100) ? 1 : 2);
        if (_gold[_g] < 0) _gold[_g] = asset_frame("fx/loot_gold/" + string(_g));
        asset_draw(_gold[_g], _w.px - 8, _w.py - 12 - _hop);
        return;
    }
    var _r = _w.stack.rarity;
    var _o = loot_rarity_order(_r);
    if (_o >= 1) {
        var _gl = _glow[$ _r];
        if (_gl == undefined) { _gl = asset_frame("fx/loot_glow/" + _r); _glow[$ _r] = _gl; }
        asset_draw(_gl, _w.px - 8, _w.py - 12, false, c_white, 0.6 + 0.4 * sin(current_time / 250));
    }
    if (_o >= 2) {
        var _bm = _beam[$ _r];
        if (_bm == undefined) { _bm = asset_frame("fx/loot_beam/" + _r); _beam[$ _r] = _bm; }
        asset_draw(_bm, _w.px - 4, _w.py - 52, false, c_white, 0.7);
    }
    asset_draw(inv_icon(_w.stack), _w.px - 6, _w.py - 10 - _hop, false, c_white, 1, 0.5);
}

/// Names of nearby items at or above the filter (GUI pass: crisp text).
function loot__draw_labels() {
    var _a = global.__loot.S.items;
    if (array_length(_a) == 0 || ui_top() != undefined) return;
    var _map = actor_current_map_id();
    var _fo = loot_rarity_order(global.__loot.S.filter);
    var _sh = ui_theme_colour("shadow");
    var _shown = 0;
    for (var _i = array_length(_a) - 1; _i >= 0 && _shown < data_bal("loot.labels_max", 24); _i--) {
        var _w = _a[_i];
        if (_w.stack == undefined || _w.toss > 0 || !loot__visible(_w, _map)) continue;
        var _o = loot_rarity_order(_w.stack.rarity);
        if (_o < _fo) continue;
        if (_w.run == undefined) _w.run = ui_text_build(item_name(_w.stack), FontSize.BODY, 0);
        var _col = ui_theme_colour((_o == 0) ? "text" : "rar_" + _w.stack.rarity);
        ui_text_draw_run(_w.run, floor(render_world_to_gui_x(_w.px) - _w.run.w / 2),
            floor(render_world_to_gui_y(_w.py - 14) - _w.run.h), _col, 1, 0, 0, UiFx.OUTLINE, _sh);
        _shown += 1;
    }
}

// ---- kills and corpses ------------------------------------------------------------------------------------------

/// @function loot_kill_ctx(actor)
/// @returns {Struct} Roll context of a dying creature
function loot_kill_ctx(_t) {
    static _seasons = ["spring", "summer", "autumn", "winter"];
    var _B = _t.cb;
    var _D = actor_def(_t.def_id);
    var _row = corpse_species_row(_t.def_id);
    var _hero = actor_player_hero();
    return loot_ctx({
        level: stats_level(_t),
        tags: (_row != undefined) ? data_get(_row, "tags", []) : [],
        rank: (_D != undefined && (_D[$ "variant"] ?? "") == "elite_") ? "elite" : "normal",
        credit: (_B != undefined) ? combat_credit_name(_B.last_kind) : "none",
        season: _seasons[clock_season()],
        time: clock_is_night() ? "night" : "day",
        weather: weather_state(),
        luck: (_hero != undefined) ? actor_get_stat(_hero, "luck") : 0
    });
}

/// @function loot_on_death(actor, corpse_uid)
/// @description The one roll of a kill (combat__loot_hook). corpse_uid -1 = no corpse record.
function loot_on_death(_t, _uid) {
    if (_t.map_id == ACTOR_SELFTEST_MAP || (_t.kind != ActorKind.MONSTER && _t.kind != ActorKind.ANIMAL)) return;
    if (ai_npc_take_loot(_t)) return;                       // Step 47: a townsperson's kill
    var _row = corpse_species_row(_t.def_id);
    var _tid = (_row != undefined) ? (_row[$ "loot_table"] ?? "") : "";
    var _t_row = data_row("loot_tables", _tid);
    if (_t_row == undefined) return;
    var _ctx = loot_kill_ctx(_t);
    var _res = loot_roll(_tid, _ctx);
    if (story_greymoor_in_region()) {                       // Step 42 knobs
        _res.gold = round(_res.gold * story_greymoor_knob("crowns_mult", 1));
        if (story_greymoor_knob("drop_rate_mult", 1) > 1 && rng_real01(rng_get("loot")) < story_greymoor_knob("drop_rate_mult", 1) - 1) {
            var _more = loot_roll(_tid, _ctx);
            for (var _gm = 0; _gm < array_length(_more.stacks); _gm++) array_push(_res.stacks, _more.stacks[_gm]);
        }
    }
    // monster crowns scale with level
    _res.gold = floor(_res.gold * (1 + data_bal("loot.gold_per_level", 0.1) * _ctx.level) + 0.5);
    var _count = array_length(_res.stacks) + ((_res.gold > 0) ? 1 : 0);
    if (_count == 0) return;
    if (data_get(_t_row, "delivery", "ground") == "corpse" && _uid >= 0) {
        global.__loot.S.corpse[$ string(_uid)] = { gold: _res.gold, stacks: _res.stacks, map_id: _t.map_id, px: _t.pos_x, py: _t.pos_y };
    } else loot_spill(_res, _t.map_id, _t.pos_x, _t.pos_y);
    evt_emit("loot_dropped", { table: _tid, source: _t.def_id, count: _count });
}

/// @function loot_corpse_put(corpse_uid, gold, stacks, map_id, px, py)
/// @description Step 48: what a dead townsperson carried.
function loot_corpse_put(_uid, _gold, _stacks, _map, _px, _py) {
    if (_gold <= 0 && array_length(_stacks) == 0) return;
    global.__loot.S.corpse[$ string(_uid)] = { gold: _gold, stacks: _stacks, map_id: _map, px: _px, py: _py };
}

/// @function loot_corpse_open(corpse_uid)
/// @description The corpse "Loot" verb: crowns at once, items in the panel beside the backpack.
/// @returns {String} Message ("" = panel opened)
function loot_corpse_open(_uid) {
    var _r = global.__loot.S.corpse[$ string(_uid)];
    if (_r == undefined) return T("loot.msg.nothing");
    if (_r.gold > 0) { loot__gold(_r.gold); _r.gold = 0; }
    if (array_length(_r.stacks) == 0) return T("loot.msg.nothing");
    var _c = new Container("corpse:" + string(_uid), "corpse", max(8, array_length(_r.stacks)));
    for (var _i = 0; _i < array_length(_r.stacks); _i++) _c.slots[_i] = _r.stacks[_i];
    _r.box = _c;
    ui_inv_open(_c);
    return "";
}

/// Keeps a corpse record's stacks equal to what is left in its open panel.
function loot__corpse_sync(_r) {
    if (_r[$ "box"] == undefined) return;
    var _out = [];
    for (var _i = 0; _i < _r.box.capacity; _i++) if (_r.box.slots[_i] != undefined) array_push(_out, _r.box.slots[_i]);
    _r.stacks = _out;
}

/// Corpses that are gone: leftover Rare+ stacks drop to the ground, the rest vanish.
function loot__corpse_check() {
    var _S = global.__loot.S;
    var _k = variable_struct_get_names(_S.corpse);
    for (var _i = 0; _i < array_length(_k); _i++) {
        var _r = _S.corpse[$ _k[_i]];
        loot__corpse_sync(_r);
        if (combat_corpse_index(real(_k[_i])) >= 0) continue;
        for (var _j = 0; _j < array_length(_r.stacks); _j++)
            if (loot_rarity_order(_r.stacks[_j].rarity) >= 2) loot_world_add(_r.stacks[_j], _r.map_id, _r.px, _r.py, false, 0, true);
        variable_struct_remove(_S.corpse, _k[_i]);
    }
}

// ---- save module `loot` -----------------------------------------------------------------------------------------

function loot__save() {
    var _S = global.__loot.S;
    var _items = [];
    for (var _i = 0; _i < array_length(_S.items); _i++) {
        var _w = _S.items[_i];
        var _o = { map: _w.map_id, x: _w.px, y: _w.py, ttl: _w.ttl, drop: _w.dropped, gold: _w.gold };
        if (_w.stack != undefined) _o.s = item_serialize(_w.stack);
        array_push(_items, _o);
    }
    var _corpse = {};
    var _k = variable_struct_get_names(_S.corpse);
    for (var _c = 0; _c < array_length(_k); _c++) {
        var _r = _S.corpse[$ _k[_c]];
        loot__corpse_sync(_r);
        var _st = [];
        for (var _j = 0; _j < array_length(_r.stacks); _j++) array_push(_st, item_serialize(_r.stacks[_j]));
        _corpse[$ _k[_c]] = { gold: _r.gold, s: _st, map: _r.map_id, x: _r.px, y: _r.py };
    }
    var _roll = loot_state_get();
    return { filter: _S.filter, items: _items, corpse: _corpse, pity: _roll.pity, once: _roll.once };
}

function loot__load(_d, _bufs) {
    actor_interact_unregister_owner(LOOT_OWNER);
    global.__loot.S = loot__state_new();
    loot_state_set(_d);
    if (!is_struct(_d)) return;
    var _S = global.__loot.S;
    loot_filter_set(_d[$ "filter"] ?? "common");
    var _items = _d[$ "items"] ?? [];
    for (var _i = 0; _i < array_length(_items); _i++) {
        var _o = _items[_i];
        var _s = (_o[$ "s"] != undefined) ? item_deserialize(_o.s) : undefined;
        if (_s == undefined && (_o[$ "gold"] ?? 0) <= 0) continue;
        var _w = loot_world_add(_s, _o.map, _o.x, _o.y, _o[$ "drop"] ?? false, _o[$ "gold"] ?? 0);
        _w.ttl = _o[$ "ttl"] ?? _w.ttl;
    }
    var _corpse = _d[$ "corpse"] ?? {};
    var _k = variable_struct_get_names(_corpse);
    for (var _c = 0; _c < array_length(_k); _c++) {
        var _q = _corpse[$ _k[_c]];
        var _st = [];
        var _list = _q[$ "s"] ?? [];
        for (var _j = 0; _j < array_length(_list); _j++) {
            var _it = item_deserialize(_list[_j]);
            if (_it != undefined) array_push(_st, _it);
        }
        _S.corpse[$ _k[_c]] = { gold: _q[$ "gold"] ?? 0, stacks: _st, map_id: _q[$ "map"] ?? "", px: _q[$ "x"] ?? 0, py: _q[$ "y"] ?? 0 };
    }
}

/// Moves Step 31's saved ground stubs into the world (also covers saves made before this module existed).
function loot__fixup() {
    var _old = inv_ground_legacy_take();
    for (var _i = 0; _i < array_length(_old); _i++) {
        var _g = _old[_i];
        loot_world_add(_g.stack, _g.map_id, _g.px, _g.py, true);
    }
}
