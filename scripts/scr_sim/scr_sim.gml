// scr_sim (IDE folder Sim) — Step 45: the Sim manager. Agent records (every person / creature that exists
// without a body), their registry and chunk buckets (inside the Step 15 map registries), materialise / dematerialise,
// the Far due queue and the `sim` save module. Tier rules: scr_sim_tier. Docs: docs/systems/sim.md.
// An agent's id is its Actor id. An agent with a body is Active or Near; without one it is Far.

#macro SIM_OWNER          "sim"
#macro SIM_WHEEL          128         // 1-minute slots of the Far due queue
#macro SIM_LEG_MAX        64          // chunks indexed ahead for one travel leg
#macro SIM_RING           120         // frames of the total-time ring (p95)
#macro SIM_SALT           45
#macro SIM_PIN_COMBAT     1           // pins hold an actor in its tier until released
#macro SIM_PIN_CUTSCENE   2
#macro SIM_PIN_QUEST      4
#macro SIM_PIN_INSPECTED  8
#macro SIM_PIN_MINION     16

/// @function SimAgent()
/// @description One person or creature. `source` names the system that knows how to give it a body.
function SimAgent() constructor {
    pose_beat = -1;            // Step 46: cosmetic, when the work clip last restarted
    aid = 0; source = "synth"; kind = ActorKind.MONSTER; def_id = ""; map_id = "";
    px = 0; py = 0; level = 1; hpf = 1;
    body = false;                       // an Actor with this id exists
    dead = false; removed = false;
    ix_all = -1; chunk_key = -1; leg = undefined;
    qslot = -1; due = 0; serial = 0;    // Far queue (qslot >= 0 = exactly one entry); serial counts actions
    act = undefined; route = undefined; last_kind = ""; walk = undefined; leg_renew = infinity;     // scr_sim_action
    hx = 0; hy = 0; meta = undefined;   // home anchor and the source's own data
    hp_t = 0; hp_max = 0; regen = 0;    // abstract healing since minute hp_t (the actor's own regen rule)
    t_frame = -100000; stamp = 0; d = 0;
}

/// @function sim_init()
/// @description After actor_init, spawn_init and npc_init. Balance `sim.*`.
function sim_init() {
    global.__sim = {
        cfg: {
            active: data_bal("sim.radius.active", 400), near: data_bal("sim.radius.near", 1280),
            hyst: max(1, data_bal("sim.hyst", 1.15)), dwell: data_bal("sim.dwell_frames", 120),
            cap_active: data_bal("sim.cap_active", 250), view_margin: data_bal("sim.view_margin", 64),
            tier_every: max(1, data_bal("sim.tier_every", 6)),
            total_ms: data_bal("sim.budget_ms.total", 3.5), manager_ms: data_bal("sim.budget_ms.manager", 0.3),
            active_ms: data_bal("sim.budget_ms.active", 1.5), near_ms: data_bal("sim.budget_ms.near", 0.8),
            far_ms: data_bal("sim.budget_ms.far", 0.9), far_floor_ms: data_bal("sim.budget_ms.far_floor", 0.3),
            far_min: max(1, data_bal("sim.far.min", 1)), far_max: clamp(data_bal("sim.far.max", 60), 1, SIM_WHEEL - 2),
            mat_per_frame: data_bal("sim.materialise_per_frame", 8), demat_per_frame: data_bal("sim.dematerialise_per_frame", 16),
            near_period: max(1, round(60 / max(1, data_bal("actors.near_hz", 10))))
        },
        by_id: ds_map_create(), list: [], bodies: [], sources: {}, source_names: [],
        wheel: sim_wheel_create(0), last_min: 0,
        mat_q: [], mat_head: 0, demat_q: [], demat_head: 0, cand: [], act: [], pool_src: [], near_b: [],
        pass_no: 0, t_pass: -100000, force: true, burst: false, map: "", last_x: 0, last_y: 0,
        degrade: { level: 0, over: 0, under: 0 },
        ring: array_create(SIM_RING, 0), ring_sort: array_create(SIM_RING, 0), ring_i: 0, ring_n: 0,
        us_manager: 0, us_far: 0, far_done: 0, far_total: 0,
        promos: 0, demos: 0, promo_rate: 0, demo_rate: 0, rate_t: 0, forced_total: 0,
        pend: {},                       // saved state of agents not yet registered again, by id
        src_n: {}, seed_override: -1, hook_min: 0, brain_was: true, fights: 0, casualties: 0,
        ev: { id: 0 }
    };
    sim_action_init();
    sim_catchup_init();
    sim_metric_register("agents", sim_agent_count);
    sim_metric_register("fights", function() { return global.__sim.fights; });
    sim_metric_register("casualties", function() { return global.__sim.casualties; });
    dev_count_create(DevRes.DS);
    sim_source_register("synth", { cap: -1, valid: sim__synth_valid, allowed: sim__synth_valid,
        materialise: sim__synth_materialise, dematerialise: sim__synth_dematerialise });
    evt_on("actor_died", SIM_OWNER, sim__on_died);
    save_register("sim", 1, sim__save, sim__load, undefined, 140, ["clock", "npcs", "spawn"]);
}

/// @function sim_shutdown()
/// @description Before actor_shutdown (the buckets live in the actor map registries).
function sim_shutdown() {
    if (!variable_global_exists("__sim") || global.__sim == undefined) return;
    evt_off_owner(SIM_OWNER);
    sim_catchup_shutdown();
    sim_action_shutdown();
    if (ds_exists(global.__sim.by_id, ds_type_map)) { ds_map_destroy(global.__sim.by_id); dev_count_destroy(DevRes.DS); }
    global.__sim = undefined;
}

/// @function sim_source_register(name, source)
/// @description source = {cap (max bodies, -1 = none), valid(agent) -> still exists, allowed(agent) -> may have a body
///              now, materialise(agent) -> Actor|undefined, dematerialise(agent, actor) (copy state back),
///              gone(agent) (optional: its body vanished or died; the agent is removed after the call)}.
function sim_source_register(_name, _src) {
    var _S = global.__sim;
    if (!variable_struct_exists(_S.sources, _name)) array_push(_S.source_names, _name);
    _S.sources[$ _name] = _src;
}

// =====================================================================================
// Registry (buckets and passing lists live in actor__mapreg)
// =====================================================================================

/// @function sim_agent(aid)
/// @returns {Struct|Undefined}
function sim_agent(_aid) {
    var _S = global.__sim;
    if (!is_numeric(_aid)) return undefined;
    return ds_map_find_value(_S.by_id, _aid);
}

/// @function sim_saved_wounds(aid)
/// @returns {Real} Saved hp fraction of an agent that is being registered again after a load (1 = unhurt)
function sim_saved_wounds(_aid) {
    var _p = global.__sim.pend[$ string(_aid)];
    return (_p == undefined || _p.hurt == undefined) ? 1 : _p.hurt[1];
}

/// @function sim_roster_changed()
/// @description A system finished registering its agents: saved state nobody claimed is dropped and the tiers are
///              looked at at once.
function sim_roster_changed() {
    global.__sim.pend = {};
    global.__sim.force = true;
}

/// @function sim_agent_hpf(agent, now)
/// @returns {Real} HP fraction of a record at minute `now`: it heals at the rate its body had, never faster
function sim_agent_hpf(_g, _now) {
    if (_g.hpf >= 1 || _g.regen <= 0 || _g.hp_max <= 0) return _g.hpf;
    return min(1, _g.hpf + _g.regen * max(0, _now - _g.hp_t) / max(0.0001, clock_scale_default()) / _g.hp_max);
}

/// @function sim_agent_set_hpf(agent, fraction, now)
function sim_agent_set_hpf(_g, _f, _now) {
    _g.hpf = round(clamp(_f, 0, 1) * 1000) / 1000;
    _g.hp_t = _now;
}

/// @function sim_agent_place(aid, px, py)
/// @description Step 48: puts an agent without a body somewhere else (a settler at the gate); it decides again.
function sim_agent_place(_aid, _px, _py) {
    var _g = sim_agent(_aid);
    if (_g == undefined || _g.body) return;
    sim__action_drop(_g);
    sim__agent_move(_g, _g.map_id, floor(_px), floor(_py));
    sim__think(_g, clock_total());
}

/// @function sim_source_count(source)
/// @returns {Real} Registered agents of a source
function sim_source_count(_source) { return global.__sim.src_n[$ _source] ?? 0; }

/// @function sim_agents_of(source)
/// @returns {Array} Agents of a source, by id (new array)
function sim_agents_of(_source) {
    var _L = global.__sim.list;
    var _out = [];
    for (var _i = 0; _i < array_length(_L); _i++) if (_L[_i].source == _source) array_push(_out, _L[_i]);
    array_sort(_out, function(_a, _b) { return sign(_a.aid - _b.aid); });
    return _out;
}

/// @function sim_agent_count()
/// @returns {Real}
function sim_agent_count() { return array_length(global.__sim.list); }

/// @function sim_agent_add(source, aid, kind, def_id, map_id, px, py, [level], [hpf], [opts])
/// @description Registers a Far agent. aid <= 0 takes a new id. An id already registered returns that agent.
///              opts {hx, hy (home anchor, default the position), meta (the source's data), body (it has an actor)}.
/// @returns {Struct}
function sim_agent_add(_source, _aid, _kind, _def, _map, _px, _py, _level = 1, _hpf = 1, _opts = undefined) {
    var _S = global.__sim;
    if (_aid <= 0) _aid = util_idgen_next(global.idgen);
    else util_idgen_import(global.idgen, { next_id: _aid + 1 });
    var _g = ds_map_find_value(_S.by_id, _aid);
    if (_g != undefined) return _g;
    _g = new SimAgent();
    _g.aid = _aid; _g.source = _source; _g.kind = _kind; _g.def_id = _def; _g.map_id = _map;
    _g.px = floor(_px); _g.py = floor(_py); _g.level = _level; _g.hpf = _hpf; _g.hp_t = clock_total();
    var _o = is_struct(_opts) ? _opts : {};
    _g.hx = _o[$ "hx"] ?? _g.px;
    _g.hy = _o[$ "hy"] ?? _g.py;
    _g.meta = _o[$ "meta"];
    _S.src_n[$ _source] = (_S.src_n[$ _source] ?? 0) + 1;
    ds_map_set(_S.by_id, _aid, _g);
    _g.ix_all = array_length(_S.list);
    array_push(_S.list, _g);
    var _R = actor__mapreg(_map);
    _g.chunk_key = actor__key(floor(_px / CHUNK_PX), floor(_py / CHUNK_PX));
    sim__list_add(_R.agents, _g.chunk_key, _g);
    if (_o[$ "body"] == true) {
        _g.body = true;
        _g.t_frame = global.__actor.frame;
        array_push(_S.bodies, _g);
    }
    if (!sim__pend_apply(_S, _g)) sim__think(_g, clock_total());
    if (!_g.body) sim__far_schedule(_S, _g, clock_total());
    return _g;
}

/// Gives a newly registered agent back what the save held for it. False = the save knew no action for it.
function sim__pend_apply(_S, _g) {
    var _key = string(_g.aid);
    var _p = _S.pend[$ _key];
    if (_p == undefined) return false;
    variable_struct_remove(_S.pend, _key);
    if (_p.hurt != undefined) {
        _g.hpf = _p.hurt[1];
        if (array_length(_p.hurt) >= 5) { _g.hp_t = _p.hurt[2]; _g.hp_max = _p.hurt[3]; _g.regen = _p.hurt[4]; }
    }
    var _r = _p.act;
    if (_r == undefined) return false;
    _g.last_kind = _r[1];
    _g.serial = _r[2];
    if (_r[3] == "") return false;
    _g.act = { kind: _r[3], params: util_struct_copy(_r[6]), start_min: _r[4], eta_min: _r[5], serial: _r[2] };
    sim_agent_sync_pos(_g, clock_total());
    sim__leg_index(_g, clock_total());
    return true;
}

/// @function sim_agent_remove(aid, [destroy_body])
/// @description Forgets an agent. With destroy_body false a dying actor finishes its death on its own.
function sim_agent_remove(_aid, _destroy_body = true) {
    var _S = global.__sim;
    var _g = ds_map_find_value(_S.by_id, _aid);
    if (_g == undefined) return;
    if (_g.body) {
        if (_destroy_body) actor_destroy(_aid);
        sim__body_drop(_S, _g);
    }
    sim_leg_clear(_g);
    var _R = actor__mapreg(_g.map_id);
    sim__list_remove(_R.agents, _g.chunk_key, _g);
    _S.src_n[$ _g.source] = max(0, (_S.src_n[$ _g.source] ?? 0) - 1);
    var _n = array_length(_S.list);
    var _last = _S.list[_n - 1];
    _S.list[_g.ix_all] = _last;
    _last.ix_all = _g.ix_all;
    array_resize(_S.list, _n - 1);
    ds_map_delete(_S.by_id, _aid);
    _g.removed = true;                   // a queue entry is skipped when it comes up
}

/// @function sim_remove_source(source)
/// @returns {Real} Agents removed (their bodies are destroyed)
function sim_remove_source(_source) {
    var _S = global.__sim;
    var _n = 0;
    for (var _i = array_length(_S.list) - 1; _i >= 0; _i--) {
        var _g = _S.list[_i];
        if (_g.source != _source) continue;
        sim_agent_remove(_g.aid, true);
        _n += 1;
    }
    return _n;
}

/// Moves an agent's one bucket.
function sim__agent_move(_g, _map, _px, _py) {
    var _key = actor__key(floor(_px / CHUNK_PX), floor(_py / CHUNK_PX));
    _g.px = _px;
    _g.py = _py;
    if (_key == _g.chunk_key && _map == _g.map_id) return;
    var _R = actor__mapreg(_g.map_id);
    sim__list_remove(_R.agents, _g.chunk_key, _g);
    _g.map_id = _map;
    _g.chunk_key = _key;
    var _R2 = actor__mapreg(_map);
    sim__list_add(_R2.agents, _key, _g);
}

function sim__list_add(_map, _key, _g) {
    var _L = ds_map_find_value(_map, _key);
    if (_L == undefined) { _L = []; ds_map_set(_map, _key, _L); }
    array_push(_L, _g);
}

function sim__list_remove(_map, _key, _g) {
    var _L = ds_map_find_value(_map, _key);
    if (_L == undefined) return;
    var _ix = array_get_index(_L, _g);
    if (_ix < 0) return;
    var _n = array_length(_L);
    _L[_ix] = _L[_n - 1];
    array_resize(_L, _n - 1);
    if (_n == 1) ds_map_delete(_map, _key);
}

// =====================================================================================
// Travel legs: a travelling Far agent is also listed in every chunk of its current leg (part B moves them).
// =====================================================================================

/// @function sim_leg_chunks(x0, y0, x1, y1)
/// @returns {Array} Chunk keys touched by the straight leg, start first, at most SIM_LEG_MAX. Pure.
function sim_leg_chunks(_x0, _y0, _x1, _y1) {
    var _out = [];
    var _len = point_distance(_x0, _y0, _x1, _y1);
    var _steps = max(1, ceil(_len / (CHUNK_PX * 0.25)));
    var _last = -1;
    for (var _i = 0; _i <= _steps && array_length(_out) < SIM_LEG_MAX; _i++) {
        var _t = _i / _steps;
        var _k = actor__key(floor(lerp(_x0, _x1, _t) / CHUNK_PX), floor(lerp(_y0, _y1, _t) / CHUNK_PX));
        if (_k == _last) continue;
        _last = _k;
        array_push(_out, _k);
    }
    return _out;
}

/// @function sim_leg_set(agent, x1, y1)
/// @description Indexes the leg from the agent's position to (x1, y1) on its map.
/// @returns {Real} Chunks indexed
function sim_leg_set(_g, _x1, _y1) {
    sim_leg_clear(_g);
    _g.leg = sim_leg_chunks(_g.px, _g.py, _x1, _y1);
    var _R = actor__mapreg(_g.map_id);
    for (var _i = 0; _i < array_length(_g.leg); _i++) sim__list_add(_R.passing, _g.leg[_i], _g);
    return array_length(_g.leg);
}

/// @function sim_leg_clear(agent)
function sim_leg_clear(_g) {
    if (_g.leg == undefined) return;
    var _R = actor__mapreg(_g.map_id);
    for (var _i = 0; _i < array_length(_g.leg); _i++) sim__list_remove(_R.passing, _g.leg[_i], _g);
    _g.leg = undefined;
}

// =====================================================================================
// Bodies
// =====================================================================================

/// Gives a Far agent its Actor. false = not possible now (art owner busy, chunk not loaded, no free tile).
function sim__materialise(_S, _g) {
    var _A = global.__actor;
    if (_g.removed || _g.body || _g.dead) return false;
    if (ds_map_exists(_A.by_id, _g.aid)) return false;             // someone else's actor, or still being destroyed
    var _src = _S.sources[$ _g.source];
    if (_src == undefined || !_src.allowed(_g)) return false;
    var _now = clock_total();
    sim_agent_sync_pos(_g, _now);                                   // mid-trip: appears where the route has it
    if (_g.map_id == _A.cur_map && _A.cur_M != undefined && !map_chunk_resident(_A.cur_M, floor(_g.px / CHUNK_PX), floor(_g.py / CHUNK_PX))) return false;
    sim_agent_set_hpf(_g, sim_agent_hpf(_g, _now), _now);
    var _a = _src.materialise(_g);
    if (_a == undefined) { _g.t_frame = _A.frame; return false; }  // wait a dwell before trying again
    _g.body = true;
    _g.t_frame = _A.frame;
    _g.walk = undefined;
    sim_leg_clear(_g);
    array_push(_S.bodies, _g);
    _S.promos += 1;
    _S.ev[$ "id"] = _g.aid;
    evt_emit("sim_agent_materialised", _S.ev);
    return true;
}

/// Copies the actor's state back and destroys it (path requests, animation state and velocities go with it).
function sim__dematerialise(_S, _g) {
    if (_g.removed || !_g.body) return false;
    var _a = actor_get(_g.aid);
    var _now = clock_total();
    if (_a != undefined && _a.alive) {
        var _src = _S.sources[$ _g.source];
        _src.dematerialise(_g, _a);
        _g.hp_max = actor_get_hp_max(_a);
        _g.regen = stats_get(_a, "hp_regen");
        sim_agent_set_hpf(_g, actor_get_hp(_a) / max(1, _g.hp_max), _now);
        sim__agent_move(_g, _a.map_id, floor(_a.pos_x), floor(_a.pos_y));
        actor_destroy(_a);
    }
    _g.walk = undefined;
    sim__body_drop(_S, _g);
    sim__resume_abstract(_g, _now);
    sim__far_reschedule(_S, _g, _now);
    _S.demos += 1;
    _S.ev[$ "id"] = _g.aid;
    evt_emit("sim_agent_dematerialised", _S.ev);
    return true;
}

/// The action goes on from where the body stood: a person's trip keeps its destination with a new ETA, a creature
/// (led by its AI while it had a body) chooses again.
function sim__resume_abstract(_g, _now) {
    var _act = _g.act;
    if (_g.source == "caravan" && _act != undefined) return;     // Step 50 B: a wagon's road action is timed by its caravan
    if (_g.source == "npc" && _act != undefined) {
        if (_act.kind == "travel") sim_action_set(_g, "travel", { x0: _g.px, y0: _g.py, x1: _act.params.x1, y1: _act.params.y1 }, _now);
        else { _act.params.px = _g.px; _act.params.py = _g.py; }
        return;
    }
    sim__action_drop(_g);
    _g.last_kind = "";
    sim__think(_g, _now);
}

function sim__body_drop(_S, _g) {
    _g.body = false;
    _g.t_frame = global.__actor.frame;
    var _ix = array_get_index(_S.bodies, _g);
    if (_ix >= 0) array_delete(_S.bodies, _ix, 1);
}

/// @function sim_body_count(source)
/// @returns {Real}
function sim_body_count(_source) {
    var _S = global.__sim;
    var _n = 0;
    for (var _i = 0; _i < array_length(_S.bodies); _i++) if (_S.bodies[_i].source == _source) _n += 1;
    return _n;
}

/// @function sim_body_ids(source)
/// @returns {Array<Real>} Ids of the agents of a source that have an actor (new array)
function sim_body_ids(_source) {
    var _S = global.__sim;
    var _out = [];
    for (var _i = 0; _i < array_length(_S.bodies); _i++) if (_S.bodies[_i].source == _source) array_push(_out, _S.bodies[_i].aid);
    return _out;
}

/// @function sim_pin(actor, bits)
/// @description Holds an actor in its tier (SIM_PIN_*), subject to the Active cap priority.
function sim_pin(_a, _bits) { _a.pins |= _bits; }

/// @function sim_unpin(actor, bits)
function sim_unpin(_a, _bits) { _a.pins &= ~_bits; }

// ----- synthetic agents (`sim spawn`): a def, a level and an hp fraction -----

function sim__synth_valid(_g) {
    return actor_def(_g.def_id) != undefined;
}

function sim__synth_materialise(_g) {
    var _px = _g.px, _py = _g.py;
    if (world_maps_active() && _g.map_id == world_maps_current_id()) {
        var _s = sim_spot(_g, _px, _py, _g.hx, _g.hy);
        if (_s == undefined) return undefined;
        _px = _s[0];
        _py = _s[1];
    }
    var _a = actor_create(_g.def_id, _g.map_id, _px, _py, { aid: _g.aid, transient: true });
    if (_a == undefined) return undefined;
    if (_g.kind == ActorKind.MONSTER || _g.kind == ActorKind.ANIMAL) spawn_apply_level(_a, _g.level);
    if (_g.hpf < 1) actor_set_hp(_a, max(1, actor_get_hp_max(_a) * _g.hpf));
    return _a;
}

function sim__synth_dematerialise(_g, _a) {
    _g.level = stats_level(_a);
    _g.hpf = actor_get_hp(_a) / max(1, actor_get_hp_max(_a));
}

function sim__on_died(_p) {
    var _g = sim_agent(_p.aid);
    if (_g != undefined && (_g.source == "synth" || _g.source == "spawn")) _g.dead = true;
}

// =====================================================================================
// Far due queue: a wheel of 1-minute slots, popped in (due, id) order
// =====================================================================================

/// @function sim_wheel_create(now)
/// @returns {Struct}
function sim_wheel_create(_now) {
    var _slots = array_create(SIM_WHEEL, 0);
    for (var _i = 0; _i < SIM_WHEEL; _i++) _slots[_i] = [];
    return { cur: _now, slots: _slots, ready: [], head: 0, open: false };
}

/// @function sim_wheel_add(wheel, item, due)
/// @description item = {aid, due, qslot, removed}. Never add an item whose qslot is already >= 0.
function sim_wheel_add(_w, _g, _due) {
    _due = max(_due, _w.cur + (_w.open ? 1 : 0));
    _g.due = _due;
    _g.qslot = _due mod SIM_WHEEL;
    array_push(_w.slots[_g.qslot], _g);
}

/// @function sim_wheel_pop(wheel, now)
/// @returns {Struct|Undefined} The next item due at or before `now`. Nothing is ever dropped.
function sim_wheel_pop(_w, _now) {
    while (_w.cur <= _now) {
        if (!_w.open) {
            var _s = _w.slots[_w.cur mod SIM_WHEEL];
            var _n = array_length(_s);
            var _keep = 0;
            array_resize(_w.ready, 0);
            for (var _i = 0; _i < _n; _i++) {
                if (_s[_i].due <= _w.cur) array_push(_w.ready, _s[_i]);
                else { _s[_keep] = _s[_i]; _keep += 1; }
            }
            array_resize(_s, _keep);
            array_sort(_w.ready, function(_a, _b) { return (_a.due != _b.due) ? sign(_a.due - _b.due) : sign(_a.aid - _b.aid); });
            _w.head = 0;
            _w.open = true;
        }
        while (_w.head < array_length(_w.ready)) {
            var _g = _w.ready[_w.head];
            _w.head += 1;
            _g.qslot = -1;
            if (!_g.removed) return _g;
        }
        _w.cur += 1;
        _w.open = false;
    }
    return undefined;
}

/// @function sim_wheel_backlog(wheel, now)
/// @returns {Real} Items due at or before `now` that have not been popped (status screens only: walks the wheel)
function sim_wheel_backlog(_w, _now) {
    if (_w.cur > _now) return 0;                    // caught up: no need to walk the wheel
    var _n = _w.open ? (array_length(_w.ready) - _w.head) : 0;
    for (var _k = 0; _k < SIM_WHEEL; _k++) {
        var _s = _w.slots[_k];
        for (var _i = 0; _i < array_length(_s); _i++) if (_s[_i].due <= _now) _n += 1;
    }
    return _n;
}

/// @function sim_next_due(now, eta, min, max)
/// @returns {Real} The ETA kept inside now + min .. now + max (no zero-length loops, no starving). Pure.
function sim_next_due(_now, _eta, _min, _max) {
    return clamp(_eta, _now + _min, _now + _max);
}

function sim__far_schedule(_S, _g, _now) {
    if (_g.qslot >= 0) return;
    var _eta = (_g.act != undefined) ? _g.act.eta_min : _now + 1 + (rng_hash(_g.aid, _g.serial, SIM_SALT) mod _S.cfg.far_max);
    sim_wheel_add(_S.wheel, _g, sim_next_due(_now, _eta, _S.cfg.far_min, _S.cfg.far_max));
}

/// @function sim_wheel_remove(wheel, item)
/// @description Takes a queued item out so it can be queued for another minute.
function sim_wheel_remove(_w, _g) {
    if (_g.qslot < 0) return;
    var _ix = array_get_index(_w.slots[_g.qslot], _g);
    if (_ix >= 0) array_delete(_w.slots[_g.qslot], _ix, 1);
    else {
        for (var _r = _w.head; _r < array_length(_w.ready); _r++) {
            if (_w.ready[_r] == _g) { array_delete(_w.ready, _r, 1); break; }
        }
    }
    _g.qslot = -1;
}

function sim__far_reschedule(_S, _g, _now) {
    sim_wheel_remove(_S.wheel, _g);
    sim__far_schedule(_S, _g, _now);
}

/// Throws the queue away and puts every Far agent back (load, clock set backwards).
function sim__wheel_rebuild(_S, _now) {
    _S.wheel = sim_wheel_create(_now);
    for (var _i = 0; _i < array_length(_S.list); _i++) {
        var _g = _S.list[_i];
        _g.qslot = -1;
        if (!_g.body) sim__far_schedule(_S, _g, _now);
    }
}

/// Everyone without a body starts a fresh action at `now` (the end of the prologue: nothing is replayed).
function sim__rebase(_S, _now) {
    var _L = [];
    array_copy(_L, 0, _S.list, 0, array_length(_S.list));
    array_sort(_L, function(_a, _b) { return sign(_a.aid - _b.aid); });
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _g = _L[_i];
        if (_g.body) continue;
        sim__action_drop(_g);
        _g.last_kind = "";
        sim__think(_g, _now);
    }
    sim__wheel_rebuild(_S, _now);
}

/// One queued agent comes up at minute `minute`: its action ends if it is due, else it only moves along.
function sim__agent_due(_S, _g, _minute) {
    var _act = _g.act;
    if (_act == undefined) sim__think(_g, _minute);
    else if (_act.eta_min <= _minute) {
        var _eta = _act.eta_min;                    // the next action starts when this one ended, however late we are
        sim__action_finish(_g, _eta);
        if (_g.removed) return;
        sim__think(_g, _eta);
    } else {
        sim_agent_sync_pos(_g, _minute);
        if (_minute >= _g.leg_renew) sim__leg_index(_g, _minute);
    }
    sim__far_schedule(_S, _g, _minute);
}

/// Processes everything due at or before `upto`, in (due, id) order, without a budget (catch-up, hook boundaries).
function sim__far_drain(_S, _upto) {
    var _n = 0;
    while (true) {
        var _g = sim_wheel_pop(_S.wheel, _upto);
        if (_g == undefined) break;
        if (_g.body) continue;
        sim__agent_due(_S, _g, max(_g.due, _S.wheel.cur));
        _n += 1;
    }
    _S.far_total += _n;
}

/// Far slice of a normal frame. Nothing is dropped: what does not fit waits (backlog).
function sim__far_step(_S) {
    var _now = clock_total();
    if (_now < _S.wheel.cur - _S.cfg.far_max - 1) sim__wheel_rebuild(_S, _now);
    var _brain = sim__brain_on();
    if (_brain && !_S.brain_was) sim__rebase(_S, _now);
    _S.brain_was = _brain;
    var _budget = ((_S.degrade.level >= 1) ? _S.cfg.far_floor_ms : _S.cfg.far_ms) * 1000;
    var _t0 = get_timer();
    var _done = 0;
    while (true) {
        var _g = sim_wheel_pop(_S.wheel, _now);
        if (_g == undefined) break;
        if (!_g.body) {
            sim__agent_due(_S, _g, max(_g.due, _S.wheel.cur));
            _done += 1;
        }
        if ((_done & 7) == 7 && get_timer() - _t0 > _budget) break;
    }
    _S.far_done = _done;
    _S.far_total += _done;
    _S.last_min = _now;
}

// =====================================================================================
// Frame
// =====================================================================================

/// @function sim_update(tick)
/// @description obj_game Step, just before actor_update (same tick flag): tier pass, materialise / dematerialise,
///              Far queue, counters.
function sim_update(_tick) {
    var _S = global.__sim;
    if (_S == undefined || !_tick) return;
    var _A = global.__actor;
    sim__account(_S, _A);
    actor__refresh_current();
    actor__refresh_ref();
    dev_prof_begin("sim.manager");
    var _t0 = get_timer();
    if (_A.cur_map != _S.map || point_distance(_A.ref_x, _A.ref_y, _S.last_x, _S.last_y) > _S.cfg.near) _S.force = true;
    _S.map = _A.cur_map;
    _S.last_x = _A.ref_x;
    _S.last_y = _A.ref_y;
    if (_S.force || _A.frame - _S.t_pass >= _S.cfg.tier_every) {
        _S.burst = _S.force;
        if (_S.force) _S.forced_total += 1;
        _S.force = false;
        _S.t_pass = _A.frame;
        sim_tier_pass(_S.burst);
    }
    sim__apply_queues(_S);
    _S.us_manager = get_timer() - _t0;
    dev_prof_end("sim.manager");
    dev_prof_begin("sim.far");
    var _t1 = get_timer();
    sim__far_step(_S);
    sim__boundaries(_S);
    _S.us_far = get_timer() - _t1;
    dev_prof_end("sim.far");
}

/// Materialise (nearest first) and dematerialise, a few per frame; a forced pass gets one large burst.
function sim__apply_queues(_S) {
    var _out = _S.cfg.demat_per_frame;
    while (_out > 0 && _S.demat_head < array_length(_S.demat_q)) {
        if (sim__dematerialise(_S, _S.demat_q[_S.demat_head])) _out -= 1;
        _S.demat_head += 1;
    }
    var _in = _S.cfg.mat_per_frame * (_S.burst ? 8 : 1);
    _S.burst = false;
    while (_in > 0 && _S.mat_head < array_length(_S.mat_q)) {
        if (sim__materialise(_S, _S.mat_q[_S.mat_head])) _in -= 1;
        _S.mat_head += 1;
    }
}

/// Last frame's cost -> p95 ring, degrade ladder, promotion / demotion rates.
function sim__account(_S, _A) {
    var _ms = (_S.us_manager + _S.us_far + _A.us_active + _A.us_near) / 1000;
    _S.ring[_S.ring_i] = _ms;
    _S.ring_i = (_S.ring_i + 1) mod SIM_RING;
    _S.ring_n = min(SIM_RING, _S.ring_n + 1);
    sim_degrade_step(_S.degrade, _ms, _S.cfg.total_ms);
    _S.rate_t += 1;
    if (_S.rate_t >= 60) {
        _S.rate_t = 0;
        _S.promo_rate = _S.promos;
        _S.demo_rate = _S.demos;
        _S.promos = 0;
        _S.demos = 0;
    }
}

/// @function sim_near_period()
/// @returns {Real} Frames between Near ticks (doubled at degrade level 2+)
function sim_near_period() {
    var _S = global.__sim;
    return _S.cfg.near_period * ((_S.degrade.level >= 2) ? 2 : 1);
}

/// @function sim_near_budget_us()
/// @returns {Real}
function sim_near_budget_us() { return global.__sim.cfg.near_ms * 1000; }

// =====================================================================================
// Save module `sim` (v1). People are saved by `npcs` and zone monsters by `spawn`; here are the test agents, the
// wounds of people, and the action table.
//   agents  [aid, kind, def, map, x, y, level, hpf, home x, home y]  (test agents only)
//   hurt    [aid, hpf, since minute, hp max, regen per s]
//   actions [aid, last kind, serial, kind, start, eta, params]
// =====================================================================================

/// Where an agent is now, in whole pixels.
function sim__where(_g, _out) {
    if (_g.body) {
        var _a = actor_get(_g.aid);
        if (_a != undefined) { _out[@ 0] = floor(_a.pos_x); _out[@ 1] = floor(_a.pos_y); return; }
    }
    _out[@ 0] = _g.px;
    _out[@ 1] = _g.py;
    var _act = _g.act;
    if (_g.body || _act == undefined) return;
    var _def = global.__simact.kinds[$ _act.kind];
    if (_def != undefined && _def[$ "position_at"] != undefined) _def.position_at(_g, _act, clock_total(), _out);
}

/// One test agent as a compact array.
function sim__pack(_g) {
    var _at = [0, 0];
    sim__where(_g, _at);
    var _lv = _g.level, _hpf = _g.hpf;
    if (_g.body) {
        var _a = actor_get(_g.aid);
        if (_a != undefined) { _lv = stats_level(_a); _hpf = actor_get_hp(_a) / max(1, actor_get_hp_max(_a)); }
    }
    return [_g.aid, _g.kind, _g.def_id, _g.map_id, _at[0], _at[1], _lv, _hpf, _g.hx, _g.hy];
}

function sim__unpack(_r) {
    var _opts = (array_length(_r) >= 10) ? { hx: _r[8], hy: _r[9] } : undefined;
    return sim_agent_add("synth", _r[0], _r[1], _r[2], _r[3], _r[4], _r[5], _r[6], _r[7], _opts);
}

/// The wound row of an agent, or undefined when unhurt.
function sim__hurt_row(_g) {
    if (_g.body) {
        var _a = actor_get(_g.aid);
        if (_a == undefined) return undefined;
        var _f = actor_get_hp(_a) / max(1, actor_get_hp_max(_a));
        return (_f < 1) ? [_g.aid, round(_f * 1000) / 1000, clock_total(), actor_get_hp_max(_a), stats_get(_a, "hp_regen")] : undefined;
    }
    return (_g.hpf < 1) ? [_g.aid, _g.hpf, _g.hp_t, _g.hp_max, _g.regen] : undefined;
}

/// The action row of an agent. A walking body is saved as a trip from where it stands.
function sim__action_row(_g) {
    var _act = _g.act;
    if (_g.body && _g.source != "npc" && _g.source != "caravan") return [_g.aid, "", _g.serial, "", 0, 0, {}];
    if (_act == undefined) return [_g.aid, _g.last_kind, _g.serial, "", 0, 0, {}];
    var _p = util_struct_copy(_act.params);
    var _start = _act.start_min, _eta = _act.eta_min;
    if (_g.body && _act.kind == "travel") {
        var _at = [0, 0];
        sim__where(_g, _at);
        _p.x0 = _at[0];
        _p.y0 = _at[1];
        _start = clock_total();
        _eta = _start + sim_eta_minutes(point_distance(_p.x0, _p.y0, _p.x1, _p.y1), sim_walk_speed(_g), global.__simact.road, clock_scale_default());
    }
    return [_g.aid, _g.last_kind, _g.serial, _act.kind, _start, _eta, _p];
}

function sim__save() {
    var _S = global.__sim;
    var _synth = [], _hurt = [], _acts = [];
    var _names = variable_struct_get_names(_S.pend);              // not registered again yet: written back
    for (var _h = 0; _h < array_length(_names); _h++) {
        var _p = _S.pend[$ _names[_h]];
        if (_p.hurt != undefined) array_push(_hurt, _p.hurt);
        if (_p.act != undefined) array_push(_acts, _p.act);
    }
    for (var _i = 0; _i < array_length(_S.list); _i++) {
        var _g = _S.list[_i];
        if (_g.dead || _g.map_id == ACTOR_SELFTEST_MAP) continue;
        if (_g.source == "synth") array_push(_synth, sim__pack(_g));
        if (_g.source != "spawn") {
            var _w = sim__hurt_row(_g);
            if (_w != undefined) array_push(_hurt, _w);
        }
        if (_g.act != undefined || _g.serial > 0) array_push(_acts, sim__action_row(_g));
    }
    var _by_id = function(_a, _b) { return sign(_a[0] - _b[0]); };
    array_sort(_synth, _by_id);
    array_sort(_hurt, _by_id);
    array_sort(_acts, _by_id);
    return { format: 2, last_min: clock_total(), agents: _synth, hurt: _hurt, actions: _acts };
}

function sim__pend_of(_S, _aid) {
    var _key = string(_aid);
    var _p = _S.pend[$ _key];
    if (_p == undefined) { _p = { hurt: undefined, act: undefined }; _S.pend[$ _key] = _p; }
    return _p;
}

/// undefined data = new game or a save from before Step 45.
function sim__load(_d, _bufs) {
    var _S = global.__sim;
    sim_catch_up_cancel();
    for (var _i = array_length(_S.list) - 1; _i >= 0; _i--) sim_agent_remove(_S.list[_i].aid, true);
    npc_presence_reset();                       // people are registered again from their records
    array_resize(_S.mat_q, 0);
    array_resize(_S.demat_q, 0);
    _S.mat_head = 0;
    _S.demat_head = 0;
    _S.pend = {};
    _S.force = true;
    _S.degrade.level = 0;
    _S.wheel = sim_wheel_create(clock_total());
    _S.last_min = clock_total();
    _S.hook_min = clock_total();
    _S.brain_was = true;
    _S.seed_override = -1;
    if (global.__simcu.after_load == undefined) sim_speed_set(1);      // a load ends a hold, except `simload`'s own
    array_resize(global.__simcu.pending, 0);
    global.__simcu.head = 0;
    global.__simcu.loaded = true;
    if (!is_struct(_d)) return;
    var _hurt = data_get(_d, "hurt", []);
    for (var _h = 0; _h < array_length(_hurt); _h++) sim__pend_of(_S, _hurt[_h][0]).hurt = _hurt[_h];
    var _acts = data_get(_d, "actions", []);
    for (var _a = 0; _a < array_length(_acts); _a++) sim__pend_of(_S, _acts[_a][0]).act = _acts[_a];
    var _ag = data_get(_d, "agents", []);
    for (var _k = 0; _k < array_length(_ag); _k++) sim__unpack(_ag[_k]);
}
