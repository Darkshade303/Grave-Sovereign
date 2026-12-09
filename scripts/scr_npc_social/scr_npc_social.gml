// scr_npc_social (IDE folder Society) — Step 49: the sparse relationship graph. At most `relations.max_edges` (12) edges per
// person {other, kind, strength -100..100, last day}, symmetric, the weakest replaced when full, at most
// `relations.budget` (30,000) pairs in all. Family edges come from the household, colleagues from the job, friends and rivals
// from what happens between people. Non-family edges lose 1 point per `relations.decay_days` days without contact (computed
// when read). Docs: docs/systems/memory_chronicle.md.

/// Saved kind numbers. Append only.
enum NpcRel { FAMILY, FRIEND, RIVAL, COLLEAGUE }

/// @function npc_rel_kind_name(kind)
/// @returns {String}
function npc_rel_kind_name(_k) {
    switch (_k) {
        case NpcRel.FAMILY: return "family";
        case NpcRel.FRIEND: return "friend";
        case NpcRel.RIVAL: return "rival";
    }
    return "colleague";
}

function npc_rel__cfg(_key, _def) { return data_bal("relations." + _key, _def); }

/// @function npc_rel_effective(edge, today)
/// @returns {Real} Strength after the decay of the days without contact (family never decays)
function npc_rel_effective(_ed, _today) {
    if (_ed.k == NpcRel.FAMILY) return _ed.s;
    var _dec = (_today - _ed.d) div max(1, npc_rel__cfg("decay_days", 10));
    return (_ed.s > 0) ? max(0, _ed.s - _dec) : min(0, _ed.s + _dec);
}

/// @function npc_rel_edges(npc_id)
/// @description Builds the town's family / colleague edges first when it has people nobody has linked yet.
/// @returns {Array} The person's edges [{o, k, s, d}] (shared: read only)
function npc_rel_edges(_id) {
    var _n = npc_get(_id);
    if (_n != undefined) npc_rel__ensure(_n.town);
    return global.__mem.rel[$ string(_id)] ?? [];
}

/// @function npc_rel_get(a, b)
/// @returns {Struct|Undefined} The edge from a to b
function npc_rel_get(_a, _b) {
    var _l = global.__mem.rel[$ string(_a)];
    if (_l == undefined) return undefined;
    for (var _i = 0; _i < array_length(_l); _i++) if (_l[_i].o == _b) return _l[_i];
    return undefined;
}

/// @function npc_rel_strength(a, b)
/// @returns {Real} Decayed strength a -> b, 0 without an edge
function npc_rel_strength(_a, _b) {
    var _e = npc_rel_get(_a, _b);
    return (_e == undefined) ? 0 : npc_rel_effective(_e, clock_day_index());
}

/// @function npc_rel_total()
/// @returns {Real} Pairs in the graph
function npc_rel_total() { return global.__mem.rel_n div 2; }

function npc_rel__remove_one(_a, _b) {
    var _G = global.__mem;
    var _l = _G.rel[$ string(_a)];
    if (_l == undefined) return;
    for (var _i = array_length(_l) - 1; _i >= 0; _i--) {
        if (_l[_i].o != _b) continue;
        array_delete(_l, _i, 1);
        _G.rel_n -= 1;
    }
}

/// Puts one directed edge in a's list. Returns false when a's list is full of stronger edges.
function npc_rel__put(_a, _b, _kind, _s, _day) {
    var _G = global.__mem;
    var _k = string(_a);
    var _l = _G.rel[$ _k];
    if (_l == undefined) { _l = []; _G.rel[$ _k] = _l; }
    for (var _i = 0; _i < array_length(_l); _i++) {
        if (_l[_i].o != _b) continue;
        _l[_i].k = _kind; _l[_i].s = _s; _l[_i].d = _day;
        return true;
    }
    if (array_length(_l) >= npc_rel__cfg("max_edges", 12)) {
        var _weak = -1, _wv = abs(_s) + 0.5;
        for (var _j = 0; _j < array_length(_l); _j++) {
            if (_l[_j].k == NpcRel.FAMILY) continue;
            var _v = abs(npc_rel_effective(_l[_j], _day));
            if (_v < _wv) { _wv = _v; _weak = _j; }
        }
        if (_weak < 0) return false;
        var _gone = _l[_weak].o;
        array_delete(_l, _weak, 1);
        _G.rel_n -= 1;
        npc_rel__remove_one(_gone, _a);                  // symmetric: the other side forgets too
    }
    array_push(_l, { o: _b, k: _kind, s: _s, d: _day });
    _G.rel_n += 1;
    return true;
}

/// @function npc_rel_set(a, b, kind, strength)
/// @description Creates or replaces the edge in both directions. Refused (false) at the budget.
/// @returns {Bool}
function npc_rel_set(_a, _b, _kind, _s) {
    var _G = global.__mem;
    if (_a == _b) return false;
    var _day = clock_day_index();
    _s = clamp(round(_s), -100, 100);
    if (npc_rel_get(_a, _b) == undefined && _G.rel_n >= 2 * npc_rel__cfg("budget", 30000)) {
        if (!_G.rel_warned) { _G.rel_warned = true; log_warn("memory", "relationship budget reached: new edges are refused"); }
        return false;
    }
    var _ok1 = npc_rel__put(_a, _b, _kind, _s, _day);
    var _ok2 = _ok1 && npc_rel__put(_b, _a, _kind, _s, _day);
    if (_ok1 && !_ok2) npc_rel__remove_one(_a, _b);
    return _ok1 && _ok2;
}

/// @function npc_rel_event(a, b, what)
/// @description Something happened between two people: "talk" +2, "help" +10, "fight" -15, "theft" -30 (balance
///              relations.*). A friend edge appears above 0, a rival edge below; family and colleague keep their kind
///              until the strength passes +/-40.
/// @returns {Real} The new strength
function npc_rel_event(_a, _b, _what) {
    if (_a == _b || npc_get(_a) == undefined || npc_get(_b) == undefined) return 0;
    var _delta = npc_rel__cfg(_what, 0);
    if (_delta == 0) return 0;
    var _day = clock_day_index();
    var _e = npc_rel_get(_a, _b);
    var _s = ((_e == undefined) ? 0 : npc_rel_effective(_e, _day)) + _delta;
    var _kind = (_e == undefined) ? ((_s >= 0) ? NpcRel.FRIEND : NpcRel.RIVAL) : _e.k;
    if (_kind == NpcRel.FRIEND && _s < 0) _kind = NpcRel.RIVAL;
    else if (_kind == NpcRel.RIVAL && _s > 0) _kind = NpcRel.FRIEND;
    else if (_kind == NpcRel.COLLEAGUE && abs(_s) >= 40) _kind = (_s > 0) ? NpcRel.FRIEND : NpcRel.RIVAL;
    npc_rel_set(_a, _b, _kind, _s);
    return clamp(_s, -100, 100);
}

/// @function npc_rel_mourners(dead_record, out)
/// @description Family and friends (strength >= relations.friend_mourn) who grieve; rivals feel nothing.
function npc_rel_mourners(_dead, _out) {
    var _day = clock_day_index();
    var _edges = npc_rel_edges(_dead.npc_id);
    var _need = npc_rel__cfg("friend_mourn", 40);
    for (var _i = 0; _i < array_length(_edges); _i++) {
        var _ed = _edges[_i];
        var _ok = (_ed.k == NpcRel.FAMILY) || (_ed.k == NpcRel.FRIEND && npc_rel_effective(_ed, _day) >= _need);
        if (!_ok) continue;
        var _o = npc_get(_ed.o);
        if (_o != undefined && !_o.dead) array_push(_out, _o);
    }
}

// =====================================================================================
// Building the graph from the people
// =====================================================================================

/// Builds a town's family and colleague edges when it is flagged (new people, a new game, an old save).
function npc_rel__ensure(_town) {
    var _G = global.__mem;
    if (_town == "") return;
    if (_G.rel_all_dirty) {
        _G.rel_all_dirty = false;
        var _ids = town_ids();
        for (var _i = 0; _i < array_length(_ids); _i++) _G.rel_dirty[$ _ids[_i]] = true;
    }
    if (_G.rel_dirty[$ _town] != true) return;
    variable_struct_remove(_G.rel_dirty, _town);
    npc_rel_build_town(_town);
}

/// @function npc_rel_build_town(town_id)
/// @description Idempotent. Households (people sharing a home plot, up to relations.household_max others each) become
///              family at relations.family; people of the same job in the town form a ring of colleagues at
///              relations.colleague. Existing edges (including friend / rival ones) are never overwritten.
/// @returns {Real} Edges added
function npc_rel_build_town(_town) {
    var _L = npc_town_list(_town);
    var _before = global.__mem.rel_n;
    var _hh = {};
    var _jobs = {};
    var _fam = npc_rel__cfg("family", 80);
    var _col = npc_rel__cfg("colleague", 20);
    var _hmax = npc_rel__cfg("household_max", 5);
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _n = _L[_i];
        if (_n.dead) continue;
        if (_n.hh >= 0) {
            var _k = string(_n.hh);
            var _g = _hh[$ _k];
            if (_g == undefined) { _g = []; _hh[$ _k] = _g; }
            array_push(_g, _n.npc_id);
        }
        if (_n.work >= 0) {
            var _g2 = _jobs[$ _n.job];
            if (_g2 == undefined) { _g2 = []; _jobs[$ _n.job] = _g2; }
            array_push(_g2, _n.npc_id);
        }
    }
    var _keys = variable_struct_get_names(_hh);
    array_sort(_keys, true);
    for (var _a = 0; _a < array_length(_keys); _a++) {
        var _grp = _hh[$ _keys[_a]];
        for (var _x = 0; _x < array_length(_grp); _x++) {
            for (var _y = _x + 1; _y < array_length(_grp) && _y <= _x + _hmax; _y++) {
                if (npc_rel_get(_grp[_x], _grp[_y]) == undefined) npc_rel_set(_grp[_x], _grp[_y], NpcRel.FAMILY, _fam);
            }
        }
    }
    var _jk = variable_struct_get_names(_jobs);
    array_sort(_jk, true);
    for (var _b = 0; _b < array_length(_jk); _b++) {
        var _g3 = _jobs[$ _jk[_b]];
        if (array_length(_g3) < 2) continue;
        for (var _z = 0; _z < array_length(_g3); _z++) {
            var _nx = _g3[(_z + 1) mod array_length(_g3)];
            if (_nx != _g3[_z] && npc_rel_get(_g3[_z], _nx) == undefined) npc_rel_set(_g3[_z], _nx, NpcRel.COLLEAGUE, _col);
        }
    }
    return global.__mem.rel_n - _before;
}

/// @function npc_rel_prune(state, budget_us)
/// @description Daily housekeeping: drops edges to the dead and friend / rival edges that decayed to nothing.
/// @returns {Bool} True when finished
function npc_rel_prune(_state, _budget_us) {
    var _G = global.__mem;
    if (_state[$ "keys"] == undefined) { _state.keys = variable_struct_get_names(_G.rel); array_sort(_state.keys, function(_a, _b) { return real(_a) - real(_b); }); _state.i = 0; }
    var _t0 = get_timer();
    var _day = clock_day_index();
    while (_state.i < array_length(_state.keys)) {
        var _k = _state.keys[_state.i];
        _state.i += 1;
        var _l = _G.rel[$ _k];
        if (_l == undefined) continue;
        var _me = npc_get(real(_k));
        if (_me == undefined || _me.dead) {
            _G.rel_n -= array_length(_l);
            variable_struct_remove(_G.rel, _k);
            continue;
        }
        for (var _i = array_length(_l) - 1; _i >= 0; _i--) {
            var _o = npc_get(_l[_i].o);
            var _gone = (_o == undefined || _o.dead) || (_l[_i].k != NpcRel.FAMILY && _l[_i].k != NpcRel.COLLEAGUE && npc_rel_effective(_l[_i], _day) == 0);
            if (_gone) { array_delete(_l, _i, 1); _G.rel_n -= 1; }
        }
        if (get_timer() - _t0 > _budget_us) return false;
    }
    return true;
}

// =====================================================================================
// Save (a section of the module's buffer)
// =====================================================================================

/// @function npc_rel_write(buffer)
function npc_rel_write(_buf) {
    var _G = global.__mem;
    var _keys = variable_struct_get_names(_G.rel);
    array_sort(_keys, function(_a, _b) { return real(_a) - real(_b); });
    var _live = [];
    for (var _i = 0; _i < array_length(_keys); _i++) if (array_length(_G.rel[$ _keys[_i]]) > 0) array_push(_live, _keys[_i]);
    buffer_write(_buf, buffer_u8, 1);                         // section version
    buffer_write(_buf, buffer_u32, array_length(_live));
    for (var _k = 0; _k < array_length(_live); _k++) {
        var _l = _G.rel[$ _live[_k]];
        buffer_write(_buf, buffer_u32, real(_live[_k]));
        buffer_write(_buf, buffer_u8, array_length(_l));
        for (var _j = 0; _j < array_length(_l); _j++) {
            buffer_write(_buf, buffer_u32, _l[_j].o);
            buffer_write(_buf, buffer_u8, _l[_j].k);
            buffer_write(_buf, buffer_s8, _l[_j].s);
            buffer_write(_buf, buffer_u16, _l[_j].d);
        }
    }
}

/// @function npc_rel_read(buffer)
/// @returns {Bool} False when the buffer has no edge section (an old save: rebuild from the people)
function npc_rel_read(_buf) {
    var _G = global.__mem;
    if (buffer_tell(_buf) >= buffer_get_size(_buf)) return false;
    var _ver = buffer_read(_buf, buffer_u8);
    if (_ver != 1) throw ("npc_memory: unknown edge section version " + string(_ver));
    var _n = buffer_read(_buf, buffer_u32);
    for (var _i = 0; _i < _n; _i++) {
        var _id = buffer_read(_buf, buffer_u32);
        var _m = buffer_read(_buf, buffer_u8);
        var _l = array_create(_m, undefined);
        for (var _j = 0; _j < _m; _j++) {
            var _o = buffer_read(_buf, buffer_u32);
            var _k = buffer_read(_buf, buffer_u8);
            var _s = buffer_read(_buf, buffer_s8);
            var _d = buffer_read(_buf, buffer_u16);
            _l[_j] = { o: _o, k: _k, s: _s, d: _d };
        }
        _G.rel[$ string(_id)] = _l;
        _G.rel_n += _m;
    }
    return true;
}
