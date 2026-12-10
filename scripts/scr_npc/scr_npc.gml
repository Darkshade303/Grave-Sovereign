// scr_npc (IDE folder Society) — Step 44: the people of the 35 towns. NPC RECORDS are the truth and always exist;
// Actors are made and removed around the player by scr_npc_presence. Every generic person is drawn from a local
// generator seeded from (world_seed, town, serial): the same seed gives the same people. No shared RNG stream.
// Docs: docs/systems/npcs.md. Console / selftests: scr_npc_dev.

#macro NPC_OWNER "npcs"
#macro NPC_SALT 5128259
#macro NPC_TILES 2048
#macro NPC_NO_TOWN "_none"      // list key of people with no town (GML refuses an empty struct name)

/// Struct key of a town's list.
function npc__key(_town) { return (_town == "") ? NPC_NO_TOWN : _town; }

/// Saved tier numbers. Append only.
enum NpcTier { GENERIC, NOTABLE, ESSENTIAL }

/// @function npc_init()
/// @description Boot (obj_game Create, after town_init, actor_init and the text tables): data, save module, listeners.
function npc_init() {
    global.__npc = {
        classes: [], class_by: {}, jobs: [], job_by: {}, slot_job: {}, traits: [], trait_by: {}, names: {}, named: [],
        named_by: {}, appearance: undefined, wardrobe: undefined, reserved: {},
        max_town: data_bal("npc.max_per_town", 250), traits_n: data_bal("npc.traits_per_npc", 3),
        guard_mix: data_bal("npc.guard_mix_by_tier", []), notables: data_bal("npc.notables_per_tier", []),
        levels: data_bal("npc.level_ranges", {}), class_cap: data_bal("npc.class_cap", 0.45),
        towns: {}, by_id: {}, guard_total: [], generated: false
    };
    var _G = global.__npc;
    for (var _t = 0; _t < array_length(_G.guard_mix); _t++) {
        var _keys = variable_struct_get_names(_G.guard_mix[_t]);
        var _sum = 0;
        for (var _g = 0; _g < array_length(_keys); _g++) _sum += _G.guard_mix[_t][$ _keys[_g]];
        array_push(_G.guard_total, _sum);
    }
    _G.classes = npc__rows("data/npc_classes.json", _G.class_by);
    _G.jobs = npc__rows("data/jobs.json", _G.job_by);
    _G.traits = npc__rows("data/traits.json", _G.trait_by);
    _G.named = npc__rows("data/npcs_named.json", _G.named_by);
    for (var _i = 0; _i < array_length(_G.jobs); _i++) {
        var _s = data_get(_G.jobs[_i], "slot_names", []);
        for (var _j = 0; _j < array_length(_s); _j++) _G.slot_job[$ _s[_j]] = _G.jobs[_i].id;
    }
    var _np = data_load_json("data/name_pools.json");
    _G.names = is_struct(_np) ? data_get(_np, "cultures", {}) : {};
    var _res = is_struct(_np) ? data_get(_np, "reserved", []) : [];
    for (var _r = 0; _r < array_length(_res); _r++) _G.reserved[$ _res[_r]] = true;
    _G.appearance = data_load_json("data/appearance.json");
    _G.wardrobe = data_load_json("data/wardrobe.json");
    if (!is_struct(_G.wardrobe)) log_error("npc", "data/wardrobe.json is missing: townsfolk keep the default look");
    save_register("npcs", 5, npc__save, npc__load, npc__migrate, 128, ["towns"]);
    evt_on("save_new_game_started", NPC_OWNER, npc__on_new_game);
    log_info("npc", string(array_length(_G.classes)) + " classes, " + string(array_length(_G.jobs)) + " jobs");
}

/// Rows of a data file, also indexed by id into `_by`.
function npc__rows(_file, _by) {
    var _doc = data_load_json(_file);
    var _rows = is_struct(_doc) ? data_get(_doc, "rows", []) : [];
    if (array_length(_rows) == 0) log_error("npc", _file + " is missing or empty");
    for (var _i = 0; _i < array_length(_rows); _i++) _by[$ _rows[_i].id] = _rows[_i];
    return _rows;
}

/// @function npc_shutdown()
function npc_shutdown() {
    if (variable_global_exists("__npc")) evt_off_owner(NPC_OWNER);
}

// =====================================================================================
// Reads
// =====================================================================================

/// @function npc_get(npc_id)
/// @returns {Struct|Undefined} The record (read only outside scr_npc*)
function npc_get(_id) {
    if (!variable_global_exists("__npc")) return undefined;
    return global.__npc.by_id[$ string(_id)];
}

/// @function npc_by_def(def_id)
/// @returns {Struct|Undefined} The record of a named character
function npc_by_def(_def_id) {
    if (!variable_global_exists("__npc") || !variable_struct_exists(global.__npc.named_by, _def_id)) return undefined;
    var _town = global.__npc.named_by[$ _def_id].town;
    var _L = global.__npc.towns[$ npc__key(_town)];
    if (_L == undefined) return undefined;
    for (var _i = 0; _i < array_length(_L); _i++) if (_L[_i].def_id == _def_id) return _L[_i];
    return undefined;
}

/// @function npc_town_list(town_id)
/// @returns {Array} The town's records, dead included (shared: read only). "" = people with no town.
function npc_town_list(_town) {
    return global.__npc.towns[$ npc__key(_town)] ?? [];
}

/// @function npc_population(town_id)
/// @returns {Real} Living residents, guards included
function npc_population(_town) {
    var _L = npc_town_list(_town);
    var _n = 0;
    for (var _i = 0; _i < array_length(_L); _i++) if (!_L[_i].dead) _n += 1;
    return _n;
}

/// @function npc_pop_target(town_record)
/// @returns {Real} People this town should hold at its current prosperity, never above npc.max_per_town
function npc_pop_target(_T) {
    var _r = town_tier_row(_T.tier);
    if (_r == undefined) return 0;
    var _p = clamp((_T.points - _r.points) / max(1, _r.band_max - _r.points), 0, 1);
    return min(global.__npc.max_town, floor(lerp(_r.population[0], _r.population[1], _p) + 0.5));
}

/// @function npc_attributes(record)
/// @returns {Array} The six attributes from class and level
function npc_attributes(_n) {
    var _c = global.__npc.class_by[$ _n.cls];
    var _out = array_create(6, 0);
    for (var _i = 0; _i < 6; _i++) _out[_i] = floor(_c.base_stats[_i] + _c.growth[_i] * (_n.level - 1));
    return _out;
}

/// @function npc_equipment(record)
/// @returns {Array} Item ids from the class for the town's tier (shared: read only)
function npc_equipment(_n) {
    var _c = global.__npc.class_by[$ _n.cls];
    var _T = town_get(_n.town);
    var _tier = (_T == undefined) ? 1 : _T.tier;
    return _c.equipment_by_tier[clamp(_tier - 1, 0, array_length(_c.equipment_by_tier) - 1)];
}

/// @function npc_has_trait(aid, def_id, trait)
/// @returns {Bool|Undefined} undefined when this actor has no NPC record
function npc_has_trait(_aid, _def_id, _trait) {
    var _n = npc_get(_aid) ?? npc_by_def(_def_id);
    if (_n == undefined) return undefined;
    return array_contains(_n.traits, _trait);
}

/// @function npc_bio(record)
/// @returns {String}
function npc_bio(_n) {
    var _T = town_get(_n.town);
    var _args = { name: _n.name, job: string_lower(T("npc.job." + _n.job)), town: (_T == undefined) ? "the road" : T(_T.name_key) };
    if (_n.def_id != "") return T(global.__npc.named_by[$ _n.def_id].bio_key);
    return T("npc.bio." + string(_n.bio), _args);
}

// =====================================================================================
// Generation
// =====================================================================================

/// @function npc_generate_all(world_seed)
/// @description Replaces every record: the named cast, then every town up to its population target.
function npc_generate_all(_seed) {
    var _G = global.__npc;
    _G.towns = {};
    _G.by_id = {};
    var _ids = town_ids();
    var _total = 0;
    var _t0 = get_timer();
    for (var _i = 0; _i < array_length(_ids); _i++) _total += npc_fill_town(_ids[_i], _seed);
    // people with no town (Maera, the Greymoor three, Tobin)
    var _free = [];
    for (var _k = 0; _k < array_length(_G.named); _k++) {
        if (_G.named[_k].town != "") continue;
        array_push(_free, npc__named_record(_G.named[_k]));
    }
    npc__adopt("", _free);
    _G.generated = true;
    log_info("npc", string(_total) + " townspeople generated for seed " + string(_seed) + " in "
        + string(floor((get_timer() - _t0) / 1000)) + " ms");
}

/// @function npc_fill_town(town_id, [world_seed])
/// @description Tops one town up to its population target (new game and console `npc fill`).
/// @returns {Real} Records added
function npc_fill_town(_town, _seed = undefined) {
    var _T = town_get(_town);
    if (_T == undefined) return 0;
    _seed ??= save_session().world_seed;
    var _new = npc_build_town(_T, town_slots(_town), _seed, npc_town_list(_town), npc_pop_target(_T));
    npc__adopt(_town, _new);
    return array_length(_new);
}

/// Gives new records an id, registers them and announces them.
function npc__adopt(_town, _new) {
    var _G = global.__npc;
    var _key = npc__key(_town);
    var _L = _G.towns[$ _key];
    if (_L == undefined) { _L = []; _G.towns[$ _key] = _L; }
    for (var _i = 0; _i < array_length(_new); _i++) {
        var _n = _new[_i];
        _n.npc_id = util_idgen_next(global.idgen);
        array_push(_L, _n);
        _G.by_id[$ string(_n.npc_id)] = _n;
        var _p = evt_scratch();
        _p.npc_id = _n.npc_id; _p.town_id = _town; _p.tier = _n.tier;
        evt_emit("npc_created", _p);
    }
}

function npc__blank(_town) {
    return {
        npc_id: 0, serial: 0, def_id: "", name: "", town: _town, age: 30, sex: 0, body: 1, app: array_create(8, 0),
        traits: [], cls: "farmer", job: "laborer", level: 1, xp: 0, tier: NpcTier.GENERIC, gold: 0, inv: [],
        home: -1, work: -1, bed: -1, hh: -1, bio: 0, dead: false,
        needs: [80, 80, 80, 80, 80, 80, 80], act: "", act_min: -1, wage_day: -1, poi: -1,     // Step 46
        goal: undefined                                                                       // Step 47 (scr_npc_goal)
    };
}

function npc__named_record(_row) {
    var _n = npc__blank(_row.town);
    _n.def_id = _row.id;
    _n.name = T(_row.name_key);
    _n.cls = _row[$ "class"];
    _n.job = _row.job;
    _n.level = _row.level;
    array_copy(_n.traits, 0, _row.traits, 0, array_length(_row.traits));
    _n.tier = (_row.tier == "essential") ? NpcTier.ESSENTIAL : ((_row.tier == "notable") ? NpcTier.NOTABLE : NpcTier.GENERIC);
    return _n;
}

/// @function npc_build_town(town_record, slots, world_seed, existing, target)
/// @description Pure: returns the records to ADD so the town reaches `target` living people (named cast first, then
///              guards to the tier mix, then work places by job priority, then residents). Registers nothing.
/// @returns {Array}
function npc_build_town(_T, _slots, _seed, _existing, _target) {
    var _G = global.__npc;
    _target = min(_target, _G.max_town);
    var _B = {
        tw: _T, slots: _slots, seed: _seed, out: [], live: 0, serial: 1, names: {}, beds: {}, works: {}, have_job: {},
        cls_n: {}, guards: 0, notables: 0, target: _target, bed_i: 0, short_beds: 0
    };
    for (var _e = 0; _e < array_length(_existing); _e++) npc__count(_B, _existing[_e]);
    // 1. named cast of this town
    for (var _k = 0; _k < array_length(_G.named); _k++) {
        var _row = _G.named[_k];
        if (_row.town != _T.id) continue;
        var _seen = false;
        for (var _x = 0; _x < array_length(_existing); _x++) if (_existing[_x].def_id == _row.id) _seen = true;
        if (_seen) continue;
        var _n = npc__named_record(_row);
        var _r = rng_stream_create("npc", rng_hash(rng_hash(_seed, rng_string_hash(_T.id), rng_string_hash(_row.id)), NPC_SALT, 1));
        npc__body(_B, _n, _r);
        npc__work_for(_B, _n);
        npc__bed(_B, _n);
        npc__count(_B, _n);
        array_push(_B.out, _n);
    }
    // 2. guards to the tier mix
    var _mix = _G.guard_mix[clamp(_T.tier - 1, 0, array_length(_G.guard_mix) - 1)];
    var _order = ["captain", "paladin", "battle_mage", "guard"];
    for (var _g = 0; _g < array_length(_order); _g++) {
        var _job = _order[_g];
        var _want = data_get(_mix, _job, 0);
        while ((_B.have_job[$ _job] ?? 0) < _want && _B.live < _B.target) npc__make(_B, _job, "");
    }
    // 3. work places, most important first (equal priority keeps the plan order)
    var _work = [];
    for (var _w = 0; _w < array_length(_slots.work); _w++) {
        var _jid = _G.slot_job[$ _slots.work[_w].job];
        if (_jid == undefined) continue;
        var _J = _G.job_by[$ _jid];
        if (_J.guard || _J.min_tier > _T.tier) continue;
        array_push(_work, { prio: _J.priority * 10000 + _w, job: _jid, key: _slots.work[_w].y * NPC_TILES + _slots.work[_w].x });
    }
    array_sort(_work, function(_a, _b) { return _a.prio - _b.prio; });
    for (var _s = 0; _s < array_length(_work) && _B.live < _B.target; _s++) {
        if (_B.works[$ string(_work[_s].key)] == true) continue;
        npc__make(_B, _work[_s].job, "", _work[_s].key);
    }
    // 4. everyone else
    var _tries = 0;
    while (_B.live < _B.target && _tries < _G.max_town * 4) {
        _tries += 1;
        npc__make(_B, "", "");
    }
    if (_B.short_beds > 0) {
        var _msg = _T.id + ": " + string(_B.short_beds) + " people without a bed";
        // a burnt town has no beds by design (the prologue raid): only an intact one is a data fault
        if (npc__homes_lost(_T)) log_info("npc", _msg + " (houses burnt or ruined)");
        else log_warn("npc", _msg);
    }
    return _B.out;
}

/// True when any plot of the town is burnt or ruined.
function npc__homes_lost(_T) {
    for (var _i = 0; _i < array_length(_T.plots); _i++) {
        var _s = _T.plots[_i].state;
        if (_s == PlotState.BURNT || _s == PlotState.RUINED) return true;
    }
    return false;
}

/// Adds one record to the builder's tallies.
function npc__count(_B, _n) {
    _B.serial = max(_B.serial, _n.serial + 1);
    _B.names[$ _n.name] = true;
    if (_n.dead) return;
    _B.live += 1;
    if (_n.bed >= 0) _B.beds[$ string(_n.bed)] = true;
    if (_n.work >= 0) _B.works[$ string(_n.work)] = true;
    _B.have_job[$ _n.job] = (_B.have_job[$ _n.job] ?? 0) + 1;
    if (global.__npc.job_by[$ _n.job].guard) _B.guards += 1;
    else _B.cls_n[$ _n.cls] = (_B.cls_n[$ _n.cls] ?? 0) + 1;
    if (_n.tier != NpcTier.GENERIC) _B.notables += 1;
}

/// True when the class already fills its share of the town's non-guard people (towns of tier 2 and up).
function npc__capped(_B, _cls) {
    if (_B.tw.tier < 2) return false;
    var _guards = global.__npc.guard_total[clamp(_B.tw.tier - 1, 0, array_length(global.__npc.guard_total) - 1)];
    return (_B.cls_n[$ _cls] ?? 0) + 1 > floor(global.__npc.class_cap * (_B.target - _guards));
}

/// Class weight in this town: base weight x specialisation x culture (balance npc.*_class_mult). Cached per build.
function npc__class_weight(_B, _cls) {
    var _cache = _B[$ "weights"];
    if (_cache == undefined) { _cache = {}; _B.weights = _cache; }
    var _w = _cache[$ _cls];
    if (_w != undefined) return _w;
    _w = global.__npc.class_by[$ _cls].population_weight;
    var _sp = _B.tw.specialisations;
    for (var _i = 0; _i < array_length(_sp); _i++) _w *= data_bal("npc.spec_class_mult." + _sp[_i] + "." + _cls, 1);
    _w *= data_bal("npc.culture_class_mult." + _B.tw.culture + "." + _cls, 1);
    _cache[$ _cls] = _w;
    return _w;
}

/// Makes one generic person. job "" = a resident (class first, then a job without a fixed work place).
function npc__make(_B, _job, _cls, _work_key = -1) {
    var _G = global.__npc;
    var _n = npc__blank(_B.tw.id);
    _n.serial = _B.serial;
    var _r = rng_stream_create("npc", rng_hash(rng_hash(_B.seed, rng_string_hash(_B.tw.id), _n.serial), NPC_SALT, 0));
    var _guard = (_job != "") && _G.job_by[$ _job].guard;
    // class
    var _list = [];
    var _w = [];
    if (_cls != "") _list = [_cls];                       // a forced class (npc_spawn) ignores the share cap
    else if (_job != "") _list = _G.job_by[$ _job].classes;
    else for (var _c = 0; _c < array_length(_G.classes); _c++) array_push(_list, _G.classes[_c].id);
    for (var _i = 0; _i < array_length(_list); _i++) {
        array_push(_w, (_cls == "" && !_guard && npc__capped(_B, _list[_i])) ? 0 : npc__class_weight(_B, _list[_i]));
    }
    var _pick = rng_pick_weighted(_r, _w);
    if (_pick < 0) {
        if (_job != "") return false;                     // every fitting class is full: the place stays empty
        _pick = floor(rng_real01(_r) * array_length(_list));
    }
    _n.cls = _list[_pick];
    // job of a resident
    if (_job == "") {
        var _pref = _G.class_by[$ _n.cls].preferred_jobs;
        var _opts = [];
        for (var _j = 0; _j < array_length(_pref); _j++) {
            var _J = _G.job_by[$ _pref[_j]];
            if (_J.resident && _J.min_tier <= _B.tw.tier && (!data_get(_J, "needs_place", false) || npc__has_place(_B, _J))) array_push(_opts, _pref[_j]);
        }
        _job = (array_length(_opts) > 0) ? rng_pick(_r, _opts) : "laborer";
    }
    _n.job = _job;
    npc__body(_B, _n, _r);
    _n.name = npc__name(_B, _n.sex, _r);
    // traits: weighted by class, never two that conflict
    var _aff = _G.class_by[$ _n.cls].trait_affinity;
    var _tw = array_create(array_length(_G.traits), 0);
    for (var _t = 0; _t < array_length(_G.traits); _t++) _tw[_t] = data_get(_aff, _G.traits[_t].id, 1);
    for (var _d = 0; _d < _G.traits_n; _d++) {
        var _ti = rng_pick_weighted(_r, _tw);
        if (_ti < 0) break;
        var _tr = _G.traits[_ti];
        array_push(_n.traits, _tr.id);
        _tw[_ti] = 0;
        for (var _q = 0; _q < array_length(_G.traits); _q++) if (array_contains(_tr.conflicts, _G.traits[_q].id)) _tw[_q] = 0;
    }
    // level, notable, gold
    var _J2 = _G.job_by[$ _n.job];
    var _range = _G.levels[$ _J2.level_by_tier][_B.tw.tier - 1];
    _n.level = _range[0] + floor(rng_real01(_r) * (_range[1] - _range[0] + 1));
    var _quota = (array_length(_G.notables) > 0) ? _G.notables[clamp(_B.tw.tier - 1, 0, array_length(_G.notables) - 1)] : 0;
    if (_B.notables < _quota && (_J2.priority < 20)) {
        _n.tier = NpcTier.NOTABLE;
        _n.level = min(100, _range[1] + 1 + floor(rng_real01(_r) * 3));
    }
    _n.gold = floor((_J2.gold_start[0] + rng_real01(_r) * (_J2.gold_start[1] - _J2.gold_start[0])) * _B.tw.tier);
    _n.bio = floor(rng_real01(_r) * 40);
    // places
    if (_work_key >= 0) _n.work = _work_key;
    else npc__work_for(_B, _n);
    npc__bed(_B, _n);
    npc__count(_B, _n);
    array_push(_B.out, _n);
    return true;
}

/// True when the town has a work place for the job (Step 51c: woodcutters and foresters only exist where there is a lumberyard).
function npc__has_place(_B, _J) {
    var _W = _B.slots.work;
    for (var _i = 0; _i < array_length(_W); _i++) if (array_contains(_J.slot_names, _W[_i].job)) return true;
    return false;
}

/// Age, sex, body and looks. app = [skin, hair style, hair colour, beard, outfit, dye a, dye b, headgear].
function npc__body(_B, _n, _r) {
    var _ap = global.__npc.appearance;
    _n.sex = (rng_real01(_r) < 0.5) ? 0 : 1;
    if (_n.def_id == "villager_bakers_wife" || _n.def_id == "hermit_herbalist" || _n.def_id == "maera") _n.sex = 1;
    _n.age = 18 + floor(power(rng_real01(_r), 1.4) * 58);
    _n.body = (_n.age >= 58) ? 2 : ((rng_real01(_r) < 0.5) ? 0 : 1);
    _n.app[0] = floor(rng_real01(_r) * array_length(_ap.skins));
    _n.app[1] = floor(rng_real01(_r) * 32);                             // index into the sex's styles (mod count)
    _n.app[2] = (_n.age >= 60) ? 4 + floor(rng_real01(_r) * 2) : floor(rng_real01(_r) * 4);   // old = ash / white
    _n.app[3] = (_n.sex == 0) ? floor(rng_real01(_r) * array_length(_ap.beards)) : 0;
    _n.app[4] = floor(rng_real01(_r) * 2);
    _n.app[5] = floor(rng_real01(_r) * array_length(_ap.dyes));
    _n.app[6] = floor(rng_real01(_r) * array_length(_ap.dyes));
    _n.app[7] = (rng_real01(_r) < 0.3) ? 1 + floor(rng_real01(_r) * 2) : 0;
}

/// A full name nobody else in the town has.
function npc__name(_B, _sex, _r) {
    var _G = global.__npc;
    var _P = _G.names[$ _B.tw.culture] ?? _G.names[$ "peasant"];
    var _given = (_sex == 0) ? _P.male : _P.female;
    var _full = "";
    for (var _i = 0; _i < 8; _i++) {
        _full = rng_pick(_r, _given) + " " + rng_pick(_r, _P.family);
        if (_B.names[$ _full] != true && _G.reserved[$ _full] != true) return _full;
    }
    var _start = floor(rng_real01(_r) * array_length(_P.bynames));
    for (var _b = 0; _b < array_length(_P.bynames); _b++) {
        var _try = _full + " " + _P.bynames[(_start + _b) mod array_length(_P.bynames)];
        if (_B.names[$ _try] != true) return _try;
    }
    return _full + " " + string(_B.serial);
}

/// A free work place of the person's job; guards without one take a patrol or gate post.
function npc__work_for(_B, _n) {
    var _G = global.__npc;
    var _names = _G.job_by[$ _n.job].slot_names;
    var _W = _B.slots.work;
    for (var _i = 0; _i < array_length(_W); _i++) {
        if (!array_contains(_names, _W[_i].job)) continue;
        var _k = _W[_i].y * NPC_TILES + _W[_i].x;
        if (_B.works[$ string(_k)] == true) continue;
        _n.work = _k;
        return;
    }
    if (!_G.job_by[$ _n.job].guard) return;
    var _P = _B.slots.posts;
    for (var _p = 0; _p < array_length(_P); _p++) {
        var _kp = _P[_p].y * NPC_TILES + _P[_p].x;
        if (_B.works[$ string(_kp)] == true) continue;
        _n.work = _kp;
        return;
    }
}

/// The next free bed; people sharing a building share a household (its plot index).
function npc__bed(_B, _n) {
    var _beds = _B.slots.beds;
    while (_B.bed_i < array_length(_beds)) {
        var _bd = _beds[_B.bed_i];
        _B.bed_i += 1;
        var _k = _bd.y * NPC_TILES + _bd.x;
        if (_B.beds[$ string(_k)] == true) continue;
        _n.bed = _k;
        var _plots = _B.tw.plots;
        for (var _i = 0; _i < array_length(_plots); _i++) {
            if (_plots[_i].def.id == _bd.plot) { _n.home = _i; _n.hh = _i; break; }
        }
        _B.beds[$ string(_k)] = true;
        return;
    }
    _B.short_beds += 1;
}

/// @function npc_spawn(class_id, town_id)
/// @description Console / later settlers: one new person of a class in a town.
/// @returns {Struct|String} The record, or why it was refused
function npc_spawn(_cls, _town) {
    var _G = global.__npc;
    var _T = town_get(_town);
    if (_T == undefined) return "no town '" + _town + "'";
    if (!variable_struct_exists(_G.class_by, _cls)) return "no class '" + _cls + "'";
    if (npc_population(_town) >= _G.max_town) return T(_T.name_key) + " is full (" + string(_G.max_town) + " people)";
    var _B = {
        tw: _T, slots: town_slots(_town), seed: save_session().world_seed, out: [], live: 0, serial: 1, names: {}, beds: {},
        works: {}, have_job: {}, cls_n: {}, guards: 0, notables: 0, target: _G.max_town, bed_i: 0, short_beds: 0
    };
    var _L = npc_town_list(_town);
    for (var _i = 0; _i < array_length(_L); _i++) npc__count(_B, _L[_i]);
    var _pref = _G.class_by[$ _cls].preferred_jobs;
    var _job = "laborer";
    for (var _j = 0; _j < array_length(_pref); _j++) {
        var _J = _G.job_by[$ _pref[_j]];
        if (_J.resident && _J.min_tier <= _T.tier) { _job = _pref[_j]; break; }
    }
    npc__make(_B, _job, _cls);
    if (array_length(_B.out) == 0) return "nobody could be made";
    npc__adopt(_town, _B.out);
    return _B.out[0];
}

// =====================================================================================
// Events
// =====================================================================================

function npc__on_new_game(_pl) {
    npc_life_reset();
    town_life_reset();
    mem_reset();                                  // Step 49: nobody remembers anything yet
    npc_generate_all(_pl.world_seed);
}

// =====================================================================================
// Hash and save (module `npcs`)
// =====================================================================================

/// One record as a compact array (the saved form).
function npc__pack(_n) {
    return [_n.npc_id, _n.serial, _n.def_id, _n.name, _n.age, _n.sex, _n.body, _n.app, _n.traits, _n.cls, _n.job,
            _n.level, _n.xp, _n.tier, _n.gold, _n.inv, _n.home, _n.work, _n.bed, _n.hh, _n.bio, _n.dead ? 1 : 0,
            _n.needs, _n.act, _n.act_min, _n.wage_day, _n.poi, npc_goal_pack(_n)];
}

function npc__unpack(_a, _town) {
    var _n = npc__blank(_town);
    _n.npc_id = _a[0]; _n.serial = _a[1]; _n.def_id = _a[2]; _n.name = _a[3]; _n.age = _a[4]; _n.sex = _a[5];
    _n.body = _a[6]; _n.app = util_deep_copy(_a[7]); _n.traits = util_deep_copy(_a[8]); _n.cls = _a[9]; _n.job = _a[10];
    _n.level = _a[11]; _n.xp = _a[12]; _n.tier = _a[13]; _n.gold = _a[14]; _n.inv = util_deep_copy(_a[15]);
    _n.home = _a[16]; _n.work = _a[17]; _n.bed = _a[18]; _n.hh = _a[19]; _n.bio = _a[20]; _n.dead = (_a[21] == 1);
    if (array_length(_a) > 25) {                       // version 1 records keep the defaults
        _n.needs = util_deep_copy(_a[22]); _n.act = _a[23]; _n.act_min = _a[24]; _n.wage_day = _a[25];
        if (array_length(_a) > 26) _n.poi = _a[26];
        if (array_length(_a) > 27) _n.goal = npc_goal_unpack(_a[27]);
    }
    return _n;
}

/// @function npc_hash_records(records)
/// @returns {String} Fingerprint of the people (ids left out, so the same seed gives the same text). Built from the
///          values, not JSON: json_stringify writes the same number differently before and after a load.
function npc_hash_records(_L) {
    var _s = "";
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _a = npc__pack(_L[_i]);
        for (var _f = 1; _f < array_length(_a); _f++) {            // 0 = npc_id, left out
            var _v = _a[_f];
            if (is_array(_v)) for (var _e = 0; _e < array_length(_v); _e++) _s += string(_v[_e]) + ",";
            else _s += string(_v);
            _s += "|";
        }
    }
    return md5_string_utf8(_s);
}

/// @function npc_hash()
/// @returns {String} Fingerprint of everybody
function npc_hash() {
    var _ids = town_ids();
    var _s = npc_hash_records(npc_town_list(""));
    for (var _i = 0; _i < array_length(_ids); _i++) _s += npc_hash_records(npc_town_list(_ids[_i]));
    return string_copy(md5_string_utf8(_s), 1, 12);
}

/// Versions 1 -> 5 (Steps 46, 47): the new fields are optional in npc__unpack, so the data passes unchanged.
function npc__migrate(_data, _from, _bufs) { return _data; }

function npc__save() {
    var _G = global.__npc;
    var _out = {};
    var _keys = variable_struct_get_names(_G.towns);
    for (var _i = 0; _i < array_length(_keys); _i++) {
        var _L = _G.towns[$ _keys[_i]];
        var _p = array_create(array_length(_L), 0);
        for (var _j = 0; _j < array_length(_L); _j++) _p[_j] = npc__pack(_L[_j]);
        _out[$ _keys[_i]] = _p;
    }
    return { format: 1, generated: _G.generated, towns: _out };
}

/// undefined data (new game, or a save from before Step 44) leaves the world empty; npc_update fills it.
function npc__load(_data, _bufs) {
    var _G = global.__npc;
    if (_data != undefined && (!is_struct(_data) || !is_struct(_data[$ "towns"]))) throw ("npcs: malformed data");
    _G.towns = {};
    _G.by_id = {};
    _G.generated = false;
    npc_presence_reset();
    npc_life_reset();
    if (_data == undefined) return;
    var _keys = variable_struct_get_names(_data.towns);
    for (var _i = 0; _i < array_length(_keys); _i++) {
        var _town = (_keys[_i] == NPC_NO_TOWN) ? "" : _keys[_i];
        var _p = _data.towns[$ _keys[_i]];
        var _L = array_create(array_length(_p), 0);
        for (var _j = 0; _j < array_length(_p); _j++) {
            _L[_j] = npc__unpack(_p[_j], _town);
            _G.by_id[$ string(_L[_j].npc_id)] = _L[_j];
        }
        _G.towns[$ _keys[_i]] = _L;
    }
    _G.generated = data_get(_data, "generated", false);
}
