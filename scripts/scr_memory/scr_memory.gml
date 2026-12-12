// scr_memory (IDE folder Society) — Step 49: what people remember. A bounded ring of memories per NPC, decay computed
// at read time, affinity (NPC -> subject) and town reputation (`rep_`), the witness API (`npc_witness`) and reactions.
// Gossip is in scr_gossip, the relationship graph in scr_npc_social, the Chronicle in scr_chron.
// Docs: docs/systems/memory_chronicle.md. Console / selftests: scr_memory_dev.
//
// Numbers inside a memory are INTEGERS in hundredths (valence -100..100, significance 0..100, confidence 0..100) so a
// saved game and a live one hold exactly the same values. Subject ids: 0 = the hero, anything else = an npc_id.

#macro MEM_OWNER "memory"
#macro MEM_SALT 4919
#macro MEM_HERO 0                // subject id of the hero
#macro MEM_NO_TOWN 255           // packed town index of "no town"
#macro MEM_SHARED_MAX 8          // npc ids a memory remembers having been told to

/// @function mem_init()
/// @description Boot, after npc_init, sim_init and chron_init (obj_game Create).
function mem_init() {
    global.__mem = {
        types: [], by: {}, cap: max(1, floor(data_bal("memory.capacity", 24))), hopc: data_bal("memory.hop_confidence", 0.8),
        mineff: data_bal("memory.min_effective", 0.02), thr: data_bal("memory.react_threshold", 0.5),
        react_cd: data_bal("memory.react_cooldown_days", 2), pub_frac: data_bal("memory.witness.public_fraction", 0.5),
        pub_tiles: data_bal("memory.witness.public_tiles", 40), max_wit: floor(data_bal("memory.witness.max_per_event", 80)),
        w_notable: data_bal("rep.weights.notable", 2), w_guard: data_bal("rep.weights.guard", 1.5), w_other: data_bal("rep.weights.other", 1),
        by_npc: {}, hot: {}, ver: {}, repc: {}, tix: {}, n_entries: 0, n_cont: 0,
        rel: {}, rel_n: 0, rel_dirty: {}, rel_all_dirty: false, rel_warned: false,
        threat_until: {}, scratch: array_create(64, undefined), seen: {},
        stats: { added: 0, merged: 0, evicted: 0, witnessed: 0, reactions: 0, shared: 0, distorted: 0, diffused: 0, carried: 0 },
        ev_react: { npc_id: 0, reaction: "", event_type: "", subject_id: 0, town_id: "" },
        ev_report: { npc_id: 0, town_id: "", event_type: "", subject_id: 0, confidence: 0 }
    };
    var _G = global.__mem;
    var _doc = data_load_json("data/memory_events.json");
    var _rows = is_struct(_doc) ? data_get(_doc, "rows", []) : [];
    if (array_length(_rows) == 0) log_error("memory", "data/memory_events.json is missing or empty");
    for (var _i = 0; _i < array_length(_rows); _i++) {
        var _r = _rows[_i];
        _r.ix = _i;
        _G.by[$ _r.id] = _r;
        array_push(_G.types, _r);
    }
    var _ids = town_ids();
    for (var _t = 0; _t < array_length(_ids); _t++) _G.tix[$ _ids[_t]] = _t;
    save_register("npc_memory", 1, mem__save, mem__load, undefined, 135, ["npcs"]);
    evt_on("npc_died", MEM_OWNER, mem__on_died);
    evt_on("npc_created", MEM_OWNER, mem__on_created);
    evt_on("npc_replaced", MEM_OWNER, mem__on_replaced);
    evt_on("npc_level_up", MEM_OWNER, mem__on_level);
    evt_on("town_tier_changed", MEM_OWNER, mem__on_tier);
    evt_on("town_collapsing", MEM_OWNER, mem__on_collapse);
    evt_on("actor_killed", MEM_OWNER, mem__on_killed);
    evt_on("sim_fight_resolved", MEM_OWNER, mem__on_fight);
    log_info("memory", string(array_length(_G.types)) + " event types, capacity " + string(_G.cap));
}

/// @function mem_shutdown()
function mem_shutdown() {
    if (!variable_global_exists("__mem")) return;
    evt_off_owner(MEM_OWNER);
    // the interaction registry may already be gone (obj_game Clean Up destroys the actors first): its boards went with it
    if (variable_global_exists("__interact") && global.__interact != undefined && ds_exists(global.__interact.by_id, ds_type_map)) actor_interact_unregister_owner(MEM_OWNER);
}

/// @function mem_reset()
/// @description New game: everyone forgets. The relationship graph is rebuilt from the people.
function mem_reset() {
    var _G = global.__mem;
    _G.by_npc = {};
    _G.hot = {};
    _G.ver = {};
    _G.repc = {};
    _G.n_entries = 0;
    _G.n_cont = 0;
    _G.rel = {};
    _G.rel_n = 0;
    _G.rel_dirty = {};
    _G.rel_all_dirty = true;
    _G.threat_until = {};
    gossip_reset();
}

// =====================================================================================
// Catalogue
// =====================================================================================

/// @function mem_type(id)
/// @returns {Struct|Undefined} The catalogue row (shared: read only)
function mem_type(_id) { return global.__mem.by[$ _id]; }

/// @function mem_type_count()
/// @returns {Real}
function mem_type_count() { return array_length(global.__mem.types); }

/// @function mem_type_at(index)
/// @returns {Struct|Undefined}
function mem_type_at(_i) {
    var _L = global.__mem.types;
    return (_i >= 0 && _i < array_length(_L)) ? _L[_i] : undefined;
}

/// @function mem_tags(type_id)
/// @returns {Array} Tags of an event type (Step 58 reads `veiled_hand_hint`)
function mem_tags(_id) {
    var _r = mem_type(_id);
    return (_r == undefined) ? [] : data_get(_r, "tags", []);
}

/// @function mem_valence_for(type_id, culture)
/// @returns {Real} Valence -1..1 of a type as seen by somebody of this culture
function mem_valence_for(_id, _culture) {
    var _r = mem_type(_id);
    if (_r == undefined) return 0;
    var _by = data_get(_r, "valence_by_culture", undefined);
    if (is_struct(_by)) return _by[$ _culture] ?? data_get(_by, "default", _r.valence);
    return _r.valence;
}

/// @function mem_town_index(town_id)
/// @returns {Real} Packed index (MEM_NO_TOWN when unknown)
function mem_town_index(_town) {
    var _i = global.__mem.tix[$ _town];
    return (_i == undefined) ? MEM_NO_TOWN : _i;
}

/// @function mem_town_of_index(index)
/// @returns {String} "" for none
function mem_town_of_index(_i) {
    var _ids = town_ids();
    return (_i >= 0 && _i < array_length(_ids)) ? _ids[_i] : "";
}

/// @function mem_gossip_mult(traits)
/// @returns {Real} Product of the traits' gossip_mult (gossip x2, secretive x0.3, curious x1.2)
function mem_gossip_mult(_traits) {
    var _m = 1;
    for (var _i = 0; _i < array_length(_traits); _i++) {
        var _tr = global.__npc.trait_by[$ _traits[_i]];
        if (_tr != undefined) _m *= data_get(_tr, "gossip_mult", 1);
    }
    return _m;
}

/// @function mem_neg_mult(traits)
/// @returns {Real} Product of the traits' neg_memory_decay_mult (vengeful keeps grudges, forgiving lets go)
function mem_neg_mult(_traits) {
    var _m = 1;
    for (var _i = 0; _i < array_length(_traits); _i++) {
        var _tr = global.__npc.trait_by[$ _traits[_i]];
        if (_tr != undefined) _m *= data_get(_tr, "neg_memory_decay_mult", 1);
    }
    return _m;
}

// =====================================================================================
// Containers and entries
// =====================================================================================

/// @function mem_container(npc_id, [create])
/// @returns {Struct|Undefined} {id, e [entries], sh_h, sh_n, rc, negm, aff, aff_day, dirty} (shared: read only)
function mem_container(_id, _create = false) {
    var _G = global.__mem;
    var _k = string(_id);
    var _c = _G.by_npc[$ _k];
    if (_c != undefined || !_create) return _c;
    var _n = npc_get(_id);
    _c = { id: _id, e: [], sh_h: -1, sh_n: 0, rc: -1, negm: (_n == undefined) ? 1 : mem_neg_mult(_n.traits), aff: {}, aff_day: -1, dirty: true };
    _G.by_npc[$ _k] = _c;
    _G.n_cont += 1;
    return _c;
}

/// @function mem_forget_npc(npc_id)
/// @description Drops everything one person remembers (they died).
function mem_forget_npc(_id) {
    var _G = global.__mem;
    var _k = string(_id);
    var _c = _G.by_npc[$ _k];
    if (_c == undefined) return;
    _G.n_entries -= array_length(_c.e);
    _G.n_cont -= 1;
    variable_struct_remove(_G.by_npc, _k);
}

/// @function mem_count(npc_id)
/// @returns {Real}
function mem_count(_id) {
    var _c = mem_container(_id);
    return (_c == undefined) ? 0 : array_length(_c.e);
}

/// @function mem_effective(entry, container, today)
/// @description significance x 0.5^(age / half-life), from the stored day. Negative memories age by the owner's
///              neg_memory_decay_mult (vengeful keeps them, forgiving lets them go). No per-tick work, no RNG.
/// @returns {Real} 0..1
function mem_effective(_e, _c, _today) {
    var _age = max(0, _today - _e.d);
    if (_e.v < 0 && _c != undefined) _age *= _c.negm;
    var _hl = max(0.0001, global.__mem.types[_e.t].half_life_days);
    return (_e.g / 100) * power(0.5, _age / _hl);
}

/// @function mem_key(entry)
/// @returns {Real} Identity of what a memory is about: (type, subject, day)
function mem_key(_e) { return rng_hash(_e.t, _e.s, _e.d); }

function mem__find(_c, _t, _s, _d) {
    for (var _i = 0; _i < array_length(_c.e); _i++) {
        var _e = _c.e[_i];
        if (_e.t == _t && _e.s == _s && _e.d == _d) return _e;
    }
    return undefined;
}

/// @function mem_has(npc_id, type_index, subject, day)
/// @returns {Bool}
function mem_has(_id, _t, _s, _d) {
    var _c = mem_container(_id);
    return _c != undefined && mem__find(_c, _t, _s, _d) != undefined;
}

/// @function mem_add(npc_id, type_index, subject, valence, significance, confidence, witnessed, source_npc, hops, day, town_index)
/// @description Stores one memory (integers in hundredths). A heard memory of the same (type, subject, day) merges into the
///              existing entry (confidence = max, hops = min) instead of duplicating; a witnessed one upgrades it.
///              When the ring is full the entry with the lowest significance x recency leaves; family_died never does.
/// @returns {Struct} The entry that now holds it
function mem_add(_id, _t, _s, _v, _g, _c, _witnessed, _src, _hops, _day, _town_ix) {
    var _G = global.__mem;
    var _C = mem_container(_id, true);
    var _ex = mem__find(_C, _t, _s, _day);
    if (_ex != undefined) {
        _ex.c = max(_ex.c, clamp(round(_c), 0, 100));
        _ex.h = min(_ex.h, _hops);
        if (_witnessed && _ex.w == 0) { _ex.w = 1; _ex.h = 0; _ex.f = _src; _ex.v = clamp(round(_v), -100, 100); _ex.g = max(_ex.g, clamp(round(_g), 0, 100)); }
        _C.dirty = true;
        _G.stats.merged += 1;
        mem__touch_town(_id);
        return _ex;
    }
    var _e = { t: _t, s: _s, v: clamp(round(_v), -100, 100), g: clamp(round(_g), 0, 100), d: _day, c: clamp(round(_c), 0, 100),
               h: clamp(_hops, 0, 7), w: _witnessed ? 1 : 0, f: _src, tw: _town_ix, sw: [] };
    var _n = array_length(_C.e);
    if (_n >= _G.cap) {
        var _worst = -1, _wv = 999;
        var _fam = mem_type_index_of("family_died");
        for (var _i = 0; _i < _n; _i++) {
            if (_C.e[_i].t == _fam) continue;
            var _ef = mem_effective(_C.e[_i], _C, clock_day_index());
            if (_ef < _wv) { _wv = _ef; _worst = _i; }
        }
        if (_worst < 0) _worst = 0;
        _C.e[_worst] = _e;
        _G.stats.evicted += 1;
    } else {
        array_push(_C.e, _e);
        _G.n_entries += 1;
    }
    _C.dirty = true;
    _G.stats.added += 1;
    mem__touch_town(_id);
    return _e;
}

/// @function mem_type_index_of(id)
/// @returns {Real} -1 when unknown
function mem_type_index_of(_id) {
    var _r = global.__mem.by[$ _id];
    return (_r == undefined) ? -1 : _r.ix;
}

/// A town's opinions changed: its reputation cache is stale and gossip has something to carry.
function mem__touch_town(_id) {
    var _n = npc_get(_id);
    if (_n == undefined || _n.town == "") return;          // people without a town have no town opinion (and GML refuses an empty struct name)
    var _G = global.__mem;
    _G.ver[$ _n.town] = (_G.ver[$ _n.town] ?? 0) + 1;
    _G.hot[$ _n.town] = true;
}

// =====================================================================================
// Affinity and reputation (the `rep_` API Step 52 builds on)
// =====================================================================================

/// @function rep_affinity(npc_id, subject)
/// @description What one person thinks of a subject (0 = the hero, else an npc_id): clamp(sum of valence x effective x
///              confidence x 100), -100..100, cached per day with a dirty flag.
/// @returns {Real}
function rep_affinity(_npc, _subject) {
    var _C = mem_container(_npc);
    if (_C == undefined) return 0;
    var _today = clock_day_index();
    if (_C.dirty || _C.aff_day != _today) {
        _C.aff = {};
        for (var _i = 0; _i < array_length(_C.e); _i++) {
            var _e = _C.e[_i];
            var _k = string(_e.s);
            _C.aff[$ _k] = (_C.aff[$ _k] ?? 0) + (_e.v / 100) * mem_effective(_e, _C, _today) * (_e.c / 100) * 100;
        }
        _C.aff_day = _today;
        _C.dirty = false;
    }
    return round(clamp(_C.aff[$ string(_subject)] ?? 0, -100, 100));
}

/// @function rep_weight(record)
/// @returns {Real} How much this person's opinion counts for the town (notables x2, guards x1.5, others x1)
function rep_weight(_n) {
    var _G = global.__mem;
    if (_n.tier != NpcTier.GENERIC) return _G.w_notable;
    var _J = global.__npc.job_by[$ _n.job];
    return (_J != undefined && _J.guard) ? _G.w_guard : _G.w_other;
}

function rep__entry(_town, _subject) {
    var _G = global.__mem;
    var _key = _town + "|" + string(_subject);
    var _today = clock_day_index();
    var _r = _G.repc[$ _key];
    var _ver = _G.ver[$ _town] ?? 0;
    if (_r != undefined && _r.day == _today && _r.ver == _ver) return _r;
    var _L = npc_town_list(_town);
    var _sum = 0, _w = 0, _known = 0, _alive = 0;
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _n = _L[_i];
        if (_n.dead) continue;
        _alive += 1;
        var _wt = rep_weight(_n);
        var _a = rep_affinity(_n.npc_id, _subject);
        _sum += _a * _wt;
        _w += _wt;
        if (_a != 0) _known += 1;
    }
    _r = { day: _today, ver: _ver, val: (_w > 0) ? round(10 * _sum / _w) / 10 : 0, known: (_alive > 0) ? _known / _alive : 0 };
    _G.repc[$ _key] = _r;
    return _r;
}

/// @function rep_town(town_id, subject)
/// @description Weighted mean of the residents' affinity (everyone counts, people who never heard count 0), refreshed
///              daily and whenever somebody in the town learns something.
/// @returns {Real} -100..100, one decimal
function rep_town(_town, _subject) { return rep__entry(_town, _subject).val; }

/// @function rep_town_known(town_id, subject)
/// @returns {Real} 0..1: the share of residents with any opinion of the subject
function rep_town_known(_town, _subject) { return rep__entry(_town, _subject).known; }

// =====================================================================================
// Witnessing (steps 52-55 call this)
// =====================================================================================

/// @function npc_witness(type, subject, px, py, map_id, radius_px, [args])
/// @description Records an observed event. Active people inside the radius need a tile line of sight, Near people only the
///              radius; Far people exist only for public events (raid, fire, murder): half of the nearest town's residents.
///              args {val (-1..1), sig (0..1), exclude (npc_id), chron (false to skip the Chronicle line)}.
/// @returns {Real} People who now remember it
function npc_witness(_type, _subject, _px, _py, _map_id, _radius, _args = undefined) {
    var _G = global.__mem;
    var _row = _G.by[$ _type];
    if (_row == undefined) { log_warn("memory", "npc_witness: unknown event type '" + string(_type) + "'"); return 0; }
    var _day = clock_day_index();
    var _ov = _args ?? {};
    var _sig = round(100 * (_ov[$ "sig"] ?? _row.significance));
    var _excl = _ov[$ "exclude"] ?? -1;
    var _M = (_map_id == actor_current_map_id()) ? world_maps_map() : undefined;
    var _seen = _G.seen;
    var _count = 0;
    var _near = actor_query_radius(_map_id, _px, _py, _radius, _G.scratch, 1 << ActorKind.NPC, -1, true);
    for (var _i = 0; _i < _near && _count < _G.max_wit; _i++) {
        var _a = _G.scratch[_i];
        var _n = npc_get(_a.aid);
        if (_n == undefined || _n.dead || _n.npc_id == _excl || _n.npc_id == _subject) continue;
        if (_a.tier == ActorTier.ACTIVE && _M != undefined && !ai_los(_M, _a.pos_x, _a.pos_y, _px, _py)) continue;
        _seen[$ string(_n.npc_id)] = true;
        mem__witness_one(_n, _row, _subject, _sig, _ov, _day);
        _count += 1;
    }
    if (_row.public && _map_id == WMAPS_OVERWORLD) {
        var _best = undefined, _bd = _G.pub_tiles;
        var _ids = town_ids();
        for (var _t = 0; _t < array_length(_ids); _t++) {
            var _T = town_get(_ids[_t]);
            var _d = point_distance(_T.plan.centre[0], _T.plan.centre[1], _px / TILE, _py / TILE);
            if (_d < _bd) { _bd = _d; _best = _T; }
        }
        if (_best != undefined) {
            var _L = npc_town_list(_best.id);
            for (var _k = 0; _k < array_length(_L) && _count < _G.max_wit; _k++) {
                var _p = _L[_k];
                if (_p.dead || _p.npc_id == _excl || _p.npc_id == _subject || _seen[$ string(_p.npc_id)] == true) continue;
                if (rng_hash01(rng_hash(_p.npc_id, _day, MEM_SALT), mem_type_index_of(_type), MEM_SALT + 1) >= _G.pub_frac) continue;
                mem__witness_one(_p, _row, _subject, _sig, _ov, _day);
                _count += 1;
            }
        }
    }
    _G.seen = {};
    _G.stats.witnessed += _count;
    if (_count > 0 && data_get(_row, "chron_significance", 0) > 0 && (_ov[$ "chron"] ?? true)) {
        var _tw = mem__nearest_town(_px, _py);
        if (_tw != undefined) {
            var _reg = chron_region_tile(floor(_px / TILE), floor(_py / TILE));
            chron_add(_type, _reg, _tw.id, _row.chron_key, [T(_tw.name_key)], _row.chron_significance, [_subject]);
        }
    }
    return _count;
}

/// The town whose centre is nearest to a pixel position within `memory.witness.public_tiles`.
function mem__nearest_town(_px, _py) {
    var _G = global.__mem;
    var _best = undefined, _bd = _G.pub_tiles;
    var _ids = town_ids();
    for (var _t = 0; _t < array_length(_ids); _t++) {
        var _T = town_get(_ids[_t]);
        var _d = point_distance(_T.plan.centre[0], _T.plan.centre[1], _px / TILE, _py / TILE);
        if (_d < _bd) { _bd = _d; _best = _T; }
    }
    return _best;
}

function mem__witness_one(_n, _row, _subject, _sig, _ov, _day) {
    var _T = town_get(_n.town);
    var _val = _ov[$ "val"];
    if (_val == undefined) _val = mem_valence_for(_row.id, (_T == undefined) ? "peasant" : _T.culture);
    var _e = mem_add(_n.npc_id, _row.ix, _subject, round(_val * 100), _sig, 100, true, _n.npc_id, 0, _day, mem_town_index(_n.town));
    mem__react(_n, _e, _row);
}

// =====================================================================================
// Reactions (run through the Step 47 goals: a town threat, a need, a report)
// =====================================================================================

/// @function mem_reaction_for(record, row)
/// @description The reaction table: job first, then the first trait that has an entry, then the default. "" = none.
/// @returns {String} flee | fight | report | hide | forgive | ""
function mem_reaction_for(_n, _row) {
    var _R = data_get(_row, "react", undefined);
    if (!is_struct(_R)) return "";
    var _byjob = data_get(_R, "job", {});
    if (variable_struct_exists(_byjob, _n.job)) return _byjob[$ _n.job];
    var _bytr = data_get(_R, "trait", {});
    for (var _i = 0; _i < array_length(_n.traits); _i++) if (variable_struct_exists(_bytr, _n.traits[_i])) return _bytr[$ _n.traits[_i]];
    return data_get(_R, "default", "");
}

function mem__react(_n, _e, _row) {
    var _G = global.__mem;
    var _C = mem_container(_n.npc_id);
    var _today = clock_day_index();
    var _rel = (_e.w == 1) ? 1 : (_e.c / 100);
    if (mem_effective(_e, _C, _today) * _rel < _G.thr) return;
    if (_C.rc >= 0 && _today - _C.rc < _G.react_cd) return;
    var _r = mem_reaction_for(_n, _row);
    if (_r == "") return;
    _C.rc = _today;
    _G.stats.reactions += 1;
    var _now = clock_total();
    switch (_r) {
        case "flee":
        case "hide":
            _n.needs[NpcNeed.SAFETY] = max(0, _n.needs[NpcNeed.SAFETY] - 25);
            break;
        case "fight":
            var _cur = global.__npcgoal.threat[$ _n.town] ?? 0;
            if (_cur < 0.5) {
                npc_goal_threat_set(_n.town, 0.6);
                _G.threat_until[$ _n.town] = _now + 360;
            }
            break;
        case "report":
            _G.ev_report.npc_id = _n.npc_id; _G.ev_report.town_id = _n.town; _G.ev_report.event_type = _row.id;
            _G.ev_report.subject_id = _e.s; _G.ev_report.confidence = _e.c / 100;
            evt_emit("npc_report_filed", _G.ev_report);                 // TODO(step-52): law consumes it
            break;
        case "forgive":
            if (_e.v < 0) { _e.v = min(0, _e.v + 20); _C.dirty = true; mem__touch_town(_n.npc_id); }
            break;
    }
    _G.ev_react.npc_id = _n.npc_id; _G.ev_react.reaction = _r; _G.ev_react.event_type = _row.id;
    _G.ev_react.subject_id = _e.s; _G.ev_react.town_id = _n.town;
    evt_emit("npc_reacted", _G.ev_react);
}

// =====================================================================================
// Events
// =====================================================================================

function mem__on_created(_pl) { if (_pl.town_id != "") global.__mem.rel_dirty[$ _pl.town_id] = true; }

function mem__on_replaced(_pl) { if (_pl.town_id != "") global.__mem.rel_dirty[$ _pl.town_id] = true; }

/// A death: family remembers it (any cause) and the dead stop remembering. Step 55 adds `murder`.
function mem__on_died(_pl) {
    var _dead = npc_get(_pl.npc_id);
    if (_dead == undefined) return;
    var _fam = mem_type_index_of("family_died");
    var _row = mem_type_at(_fam);
    if (_row != undefined) {
        var _edges = npc_rel_edges(_pl.npc_id);
        var _day = clock_day_index();
        for (var _i = 0; _i < array_length(_edges); _i++) {
            var _ed = _edges[_i];
            if (_ed.k != NpcRel.FAMILY) continue;
            var _o = npc_get(_ed.o);
            if (_o == undefined || _o.dead) continue;
            var _e = mem_add(_o.npc_id, _fam, _pl.npc_id, round(100 * _row.valence), round(100 * _row.significance), 100, true, _o.npc_id, 0, _day, mem_town_index(_o.town));
            mem__react(_o, _e, _row);
        }
    }
    mem_forget_npc(_pl.npc_id);
}

/// A friend or relative reaches a milestone level: the people close to them remember it.
function mem__on_level(_pl) {
    if ((_pl.level mod 10) != 0) return;
    var _ti = mem_type_index_of("level_milestone");
    var _row = mem_type_at(_ti);
    if (_row == undefined) return;
    var _edges = npc_rel_edges(_pl.npc_id);
    var _day = clock_day_index();
    for (var _i = 0; _i < array_length(_edges); _i++) {
        var _ed = _edges[_i];
        if (_ed.k != NpcRel.FAMILY && _ed.k != NpcRel.FRIEND) continue;
        var _o = npc_get(_ed.o);
        if (_o == undefined || _o.dead) continue;
        mem_add(_o.npc_id, _ti, _pl.npc_id, round(100 * _row.valence), round(100 * _row.significance), 100, true, _o.npc_id, 0, _day, mem_town_index(_o.town));
    }
}

function mem__on_tier(_pl) {
    var _T = town_get(_pl.town_id);
    if (_T == undefined) return;
    var _key = (_pl.new_tier > _pl.old_tier) ? "chron.town.grew" : "chron.town.shrank";
    chron_add("tier_change", chron_region_of(_T), _T.id, _key, [T(_T.name_key), _pl.new_tier], 0.5);
}

function mem__on_collapse(_pl) {
    var _T = town_get(_pl.town_id);
    if (_T == undefined) return;
    chron_add("ruin", chron_region_of(_T), _T.id, "chron.town.collapsing", [T(_T.name_key)], 0.8);
}

/// The hero kills a monster in front of townspeople: they remember help in a fight.
function mem__on_killed(_pl) {
    if (_pl[$ "abstract"] == true || _pl.credit.actor_id != actor_player_id() || npc_get(_pl.victim_id) != undefined) return;
    npc_witness("help_in_fight", MEM_HERO, _pl.pos_x, _pl.pos_y, _pl.map_id, 12 * TILE, { chron: false });
}

/// A fight resolved off screen: the winning NPCs fought side by side.
function mem__on_fight(_pl) {
    if (_pl.winner < 0 || _pl.winner > 1) return;
    var _side = _pl.sides[_pl.winner];
    var _ids = [];
    for (var _i = 0; _i < array_length(_side) && array_length(_ids) < 4; _i++) if (npc_get(_side[_i]) != undefined) array_push(_ids, _side[_i]);
    for (var _a = 0; _a < array_length(_ids); _a++) {
        for (var _b = _a + 1; _b < array_length(_ids); _b++) npc_rel_event(_ids[_a], _ids[_b], "help");
    }
}

/// @function actor_player_id()
/// @returns {Real} The hero's actor id, -1 when there is none
function actor_player_id() {
    var _h = actor_player_hero();
    return (_h == undefined) ? -1 : _h.aid;
}

// =====================================================================================
// Save (module `npc_memory`: one buffer of fixed 16-byte entries + side lists, then the relationship edges)
// =====================================================================================

function mem__save() {
    var _buf = mem_pack();
    save_attach_buffer("mem", _buf, buffer_tell(_buf));
    buffer_delete(_buf);
    return { format: 1, carriers: gossip_carriers_export() };
}

/// @function mem_pack()
/// @description Every memory (fixed 16-byte entries + the told-to lists) and every relationship edge in one new buffer; the
///              caller deletes it. Entry: type u8, valence s8, significance u8, day u16, confidence u8, hops|witnessed u8,
///              subject u32, source u32, town u8.
/// @returns {Id.Buffer}
function mem_pack() {
    var _G = global.__mem;
    var _buf = buffer_create(4096, buffer_grow, 1);
    buffer_write(_buf, buffer_u8, 1);
    var _keys = variable_struct_get_names(_G.by_npc);
    array_sort(_keys, function(_a, _b) { return real(_a) - real(_b); });
    var _live = [];
    for (var _i = 0; _i < array_length(_keys); _i++) {
        var _c = _G.by_npc[$ _keys[_i]];
        if (array_length(_c.e) > 0 || _c.sh_n > 0 || _c.rc >= 0) array_push(_live, _c);
    }
    buffer_write(_buf, buffer_u32, array_length(_live));
    for (var _k = 0; _k < array_length(_live); _k++) {
        var _c2 = _live[_k];
        buffer_write(_buf, buffer_u32, _c2.id);
        buffer_write(_buf, buffer_u32, max(0, _c2.sh_h));
        buffer_write(_buf, buffer_u8, _c2.sh_n);
        buffer_write(_buf, buffer_u16, _c2.rc + 1);
        buffer_write(_buf, buffer_u8, array_length(_c2.e));
        for (var _j = 0; _j < array_length(_c2.e); _j++) {
            var _e = _c2.e[_j];
            buffer_write(_buf, buffer_u8, _e.t);
            buffer_write(_buf, buffer_s8, _e.v);
            buffer_write(_buf, buffer_u8, _e.g);
            buffer_write(_buf, buffer_u16, _e.d);
            buffer_write(_buf, buffer_u8, _e.c);
            buffer_write(_buf, buffer_u8, _e.h | (_e.w << 3));
            buffer_write(_buf, buffer_u32, _e.s);
            buffer_write(_buf, buffer_u32, _e.f);
            buffer_write(_buf, buffer_u8, _e.tw);
            buffer_write(_buf, buffer_u8, array_length(_e.sw));
            for (var _s = 0; _s < array_length(_e.sw); _s++) buffer_write(_buf, buffer_u32, _e.sw[_s]);
        }
    }
    npc_rel_write(_buf);
    return _buf;
}

function mem__load(_d, _bufs) {
    mem__clear();
    gossip_reset();
    if (_d == undefined || !is_struct(_d)) return;
    gossip_carriers_import(data_get(_d, "carriers", []));
    var _buf = _bufs[$ "mem"];
    if (_buf == undefined || !buffer_exists(_buf)) return;
    mem_unpack(_buf);
}

/// Empties every memory and edge (the graph is rebuilt from the people when next asked).
function mem__clear() {
    var _G = global.__mem;
    _G.by_npc = {};
    _G.hot = {};
    _G.ver = {};
    _G.repc = {};
    _G.n_entries = 0;
    _G.n_cont = 0;
    _G.rel = {};
    _G.rel_n = 0;
    _G.rel_dirty = {};
    _G.rel_all_dirty = true;
    _G.threat_until = {};
}

/// @function mem_unpack(buffer)
/// @description Reads what mem_pack wrote into the (empty) state.
function mem_unpack(_buf) {
    var _G = global.__mem;
    buffer_seek(_buf, buffer_seek_start, 0);
    var _ver = buffer_read(_buf, buffer_u8);
    if (_ver != 1) throw ("npc_memory: unknown buffer version " + string(_ver));
    var _n = buffer_read(_buf, buffer_u32);
    for (var _i = 0; _i < _n; _i++) {
        var _id = buffer_read(_buf, buffer_u32);
        var _c = mem_container(_id, true);
        _c.sh_h = buffer_read(_buf, buffer_u32);
        if (_c.sh_h == 0) _c.sh_h = -1;
        _c.sh_n = buffer_read(_buf, buffer_u8);
        _c.rc = buffer_read(_buf, buffer_u16) - 1;
        var _m = buffer_read(_buf, buffer_u8);
        for (var _j = 0; _j < _m; _j++) {
            var _e = { t: 0, s: 0, v: 0, g: 0, d: 0, c: 0, h: 0, w: 0, f: 0, tw: 0, sw: [] };
            _e.t = buffer_read(_buf, buffer_u8);
            _e.v = buffer_read(_buf, buffer_s8);
            _e.g = buffer_read(_buf, buffer_u8);
            _e.d = buffer_read(_buf, buffer_u16);
            _e.c = buffer_read(_buf, buffer_u8);
            var _hw = buffer_read(_buf, buffer_u8);
            _e.h = _hw & 7;
            _e.w = (_hw >> 3) & 1;
            _e.s = buffer_read(_buf, buffer_u32);
            _e.f = buffer_read(_buf, buffer_u32);
            _e.tw = buffer_read(_buf, buffer_u8);
            var _ns = buffer_read(_buf, buffer_u8);
            for (var _s = 0; _s < _ns; _s++) array_push(_e.sw, buffer_read(_buf, buffer_u32));
            if (_e.t < array_length(_G.types)) { array_push(_c.e, _e); _G.n_entries += 1; }
        }
        _c.dirty = true;
        var _np = npc_get(_id);
        if (_np != undefined && _np.town != "" && array_length(_c.e) > 0) _G.hot[$ _np.town] = true;
    }
    _G.rel_all_dirty = !npc_rel_read(_buf);
}

/// @function mem_hash()
/// @returns {String} Fingerprint of every memory and edge (the split-run test compares it)
function mem_hash() {
    var _G = global.__mem;
    var _keys = variable_struct_get_names(_G.by_npc);
    array_sort(_keys, function(_a, _b) { return real(_a) - real(_b); });
    var _h = RNG_FNV_OFFSET;
    for (var _i = 0; _i < array_length(_keys); _i++) {
        var _c = _G.by_npc[$ _keys[_i]];
        if (array_length(_c.e) == 0) continue;
        _h = rng_hash(_h, _c.id, MEM_SALT);
        for (var _j = 0; _j < array_length(_c.e); _j++) {
            var _e = _c.e[_j];
            _h = rng_hash(_h, _e.t * 1000003 + _e.s, _e.d * 65536 + (_e.v + 128) * 256 + _e.g);
            _h = rng_hash(_h, _e.c * 256 + _e.h * 2 + _e.w, _e.f);
        }
    }
    return string(_h) + ":" + string(npc_rel_total());
}

/// @function mem_metric_average()
/// @returns {Real} Average memories per person who remembers anything
function mem_metric_average() {
    var _G = global.__mem;
    var _keys = variable_struct_get_names(_G.by_npc);
    var _p = 0, _n = 0;
    for (var _i = 0; _i < array_length(_keys); _i++) {
        var _len = array_length(_G.by_npc[$ _keys[_i]].e);
        if (_len > 0) { _p += 1; _n += _len; }
    }
    return (_p == 0) ? 0 : round(10 * _n / _p) / 10;
}

/// @function mem_family(dead_npc_id, type_id, significance)
/// @description Step 55: every living relative remembers something done to (or about) a dead person.
/// @returns {Real} Relatives who remember it
function mem_family(_dead_id, _type, _sig) {
    var _ix = mem_type_index_of(_type);
    var _row = mem_type_at(_ix);
    if (_row == undefined) { log_warn("memory", "mem_family: unknown event type '" + _type + "'"); return 0; }
    var _edges = npc_rel_edges(_dead_id);
    var _day = clock_day_index();
    var _n = 0;
    for (var _i = 0; _i < array_length(_edges); _i++) {
        if (_edges[_i].k != NpcRel.FAMILY) continue;
        var _o = npc_get(_edges[_i].o);
        if (_o == undefined || _o.dead) continue;
        var _e = mem_add(_o.npc_id, _ix, MEM_HERO, round(100 * _row.valence), round(100 * _sig), 100, true, _o.npc_id, 0, _day, mem_town_index(_o.town));
        mem__react(_o, _e, _row);
        _n += 1;
    }
    return _n;
}
