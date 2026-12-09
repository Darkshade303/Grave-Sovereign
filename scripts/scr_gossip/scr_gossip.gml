// scr_gossip (IDE folder Society) — Step 49: how memories travel. Pair exchanges where people socialise, bards that talk to a
// room, a daily diffusion that stands for everything said at work and at home, and carriers (merchants, couriers) that take
// the most significant memories to a neighbouring town and deliver them when they arrive.
// Every draw is a hash of (npc, other, memory, minute): no shared stream, so a watched and an unwatched world agree.
// One model for every tier: the coarse hook (every 10 game minutes) pairs the people whose activity is "socialise" or
// "browse_market" whether or not they have a body; the Sim tiers only decide who is drawn on screen.
// Docs: docs/systems/memory_chronicle.md.

#macro GOSSIP_OWNER "gossip"
#macro GOSSIP_CARRIERS_MAX 400

/// What the retelling did to a memory.
enum GossipDistort { NONE, EXAGGERATE, MISATTRIBUTE, DROP }

/// @function gossip_init()
/// @description After mem_init. Registers the Sim hooks (order band 200) and the `simrun` metrics.
function gossip_init() {
    global.__gossip = { carriers: [], nb: {}, bard_heard: {}, boards: false, watch: undefined, day_max_us: 0, coarse_max_us: 0,
        crier_jobs: ["town_crier"], bard_jobs: ["tavern_bard"], carrier_jobs: data_bal("gossip.carrier_jobs", []),
        carrier_classes: data_bal("gossip.carrier_classes", []) };
    sim_hook_register("gossip_coarse", "coarse", 200, gossip__coarse);
    sim_hook_register("gossip_day", "day", 201, gossip__day);
    sim_metric_register("memories per person", mem_metric_average);
    sim_metric_register("known memories", function() { return global.__mem.n_entries; });
    sim_metric_register("relationship pairs", npc_rel_total);
    sim_metric_register("chronicle entries", chron_count);
}

/// @function gossip_reset()
function gossip_reset() {
    if (!variable_global_exists("__gossip")) return;
    var _g = global.__gossip;
    _g.carriers = [];
    _g.bard_heard = {};
    _g.watch = undefined;
}

/// @function gossip_carriers_export()
/// @returns {Array} JSON-safe
function gossip_carriers_export() { return util_deep_copy(global.__gossip.carriers); }

/// @function gossip_carriers_import(list)
function gossip_carriers_import(_list) {
    var _g = global.__gossip;
    _g.carriers = [];
    if (!is_array(_list)) return;
    for (var _i = 0; _i < array_length(_list); _i++) array_push(_g.carriers, _list[_i]);
}

/// @function gossip_carrier_send(npc_id, to_town)
/// @description Public hook for caravans (TODO(step-50)): the person takes their most significant memories to a town.
/// @returns {Bool}
function gossip_carrier_send(_npc, _to) {
    var _n = npc_get(_npc);
    if (_n == undefined || _n.dead || town_get(_to) == undefined || _n.town == _to) return false;
    var _day = clock_day_index();
    return gossip__dispatch_one(_n, _to, _day, clock_total());
}

// =====================================================================================
// Distortion (pure)
// =====================================================================================

/// @function gossip_distort_kind(seed, hops, bonus)
/// @description Chance per hop `gossip.distort.base + per_hop x hops` (+ the gossip trait's bonus). Of the distortions 30 %
///              misattribute the subject, the rest split between exaggerating and dropping detail.
/// @returns {Real} GossipDistort
function gossip_distort_kind(_seed, _hops, _bonus) {
    var _p = data_bal("gossip.distort.base", 0.10) + data_bal("gossip.distort.per_hop", 0.05) * _hops + _bonus;
    if (rng_hash01(_seed, 2, MEM_SALT) >= _p) return GossipDistort.NONE;
    var _mis = data_bal("gossip.misattribute_share", 0.3);
    var _r = rng_hash01(_seed, 3, MEM_SALT);
    if (_r < _mis) return GossipDistort.MISATTRIBUTE;
    return (_r < _mis + (1 - _mis) * 0.5) ? GossipDistort.EXAGGERATE : GossipDistort.DROP;
}

/// @function gossip_copy(entry, kind, bard, new_subject)
/// @description The listener's version: confidence x `memory.hop_confidence` per hop, hops + 1, then the distortion.
///              Exaggerate: valence and significance x1.3 (capped); drop detail: confidence x0.7; misattribute: another
///              subject. The valence sign never flips. A bard's telling makes it x1.2 more significant.
/// @returns {Struct} {s, v, g, c, h}
function gossip_copy(_e, _kind, _bard, _new_subject) {
    var _o = { s: _e.s, v: _e.v, g: _e.g, c: round(_e.c * global.__mem.hopc), h: _e.h + 1 };
    switch (_kind) {
        case GossipDistort.EXAGGERATE:
            var _x = data_bal("gossip.exaggerate", 1.3);
            _o.v = clamp(round(_e.v * _x), -100, 100);
            _o.g = min(100, round(_e.g * _x));
            break;
        case GossipDistort.DROP: _o.c = round(_o.c * data_bal("gossip.drop_conf", 0.7)); break;
        case GossipDistort.MISATTRIBUTE: _o.s = _new_subject; break;
    }
    if (_bard) _o.g = min(100, round(_o.g * data_bal("gossip.bard_sig_mult", 1.2)));
    return _o;
}

/// @function gossip_can_share(entry, container, today)
/// @returns {Bool} Fresh enough and fewer than `gossip.max_hops` hops behind it
function gossip_can_share(_e, _c, _today) {
    return _e.h < data_bal("gossip.max_hops", 4) && mem_effective(_e, _c, _today) >= global.__mem.mineff;
}

// =====================================================================================
// One telling
// =====================================================================================

/// A random living resident of the receiver's town other than the receiver and the real subject.
function gossip__other_subject(_r, _real, _seed) {
    var _L = npc_town_list(_r.town);
    var _n = array_length(_L);
    if (_n < 3) return -1;
    var _at = rng_hash(_seed, 4, MEM_SALT) mod _n;
    for (var _i = 0; _i < 6; _i++) {
        var _p = _L[(_at + _i) mod _n];
        if (!_p.dead && _p.npc_id != _r.npc_id && _p.npc_id != _real) return _p.npc_id;
    }
    return -1;
}

/// Stores the listener's version of an entry. `sender` needs npc_id and traits. Returns the listener's entry.
function gossip__deliver(_s, _r, _e, _seed, _now, _bard) {
    var _G = global.__mem;
    var _hops = _e.h + 1;
    var _bonus = array_contains(_s.traits, "gossip") ? data_bal("gossip.gossip_trait_bonus", 0.05) : 0;
    var _kind = gossip_distort_kind(_seed, _hops, _bonus);
    var _subj = _e.s;
    if (_kind == GossipDistort.MISATTRIBUTE) {
        _subj = gossip__other_subject(_r, _e.s, _seed);
        if (_subj < 0) { _kind = GossipDistort.NONE; _subj = _e.s; }
    }
    var _cp = gossip_copy(_e, _kind, _bard, _subj);
    var _new = mem_add(_r.npc_id, _e.t, _cp.s, _cp.v, _cp.g, _cp.c, false, _s.npc_id, _cp.h, _e.d, _e.tw);
    _G.stats.shared += 1;
    if (_kind != GossipDistort.NONE) _G.stats.distorted += 1;
    mem__react(_r, _new, global.__mem.types[_e.t]);
    return _new;
}

/// @function gossip_tell(sender, receiver, now, [bard])
/// @description The sender shares at most one memory: the most significant one the listener has not heard (a pair shares
///              each memory once, nobody shares more than `gossip.max_share_per_hour` an hour). Chance 0.35 x gossip_mult
///              (x3 for a bard). Costs a scan of <= 24 entries and one hash.
/// @returns {Bool} True when something was told
function gossip_tell(_s, _r, _now, _bard = false) {
    var _C = mem_container(_s.npc_id);
    if (_C == undefined || array_length(_C.e) == 0) return false;
    var _hour = _now div 60;
    if (_C.sh_h != _hour) { _C.sh_h = _hour; _C.sh_n = 0; }
    if (_C.sh_n >= data_bal("gossip.max_share_per_hour", 3)) return false;
    var _today = _now div 1440;
    var _best = undefined, _bv = -1;
    for (var _i = 0; _i < array_length(_C.e); _i++) {
        var _e = _C.e[_i];
        if (!gossip_can_share(_e, _C, _today) || _e.s == _r.npc_id) continue;
        if (array_contains(_e.sw, _r.npc_id) || mem_has(_r.npc_id, _e.t, _e.s, _e.d)) continue;
        var _ef = mem_effective(_e, _C, _today);
        if (_ef > _bv) { _bv = _ef; _best = _e; }
    }
    if (_best == undefined) return false;
    var _seed = rng_hash(rng_hash(_s.npc_id, _r.npc_id, mem_key(_best)), _now, MEM_SALT);
    var _p = min(1, data_bal("gossip.share_prob", 0.35) * mem_gossip_mult(_s.traits) * (_bard ? data_bal("gossip.bard_mult", 3) : 1));
    if (rng_hash01(_seed, 1, MEM_SALT) >= _p) return false;
    gossip__deliver(_s, _r, _best, _seed, _now, _bard);
    array_push(_best.sw, _r.npc_id);
    if (array_length(_best.sw) > MEM_SHARED_MAX) array_delete(_best.sw, 0, 1);
    _C.sh_n += 1;
    return true;
}

/// @function gossip_exchange(a, b, now)
/// @description Two people who socialise: each tells the other at most one memory; talking nudges them towards friends
///              (+2, once a day).
function gossip_exchange(_a, _b, _now) {
    var _ca = mem_container(_a.npc_id), _cb = mem_container(_b.npc_id);
    if ((_ca != undefined && array_length(_ca.e) > 0)) gossip_tell(_a, _b, _now);
    if ((_cb != undefined && array_length(_cb.e) > 0)) gossip_tell(_b, _a, _now);
    var _e = npc_rel_get(_a.npc_id, _b.npc_id);
    if (_e == undefined || _e.d != _now div 1440) npc_rel_event(_a.npc_id, _b.npc_id, "talk");
}

// =====================================================================================
// Coarse hook: carriers arrive, people socialise, bards talk
// =====================================================================================

function gossip__coarse(_now, _state) {
    var _t0 = get_timer();
    var _g = global.__gossip;
    var _G = global.__mem;
    if (!_g.boards) gossip__register_boards();
    gossip__deliver_due(_now);
    var _towns = variable_struct_get_names(_G.hot);
    array_sort(_towns, true);
    for (var _t = 0; _t < array_length(_towns); _t++) gossip__town_pairs(_towns[_t], _now);
    gossip__bards_near_hero(_now);
    _g.coarse_max_us = max(_g.coarse_max_us, get_timer() - _t0);
    return true;
}

function gossip__town_pairs(_town, _now) {
    var _L = npc_town_list(_town);
    var _soc = [];
    var _bards = [];
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _n = _L[_i];
        if (_n.dead || (_n.act != "socialise" && _n.act != "browse_market")) continue;
        array_push(_soc, _n);
        if (_n.job == "tavern_bard") array_push(_bards, _n);
    }
    var _cnt = array_length(_soc);
    if (_cnt < 2) return;
    var _off = rng_hash(rng_string_hash(_town), _now div 60, MEM_SALT) mod 2;
    for (var _i2 = _off; _i2 + 1 < _cnt; _i2 += 2) gossip_exchange(_soc[_i2], _soc[_i2 + 1], _now);
    var _aud_max = floor(data_bal("gossip.bard_audience", 12));
    for (var _b = 0; _b < array_length(_bards); _b++) {
        var _bd = _bards[_b];
        var _start = rng_hash(_bd.npc_id, _now, MEM_SALT + 3) mod _cnt;
        var _done = 0;
        for (var _k = 0; _k < _cnt && _done < _aud_max; _k++) {
            var _l = _soc[(_start + _k) mod _cnt];
            if (_l == _bd) continue;
            gossip_tell(_bd, _l, _now, true);
            _done += 1;
        }
    }
}

/// A bard or town crier within a few tiles of the hero tells what they know about the hero (once a day each).
function gossip__bards_near_hero(_now) {
    var _h = actor_player_hero();
    if (_h == undefined) return;
    var _g = global.__gossip;
    var _G = global.__mem;
    var _n = actor_query_radius(_h.map_id, _h.pos_x, _h.pos_y, 6 * TILE, _G.scratch, 1 << ActorKind.NPC, -1, true);
    for (var _i = 0; _i < _n; _i++) {
        var _p = npc_get(_G.scratch[_i].aid);
        if (_p == undefined || _p.dead || (_p.job != "tavern_bard" && _p.job != "town_crier")) continue;
        if (_g.bard_heard[$ string(_p.npc_id)] == _now div 1440) continue;
        _g.bard_heard[$ string(_p.npc_id)] = _now div 1440;
        rumour_hear(_p.npc_id);
    }
}

// =====================================================================================
// Daily hook (sliced): threats, carriers, notice boards, diffusion, housekeeping
// =====================================================================================

function gossip__day(_now, _state) {
    var _t0 = get_timer();
    var _g = global.__gossip;
    var _G = global.__mem;
    var _done = false;
    if (_state[$ "ph"] == undefined) { _state.ph = 0; _state.towns = variable_struct_get_names(_G.hot); array_sort(_state.towns, true); _state.ti = 0; _state.keys = undefined; _state.ki = 0; }
    switch (_state.ph) {
        case 0:
            gossip__expire_threats(_now);
            gossip__pin_boards(_now);
            _state.ph = 4;
            _state.di = 0;
            break;
        case 4:                                          // carriers leave, one town per slice
            if (_state.di >= array_length(_state.towns)) { _state.ph = 1; break; }
            gossip__dispatch_town(_state.towns[_state.di], _now);
            _state.di += 1;
            break;
        case 1:
            if (_state.ti >= array_length(_state.towns)) { _state.ph = 2; break; }
            var _town = _state.towns[_state.ti];
            if (_state.keys == undefined) { _state.keys = gossip__diffuse_prepare(_town, _now div 1440); _state.ki = 0; }
            if (_state.ki < array_length(_state.keys)) { gossip__diffuse_key(_town, _state.keys[_state.ki], _now); _state.ki += 1; }
            if (_state.ki >= array_length(_state.keys)) { _state.keys = undefined; _state.ti += 1; }
            break;
        case 2:
            if (npc_rel_prune(_state, 800)) _state.ph = 3;
            break;
        case 3:
            gossip__watch_report(_now);
            _done = true;
            break;
    }
    _g.day_max_us = max(_g.day_max_us, get_timer() - _t0);
    return _done ? true : false;
}

/// Threats raised by a "fight" reaction fade after six game hours.
function gossip__expire_threats(_now) {
    var _G = global.__mem;
    var _ks = variable_struct_get_names(_G.threat_until);
    for (var _i = 0; _i < array_length(_ks); _i++) {
        if (_G.threat_until[$ _ks[_i]] > _now) continue;
        npc_goal_threat_set(_ks[_i], 0);
        variable_struct_remove(_G.threat_until, _ks[_i]);
    }
}

// ---- diffusion --------------------------------------------------------------------------------------------------------

/// The memories of a town worth spreading by word of mouth today: per (type, subject, day) the best holder, top
/// `gossip.diffuse_top` by effective significance x confidence.
function gossip__diffuse_prepare(_town, _today) {
    var _L = npc_town_list(_town);
    var _best = {};
    var _minsig = data_bal("gossip.diffuse_min_sig", 0.25);
    var _minc = 100 * data_bal("gossip.diffuse_min_conf", 0.2);
    var _maxh = data_bal("gossip.max_hops", 4);
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _n = _L[_i];
        if (_n.dead) continue;
        var _C = mem_container(_n.npc_id);
        if (_C == undefined) continue;
        for (var _j = 0; _j < array_length(_C.e); _j++) {
            var _e = _C.e[_j];
            if (_e.h >= _maxh || _e.c < _minc) continue;
            var _ef = mem_effective(_e, _C, _today);
            if (_ef < _minsig) continue;
            var _k = string(mem_key(_e));
            var _cur = _best[$ _k];
            if (_cur == undefined || _e.h < _cur.e.h || (_e.h == _cur.e.h && _e.c > _cur.e.c)) {
                _best[$ _k] = { e: _e, holder: _n.npc_id, score: _ef * _e.c, key: mem_key(_e) };
            }
        }
    }
    var _out = [];
    var _ks = variable_struct_get_names(_best);
    array_sort(_ks, true);
    for (var _a = 0; _a < array_length(_ks); _a++) array_push(_out, _best[$ _ks[_a]]);
    array_sort(_out, function(_x, _y) { return (_y.score != _x.score) ? sign(_y.score - _x.score) : sign(_x.key - _y.key); });
    var _top = floor(data_bal("gossip.diffuse_top", 6));
    if (array_length(_out) > _top) array_resize(_out, _top);
    return _out;
}

/// One memory, one town, one day: each resident without it learns with probability 1 - exp(-k x density).
function gossip__diffuse_key(_town, _item, _now) {
    var _G = global.__mem;
    var _today = _now div 1440;
    var _L = npc_town_list(_town);
    var _density = min(1, npc_population(_town) / max(1, data_bal("gossip.density_pop", 60)));
    var _p = 1 - exp(-data_bal("gossip.k", 0.6) * _density);
    var _sender = npc_get(_item.holder);
    if (_sender == undefined) return;
    var _e = _item.e;
    var _cohort = rng_hash(rng_hash(rng_string_hash(_town), _item.key, _today), 0, MEM_SALT);   // one distortion roll per cohort
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _r = _L[_i];
        if (_r.dead || _r.npc_id == _sender.npc_id || _r.npc_id == _e.s || mem_has(_r.npc_id, _e.t, _e.s, _e.d)) continue;
        if (rng_hash01(rng_hash(_r.npc_id, _item.key, _today), 5, MEM_SALT) >= _p) continue;
        gossip__deliver(_sender, _r, _e, _cohort, _now, false);
        _G.stats.diffused += 1;
    }
}

// ---- carriers ---------------------------------------------------------------------------------------------------------

/// The towns nearest to a town (centre distance, ties by id).
function gossip__neighbours(_town) {
    var _g = global.__gossip;
    var _c = _g.nb[$ _town];
    if (_c != undefined) return _c;
    var _T = town_get(_town);
    var _list = [];
    var _ids = town_ids();
    for (var _i = 0; _i < array_length(_ids); _i++) {
        if (_ids[_i] == _town) continue;
        var _O = town_get(_ids[_i]);
        array_push(_list, { id: _ids[_i], d: point_distance(_T.plan.centre[0], _T.plan.centre[1], _O.plan.centre[0], _O.plan.centre[1]) });
    }
    array_sort(_list, function(_a, _b) { return (_a.d != _b.d) ? sign(_a.d - _b.d) : ((_a.id == _b.id) ? 0 : ((_a.id < _b.id) ? -1 : 1)); });
    var _out = [];
    var _n = min(array_length(_list), floor(data_bal("gossip.carrier_neighbours", 4)));
    for (var _k = 0; _k < _n; _k++) array_push(_out, _list[_k]);
    _g.nb[$ _town] = _out;
    return _out;
}

/// @function gossip_neighbour_ids(town_id)
/// @returns {Array} The nearest towns a carrier may go to
function gossip_neighbour_ids(_town) {
    var _nb = gossip__neighbours(_town);
    var _out = [];
    for (var _i = 0; _i < array_length(_nb); _i++) array_push(_out, _nb[_i].id);
    return _out;
}

function gossip__is_carrier(_n) {
    var _g = global.__gossip;
    return array_contains(_g.carrier_jobs, _n.job) || array_contains(_g.carrier_classes, _n.cls);
}

function gossip__dispatch_town(_town, _now) {
    var _today = _now div 1440;
    var _L = npc_town_list(_town);
    var _c = [];
    for (var _i = 0; _i < array_length(_L); _i++) {
        if (_L[_i].dead || !gossip__is_carrier(_L[_i])) continue;
        var _C = mem_container(_L[_i].npc_id);
        if (_C != undefined && array_length(_C.e) > 0) array_push(_c, _L[_i]);      // only a person who knows something can carry it
    }
    if (array_length(_c) == 0) return;
    global.__gossip_day = _today;                       // read by the comparator below (no closures over locals)
    array_sort(_c, function(_a, _b) {
        var _ha = rng_hash(_a.npc_id, global.__gossip_day, MEM_SALT + 5), _hb = rng_hash(_b.npc_id, global.__gossip_day, MEM_SALT + 5);
        return (_ha != _hb) ? sign(_ha - _hb) : sign(_a.npc_id - _b.npc_id);
    });
    var _nb = gossip__neighbours(_town);
    if (array_length(_nb) == 0) return;
    for (var _k = 0; _k < min(floor(data_bal("gossip.carrier_per_day", 1)), array_length(_c)); _k++) {
        var _to = _nb[rng_hash(_c[_k].npc_id, _today, MEM_SALT + 6) mod array_length(_nb)].id;
        gossip__dispatch_one(_c[_k], _to, _today, _now);
    }
}

/// A carrier leaves with the three most significant memories they hold. Arrival = departure + distance / walking pace.
function gossip__dispatch_one(_n, _to, _today, _now) {
    var _C = mem_container(_n.npc_id);
    if (_C == undefined || array_length(_C.e) == 0) return false;
    var _g = global.__gossip;
    if (array_length(_g.carriers) >= GOSSIP_CARRIERS_MAX) return false;
    var _taken = [];
    var _top = floor(data_bal("gossip.carrier_top_n", 3));
    for (var _r = 0; _r < _top; _r++) {
        var _bi = -1, _bv = -1;
        for (var _i = 0; _i < array_length(_C.e); _i++) {
            if (array_contains(_taken, _i) || !gossip_can_share(_C.e[_i], _C, _today)) continue;
            var _ef = mem_effective(_C.e[_i], _C, _today);
            if (_ef > _bv) { _bv = _ef; _bi = _i; }
        }
        if (_bi < 0) break;
        array_push(_taken, _bi);
    }
    if (array_length(_taken) == 0) return false;
    var _mems = [];
    for (var _k = 0; _k < array_length(_taken); _k++) {
        var _e = _C.e[_taken[_k]];
        array_push(_mems, [_e.t, _e.s, _e.v, _e.g, _e.d, _e.c, _e.h, _e.tw]);
    }
    var _A = town_get(_n.town), _B = town_get(_to);
    var _dist = point_distance(_A.plan.centre[0], _A.plan.centre[1], _B.plan.centre[0], _B.plan.centre[1]);
    var _travel = max(1, ceil(_dist / max(1, data_bal("gossip.carrier_tiles_per_hour", 150)) * 60));
    var _dep = _today * 1440 + floor(data_bal("gossip.carrier_start_hour", 6)) * 60
        + (rng_hash(_n.npc_id, _today, MEM_SALT + 8) mod max(1, floor(data_bal("gossip.carrier_window_hours", 10) * 60)));
    _dep = max(_dep, _now);
    array_push(_g.carriers, { from: _n.town, to: _to, who: _n.npc_id, dep: _dep, arr: _dep + _travel, mems: _mems });
    return true;
}

function gossip__deliver_due(_now) {
    var _g = global.__gossip;
    for (var _i = array_length(_g.carriers) - 1; _i >= 0; _i--) {
        var _c = _g.carriers[_i];
        if (_c.arr > _now) continue;
        array_delete(_g.carriers, _i, 1);
        gossip__arrive(_c, _now);
    }
}

/// The carrier tells a few people who talk for a living (innkeeper, bard, crier, shopkeeper), then it spreads locally.
function gossip__arrive(_c, _now) {
    var _L = npc_town_list(_c.to);
    var _cand = [];
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _n = _L[_i];
        if (_n.dead || _n.npc_id == _c.who) continue;
        var _pri = (_n.job == "innkeeper" || _n.job == "tavern_bard" || _n.job == "town_crier" || _n.job == "shopkeeper" || _n.job == "barmaid") ? 0 : 1;
        array_push(_cand, { n: _n, k: _pri * 4294967296 + rng_hash(_n.npc_id, _c.who, _c.arr) });
    }
    array_sort(_cand, function(_a, _b) { return sign(_a.k - _b.k); });
    var _sender = npc_get(_c.who) ?? { npc_id: _c.who, traits: [] };
    var _take = min(array_length(_cand), floor(data_bal("gossip.recipients", 3)));
    for (var _r = 0; _r < _take; _r++) {
        for (var _m = 0; _m < array_length(_c.mems); _m++) {
            var _a = _c.mems[_m];
            var _e = { t: _a[0], s: _a[1], v: _a[2], g: _a[3], d: _a[4], c: _a[5], h: _a[6], tw: _a[7], w: 0, f: _c.who, sw: [] };
            if (_e.s == _cand[_r].n.npc_id || mem_has(_cand[_r].n.npc_id, _e.t, _e.s, _e.d)) continue;
            var _seed = rng_hash(rng_hash(_c.who, _cand[_r].n.npc_id, mem_key(_e)), _c.arr, MEM_SALT);
            gossip__deliver(_sender, _cand[_r].n, _e, _seed, _now, false);
            global.__mem.stats.carried += 1;
        }
    }
}

// ---- notice boards ------------------------------------------------------------------------------------------------

/// Towns with a living crier pin their three most significant recent entries on the board.
function gossip__pin_boards(_now) {
    var _ids = town_ids();
    var _n = floor(data_bal("gossip.crier_posts", 3));
    for (var _t = 0; _t < array_length(_ids); _t++) {
        var _L = npc_town_list(_ids[_t]);
        var _crier = false;
        for (var _i = 0; _i < array_length(_L) && !_crier; _i++) _crier = !_L[_i].dead && _L[_i].job == "town_crier";
        chron_news_pin(_ids[_t], _crier ? _n : 0, _now);
    }
}

/// A notice board at the centre of every town (registered once, not saved).
function gossip__register_boards() {
    var _g = global.__gossip;
    if (!world_loaded() || !variable_global_exists("__interact")) return;
    _g.boards = true;
    actor_interact_handler_register("news_board", gossip__do_board);
    var _ids = town_ids();
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _T = town_get(_ids[_i]);
        var _v = actor_interact_verb("read", "interact.verb.read_board", "news_board");
        actor_interact_register(InteractKind.SIGN, WMAPS_OVERWORLD, (_T.plan.centre[0] + 0.5) * TILE, (_T.plan.centre[1] + 0.5) * TILE, [_v],
            { owner: MEM_OWNER, data: { town: _ids[_i] }, range_px: 28 });
    }
}

function gossip__do_board(_I, _V, _hero) {
    if (ui_top() == undefined) ui_push(chron_ui_news_screen(_I.data.town));
    return "";
}

// ---- dev watch -----------------------------------------------------------------------------------------------------------

/// @function gossip_known_share(town_id, type_index, subject, min_day)
/// @returns {Real} 0..1: living residents who remember that (type, subject) from `min_day` on
function gossip_known_share(_town, _t, _s, _min_day) {
    var _L = npc_town_list(_town);
    var _all = 0, _know = 0;
    for (var _i = 0; _i < array_length(_L); _i++) {
        if (_L[_i].dead) continue;
        _all += 1;
        var _C = mem_container(_L[_i].npc_id);
        if (_C == undefined) continue;
        for (var _j = 0; _j < array_length(_C.e); _j++) {
            var _e = _C.e[_j];
            if (_e.t == _t && _e.s == _s && _e.d >= _min_day) { _know += 1; break; }
        }
    }
    return (_all == 0) ? 0 : _know / _all;
}

/// @function gossip_watch_start(home_town, type_index, subject)
/// @description Dev: prints the share of residents who know it, for the home town and its neighbours, every game day.
function gossip_watch_start(_town, _t, _s) {
    var _towns = [_town];
    var _nb = gossip_neighbour_ids(_town);
    for (var _i = 0; _i < array_length(_nb); _i++) array_push(_towns, _nb[_i]);
    global.__gossip.watch = { towns: _towns, t: _t, s: _s, day0: clock_day_index(), first: {}, half: {}, left: 14 };
}

function gossip__watch_report(_now) {
    var _w = global.__gossip.watch;
    if (_w == undefined) return;
    var _line = "gossip day " + string(_now div 1440 - _w.day0) + ":";
    for (var _i = 0; _i < array_length(_w.towns); _i++) {
        var _tw = _w.towns[_i];
        var _sh = gossip_known_share(_tw, _w.t, _w.s, _w.day0);
        if (_sh > 0 && _w.first[$ _tw] == undefined) _w.first[$ _tw] = _now / 1440 - _w.day0;
        if (_sh >= 0.5 && _w.half[$ _tw] == undefined) _w.half[$ _tw] = _now / 1440 - _w.day0;
        _line += "  " + _tw + " " + string(round(_sh * 100)) + "%";
    }
    con_print(_line);
    _w.left -= 1;
    if (_w.left <= 0) {
        var _sum = "gossip watch over. first heard / half know (days):";
        for (var _k = 0; _k < array_length(_w.towns); _k++) {
            var _t2 = _w.towns[_k];
            _sum += "  " + _t2 + " " + ((_w.first[$ _t2] == undefined) ? "-" : string(round(_w.first[$ _t2] * 10) / 10)) + " / "
                + ((_w.half[$ _t2] == undefined) ? "-" : string(round(_w.half[$ _t2] * 10) / 10));
        }
        con_print(_sum);
        global.__gossip.watch = undefined;
    }
}
