// scr_npc_fallout (IDE folder Society) — Step 55: what the world does when the hero kills somebody. One ordered handler
// on `npc_died` (priority 10, so it runs before Step 49 forgets the dead): crime, avengers, shop, fear and prosperity,
// chronicle, ledger and massacre. Town fear and its daily decay live here. Docs: docs/systems/grudges.md.
// State is saved inside the Step 55 `grudge` module (story_grudge__save calls npc_fallout_export).

#macro FALLOUT_OWNER "npc_fallout"
#macro FALLOUT_SALT 5507

/// @function npc_fallout_init()
/// @description Boot, after npc_death_init, mem_init, crime_init and town_pros_init.
function npc_fallout_init() {
    global.__fallout = {
        cfg: {
            fear_murder: data_bal("fear.murder", 10), fear_massacre: data_bal("fear.massacre", 25), fear_decay: data_bal("fear.decay_per_day", 2),
            fear_wary: data_bal("fear.wary", 40), fear_terror: data_bal("fear.terror", 70), fear_price: data_bal("fear.price_mult", 1.05),
            fear_alert_sight: data_bal("fear.alert_sight_mult", 1.25),
            pros_per: data_bal("fear.murder_prosperity", 4), pros_days: data_bal("fear.murder_prosperity_days", 7),
            close_days: data_bal("grudge.shop_close_days", 3), close_days_notable: data_bal("grudge.shop_close_days_notable", 7),
            shop_jobs: data_bal("grudge.shop_jobs", ["shopkeeper", "innkeeper", "smith", "apothecary"]),
            massacre_n: data_bal("grudge.massacre_count", 5), massacre_min: data_bal("grudge.massacre_hours", 24) * 60,
            hurt_min: data_bal("grudge.attacked_first_minutes", 300), ledger_cap: data_bal("grudge.ledger_cap", 500)
        },
        st: npc_fallout__fresh()
    };
    evt_on("npc_died", FALLOUT_OWNER, npc_fallout__on_died, 10);
    evt_on("save_new_game_started", FALLOUT_OWNER, npc_fallout__on_new_game);
    evt_on("actor_damaged", FALLOUT_OWNER, npc_fallout__on_damaged);
    sim_hook_register("npc_fear_day", "day", 500, npc_fallout__day);
}

/// @function npc_fallout_shutdown()
function npc_fallout_shutdown() {
    if (variable_global_exists("__fallout")) evt_off_owner(FALLOUT_OWNER);
}

function npc_fallout__on_new_game(_p) {
    npc_fallout_reset();
    npc_avenger_reset();
    global.__grudge.titles = [];
}

function npc_fallout__fresh() {
    return { fear: {}, closed: {}, hurt: {}, ledger: [], massacres: [], murders: 0, by_class: {}, by_town: {}, by_tier: {},
             raised: 0, avengers_down: 0 };
}

/// @function npc_fallout_reset()
function npc_fallout_reset() { global.__fallout.st = npc_fallout__fresh(); }

/// @function npc_fallout_export()
/// @returns {Struct} A copy of the saved state
function npc_fallout_export() { return util_deep_copy(global.__fallout.st); }

/// @function npc_fallout_import(data)
/// @description Missing fields keep their fresh value (old saves).
function npc_fallout_import(_d) {
    var _st = npc_fallout__fresh();
    if (is_struct(_d)) {
        var _keys = variable_struct_get_names(_st);
        for (var _i = 0; _i < array_length(_keys); _i++) if (_d[$ _keys[_i]] != undefined) _st[$ _keys[_i]] = util_deep_copy(_d[$ _keys[_i]]);
    }
    global.__fallout.st = _st;
}

/// @function npc_fallout_stats()
/// @returns {Struct} {murders, by_class, by_town, by_tier, massacres, raised, avengers_down} (read only)
function npc_fallout_stats() { return global.__fallout.st; }

// =====================================================================================
// Whose kill is it
// =====================================================================================

/// The hero's blows on townspeople: a later minion kill of the same person is the hero's doing.
function npc_fallout__on_damaged(_p) {
    var _hid = actor_player_aid();
    if (_hid < 0 || _p.amount <= 0 || (_p.attacker_id != _hid && _p.owner_id != _hid)) return;
    if (_p.attacker_id == _hid && npc_get(_p.target_id) != undefined) global.__fallout.st.hurt[$ string(_p.target_id)] = clock_total();
}

/// @function npc_fallout_is_hero_kill(victim_npc_id, killer_id)
/// @description The hero, or a minion of theirs that was sent at this person (focus mark) or followed the hero's blow.
/// @returns {Bool}
function npc_fallout_is_hero_kill(_victim, _killer) {
    var _hid = actor_player_aid();
    if (_hid < 0 || _killer < 0) return false;
    if (_killer == _hid) return true;
    if (!legion_is_minion(_killer)) return false;
    if (legion_focus() == _victim) return true;
    var _t = global.__fallout.st.hurt[$ string(_victim)];
    return _t != undefined && clock_total() - _t <= global.__fallout.cfg.hurt_min;
}

// =====================================================================================
// The pipeline
// =====================================================================================

function npc_fallout__on_died(_pl) {
    var _n = npc_get(_pl.npc_id);
    if (_n == undefined) return;
    var _mine = npc_fallout_is_hero_kill(_pl.npc_id, _pl.killer_id);
    // fighting off an avenger or a bounty hunter who attacks you is not murder (asked before the hunt drops them)
    var _P = crime_hunter_of(_n.npc_id);
    var _defence = npc_avenger_hostile(_n.npc_id) || (_P != undefined && _P.hostile);
    // a dead avenger ends their hunt, whoever did it
    npc_avenger_on_death(_n, _mine);
    story_grudge_on_death(_n, _pl.killer_id, _mine);
    if (_mine && !_defence) npc_fallout_murder(_n, _pl.pos[0], _pl.pos[1]);
}

/// @function npc_fallout_murder(record, px, py)
/// @description Every consequence of one murder, in this order: (a) essential people never get here (they are downed),
///              (b) crime `murder` (its Infamy gain is the only one), (c) avengers, (d) shop and heir (the quest giver
///              rule listens in scr_quest_objectives), (e) fear and prosperity, (f) chronicle (witness memories come
///              from the crime, family memories from Step 49), (g) ledger, massacre, titles.
function npc_fallout_murder(_n, _px, _py) {
    var _G = global.__fallout;
    var _C = _G.cfg;
    var _town = _n.town;
    var _notable = _n.tier != NpcTier.GENERIC;
    var _map = actor_player_hero().map_id;

    // (b) the crime
    var _res = crime_commit("murder", 0, _n.npc_id, _px, _py, _map, { victim_level: _n.level });
    var _witnessed = _res.witnesses > 0;

    // (c) somebody may come for this
    npc_avenger_roll(_n);

    // (d) the shop closes
    npc_fallout_close_shop(_n);

    // (e) the town is afraid and poorer
    if (town_get(_town) != undefined) {
        if (_witnessed) npc_fear_add(_town, _C.fear_murder);
        town_mod_add(_town, "murder", -_C.pros_per * (_notable ? 2 : 1), _C.pros_days, 0);
    }

    // (f) chronicle
    if (town_get(_town) != undefined) npc_death_chron(_town, "death", "chron.npc.murder", [_n.name, T(town_get(_town).name_key)], _notable ? 4 : 3);

    // (g) statistics
    npc_fallout__record(_n);

    evt_emit("npc_murdered", { npc_id: _n.npc_id, killer_id: actor_player_aid(), witnessed: _witnessed, town_id: _town });
}

function npc_fallout__record(_n) {
    var _G = global.__fallout;
    var _S = _G.st;
    var _now = clock_total();
    _S.murders += 1;
    _S.by_class[$ _n.cls] = (_S.by_class[$ _n.cls] ?? 0) + 1;
    var _tk = npc__key(_n.town);
    _S.by_town[$ _tk] = (_S.by_town[$ _tk] ?? 0) + 1;
    var _ti = string(_n.tier);
    _S.by_tier[$ _ti] = (_S.by_tier[$ _ti] ?? 0) + 1;
    array_push(_S.ledger, { npc_id: _n.npc_id, town: _n.town, minute: _now });
    while (array_length(_S.ledger) > _G.cfg.ledger_cap) array_delete(_S.ledger, 0, 1);
    if (town_get(_n.town) != undefined) npc_fallout__massacre_check(_n.town, _now);
    story_titles_check();
}

/// Five or more murders in one town inside a day, once per day and town.
function npc_fallout__massacre_check(_town, _now) {
    var _G = global.__fallout;
    var _S = _G.st;
    for (var _m = array_length(_S.massacres) - 1; _m >= 0; _m--)
        if (_S.massacres[_m].town == _town && _now - _S.massacres[_m].minute < _G.cfg.massacre_min) { return false; }
    var _count = 0;
    for (var _i = array_length(_S.ledger) - 1; _i >= 0; _i--) {
        var _k = _S.ledger[_i];
        if (_k.town == _town && _now - _k.minute < _G.cfg.massacre_min) _count += 1;
    }
    if (_count < _G.cfg.massacre_n) return false;
    array_push(_S.massacres, { town: _town, minute: _now, victims: _count });
    npc_fear_add(_town, _G.cfg.fear_massacre);
    npc_death_chron(_town, "deaths", "chron.town.massacre", [T(town_get(_town).name_key)], 5);
    hud_feed(T("grudge.msg.massacre", [T(town_get(_town).name_key)]), "warn");
    evt_emit("massacre_recorded", { town_id: _town, victims: _count });
    return true;
}

// =====================================================================================
// Shops and heirs
// =====================================================================================

/// @function npc_fallout_is_shop_job(job)
/// @returns {Bool}
function npc_fallout_is_shop_job(_job) { return array_contains(global.__fallout.cfg.shop_jobs, _job); }

/// @function npc_fallout_close_shop(record)
/// @description A dead keeper closes their workplace (3 game days, a notable 7); no substitute opens it before then.
function npc_fallout_close_shop(_n) {
    var _G = global.__fallout;
    if (!npc_fallout_is_shop_job(_n.job) || town_get(_n.town) == undefined) return;
    var _days = (_n.tier == NpcTier.GENERIC) ? _G.cfg.close_days : _G.cfg.close_days_notable;
    var _k = _n.town + "|" + _n.job;
    _G.st.closed[$ _k] = max(_G.st.closed[$ _k] ?? 0, clock_total() + _days * 1440);
}

/// @function npc_fallout_closed(town_id, job)
/// @returns {Bool} The workplace of this job is shut after a killing
function npc_fallout_closed(_town, _job) {
    if (!variable_global_exists("__fallout")) return false;
    var _u = global.__fallout.st.closed[$ _town + "|" + _job];
    return _u != undefined && _u > clock_total();
}

/// @function npc_fallout_heir(record)
/// @returns {Struct|Undefined} The closest living family member in the same town
function npc_fallout_heir(_n) {
    var _edges = npc_rel_edges(_n.npc_id);
    var _best = undefined, _s = -infinity;
    for (var _i = 0; _i < array_length(_edges); _i++) {
        if (_edges[_i].k != NpcRel.FAMILY) continue;
        var _o = npc_get(_edges[_i].o);
        if (_o == undefined || _o.dead || _o.town != _n.town) continue;
        if (_edges[_i].s > _s || (_edges[_i].s == _s && _o.npc_id < _best.npc_id)) { _best = _o; _s = _edges[_i].s; }
    }
    return _best;
}

/// @function npc_fallout_inherit(record)
/// @description npc_apply_casualty, before the body is filled: a keeper's purse goes to the heir in town, else to the
///              treasury. Shop stock belongs to the shop and stays with it.
function npc_fallout_inherit(_n) {
    if (!npc_fallout_is_shop_job(_n.job) || _n.gold <= 0) return;
    var _T = town_get(_n.town);
    if (_T == undefined) return;
    var _heir = npc_fallout_heir(_n);
    if (_heir != undefined) _heir.gold += _n.gold;
    else _T.treasury += _n.gold;
    _n.gold = 0;
}

// =====================================================================================
// Town fear 0..100
// =====================================================================================

/// @function npc_fear(town_id)
/// @returns {Real}
function npc_fear(_town) {
    if (!variable_global_exists("__fallout")) return 0;
    return global.__fallout.st.fear[$ _town] ?? 0;
}

/// @function npc_fear_set(town_id, value)
function npc_fear_set(_town, _v) {
    var _S = global.__fallout.st;
    var _new = clamp(_v, 0, 100);
    var _old = _S.fear[$ _town] ?? 0;
    if (_new == _old) return;
    if (_new <= 0) { if (variable_struct_exists(_S.fear, _town)) variable_struct_remove(_S.fear, _town); }
    else _S.fear[$ _town] = _new;
    evt_emit("town_fear_changed", { town_id: _town, fear: _new });
}

/// @function npc_fear_add(town_id, delta)
function npc_fear_add(_town, _d) { npc_fear_set(_town, npc_fear(_town) + _d); }

/// @function npc_fear_shops_shut(town_id)
/// @returns {Bool} A frightened town bars its shops at night
function npc_fear_shops_shut(_town) {
    return npc_fear(_town) >= global.__fallout.cfg.fear_wary && crime_night();
}

/// @function npc_fear_price_mult(town_id)
/// @returns {Real}
function npc_fear_price_mult(_town) {
    return (npc_fear(_town) >= (variable_global_exists("__fallout") ? global.__fallout.cfg.fear_wary : 40)) ? global.__fallout.cfg.fear_price : 1;
}

/// @function npc_fear_sight_mult(town_id)
/// @returns {Real} A terrified town is on alert: its people notice crimes from further away
function npc_fear_sight_mult(_town) {
    if (!variable_global_exists("__fallout")) return 1;
    return (npc_fear(_town) >= global.__fallout.cfg.fear_terror) ? global.__fallout.cfg.fear_alert_sight : 1;
}

/// Once a game day: prosperity falls by fear/10, terrified people feel unsafe, fear fades, old closures are dropped.
function npc_fallout__day(_now, _state) {
    var _G = global.__fallout;
    var _C = _G.cfg;
    var _towns = variable_struct_get_names(_G.st.fear);
    array_sort(_towns, true);
    for (var _i = 0; _i < array_length(_towns); _i++) {
        var _id = _towns[_i];
        var _f = _G.st.fear[$ _id];
        if (town_get(_id) != undefined && _f >= _C.fear_wary) town_mod_add(_id, "fear", -_f / 10, 1, 0);
        if (_f >= _C.fear_terror) {
            var _L = npc_town_list(_id);
            for (var _k = 0; _k < array_length(_L); _k++) if (!_L[_k].dead) _L[_k].needs[NpcNeed.SAFETY] = max(0, _L[_k].needs[NpcNeed.SAFETY] - 10);
        }
        npc_fear_set(_id, _f - _C.fear_decay);
    }
    var _keys = variable_struct_get_names(_G.st.closed);
    for (var _c = 0; _c < array_length(_keys); _c++) if (_G.st.closed[$ _keys[_c]] <= _now) variable_struct_remove(_G.st.closed, _keys[_c]);
    var _hk = variable_struct_get_names(_G.st.hurt);
    for (var _h = 0; _h < array_length(_hk); _h++) if (_now - _G.st.hurt[$ _hk[_h]] > _C.hurt_min) variable_struct_remove(_G.st.hurt, _hk[_h]);
    story_grudge_day(_now);
    return true;
}
