// scr_quest_objectives (IDE folder Quests) — Step 39: the objective kind registry, the dispatch index (event, target) ->
// objectives of active quests, progress, polling (reach 4 Hz; done_if / reveal_if / failure / survive 1 Hz) and the
// per-frame update. Cost of an event: O(matching objectives), budget <= 0.1 ms/frame with 40 active objectives.

/// @function quest_objectives_init()
/// @description From quest_init: kinds and event subscriptions.
function quest_objectives_init() {
    var _Q = global.__quest;
    _Q.kinds = {};
    _Q.planned = {};
    quest_kind_register("kill", ["actor_killed"]);
    quest_kind_register("collect", ["item_picked_up", "inv_changed"]);
    quest_kind_register("deliver", ["dialogue_ended"]);
    quest_kind_register("talk", ["dialogue_ended"]);
    quest_kind_register("reach", []);
    quest_kind_register("survive", []);
    quest_kind_register("raise", ["raise_succeeded"]);
    quest_kind_register("craft", ["item_crafted"]);
    quest_kind_register("level", ["level_up"]);
    quest_kind_register("event", []);
    quest_kind_register("escort", ["escort_arrived"]);                  // Step 47: scr_ai_action
    quest_kind_register("burn", ["structure_burned"], "Step 54");
    quest_kind_register("fish", ["fish_caught"], "Step 67");
    quest_kind_register("cook", ["item_cooked"], "Step 69");
    evt_on("flag_changed", QUEST_OWNER, quest__on_world_changed);
    evt_on("level_up", QUEST_OWNER, quest__on_world_changed);
    evt_on("quest_completed", QUEST_OWNER, quest__on_world_changed);
    evt_on("clock_hour_changed", QUEST_OWNER, quest__on_world_changed);
    evt_on("load_finished", QUEST_OWNER, quest__on_world_changed);
    evt_on("hero_died", QUEST_OWNER, quest__on_hero_died);
    evt_on("actor_died", QUEST_OWNER, quest__on_actor_died);
    evt_on("npc_died", QUEST_OWNER, quest__on_npc_died);
}

/// @function quest_subscribe_defs()
/// @description Listens to every event named by an `event` objective of the loaded quests.
function quest_subscribe_defs() {
    var _Q = global.__quest;
    for (var _i = 0; _i < array_length(_Q.ids); _i++) {
        var _stages = _Q.defs[$ _Q.ids[_i]].stages;
        for (var _s = 0; _s < array_length(_stages); _s++) {
            var _objs = _stages[_s].objectives;
            for (var _o = 0; _o < array_length(_objs); _o++) if (_objs[_o].kind == "event") quest__subscribe(_objs[_o].evname);
        }
    }
}

/// @function quest_kind_register(kind, events, [requires_system])
/// @description A kind with requires_system is "planned" until its first event arrives.
function quest_kind_register(_kind, _events, _requires = "") {
    global.__quest.kinds[$ _kind] = { events: _events, requires: _requires, live: (_requires == "") };
    for (var _i = 0; _i < array_length(_events); _i++) {
        quest__subscribe(_events[_i]);
        if (_requires != "") global.__quest.planned[$ _events[_i]] = _kind;
    }
}

/// @function quest_kind_info(kind)
/// @returns {Struct|Undefined} {events, requires, live}
function quest_kind_info(_kind) { return global.__quest.kinds[$ _kind]; }

function quest__subscribe(_event) {
    var _Q = global.__quest;
    if (_event == "" || _Q.subscribed[$ _event] != undefined) return;
    _Q.subscribed[$ _event] = true;
    evt_on(_event, QUEST_OWNER, method({ ev: _event }, function(_p) { quest__on_event(ev, _p); }));
}

/// @function quest_objective_compile(row, at, template, errors)
/// @description Pure: one objective row with defaults. `template` allows "$param" in target fields.
/// @returns {Struct|Undefined}
function quest_objective_compile(_r, _at, _template, _errs) {
    var _oid = data_get(_r, "id", "");
    var _kind = data_get(_r, "kind", "");
    if (_oid == "") { array_push(_errs, _at + "objectives :: an objective needs an id"); return undefined; }
    _at += _oid + " :: ";
    if (global.__quest.kinds[$ _kind] == undefined) { array_push(_errs, _at + "unknown kind '" + _kind + "'"); return undefined; }
    var _o = {
        oid: _oid, kind: _kind, count: data_get(_r, "count", 1), optional: data_get(_r, "optional", false),
        hidden: data_get(_r, "hidden", false), reveal_if: data_get(_r, "reveal_if", ""), done_if: data_get(_r, "done_if", ""),
        marker: _r[$ "marker"], text: data_get(_r, "text", ""),
        def: data_get(_r, "def", ""), family: data_get(_r, "family", ""), tag: data_get(_r, "tag", ""), zone: data_get(_r, "zone", ""),
        credit: data_get(_r, "credit", "any"), item: data_get(_r, "item", ""), mode: data_get(_r, "mode", "have"),
        npc: data_get(_r, "npc", ""), node: data_get(_r, "node", ""), at: _r[$ "at"], poi: data_get(_r, "poi", ""),
        radius: data_get(_r, "radius", 2), species: data_get(_r, "species", ""), tier: data_get(_r, "tier", 0),
        recipe: data_get(_r, "recipe", ""), level: data_get(_r, "level", 0), evname: data_get(_r, "event", ""),
        match_on: data_get(_r, "match", {})
    };
    if (_kind == "survive") _o.count = data_get(_r, "seconds", _o.count);
    if (_o.text == "" || !data_text_has(_o.text)) array_push(_errs, _at + "unknown text key '" + _o.text + "'");
    quest__check_expr(_o.reveal_if, _at + "reveal_if", _errs);
    quest__check_expr(_o.done_if, _at + "done_if", _errs);
    var _param = function(_v) { return is_string(_v) && string_char_at(_v, 1) == "$"; };
    if (!(_template && _param(_o.count)) && (!is_numeric(_o.count) || _o.count < 1)) array_push(_errs, _at + "count must be 1 or more");
    if (_o.def != "" && !(_template && _param(_o.def)) && actor_def(_o.def) == undefined) array_push(_errs, _at + "unknown actor def '" + _o.def + "'");
    if (_o.npc != "" && !(_template && _param(_o.npc)) && actor_def(_o.npc) == undefined) array_push(_errs, _at + "unknown npc '" + _o.npc + "'");
    if (_o.species != "" && !(_template && _param(_o.species)) && actor_def(_o.species) == undefined) array_push(_errs, _at + "unknown species '" + _o.species + "'");
    if (_o.item != "" && !(_template && _param(_o.item)) && item_def(_o.item) == undefined) array_push(_errs, _at + "unknown item '" + _o.item + "'");
    if (_o.recipe != "" && !(_template && _param(_o.recipe)) && craft_recipe(_o.recipe) == undefined) array_push(_errs, _at + "unknown recipe '" + _o.recipe + "'");
    var _places = [_o.marker, _o.at];
    for (var _i = 0; _i < 2; _i++) {
        var _m = _places[_i];
        if (is_struct(_m) && is_string(_m[$ "marker"]) && world_marker(data_get(_m, "map", "overworld"), _m.marker) == undefined)
            array_push(_errs, _at + "unknown marker '" + _m.marker + "'");
    }
    var _need = "";
    switch (_kind) {
        case "kill": if (_o.def == "" && _o.family == "" && _o.tag == "" && _o.zone == "") _need = "def, family, tag or zone"; break;
        case "collect": if (_o.item == "") _need = "item"; break;
        case "deliver": if (_o.item == "" || _o.npc == "") _need = "item and npc"; break;
        case "talk": if (_o.npc == "") _need = "npc"; break;
        case "reach": if (!is_struct(_o.at) && _o.zone == "" && _o.poi == "") _need = "at, zone or poi"; break;
        case "craft": if (_o.recipe == "" && _o.item == "") _need = "recipe or item"; break;
        case "level": if (_o.level < 1) _need = "level"; break;
        case "event": if (_o.evname == "") _need = "event"; break;
    }
    if (_need != "") array_push(_errs, _at + _kind + " needs " + _need);
    return _o;
}

/// @function quest_objective_resolved(id, obj)
/// @description An instance's objective with "$param" fields filled in; any other objective is returned as it is.
/// @returns {Struct}
function quest_objective_resolved(_id, _o) {
    var _args = quest_args(_id);
    if (!is_struct(_args)) return _o;
    var _out = util_struct_copy(_o);
    var _n = variable_struct_get_names(_out);
    for (var _i = 0; _i < array_length(_n); _i++) {
        var _v = _out[$ _n[_i]];
        if (is_string(_v) && string_char_at(_v, 1) == "$") _out[$ _n[_i]] = _args[$ string_delete(_v, 1, 1)] ?? _v;
    }
    var _mo = _o.match_on;                           // Step 55: `match` values may be parameters too
    var _mk = variable_struct_get_names(_mo);
    if (array_length(_mk) > 0) {
        var _copy = util_struct_copy(_mo);
        for (var _j = 0; _j < array_length(_mk); _j++) {
            var _w = _copy[$ _mk[_j]];
            if (is_string(_w) && string_char_at(_w, 1) == "$") _copy[$ _mk[_j]] = _args[$ string_delete(_w, 1, 1)] ?? _w;
        }
        _out.match_on = _copy;
    }
    return _out;
}

/// @function quest_stage_objectives(id)
/// @returns {Array<Struct>} Resolved objectives of an active quest's current stage
function quest_stage_objectives(_id) {
    var _s = quest_get(_id), _d = quest_def(_id);
    if (_s == undefined || _d == undefined || _s.state != "active") return [];
    var _stage = _d.stage_by[$ _s.stage];
    if (_stage == undefined) return [];
    var _out = array_create(array_length(_stage.objectives), undefined);
    for (var _i = 0; _i < array_length(_out); _i++) _out[_i] = quest_objective_resolved(_id, _stage.objectives[_i]);
    return _out;
}

/// @function quest_objective_visible(id, obj)
/// @returns {Bool}
function quest_objective_visible(_id, _o) {
    var _s = quest_get(_id);
    return !_o.hidden || (_s != undefined && _s.shown[$ _o.oid] == true);
}

/// @function quest_objective_count(id, obj)
/// @returns {Real} Progress, 0 .. count
function quest_objective_count(_id, _o) {
    var _s = quest_get(_id);
    if (_s == undefined) return 0;
    if (_s.done[$ _o.oid] == true) return _o.count;
    return min(_o.count, _s.prog[$ _o.oid] ?? 0);
}

/// @function quest_objective_done(id, obj)
/// @returns {Bool}
function quest_objective_done(_id, _o) { return quest_objective_count(_id, _o) >= _o.count; }

/// @function quest_objective_line(id, obj)
/// @returns {String} "Slimes killed 1/3"
function quest_objective_line(_id, _o) {
    var _t = dlg_text(_o.text, quest_args(_id));
    if (_o.count > 1) _t += " " + string(quest_objective_count(_id, _o)) + "/" + string(_o.count);
    if (_o.optional) _t = dlg_text("quest.ui.optional", { text: _t });
    return _t;
}

/// Sets progress (clamped); emits quest_updated and asks for a stage check when it changed.
function quest__set_count(_id, _o, _n) {
    var _Q = global.__quest;
    var _s = _Q.S[$ _id];
    _n = clamp(_n, 0, _o.count);
    if ((_s.prog[$ _o.oid] ?? 0) == _n) return;
    _s.prog[$ _o.oid] = _n;
    _Q.check[$ _id] = true;
    quest__emit("quest_updated", { id: _id, objective: _o.oid, count: _n });
}

/// Latches an objective as done (done_if, delivery, dev).
function quest__set_done(_id, _o) {
    var _Q = global.__quest;
    var _s = _Q.S[$ _id];
    if (_s.done[$ _o.oid] == true) return;
    _s.done[$ _o.oid] = true;
    _s.prog[$ _o.oid] = _o.count;
    _Q.check[$ _id] = true;
    quest__emit("quest_updated", { id: _id, objective: _o.oid, count: _o.count });
}

/// @function quest_advance(id, objective, [n])
/// @description Dev / scripts: adds n to an objective of the current stage.
/// @returns {Bool}
function quest_advance(_id, _oid, _n = 1) {
    var _objs = quest_stage_objectives(_id);
    for (var _i = 0; _i < array_length(_objs); _i++) {
        if (_objs[_i].oid != _oid) continue;
        quest__set_count(_id, _objs[_i], quest_objective_count(_id, _objs[_i]) + _n);
        return true;
    }
    return false;
}

/// @function quest_objectives_enter(id)
/// @description Counts what is already true when a stage begins.
function quest_objectives_enter(_id) {
    var _objs = quest_stage_objectives(_id);
    var _h = actor_player_hero();
    for (var _i = 0; _i < array_length(_objs); _i++) {
        var _o = _objs[_i];
        if (_o.hidden && _o.reveal_if != "" && story_expr_test(_o.reveal_if, undefined, "quest " + _id)) quest_get(_id).shown[$ _o.oid] = true;
        if (_o.kind == "collect" && _o.mode == "have") quest__set_count(_id, _o, inv_count_def(inv_backpack(), _o.item));
        if (_o.kind == "level" && _h != undefined && stats_level(_h) >= _o.level) quest__set_done(_id, _o);
        if (_o.done_if != "" && story_expr_test(_o.done_if, undefined, "quest " + _id)) quest__set_done(_id, _o);
    }
}

// =====================================================================================
// Dispatch index
// =====================================================================================

/// The target an event is about; "" = no target (only the `any` bucket is looked at).
function quest__event_key(_ev, _p) {
    switch (_ev) {
        case "actor_killed": return _p.def_id;
        case "item_picked_up": return _p.def_id;
        case "item_crafted": return _p.recipe;
        case "raise_succeeded": return _p.def_id;
        case "dialogue_ended":
            var _def = _p[$ "npc_def"];
            if (_def != undefined) return _def;
            var _a = actor_get(_p.npc);
            return (_a == undefined) ? "" : _a.def_id;
    }
    return "";
}

function quest__index_add(_ev, _key, _ref) {
    var _Q = global.__quest;
    var _b = _Q.index[$ _ev];
    if (_b == undefined) { _b = { any: [], by: {} }; _Q.index[$ _ev] = _b; }
    if (_key == "") { array_push(_b.any, _ref); return; }
    if (_b.by[$ _key] == undefined) _b.by[$ _key] = [];
    array_push(_b.by[$ _key], _ref);
}

/// Rebuilt after quests start, change stage or end.
function quest__index_build() {
    var _Q = global.__quest;
    _Q.index = {};
    _Q.index_dirty = false;
    _Q.index_n = 0;
    var _names = variable_struct_get_names(_Q.S);
    array_sort(_names, true);
    for (var _i = 0; _i < array_length(_names); _i++) {
        var _id = _names[_i];
        var _s = _Q.S[$ _id];
        if (_s.state != "active" || _s.ready) continue;
        var _objs = quest_stage_objectives(_id);
        for (var _k = 0; _k < array_length(_objs); _k++) {
            var _o = _objs[_k];
            var _ref = { qid: _id, stage: _s.stage, o: _o };
            _Q.index_n += 1;
            switch (_o.kind) {
                case "kill": quest__index_add("actor_killed", _o.def, _ref); break;
                case "collect":
                    if (_o.mode == "gain") quest__index_add("item_picked_up", _o.item, _ref);
                    else quest__index_add("inv_changed", "", _ref);
                    break;
                case "deliver": case "talk": quest__index_add("dialogue_ended", _o.npc, _ref); break;
                case "craft": quest__index_add("item_crafted", _o.recipe, _ref); break;
                case "raise": quest__index_add("raise_succeeded", _o.species, _ref); break;
                case "level": quest__index_add("level_up", "", _ref); break;
                case "event": quest__index_add(_o.evname, "", _ref); break;
                default:
                    var _kind = _Q.kinds[$ _o.kind];
                    if (array_length(_kind.events) > 0) quest__index_add(_kind.events[0], "", _ref);
                    else _Q.index_n -= 1;
            }
        }
    }
}

function quest__zone_of(_p) {
    var _z = _p[$ "zone_id"];
    if (_z != undefined) return _z;
    if (_p.map_id != "overworld" || !world_loaded()) return "";
    var _row = world_zone(world_zone_at(floor(_p.pos_x / TILE), floor(_p.pos_y / TILE)));
    return (_row == undefined) ? "" : _row.id;
}

function quest__kill_fits(_o, _p) {
    if (_o.def != "" && _p.def_id != _o.def) return false;
    if (_o.credit != "any" && _p.credit.kind != _o.credit) return false;
    if (_o.family != "" || _o.tag != "") {
        var _D = actor_def(_p.def_id);
        if (_D == undefined) return false;
        var _row = (_D.creature == "") ? undefined : (data_row("monsters", _D.creature) ?? data_row("animals", _D.creature));
        if (_row == undefined) return false;
        if (_o.family != "" && data_get(_row, "family", "") != _o.family) return false;
        if (_o.tag != "" && !array_contains(data_get(_row, "tags", []), _o.tag)) return false;
    }
    return _o.zone == "" || quest__zone_of(_p) == _o.zone;
}

/// How much one event adds to an objective (0 = does not count).
function quest__amount(_o, _ev, _p) {
    switch (_o.kind) {
        case "kill": return quest__kill_fits(_o, _p) ? 1 : 0;
        case "collect": return _p.count;
        case "talk": return (_o.node == "" || _p.node == _o.node) ? 1 : 0;
        case "craft": return (_o.item == "" || array_contains(_p.outputs, _o.item)) ? 1 : 0;
        case "raise": return (_o.tier <= 0 || (_p[$ "tier"] ?? 0) >= _o.tier) ? 1 : 0;
        case "level": return (_p.level >= _o.level) ? _o.count : 0;
        case "escort":                                   // `npc` optionally names who must arrive
            if (!_p.alive) return 0;
            var _who = (_o.npc == "") ? undefined : npc_get(_p.escortee_id);
            return (_o.npc == "" || (_who != undefined && _who.def_id == _o.npc)) ? 1 : 0;
        case "event":
            var _n = variable_struct_get_names(_o.match_on);
            for (var _i = 0; _i < array_length(_n); _i++) {
                if (!is_struct(_p) || _p[$ _n[_i]] != _o.match_on[$ _n[_i]]) return 0;
            }
            return 1;
    }
    return 1;
}

function quest__apply(_list, _ev, _p) {
    var _Q = global.__quest;
    for (var _i = 0; _i < array_length(_list); _i++) {
        var _ref = _list[_i];
        var _s = _Q.S[$ _ref.qid];
        if (_s == undefined || _s.state != "active" || _s.stage != _ref.stage) continue;
        var _o = quest_objective_resolved(_ref.qid, _ref.o);
        if (_o.hidden && _s.shown[$ _o.oid] != true) continue;
        if (_o.kind == "collect" && _o.mode == "have") {
            if (_s.done[$ _o.oid] != true) quest__set_count(_ref.qid, _o, inv_count_def(inv_backpack(), _o.item));
        } else if (_o.kind == "deliver") {
            quest__deliver(_ref.qid, _o);
        } else {
            var _add = quest__amount(_o, _ev, _p);
            if (_add > 0) quest__set_count(_ref.qid, _o, quest_objective_count(_ref.qid, _o) + _add);
        }
    }
}

/// Hands the items over if the hero carries enough; `have` objectives for them stay done.
function quest__deliver(_id, _o) {
    var _s = quest_get(_id);
    if (_s.done[$ _o.oid] == true || inv_count_def(inv_backpack(), _o.item) < _o.count) return;
    var _objs = quest_stage_objectives(_id);
    for (var _i = 0; _i < array_length(_objs); _i++) {
        var _h = _objs[_i];
        if (_h.kind == "collect" && _h.item == _o.item && quest_objective_done(_id, _h)) quest__set_done(_id, _h);
    }
    quest__set_done(_id, _o);
    inv_remove_def(inv_backpack(), _o.item, _o.count);
}

/// Every subscribed event lands here.
function quest__on_event(_ev, _p) {
    var _Q = global.__quest;
    if (_Q == undefined) return;
    if (_ev == "actor_killed" && _p.map_id == ACTOR_SELFTEST_MAP) return;     // other systems' selftests
    var _t0 = get_timer();
    var _plan = _Q.planned[$ _ev];                     // a planned kind enables itself with its first event
    if (_plan != undefined) _Q.kinds[$ _plan].live = true;
    if (_Q.index_dirty) quest__index_build();
    var _key = quest__event_key(_ev, _p);
    var _b = _Q.index[$ _ev];
    if (_b != undefined) {
        if (_key != "") { var _l = _b.by[$ _key]; if (_l != undefined) quest__apply(_l, _ev, _p); }
        quest__apply(_b.any, _ev, _p);
    }
    // talking to a turn-in NPC hands in every quest that is (or now becomes) ready
    if (_ev == "dialogue_ended" && _key != "") {
        var _ids = variable_struct_get_names(_Q.S);
        for (var _i = 0; _i < array_length(_ids); _i++) {
            var _s = _Q.S[$ _ids[_i]];
            var _d = quest_def(_ids[_i]);
            if (_s.state != "active" || _d == undefined || quest_turn_in(_ids[_i]) != _key) continue;
            _s.talked = true;
            _Q.check[$ _ids[_i]] = true;
        }
    }
    var _us = get_timer() - _t0;
    _Q.ev_us += _us;
    _Q.ev_us_max = max(_Q.ev_us_max, _us);
    _Q.ev_n += 1;
}

function quest__on_world_changed(_p) {
    var _Q = global.__quest;
    if (_Q != undefined) _Q.avail_dirty = true;
}

function quest__on_hero_died(_p) {
    var _list = quest_list("active");
    for (var _i = 0; _i < array_length(_list); _i++) {
        var _s = quest_get(_list[_i]);
        var _objs = quest_stage_objectives(_list[_i]);
        for (var _k = 0; _k < array_length(_objs); _k++) {
            if (_objs[_k].kind == "survive" && _s.done[$ _objs[_k].oid] != true) quest__set_count(_list[_i], _objs[_k], 0);
        }
        if (data_get(quest_def(_list[_i]).failure, "fail_on_death", false)) quest_fail(_list[_i], "hero_died");
    }
}

function quest__on_actor_died(_p) { quest_giver_died(_p.def_id); }

/// Step 55: a townsperson can also die with no body on screen.
function quest__on_npc_died(_p) {
    var _n = npc_get(_p.npc_id);
    if (_n != undefined && _n.def_id != "") quest_giver_died(_n.def_id);
}

/// @function quest_giver_died(def_id)
/// @description Step 55. Essential givers cannot die (they are downed). A quest with an `alt_giver` passes to them;
///              any other quest of the dead fails, unless it says failure.giver_dies false.
function quest_giver_died(_def) {
    if (_def == "") return;
    var _list = array_concat(quest_list("active"), quest_list("available"));
    for (var _i = 0; _i < array_length(_list); _i++) {
        var _id = _list[_i];
        var _d = quest_def(_id);
        if (_d == undefined || quest_giver(_id) != _def) continue;
        var _s = quest_get(_id);
        _s.dead_giver = _def;
        var _alt = _d.alt_giver;
        var _an = (_alt == "") ? undefined : npc_by_def(_alt);
        if (_alt != "" && _alt != _def && (_an == undefined || !_an.dead)) { _s.giver = _alt; global.__quest.ver += 1; continue; }
        if (!data_get(_d.failure, "giver_dies", true)) continue;
        if (_s.state == "active") quest_fail(_id, "giver_died");
        else { _s.state = "failed"; _s.reason = "giver_died"; global.__quest.ver += 1; }
    }
}

// =====================================================================================
// Polling and update
// =====================================================================================

/// @function quest_place_of(spec)
/// @returns {Struct|Undefined} {map, x, y (tiles)} of a {map, marker | tile} spec
function quest_place_of(_m) {
    if (!is_struct(_m)) return undefined;
    var _map = data_get(_m, "map", "overworld");
    var _t = _m[$ "tile"];
    if (is_array(_t) && array_length(_t) >= 2) return { map: _map, x: _t[0], y: _t[1] };
    var _row = world_marker(_map, data_get(_m, "marker", ""));
    return (_row == undefined) ? undefined : { map: _map, x: _row.x, y: _row.y };
}

function quest__poi(_id) {
    if (!world_loaded()) return undefined;
    var _list = world_disc_places();
    for (var _i = 0; _i < array_length(_list); _i++) if (_list[_i].id == _id) return _list[_i];
    return undefined;
}

/// @function quest_reached(obj, map_id, tile_x, tile_y)
/// @returns {Bool}
function quest_reached(_o, _map, _tx, _ty) {
    if (is_struct(_o.at)) {
        var _pl = quest_place_of(_o.at);
        return _pl != undefined && _pl.map == _map && point_distance(_tx, _ty, _pl.x, _pl.y) <= _o.radius;
    }
    if (_map != "overworld") return false;
    if (_o.poi != "") {
        var _p = quest__poi(_o.poi);
        return _p != undefined && point_distance(_tx, _ty, _p.tx, _p.ty) <= _o.radius;
    }
    if (!world_loaded()) return false;
    var _z = world_zone(world_zone_at(floor(_tx), floor(_ty)));
    return _z != undefined && _z.id == _o.zone;
}

function quest__poll_reach() {
    var _h = actor_player_hero();
    if (_h == undefined || !_h.alive) return;
    var _list = quest_list("active");
    for (var _i = 0; _i < array_length(_list); _i++) {
        var _objs = quest_stage_objectives(_list[_i]);
        for (var _k = 0; _k < array_length(_objs); _k++) {
            var _o = _objs[_k];
            if (_o.kind != "reach" || !quest_objective_visible(_list[_i], _o) || quest_objective_done(_list[_i], _o)) continue;
            if (quest_reached(_o, _h.map_id, _h.pos_x / TILE, _h.pos_y / TILE)) quest__set_done(_list[_i], _o);
        }
    }
}

/// @function quest_poll_slow(seconds_alive)
/// @description Once a second: reveal_if, done_if, survive, failure conditions, timeouts, cooldowns.
function quest_poll_slow(_alive_s) {
    var _Q = global.__quest;
    var _now = clock_total();
    var _list = quest_list("active");
    for (var _i = 0; _i < array_length(_list); _i++) {
        var _id = _list[_i];
        var _s = quest_get(_id), _d = quest_def(_id);
        if (_s.state != "active") continue;
        var _timeout = data_get(_d.failure, "timeout", 0);
        if (_timeout > 0 && _now - _s.started_at >= _timeout * 60) { quest_fail(_id, "timeout"); continue; }
        var _expr = data_get(_d.failure, "expr", "");
        if (_expr != "" && story_expr_test(_expr, undefined, "quest " + _id)) { quest_fail(_id, "condition"); continue; }
        if (_s.ready) continue;
        var _objs = quest_stage_objectives(_id);
        for (var _k = 0; _k < array_length(_objs); _k++) {
            var _o = _objs[_k];
            if (_o.hidden && _s.shown[$ _o.oid] != true && _o.reveal_if != "" && story_expr_test(_o.reveal_if, undefined, "quest " + _id)) {
                _s.shown[$ _o.oid] = true;
                quest__emit("quest_updated", { id: _id, objective: _o.oid, count: quest_objective_count(_id, _o) });
            }
            if (quest_objective_done(_id, _o)) continue;
            if (_o.done_if != "" && story_expr_test(_o.done_if, undefined, "quest " + _id)) quest__set_done(_id, _o);
            else if (_o.kind == "survive" && _alive_s > 0) quest__set_count(_id, _o, quest_objective_count(_id, _o) + _alive_s);
        }
    }
    var _names = variable_struct_get_names(_Q.S);
    for (var _n = 0; _n < array_length(_names); _n++) {
        var _r = _Q.S[$ _names[_n]];
        if ((_r.again_at >= 0 && _now >= _r.again_at) || (_r.expires_at >= 0 && _now >= _r.expires_at)) _Q.avail_dirty = true;
    }
}

/// Every required objective of the current stage is done.
function quest__stage_complete(_id) {
    var _objs = quest_stage_objectives(_id);
    for (var _i = 0; _i < array_length(_objs); _i++) if (!_objs[_i].optional && !quest_objective_done(_id, _objs[_i])) return false;
    return true;
}

/// @function quest_flush([now])
/// @description Advances every quest whose stage is complete (and hands in at a turn-in NPC). Without `now` a finished
///              stage stays on screen for quests.advance_delay_s first.
function quest_flush(_now = true) {
    var _Q = global.__quest;
    for (var _pass = 0; _pass < 8; _pass++) {
        var _ids = variable_struct_get_names(_Q.check);
        if (array_length(_ids) == 0) return;
        var _waiting = false;
        for (var _i = 0; _i < array_length(_ids); _i++) {
            var _id = _ids[_i];
            variable_struct_remove(_Q.check, _id);
            var _s = _Q.S[$ _id];
            if (_s == undefined || _s.state != "active" || quest_def(_id) == undefined) continue;
            if (_s.ready) {
                if (_s.talked) quest_complete(_id);
                continue;
            }
            if (!quest__stage_complete(_id)) { _s.advance_at = -1; _s.talked = false; continue; }
            if (!_now && !_s.talked && _Q.cfg.advance_delay_s > 0) {
                if (_s.advance_at < 0) _s.advance_at = _Q.t + _Q.cfg.advance_delay_s;
                if (_Q.t < _s.advance_at) { _Q.check[$ _id] = true; _waiting = true; continue; }
            }
            quest__finish_stage(_id);
        }
        if (_waiting) return;
    }
}

/// @function quest_update(playing, sim)
/// @description obj_game Step. playing = a game is on screen; sim = the world is running (not paused, no talk).
function quest_update(_playing, _sim) {
    var _Q = global.__quest;
    if (!_playing || actor_player_hero() == undefined) return;
    _Q.t += DT;
    if (_sim) {
        _Q.t_reach += DT;
        if (_Q.t_reach >= 1 / _Q.cfg.reach_hz) { _Q.t_reach = 0; quest__poll_reach(); }
    }
    _Q.t_slow += DT;
    if (_Q.t_slow >= 1) { _Q.t_slow = 0; quest_poll_slow(_sim && actor_player_hero().alive ? 1 : 0); }
    quest__avail_flush();
    quest_flush(false);
}
