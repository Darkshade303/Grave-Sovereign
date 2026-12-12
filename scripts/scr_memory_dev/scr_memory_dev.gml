// scr_memory_dev (IDE folder Debug) — Step 49 console (`npc mem`, `npc rel`, `rep`, `gossip test`, `gossip stats`, `chron`,
// `chron add`, `rumours`, `rumours hear`) and the `memory.*` selftests. Tests run on throwaway ids (>= 900000000) and
// put the real memory state back afterwards.

#macro MEMT_A 900000001
#macro MEMT_B 900000002
#macro MEMT_C 900000003
#macro MEMT_D 900000004
#macro MEMT_E 900000005

/// @function mem_dev_init()
function mem_dev_init() {
    con_register("npc mem", "npc mem <id>: what one person remembers (decayed values)", mem_dev__cmd_mem, [{ name: "id", type: "int" }]);
    con_register("npc rel", "npc rel <id>: one person's relationships", mem_dev__cmd_rel, [{ name: "id", type: "int" }]);
    con_register("rep", "rep <town> [subject]: town reputation of the hero (0) or of a person id", mem_dev__cmd_rep,
        [{ name: "town", type: "string" }, { name: "subject", type: "int", optional: true, def: 0 }]);
    con_register("gossip test", "gossip test <town> [radius] [type]: the hero does a deed there (default gift); prints who knows it each day",
        mem_dev__cmd_gossip, [{ name: "town", type: "string" }, { name: "radius", type: "float", optional: true, def: 12 },
        { name: "type", type: "string", optional: true, def: "gift" }]);
    con_register("gossip stats", "gossip stats: counters and costs", mem_dev__cmd_stats);
    con_register("chron", "chron [n]: the last n Chronicle entries (default 15)", mem_dev__cmd_chron, [{ name: "n", type: "int", optional: true, def: 15 }]);
    con_register("chron add", "chron add <type> <town>: a test entry", mem_dev__cmd_chron_add,
        [{ name: "type", type: "string" }, { name: "town", type: "string" }]);
    con_register("rumours", "rumours: what the hero has heard about themself", mem_dev__cmd_rumours);
    con_register("rumours hear", "rumours hear <id>: that person tells the hero what they know", mem_dev__cmd_hear, [{ name: "id", type: "int" }]);
}

function mem_dev__name(_id) { return chron_ui__name(_id); }

function mem_dev__cmd_mem(_args) {
    var _n = npc_get(_args.id);
    var _c = mem_container(_args.id);
    if (_n == undefined) { con_error("no person #" + string(_args.id)); return; }
    var _today = clock_day_index();
    con_print("#" + string(_n.npc_id) + " " + _n.name + ": " + string((_c == undefined) ? 0 : array_length(_c.e)) + " / " + string(global.__mem.cap) + " memories");
    if (_c == undefined) return;
    for (var _i = 0; _i < array_length(_c.e); _i++) {
        var _e = _c.e[_i];
        con_print("  " + mem_type_at(_e.t).id + "  about " + mem_dev__name(_e.s) + "  valence " + string(_e.v / 100) + "  weight "
            + string(round(100 * mem_effective(_e, _c, _today)) / 100) + " (was " + string(_e.g / 100) + ")  conf " + string(_e.c / 100)
            + "  " + ((_e.w == 1) ? "saw it" : ("heard, " + string(_e.h) + " hop(s) via #" + string(_e.f))) + "  day " + string(_e.d)
            + "  affinity now " + string(rep_affinity(_args.id, _e.s)));
    }
}

function mem_dev__cmd_rel(_args) {
    var _n = npc_get(_args.id);
    if (_n == undefined) { con_error("no person #" + string(_args.id)); return; }
    var _L = npc_rel_edges(_args.id);
    var _day = clock_day_index();
    con_print("#" + string(_n.npc_id) + " " + _n.name + ": " + string(array_length(_L)) + " relationships (graph: " + string(npc_rel_total()) + " pairs)");
    for (var _i = 0; _i < array_length(_L); _i++) {
        con_print("  " + npc_rel_kind_name(_L[_i].k) + "  " + mem_dev__name(_L[_i].o) + " (#" + string(_L[_i].o) + ")  strength "
            + string(npc_rel_effective(_L[_i], _day)) + " (stored " + string(_L[_i].s) + ", last contact day " + string(_L[_i].d) + ")");
    }
}

function mem_dev__cmd_rep(_args) {
    if (variable_struct_exists(global.__actor.fac_index, _args.town)) {                  // Step 52: a faction standing
        var _v = rep_standing(_args.town);
        con_ok(_args.town + ": standing " + string(_v) + " (" + rep_band(_v) + ")");
        return;
    }
    if (town_get(_args.town) == undefined) { con_error("no town '" + _args.town + "'"); return; }
    con_ok(_args.town + ": reputation of " + mem_dev__name(_args.subject) + " " + string(rep_town(_args.town, _args.subject))
        + ", " + string(round(rep_town_known(_args.town, _args.subject) * 100)) + "% have an opinion");
}

function mem_dev__cmd_gossip(_args) {
    var _T = town_get(_args.town);
    if (_T == undefined) { con_error("no town '" + _args.town + "'"); return; }
    var _ti = mem_type_index_of(_args.type);
    if (_ti < 0) { con_error("no event type '" + _args.type + "'"); return; }
    var _h = actor_player_hero();
    var _px = _T.plan.centre[0] * TILE + 8, _py = _T.plan.centre[1] * TILE + 8;
    var _inside = false;
    if (_h != undefined && _h.map_id == WMAPS_OVERWORLD) {
        var _at = town_at(floor(_h.pos_x / TILE), floor(_h.pos_y / TILE));
        if (_at != undefined && _at.id == _T.id) { _px = _h.pos_x; _py = _h.pos_y; _inside = true; }
    }
    var _n = npc_witness(_args.type, MEM_HERO, _px, _py, WMAPS_OVERWORLD, _args.radius * TILE);
    if (_n == 0) {
        // nobody has a body here (the town is far away): a stand-in crowd, a share of the residents proportional to the radius
        var _L = npc_town_list(_T.id);
        var _p = clamp(_args.radius / 24, 0.05, 1);
        var _day = clock_day_index();
        for (var _i = 0; _i < array_length(_L); _i++) {
            if (_L[_i].dead || rng_hash01(_L[_i].npc_id, _day, MEM_SALT + 11) >= _p) continue;
            mem__witness_one(_L[_i], mem_type(_args.type), MEM_HERO, round(100 * mem_type(_args.type).significance), {}, _day);
            _n += 1;
        }
        con_print("(no bodies near " + _T.id + ": a stand-in crowd saw it)");
    }
    gossip_watch_start(_T.id, _ti, MEM_HERO);
    con_ok(string(_n) + " of " + string(npc_population(_T.id)) + " residents of " + _T.id + " saw it" + (_inside ? " (at your position)" : " (at the town centre)")
        + ". The share that knows is printed every game day (use time warp).");
}

function mem_dev__cmd_stats(_args) {
    var _G = global.__mem;
    var _g = global.__gossip;
    var _s = _G.stats;
    con_print("memories: " + string(_G.n_entries) + " held by " + string(_G.n_cont) + " people, average " + string(mem_metric_average())
        + " (capacity " + string(_G.cap) + "); added " + string(_s.added) + ", merged " + string(_s.merged) + ", evicted " + string(_s.evicted));
    con_print("witnessed " + string(_s.witnessed) + ", told " + string(_s.shared) + " (distorted " + string(_s.distorted) + "), diffused " + string(_s.diffused)
        + ", carried " + string(_s.carried) + ", reactions " + string(_s.reactions));
    con_print("relationships: " + string(npc_rel_total()) + " pairs; carriers on the road: " + string(array_length(_g.carriers))
        + "; chronicle " + string(chron_count()) + " / " + string(global.__chron.cap) + "; rumours heard " + string(rumour_count()));
    con_print("cost: daily hook slice max " + string(round(_g.day_max_us)) + " us, coarse hook max " + string(round(_g.coarse_max_us)) + " us; hash " + mem_hash());
    _g.day_max_us = 0;
    _g.coarse_max_us = 0;
}

function mem_dev__cmd_chron(_args) {
    var _q = chron_query({});
    var _n = min(array_length(_q), max(1, _args.n));
    con_print("chronicle: " + string(chron_count()) + " entries");
    for (var _i = 0; _i < _n; _i++) {
        var _e = _q[_i];
        con_print("  #" + string(_e.entry_id) + " day " + string(_e.at_min div 1440 + 1) + "  [" + _e.type + ", " + string(round(_e.sig * 100)) + "%]  " + chron_text(_e)
            + ((_e.town != "") ? "  (" + _e.town + ")" : ""));
    }
}

function mem_dev__cmd_chron_add(_args) {
    var _T = town_get(_args.town);
    if (_T == undefined) { con_error("no town '" + _args.town + "'"); return; }
    var _id = chron_add(_args.type, chron_region_of(_T), _T.id, "chron.mem.murder", [T(_T.name_key)], 0.6);
    con_ok("entry #" + string(_id) + " added");
}

function mem_dev__cmd_rumours(_args) {
    var _L = rumour_list();
    if (array_length(_L) == 0) { con_print(T("mem.none")); return; }
    for (var _t = 0; _t < array_length(_L); _t++) {
        con_print(_L[_t].town + ":");
        for (var _i = 0; _i < array_length(_L[_t].items); _i++) {
            var _r = _L[_t].items[_i];
            con_print("  " + ((_r.v >= 0) ? "+ " : "- ") + rumour_text(_r) + "  (" + string(_r.c) + "% sure, " + string(_r.h) + " hop(s), told by " + _r.who + ")");
        }
    }
}

function mem_dev__cmd_hear(_args) {
    var _n = rumour_hear(_args.id);
    if (_n == 0) con_print("#" + string(_args.id) + " knows nothing about you");
    else con_ok(string(_n) + " rumour(s) heard");
}

// =====================================================================================
// Selftests
// =====================================================================================

/// @function selftest_register_memory()
function selftest_register_memory() {
    selftest_register("memory.data", memt__data);
    selftest_register("memory.capacity", memt__capacity);
    selftest_register("memory.decay", memt__decay);
    selftest_register("memory.merge", memt__merge);
    selftest_register("memory.affinity", memt__affinity);
    selftest_register("memory.hop_confidence", memt__hops);
    selftest_register("memory.distortion", memt__distortion);
    selftest_register("memory.gossip_rules", memt__gossip_rules);
    selftest_register("memory.relations", memt__relations);
    selftest_register("memory.chronicle", memt__chronicle);
    selftest_register("memory.save_roundtrip", memt__save);
}

/// Takes the real state aside and leaves an empty one.
function memt__begin() {
    var _G = global.__mem;
    var _keep = { by_npc: _G.by_npc, hot: _G.hot, ver: _G.ver, repc: _G.repc, n_entries: _G.n_entries, n_cont: _G.n_cont, rel: _G.rel,
                  rel_n: _G.rel_n, rel_dirty: _G.rel_dirty, rel_all: _G.rel_all_dirty, thr: _G.threat_until, car: global.__gossip.carriers };
    mem__clear();
    _G.rel_all_dirty = false;
    global.__gossip.carriers = [];
    return _keep;
}

function memt__end(_k) {
    var _G = global.__mem;
    _G.by_npc = _k.by_npc; _G.hot = _k.hot; _G.ver = _k.ver; _G.repc = _k.repc; _G.n_entries = _k.n_entries; _G.n_cont = _k.n_cont;
    _G.rel = _k.rel; _G.rel_n = _k.rel_n; _G.rel_dirty = _k.rel_dirty; _G.rel_all_dirty = _k.rel_all; _G.threat_until = _k.thr;
    global.__gossip.carriers = _k.car;
}

/// A throwaway person record with an id, registered for npc_get (never in a town list).
function memt__person(_id, _traits = [], _job = "laborer") {
    var _n = npc__blank("");
    _n.npc_id = _id;
    _n.name = "T" + string(_id);
    _n.traits = _traits;
    _n.job = _job;
    global.__npc.by_id[$ string(_id)] = _n;
    return _n;
}

function memt__unperson(_id) { variable_struct_remove(global.__npc.by_id, string(_id)); }

function memt__data() {
    assert_eq(mem_type_count(), 16, "16 event types (11 of Step 49 + trespass, arson, grave_robbing, summoning of Step 52 + fire of Step 54)");
    var _hl = { murder: 60, family_died: 90, raid_survived: 45, necromancy_seen: 45, help_in_fight: 30, assault: 30, healed: 30, theft: 30, gift: 20, level_milestone: 20, trade_fair: 10 };
    var _ks = variable_struct_get_names(_hl);
    for (var _i = 0; _i < array_length(_ks); _i++) {
        var _r = mem_type(_ks[_i]);
        assert_true(_r != undefined, "type " + _ks[_i]);
        assert_eq(_r.half_life_days, _hl[$ _ks[_i]], "half-life of " + _ks[_i]);
    }
    assert_near(mem_valence_for("necromancy_seen", "imperial"), -0.6, 0.0001, "strict imperial");
    assert_near(mem_valence_for("necromancy_seen", "frontier"), -0.2, 0.0001, "frontier");
    assert_near(mem_valence_for("necromancy_seen", "bandit"), 0.2, 0.0001, "outlaw");
    assert_near(mem_gossip_mult(["gossip"]), 2, 0.0001, "gossip x2");
    assert_near(mem_gossip_mult(["secretive"]), 0.3, 0.0001, "secretive x0.3");
    assert_true(mem_neg_mult(["vengeful"]) < 1 && mem_neg_mult(["forgiving"]) > 1, "vengeful keeps, forgiving lets go");
    assert_eq(npc_rel_effective({ k: NpcRel.FAMILY, s: 80, d: 0 }, 1000), 80, "family does not decay");
    return true;
}

function memt__capacity() {
    var _keep = memt__begin();
    try {
        var _fam = mem_type_index_of("family_died");
        var _gift = mem_type_index_of("gift");
        mem_add(MEMT_A, _fam, 77, -80, 90, 100, true, MEMT_A, 0, 1, 255);
        for (var _i = 0; _i < 40; _i++) mem_add(MEMT_A, _gift, 1000 + _i, 60, 5 + _i, 100, true, MEMT_A, 0, 10 + _i, 255);
        var _C = mem_container(MEMT_A);
        assert_eq(array_length(_C.e), global.__mem.cap, "never above the capacity");
        var _have = false;
        for (var _j = 0; _j < array_length(_C.e); _j++) if (_C.e[_j].t == _fam) _have = true;
        assert_true(_have, "family_died is never evicted");
        var _low = false;
        for (var _k = 0; _k < array_length(_C.e); _k++) if (_C.e[_k].s == 1000) _low = true;
        assert_true(!_low, "the least significant, oldest one left first");
        mem_forget_npc(MEMT_A);
        assert_eq(global.__mem.n_entries, 0, "forgetting frees the count");
    } finally { memt__end(_keep); }
    return true;
}

function memt__decay() {
    var _keep = memt__begin();
    try {
        var _C = mem_container(MEMT_A, true);
        for (var _i = 0; _i < mem_type_count(); _i++) {
            var _hl = mem_type_at(_i).half_life_days;
            var _e = { t: _i, s: 5, v: 50, g: 80, d: 0, c: 100, h: 0, w: 1, f: 0, tw: 255, sw: [] };
            assert_near(mem_effective(_e, _C, 0), 0.8, 0.00001, "fresh " + mem_type_at(_i).id);
            assert_near(mem_effective(_e, _C, _hl), 0.4, 0.00001, "halved after one half-life " + mem_type_at(_i).id);
            assert_near(mem_effective(_e, _C, _hl * 2), 0.2, 0.00001, "quartered after two " + mem_type_at(_i).id);
        }
        var _neg = { t: mem_type_index_of("theft"), s: 5, v: -60, g: 100, d: 0, c: 100, h: 0, w: 1, f: 0, tw: 255, sw: [] };
        var _plain = mem_effective(_neg, _C, 30);
        _C.negm = 0.4;
        assert_true(mem_effective(_neg, _C, 30) > _plain, "a vengeful person remembers a wrong longer");
        _C.negm = 2;
        assert_true(mem_effective(_neg, _C, 30) < _plain, "a forgiving one lets it go sooner");
        var _pos = { t: mem_type_index_of("gift"), s: 5, v: 60, g: 100, d: 0, c: 100, h: 0, w: 1, f: 0, tw: 255, sw: [] };
        _C.negm = 1;
        var _p1 = mem_effective(_pos, _C, 20);
        _C.negm = 0.4;
        assert_near(mem_effective(_pos, _C, 20), _p1, 0.00001, "the trait changes negative memories only");
    } finally { memt__end(_keep); }
    return true;
}

function memt__merge() {
    var _keep = memt__begin();
    try {
        var _t = mem_type_index_of("theft");
        mem_add(MEMT_A, _t, 9, -60, 50, 64, false, MEMT_B, 3, 12, 255);
        mem_add(MEMT_A, _t, 9, -60, 50, 80, false, MEMT_C, 2, 12, 255);
        var _C = mem_container(MEMT_A);
        assert_eq(array_length(_C.e), 1, "the same (type, subject, day) merges");
        assert_eq(_C.e[0].c, 80, "confidence = max");
        assert_eq(_C.e[0].h, 2, "hops = min");
        mem_add(MEMT_A, _t, 9, -60, 50, 100, true, MEMT_A, 0, 12, 255);
        assert_eq(_C.e[0].w, 1, "seeing it yourself upgrades a rumour");
        assert_eq(_C.e[0].h, 0, "and makes it first-hand");
        mem_add(MEMT_A, _t, 9, -60, 50, 100, true, MEMT_A, 0, 13, 255);
        assert_eq(array_length(_C.e), 2, "another day is another memory");
    } finally { memt__end(_keep); }
    return true;
}

function memt__affinity() {
    var _keep = memt__begin();
    var _day = clock_day_index();
    try {
        memt__person(MEMT_A);
        var _g = mem_type_index_of("gift");
        var _m = mem_type_index_of("murder");
        assert_eq(rep_affinity(MEMT_A, 5), 0, "nobody known, no opinion");
        mem_add(MEMT_A, _g, 5, 60, 40, 100, true, MEMT_A, 0, _day, 255);
        assert_eq(rep_affinity(MEMT_A, 5), 24, "valence 0.6 x weight 0.4 x 100");
        mem_add(MEMT_A, _g, 5, 60, 40, 50, false, MEMT_B, 1, _day - 1, 255);
        assert_true(rep_affinity(MEMT_A, 5) > 24, "a second memory adds, and the cache was dirty");
        for (var _i = 0; _i < 6; _i++) mem_add(MEMT_A, _m, 6, -100, 100, 100, true, MEMT_A, 0, _day, 255);
        assert_true(rep_affinity(MEMT_A, 6) >= -100 && rep_affinity(MEMT_A, 6) < 0, "inside -100..100");
        assert_eq(rep_affinity(MEMT_A, 7), 0, "others are untouched");
    } finally { memt__unperson(MEMT_A); memt__end(_keep); }
    return true;
}

function memt__hops() {
    var _e = { t: 0, s: 1, v: 50, g: 80, d: 0, c: 100, h: 0, w: 1, f: 0, tw: 255, sw: [] };
    var _c1 = gossip_copy(_e, GossipDistort.NONE, false, 1);
    assert_eq(_c1.c, 80, "confidence x0.8 at hop 1");
    assert_eq(_c1.h, 1, "hops + 1");
    _e.c = _c1.c; _e.h = _c1.h;
    var _c2 = gossip_copy(_e, GossipDistort.NONE, false, 1);
    assert_eq(_c2.c, 64, "x0.8 again");
    assert_eq(_c2.h, 2, "hop 2");
    assert_eq(gossip_copy(_e, GossipDistort.DROP, false, 1).c, round(64 * 0.7), "dropping detail x0.7");
    assert_eq(gossip_copy(_e, GossipDistort.MISATTRIBUTE, false, 99).s, 99, "misattribute changes the subject");
    assert_eq(gossip_copy(_e, GossipDistort.NONE, true, 1).g, 96, "a bard makes it x1.2 more significant");
    return true;
}

function memt__distortion() {
    var _n = 0, _flips = 0, _cap_bad = 0;
    var _kinds = [0, 0, 0, 0];
    for (var _i = 0; _i < 1000; _i++) {
        var _seed = rng_hash(_i, 77, MEM_SALT);
        var _k = gossip_distort_kind(_seed, 1, 0);
        _kinds[_k] += 1;
        if (_k != GossipDistort.NONE) _n += 1;
        var _src = { t: 0, s: 1, v: ((_i mod 2) == 0) ? 70 : -70, g: 90, d: 0, c: 100, h: 0, w: 1, f: 0, tw: 255, sw: [] };
        var _cp = gossip_copy(_src, _k, false, 2);
        if (sign(_cp.v) != sign(_src.v) || _cp.g > 100 || abs(_cp.v) > 100) _flips += 1;
    }
    assert_true(_n >= 120 && _n <= 180, "12-18% distorted at hop 1, got " + string(_n / 10) + "%");
    assert_eq(_flips, 0, "the valence sign never flips and nothing exceeds 100");
    assert_true(_kinds[GossipDistort.MISATTRIBUTE] > 0 && _kinds[GossipDistort.EXAGGERATE] > 0 && _kinds[GossipDistort.DROP] > 0, "all three kinds occur");
    var _hi = 0;
    for (var _j = 0; _j < 1000; _j++) if (gossip_distort_kind(rng_hash(_j, 78, MEM_SALT), 4, 0) != GossipDistort.NONE) _hi += 1;
    assert_true(_hi > _n, "more distortion at hop 4 than at hop 1");
    var _c = { negm: 1 };
    var _old = { t: 0, s: 1, v: 50, g: 80, d: 0, c: 100, h: 4, w: 0, f: 0, tw: 255, sw: [] };
    assert_true(!gossip_can_share(_old, _c, 0), "a memory 4 hops old is not passed on");
    _old.h = 3;
    assert_true(gossip_can_share(_old, _c, 0), "3 hops can still travel");
    return true;
}

function memt__gossip_rules() {
    var _keep = memt__begin();
    var _now = clock_total();
    var _day = _now div 1440;
    try {
        var _a = memt__person(MEMT_A, ["gossip"], "tavern_bard");
        var _r = [memt__person(MEMT_B), memt__person(MEMT_C), memt__person(MEMT_D), memt__person(MEMT_E)];
        var _g = mem_type_index_of("gift");
        for (var _i = 0; _i < 5; _i++) mem_add(MEMT_A, _g, 20 + _i, 60, 90, 100, true, MEMT_A, 0, _day - _i, 255);
        // a bard with the gossip trait shares with probability min(1, 0.35 x 2 x 3) = 1
        assert_true(gossip_tell(_a, _r[0], _now, true), "the bard tells the first listener");
        var _C = mem_container(MEMT_B);
        assert_eq(array_length(_C.e), 1, "the listener stored one memory");
        assert_eq(_C.e[0].w, 0, "heard, not seen");
        assert_eq(_C.e[0].h, 1, "one hop");
        assert_true(_C.e[0].c == 80 || _C.e[0].c == 56, "confidence 80 (or 56 when detail was dropped)");
        assert_true(gossip_tell(_a, _r[0], _now, true), "the same pair goes on with a DIFFERENT memory");
        assert_eq(array_length(mem_container(MEMT_B).e), 2, "each memory is shared once per pair");
        assert_true(gossip_tell(_a, _r[1], _now, true), "a third telling this hour");
        assert_true(!gossip_tell(_a, _r[2], _now, true), "at most 3 memories an hour: the 4th is refused");
        assert_eq(mem_count(MEMT_D), 0, "and the refused listener heard nothing");
        assert_true(gossip_tell(_a, _r[2], _now + 60, true), "the budget resets an hour later");
    } finally {
        memt__unperson(MEMT_A); memt__unperson(MEMT_B); memt__unperson(MEMT_C); memt__unperson(MEMT_D); memt__unperson(MEMT_E);
        memt__end(_keep);
    }
    return true;
}

function memt__relations() {
    var _keep = memt__begin();
    try {
        memt__person(MEMT_A); memt__person(MEMT_B);
        assert_true(npc_rel_set(MEMT_A, MEMT_B, NpcRel.FAMILY, 80), "a family edge");
        assert_eq(npc_rel_get(MEMT_B, MEMT_A).k, NpcRel.FAMILY, "symmetric");
        assert_eq(npc_rel_total(), 1, "one pair");
        for (var _i = 0; _i < 20; _i++) npc_rel_set(MEMT_A, 910000000 + _i, NpcRel.FRIEND, 10 + _i);
        assert_true(array_length(npc_rel_edges(MEMT_A)) <= 12, "at most 12 edges");
        assert_true(npc_rel_get(MEMT_A, MEMT_B) != undefined, "family stays when the list is full");
        assert_true(npc_rel_get(MEMT_A, 910000000) == undefined, "the weakest was replaced");
        assert_true(npc_rel_get(910000000, MEMT_A) == undefined, "and forgotten on the other side too");
        var _day = clock_day_index();
        var _ed = { k: NpcRel.FRIEND, s: 30, d: _day - 100 };
        assert_eq(npc_rel_effective(_ed, _day), 20, "1 point per 10 days without contact");
        var _riv = { k: NpcRel.RIVAL, s: -5, d: _day - 100 };
        assert_eq(npc_rel_effective(_riv, _day), 0, "a rivalry fades to nothing");
        var _mourn = [];
        memt__person(MEMT_C);
        npc_rel_set(MEMT_C, MEMT_B, NpcRel.FRIEND, 55);
        npc_rel_set(MEMT_D, MEMT_B, NpcRel.RIVAL, -55);
        memt__person(MEMT_D);
        npc_rel_mourners(global.__npc.by_id[$ string(MEMT_B)], _mourn);
        var _ids = [];
        for (var _m = 0; _m < array_length(_mourn); _m++) array_push(_ids, _mourn[_m].npc_id);
        assert_true(array_contains(_ids, MEMT_A) && array_contains(_ids, MEMT_C), "family and friends mourn");
        assert_true(!array_contains(_ids, MEMT_D), "rivals feel nothing");
    } finally {
        memt__unperson(MEMT_A); memt__unperson(MEMT_B); memt__unperson(MEMT_C); memt__unperson(MEMT_D);
        memt__end(_keep);
    }
    return true;
}

function memt__chronicle() {
    var _C = global.__chron;
    var _keep = { ent: _C.ent, next: _C.next, cap: _C.cap, known: _C.known, txt: _C.txt };
    try {
        _C.ent = []; _C.known = []; _C.next = 1; _C.cap = 50; _C.txt = {};
        for (var _i = 0; _i < 10; _i++) chron_add("raid", "r1", "t1", "chron.npc.death", ["Raid victim " + string(_i)], 0.9);
        for (var _j = 0; _j < 120; _j++) chron_add("death", "r2", "t2", "chron.npc.death", ["Villager " + string(_j)], 0.1 + 0.002 * _j);
        assert_true(chron_count() <= 50, "never above the cap");
        assert_eq(array_length(chron_query({ type: "raid" })), 10, "significant entries survive");
        assert_true(array_length(chron_query({ type: "death" })) > 0 && array_length(chron_query({ type: "death" })) <= 40, "ordinary ones made room");
        var _newest = chron_query({})[0];
        assert_eq(_newest.entry_id, 130, "newest first");
        assert_eq(array_length(chron_query({ region: "r1" })), 10, "filter by region");
        assert_eq(array_length(chron_query({ town: "t2", min_sig: 0.3 })), 22, "min significance filters (the 22 weightiest deaths are kept: 0.298 rounds to 0.30)");
        assert_true(array_length(chron_query({ text: "raid victim 3" })) == 1, "text search on the rendered sentence");
        assert_true(array_length(chron_query({ text: "RAID" })) >= 10, "case-insensitive, matches the type label too");
        var _old = chron_add("selftest", "", "", "chron.npc.death", ["legacy"], 3);
        assert_near(chron_find(_old).sig, 0.6, 0.0001, "the old 1-5 scale is read as /5");
        var _doc = json_parse(json_stringify(chron__save()));
        var _n = chron_count();
        chron__load(_doc, {});
        assert_eq(chron_count(), _n, "survives a save");
        assert_eq(chron_get(_n - 1).entry_id, _old, "in order");
        var _mig = chron__migrate({ format: 1, next: 3, entries: [{ entry_id: 2, at_min: 5, type: "death", region: "", town: "x", key: "chron.npc.death", args: ["A"], sig: 3 }] }, 1, {});
        assert_near(_mig.entries[0][7], 0.6, 0.0001, "a version 1 entry moves to the 0..1 scale");
    } finally {
        _C.ent = _keep.ent; _C.next = _keep.next; _C.cap = _keep.cap; _C.known = _keep.known; _C.txt = _keep.txt;
    }
    return true;
}

function memt__save() {
    var _keep = memt__begin();
    try {
        memt__person(MEMT_A); memt__person(MEMT_B);
        var _t = mem_type_index_of("murder");
        mem_add(MEMT_A, _t, 5, -100, 100, 100, true, MEMT_A, 0, 40, 3);
        var _e = mem_add(MEMT_A, mem_type_index_of("gift"), 0, 60, 40, 64, false, MEMT_B, 2, 41, MEM_NO_TOWN);
        array_push(_e.sw, MEMT_B);
        mem_add(MEMT_B, _t, 5, -100, 100, 80, false, MEMT_A, 1, 40, 3);
        mem_container(MEMT_A).sh_h = 1234;
        mem_container(MEMT_A).sh_n = 2;
        npc_rel_set(MEMT_A, MEMT_B, NpcRel.FAMILY, 80);
        npc_rel_set(MEMT_A, 910000001, NpcRel.RIVAL, -33);
        var _before = mem_hash();
        var _buf = mem_pack();
        var _size = buffer_tell(_buf);
        mem__clear();
        assert_true(mem_hash() != _before, "the state really was emptied");
        mem_unpack(_buf);
        buffer_delete(_buf);
        assert_eq(mem_hash(), _before, "the same hash after a round trip");
        assert_eq(mem_count(MEMT_A), 2, "both memories came back");
        var _c = mem_container(MEMT_A);
        assert_eq(_c.sh_h, 1234, "the hourly budget came back");
        assert_eq(_c.sh_n, 2, "and its count");
        assert_true(array_contains(_c.e[1].sw, MEMT_B), "who was told came back");
        assert_eq(npc_rel_get(MEMT_B, MEMT_A).s, 80, "edges came back");
        assert_eq(npc_rel_get(MEMT_A, 910000001).s, -33, "negative strength too");
        assert_true(_size < 200, "compact: " + string(_size) + " bytes for 3 memories and 2 pairs");
    } finally { memt__unperson(MEMT_A); memt__unperson(MEMT_B); memt__end(_keep); }
    return true;
}
