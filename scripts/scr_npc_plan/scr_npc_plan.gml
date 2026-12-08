// scr_npc_plan (IDE folder AI) — Step 47 part A: the action library, the symbolic planner, its cache and its queue.
// A plan is a pure function of (class, goal, facts, blocked action): the cache and the queue only change WHEN it is
// computed, never WHAT it is, so a loaded game and a running one plan the same. No RNG: ties go to the lower action
// id. Docs: docs/systems/npc_ai.md.

#macro NPCPLAN_NODES 64          // upper bound of planner.max_nodes (size of the scratch arrays)
#macro NPCPLAN_KEY_FACTS 4294967296

/// @function npc_plan_init()
/// @description After npc_init.
function npc_plan_init() {
    global.__npcplan = {
        facts: [], bit: {}, acts: [], act_by: {}, cls_ix: {}, cache: ds_map_create(), version: 1,
        max_depth: data_bal("planner.max_depth", 6),
        max_nodes: clamp(data_bal("planner.max_nodes", NPCPLAN_NODES), 8, NPCPLAN_NODES),
        near_us: data_bal("planner.budget_ms.active_near", 0.5) * 1000, far_us: data_bal("planner.budget_ms.far", 0.3) * 1000,
        neg_min: data_bal("planner.neg_cache_min", 30), cap: data_bal("planner.cache_cap", 2048),
        q_near: [], q_far: [], queued: ds_map_create(),
        n_state: array_create(NPCPLAN_NODES, 0), n_cost: array_create(NPCPLAN_NODES, 0), n_deep: array_create(NPCPLAN_NODES, 0),
        n_from: array_create(NPCPLAN_NODES, -1), n_act: array_create(NPCPLAN_NODES, undefined), n_open: array_create(NPCPLAN_NODES, false),
        searches: 0, search_us: 0, search_max_us: 0, hits: 0, misses: 0, last_hit: false
    };
    dev_count_create(DevRes.DS);
    dev_count_create(DevRes.DS);
    var _P = global.__npcplan;
    var _doc = data_load_json("data/actions.json");
    if (!is_struct(_doc)) { log_error("npc", "data/actions.json is missing: nobody can plan"); return; }
    _P.facts = data_get(_doc, "facts", []);
    for (var _f = 0; _f < array_length(_P.facts); _f++) _P.bit[$ _P.facts[_f]] = int64(1) << _f;
    var _rows = data_get(_doc, "rows", []);
    for (var _i = 0; _i < array_length(_rows); _i++) {
        var _r = _rows[_i];
        var _A = {
            id: _r.id, ix: 0, pre: npc_plan_mask(data_get(_r, "pre", [])), no: npc_plan_mask(data_get(_r, "no", [])),
            add: npc_plan_mask(data_get(_r, "add", [])), del: npc_plan_mask(data_get(_r, "del", [])),
            cost: data_get(_r, "cost", 1), minutes: max(1, data_get(_r, "duration", 60)), place: data_get(_r, "requires", "home"),
            activity: data_get(_r, "detailed", "errand"), resolver: data_get(_r, "abstract", "none"), xp: data_get(_r, "xp", ""),
            risk: data_get(_r, "risk", 0), interruptible: data_get(_r, "interruptible", true), classes: data_get(_r, "classes", [])
        };
        array_push(_P.acts, _A);
        _P.act_by[$ _A.id] = _A;
    }
    array_sort(_P.acts, function(_a, _b) {
        var _pair = [_a.id, _b.id];                  // strings cannot be compared with < in GML
        array_sort(_pair, true);
        return (_a.id == _b.id) ? 0 : ((_pair[0] == _a.id) ? -1 : 1);
    });
    for (var _k = 0; _k < array_length(_P.acts); _k++) _P.acts[_k].ix = _k;
    var _cls = global.__npc.classes;
    for (var _c = 0; _c < array_length(_cls); _c++) _P.cls_ix[$ _cls[_c].id] = _c;
}

/// @function npc_plan_shutdown()
function npc_plan_shutdown() {
    if (!variable_global_exists("__npcplan")) return;
    var _P = global.__npcplan;
    if (ds_exists(_P.cache, ds_type_map)) { ds_map_destroy(_P.cache); dev_count_destroy(DevRes.DS); }
    if (ds_exists(_P.queued, ds_type_map)) { ds_map_destroy(_P.queued); dev_count_destroy(DevRes.DS); }
}

/// @function npc_plan_mask(fact_names)
/// @returns {Real} Bit mask of the facts (unknown names are logged and ignored)
function npc_plan_mask(_names) {
    var _P = global.__npcplan;
    var _m = int64(0);
    for (var _i = 0; _i < array_length(_names); _i++) {
        var _b = _P.bit[$ _names[_i]];
        if (_b == undefined) log_error("npc", "unknown fact '" + string(_names[_i]) + "'");
        else _m |= _b;
    }
    return _m;
}

/// @function npc_plan_action(action_id)
/// @returns {Struct|Undefined}
function npc_plan_action(_id) { return global.__npcplan.act_by[$ _id]; }

/// @function npc_plan_search(state, want, actions, max_depth, max_nodes)
/// @description Cheapest chain of actions from `state` to a state holding every `want` bit (forward search). `actions`
///              are tried in their order and a later one must be strictly cheaper to replace an earlier one.
/// @returns {Array<String>|Undefined} Action ids ([] = already there); undefined = no plan within the limits
function npc_plan_search(_state, _want, _acts, _max_depth, _max_nodes) {
    var _P = global.__npcplan;
    var _st = _P.n_state, _cost = _P.n_cost, _deep = _P.n_deep, _from = _P.n_from, _act = _P.n_act, _open = _P.n_open;
    var _t0 = get_timer();
    var _out = undefined;
    _st[0] = _state; _cost[0] = 0; _deep[0] = 0; _from[0] = -1; _act[0] = undefined; _open[0] = true;
    var _n = 1;
    var _count = array_length(_acts);
    while (true) {
        var _best = -1;
        for (var _i = 0; _i < _n; _i++) if (_open[_i] && (_best < 0 || _cost[_i] < _cost[_best])) _best = _i;
        if (_best < 0) break;
        var _s = _st[_best];
        if ((_s & _want) == _want) {
            _out = [];
            for (var _w = _best; _from[_w] >= 0; _w = _from[_w]) array_insert(_out, 0, _act[_w].id);
            break;
        }
        _open[_best] = false;
        if (_deep[_best] >= _max_depth) continue;
        for (var _a = 0; _a < _count; _a++) {
            var _A = _acts[_a];
            if ((_s & _A.pre) != _A.pre || (_s & _A.no) != 0) continue;
            var _next = (_s & ~_A.del) | _A.add;
            if (_next == _s) continue;
            var _c = _cost[_best] + _A.cost;
            var _seen = -1;
            for (var _k = 0; _k < _n; _k++) if (_st[_k] == _next) { _seen = _k; break; }
            if (_seen >= 0) {
                if (!_open[_seen] || _c >= _cost[_seen]) continue;
            } else {
                if (_n >= _max_nodes) continue;
                _seen = _n;
                _n += 1;
            }
            _st[_seen] = _next; _cost[_seen] = _c; _deep[_seen] = _deep[_best] + 1; _from[_seen] = _best; _act[_seen] = _A;
            _open[_seen] = true;
        }
    }
    var _us = get_timer() - _t0;
    _P.searches += 1;
    _P.search_us += _us;
    _P.search_max_us = max(_P.search_max_us, _us);
    return _out;
}

/// The actions one class may use for a goal, without the blocked one. Order = action id. A class's action_weights
/// make its signature actions cheaper (the class is part of the cache key, so plans stay pure).
function npc_plan__usable(_cls, _G, _blocked) {
    var _P = global.__npcplan;
    var _C = global.__npc.class_by[$ _cls];
    var _w = (_C == undefined) ? undefined : _C[$ "action_weights"];
    var _out = [];
    for (var _i = 0; _i < array_length(_P.acts); _i++) {
        var _A = _P.acts[_i];
        if (_A.id == _blocked || !array_contains(_G.actions, _A.id)) continue;
        if (array_length(_A.classes) > 0 && !array_contains(_A.classes, _cls)) continue;
        var _k = (_w == undefined) ? 1 : (_w[$ _A.id] ?? 1);
        if (_k != 1) _A = { id: _A.id, pre: _A.pre, no: _A.no, add: _A.add, del: _A.del, cost: _A.cost / max(0.1, _k) };
        array_push(_out, _A);
    }
    return _out;
}

/// Cache key: only the facts this goal reads, so unrelated changes still hit.
function npc_plan__key(_cls, _G, _facts, _blocked) {
    var _P = global.__npcplan;
    var _A = _P.act_by[$ _blocked];
    var _b = (_A == undefined) ? 0 : _A.ix + 1;
    return real(_facts & _G.reads) + NPCPLAN_KEY_FACTS * (_G.ix + 8 * ((_P.cls_ix[$ _cls] ?? 0) + 16 * _b));
}

/// A cache entry that may still be used at minute `now`.
function npc_plan__valid(_e, _now) {
    return _e != undefined && _e.ver == global.__npcplan.version && (_e.plan != undefined || _now < _e.neg_until);
}

/// @function npc_plan_cached(class, goal_row, facts, blocked, now)
/// @returns {Bool} True when npc_plan_get would not have to search
function npc_plan_cached(_cls, _G, _facts, _blocked, _now) {
    return npc_plan__valid(ds_map_find_value(global.__npcplan.cache, npc_plan__key(_cls, _G, _facts, _blocked)), _now);
}

/// @function npc_plan_get(class, goal_row, facts, blocked, now)
/// @description The plan, from the cache or by searching now. A failure is remembered for planner.neg_cache_min.
/// @returns {Array<String>|Undefined} Shared array: copy before keeping
function npc_plan_get(_cls, _G, _facts, _blocked, _now) {
    var _P = global.__npcplan;
    var _key = npc_plan__key(_cls, _G, _facts, _blocked);
    var _e = ds_map_find_value(_P.cache, _key);
    if (npc_plan__valid(_e, _now)) { _P.hits += 1; _P.last_hit = true; return _e.plan; }
    _P.misses += 1;
    _P.last_hit = false;
    var _plan = npc_plan_search(_facts & _G.reads, _G.want, npc_plan__usable(_cls, _G, _blocked), _P.max_depth, _P.max_nodes);
    if (_plan != undefined) npc_plan__sell_after(_plan, _blocked);
    if (ds_map_size(_P.cache) >= _P.cap) ds_map_clear(_P.cache);
    ds_map_set(_P.cache, _key, { ver: _P.version, plan: _plan, neg_until: _now + _P.neg_min });
    return _plan;
}

/// A trip that brings loot home ends by selling it, whatever the goal was (nobody hoards).
function npc_plan__sell_after(_plan, _blocked) {
    var _P = global.__npcplan;
    var _count = array_length(_plan);
    if (_count == 0 || _count >= _P.max_depth || _blocked == "sell_loot") return;
    var _loot = false;
    for (var _i = 0; _i < _count; _i++) {
        if (_plan[_i] == "sell_loot") return;
        if ((_P.act_by[$ _plan[_i]].add & _P.bit.has_loot) != 0) _loot = true;
    }
    if (_loot) array_push(_plan, "sell_loot");
}

/// @function npc_plan_request(class, goal_row, facts, blocked, near)
/// @description Queues a search for the next frames (near = somebody with a body is waiting).
function npc_plan_request(_cls, _G, _facts, _blocked, _near) {
    var _P = global.__npcplan;
    if (sim_catch_up_active()) return;               // skipped time: the plan is searched when it is first needed
    var _key = npc_plan__key(_cls, _G, _facts, _blocked);
    if (ds_map_exists(_P.queued, _key) || npc_plan__valid(ds_map_find_value(_P.cache, _key), clock_total())) return;
    ds_map_set(_P.queued, _key, true);
    array_push(_near ? _P.q_near : _P.q_far, { cls: _cls, goal: _G, facts: _facts, blocked: _blocked, key: _key });
}

/// @function npc_plan_update()
/// @description obj_game Step: works off the queues within planner.budget_ms.
function npc_plan_update() {
    var _P = global.__npcplan;
    if (array_length(_P.q_near) == 0 && array_length(_P.q_far) == 0) return;
    dev_prof_begin("npc.plan");
    npc_plan__drain(_P.q_near, _P.near_us);
    npc_plan__drain(_P.q_far, _P.far_us);
    dev_prof_end("npc.plan");
}

function npc_plan__drain(_q, _budget_us) {
    var _t0 = get_timer();
    var _now = clock_total();
    while (array_length(_q) > 0 && get_timer() - _t0 < _budget_us) {
        var _r = array_pop(_q);
        ds_map_delete(global.__npcplan.queued, _r.key);
        npc_plan_get(_r.cls, _r.goal, _r.facts, _r.blocked, _now);
    }
}

/// @function npc_plan_queue_length()
/// @returns {Real}
function npc_plan_queue_length() { return array_length(global.__npcplan.q_near) + array_length(global.__npcplan.q_far); }

/// @function npc_plan_clear()
/// @description Forgets every cached and queued plan (new version stamp).
function npc_plan_clear() {
    var _P = global.__npcplan;
    _P.version += 1;
    ds_map_clear(_P.cache);
    ds_map_clear(_P.queued);
    array_resize(_P.q_near, 0);
    array_resize(_P.q_far, 0);
}
