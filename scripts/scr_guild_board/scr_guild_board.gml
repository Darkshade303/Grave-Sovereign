// scr_guild_board (IDE folder Quests) — Step 56: guild halls, the quest source contract, postings per hall, board rows,
// filters and sorting, accepting / abandoning, the turn-in desk and the rank trials. Docs: docs/systems/guild.md.
//
// QUEST SOURCE CONTRACT ("postings for hall H on day D"): guild_board_postings(hall_id, day) refreshes the hall lazily for
// the days that passed (cap 14) and returns its posting records. Each (hall, day) draws from its own generator seeded by
// rng_hash(world seed, hash(hall id), day), never from a shared stream, so boards do not depend on visit order. The
// authored source (guild_source_candidates) offers the `type: guild` quests of data/quests/guild.json whose target exists
// near the hall. Step 57 adds the generator (scr_quest_gen): each day a hall first takes its generated postings (up to
// its cap: outpost 4, branch 8, HQ 14), then each free slot takes an authored quest with a 30 % chance.
// Posting record (saved, ids only): {pid, q (quest id), hall, zone, dest, day, exp (day), st, inst} + the Step 57 fields of
// generated postings (scr_quest_gen header); st = open | taken | done | failed | expired | abandoned | cancelled |
// taken_by_npc (Step 57 part B). Rank, risk, crowns, level and deadline of any posting: quest_gen_pg(P).

// =====================================================================================
// Halls
// =====================================================================================

/// @function guild_hall_type_for(tier, is_hq)
/// @description Pure: "" below tier 2 (planned), outpost at tier 2, branch at tier >= 3, hq for the HQ town.
/// @returns {String}
function guild_hall_type_for(_tier, _hq) {
    var _H = global.__guild.HL;
    if (_tier < data_get(_H, "outpost_tier", 2)) return "";
    if (_hq) return "hq";
    return (_tier >= data_get(_H, "branch_tier", 3)) ? "branch" : "outpost";
}

/// @function guild_hq_town()
/// @returns {String} guild.json `hq_town`, else the non-capital city (start tier 4) nearest the map centre
function guild_hq_town() {
    var _G = global.__guild;
    var _id = data_get(_G.HL, "hq_town", "");
    if (_id != "" && town_get(_id) != undefined) return _id;
    var _best = "", _bd = infinity;
    var _ids = town_ids();
    var _c = WORLD_TILES / 2;
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _T = town_get(_ids[_i]);
        if (_T.start_tier != 4 || array_contains(data_get(_G.HL, "no_hall_cultures", []), _T.culture)) continue;
        var _d = point_distance(_T.plan.centre[0], _T.plan.centre[1], _c, _c);
        if (_d < _bd) { _bd = _d; _best = _T.id; }
    }
    return _best;
}

/// @function guild_halls_rebuild()
/// @description One hall per non-outlaw town that can reach tier 2: built now (tier >= 2 and its guild plot standing) or planned.
function guild_halls_rebuild() {
    var _G = global.__guild;
    _G.halls = [];
    _G.hall_by = {};
    _G.halls_dirty = false;
    if (!variable_global_exists("__town") || global.__town == undefined) return;
    _G.hq = guild_hq_town();
    var _ids = town_ids();
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _T = town_get(_ids[_i]);
        if (_T == undefined || array_contains(data_get(_G.HL, "no_hall_cultures", []), _T.culture)) continue;
        if (_T.max_tier < data_get(_G.HL, "outpost_tier", 2)) continue;
        var _H = { id: _T.id, town: _T.id, type: "", built: false, closed: "", plot: -1, tx: _T.plan.centre[0], ty: _T.plan.centre[1],
                   x0: _T.plan.centre[0] - 5, y0: _T.plan.centre[1] - 5, x1: _T.plan.centre[0] + 5, y1: _T.plan.centre[1] + 5, hq: (_T.id == _G.hq) };
        for (var _p = 0; _p < array_length(_T.plots); _p++) {
            var _d = _T.plots[_p].def;
            var _pt = data_get(_d, "type", "");
            if (_pt != "guild_hall" && _pt != "guild_hq") continue;     // the HQ town's hall plot is a guild_hq (tier 4 front)
            _H.plot = _p;
            _H.tx = _d.door[0]; _H.ty = _d.door[1];
            _H.x0 = _d.pos[0]; _H.y0 = _d.pos[1]; _H.x1 = _d.pos[0] + _d.w - 1; _H.y1 = _d.pos[1] + _d.h - 1;
            break;
        }
        _H.type = guild_hall_type_for(_T.tier, _H.hq);
        _H.built = (_H.type != "");
        if (_H.built && _H.plot >= 0) {
            var _P = _T.plots[_H.plot];
            var _min = data_get(_P.def, "min_tier", 3);
            if (_P.state == PlotState.BURNT || _P.state == PlotState.RUINED) { _H.built = false; _H.closed = "destroyed"; }
            else if (_T.tier >= _min && _P.state != PlotState.BUILT && _P.state != PlotState.DAMAGED) { _H.built = false; _H.closed = "building"; }
        }
        if (_T.tier < data_get(_G.HL, "outpost_tier", 2)) _H.closed = "planned";
        _G.hall_by[$ _H.id] = array_length(_G.halls);
        array_push(_G.halls, _H);
    }
    if (variable_struct_exists(_G, "pres")) _G.pres.dirty = true;       // part B: the hall interactables follow
}

/// @function guild_halls()
/// @returns {Array<Struct>} Every hall (built and planned), shared: read only
function guild_halls() {
    var _G = global.__guild;
    if (_G.halls_dirty) guild_halls_rebuild();
    return _G.halls;
}

/// @function guild_hall(id)
/// @returns {Struct|Undefined} {id, town, type, built, closed, plot, tx, ty, x0..y1, hq}
function guild_hall(_id) {
    var _G = global.__guild;
    if (_G.halls_dirty) guild_halls_rebuild();
    var _i = _G.hall_by[$ string(_id)];
    return (_i == undefined) ? undefined : _G.halls[_i];
}

/// @function guild_hall_nearest(tx, ty, [built_only])
/// @returns {Struct|Undefined}
function guild_hall_nearest(_tx, _ty, _built = true) {
    var _L = guild_halls();
    var _best = undefined, _bd = infinity;
    for (var _i = 0; _i < array_length(_L); _i++) {
        if (_built && !_L[_i].built) continue;
        var _d = point_distance(_tx, _ty, _L[_i].tx, _L[_i].ty);
        if (_d < _bd) { _bd = _d; _best = _L[_i]; }
    }
    return _best;
}

/// @function guild_hall_at(px, py, map_id)
/// @returns {Struct|Undefined} The built hall whose plot covers the position (overworld), or the HQ hall on the Great Hall map
function guild_hall_at(_px, _py, _map) {
    if (_map == GUILD_HQ_MAP) { var _hq = guild_hall(global.__guild.hq); return (_hq != undefined && _hq.built) ? _hq : undefined; }
    if (_map != WMAPS_OVERWORLD) return undefined;
    var _tx = floor(_px / TILE), _ty = floor(_py / TILE);
    var _L = guild_halls();
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _H = _L[_i];
        if (_H.built && _tx >= _H.x0 && _tx <= _H.x1 && _ty >= _H.y0 && _ty <= _H.y1) return _H;
    }
    return undefined;
}

/// @function guild_hall_of_hero()
/// @returns {Struct|Undefined} The hall the hero stands in
function guild_hall_of_hero() {
    var _h = actor_player_hero();
    return (_h == undefined) ? undefined : guild_hall_at(_h.pos_x, _h.pos_y, _h.map_id);
}

/// @function guild_hall_name(hall)
/// @returns {Real}
function guild_hall_name(_H) {
    var _T = town_get(_H.town);
    return ((_T == undefined) ? _H.town : T(_T.name_key)) + " " + T("guild.hall." + ((_H.type == "") ? "planned" : _H.type));
}

// =====================================================================================
// The stubbed quest source
// =====================================================================================

/// Families (monsters.json `family`) each spawn zone can hold, built once from Step 21's zone candidates.
function guild__zone_families() {
    var _G = global.__guild;
    if (_G.zfam != undefined) return _G.zfam;
    var _Z = spawn_zones();
    if (_Z == undefined) return [];
    _G.zfam = array_create(array_length(_Z), undefined);
    for (var _i = 0; _i < array_length(_Z); _i++) {
        var _f = {};
        for (var _c = 0; _c < array_length(_Z[_i].cand); _c++) {
            var _row = data_row("monsters", _Z[_i].cand[_c].id);
            if (_row != undefined) _f[$ data_get(_row, "family", "")] = true;
        }
        _G.zfam[_i] = _f;
    }
    return _G.zfam;
}

/// @function guild_target_zones(qdef, tx, ty, max_tiles)
/// @description Spawn zones (indices into spawn_zones()) within reach that hold the quest's family in its level band.
/// @returns {Array<Real>}
function guild_target_zones(_d, _tx, _ty, _max) {
    var _out = [];
    var _Z = spawn_zones();
    var _F = guild__zone_families();
    if (_Z == undefined) return _out;
    var _t = _d.guild.target;
    var _fam = data_get(_t, "family", "");
    var _lv = data_get(_t, "levels", [1, 100]);
    for (var _i = 0; _i < array_length(_Z); _i++) {
        var _z = _Z[_i];
        if (_z.hi < _lv[0] || _z.lo > _lv[1]) continue;
        if (_fam != "" && !(_F[_i][$ _fam] ?? false)) continue;
        if (_max > 0 && point_distance(_tx, _ty, _z.x / TILE, _z.y / TILE) > _max) continue;
        array_push(_out, _i);
    }
    return _out;
}

/// @function guild_source_candidates(hall_id)
/// @description The stub source: [{q, zones [ix], dests [hall ids]}] for the authored guild quests (not trials) this hall
///              may post (rank list per hall type, a target zone near it). A hidden quest is logged once.
/// @returns {Array<Struct>}
function guild_source_candidates(_hid) {
    var _G = global.__guild;
    var _c = _G.cand[$ _hid];
    if (_c != undefined) return _c;
    _c = [];
    var _H = guild_hall(_hid);
    if (_H == undefined || _H.type == "" || spawn_zones() == undefined) return _c;     // no world yet: not cached
    var _ranks = data_get(data_get(_G.HL, "ranks", {}), _H.type, []);
    var _reach = data_get(_G.HL, "zone_reach_tiles", 400);
    var _ids = quest_def_ids();
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _d = quest_def(_ids[_i]);
        if (_d.qtype != "guild" || !is_struct(_d[$ "guild"]) || _d.guild.trial || !array_contains(_ranks, _d.guild.rank)) continue;
        var _e = { q: _d.qid, zones: [], dests: [] };
        if (data_get(_d.guild.target, "deliver", false)) {
            var _L = guild_halls();
            var _dr = data_get(_G.HL, "deliver_reach_tiles", 450);
            for (var _h = 0; _h < array_length(_L); _h++) {
                if (_L[_h].id == _hid || !_L[_h].built) continue;
                if (point_distance(_H.tx, _H.ty, _L[_h].tx, _L[_h].ty) <= _dr) array_push(_e.dests, _L[_h].id);
            }
            if (array_length(_e.dests) == 0) { guild__hidden_once(_d.qid, _hid, "no other hall in reach"); continue; }
        } else {
            _e.zones = guild_target_zones(_d, _H.tx, _H.ty, _reach);
            if (array_length(_e.zones) == 0) { guild__hidden_once(_d.qid, _hid, "no matching spawn zone"); continue; }
        }
        array_push(_c, _e);
    }
    _G.cand[$ _hid] = _c;
    return _c;
}

function guild__hidden_once(_qid, _hid, _why) {
    var _G = global.__guild;
    if (_G.hidden_logged[$ _qid] ?? false) return;
    _G.hidden_logged[$ _qid] = true;
    log_info("guild", "quest " + _qid + " hidden at " + _hid + " (" + _why + "); logged once");
}

// =====================================================================================
// Postings
// =====================================================================================

/// The seed of one (hall, day) generator (Step 02 hash helper).
/// @function guild_board_seed(hid, day)
/// @returns {Real}
function guild_board_seed(_hid, _day) { return rng_hash(sim_seed(), rng_string_hash(_hid), _day); }

/// @function guild_board_slots(hall)
/// @returns {Real}
function guild_board_slots(_H) { return data_get(data_get(global.__guild.HL, "slots", {}), _H.type, 0); }

function guild__board(_hid) {
    var _S = global.__guild.st;
    var _B = _S.boards[$ _hid];
    if (_B == undefined) { _B = { last: -1, list: [] }; _S.boards[$ _hid] = _B; }
    return _B;
}

/// @function guild_board_refresh(hall_id, [day])
/// @description Lazy refresh for the elapsed days (cap 14): expiry, then the open slots are filled from that day's generator.
///              A closed hall's open postings expire. Returns how many postings were made.
/// @returns {Real}
function guild_board_refresh(_hid, _today = -1) {
    var _G = global.__guild;
    if (_today < 0) _today = guild_today();
    var _H = guild_hall(_hid);
    if (_H == undefined) return 0;
    var _B = guild__board(_hid);
    if (_B.last >= _today) return 0;
    var _made = 0;
    if (!_H.built) {
        for (var _i = 0; _i < array_length(_B.list); _i++) {
            var _Pc = _B.list[_i];
            if (quest_gen_is(_Pc) && (_Pc.st == "open" || _Pc.st == "taken")) quest_post_cancel(_Pc, "hall_closed");     // Step 57: escrow refunded
            else if (_Pc.st == "open") _Pc.st = "expired";
        }
        _B.last = _today;
        return 0;
    }
    var _from = (_B.last < 0) ? _today : max(_B.last + 1, _today - data_get(_G.HL, "refresh_cap_days", 14) + 1);
    for (var _d = _from; _d <= _today; _d++) {
        for (var _i = array_length(_B.list) - 1; _i >= 0; _i--) {
            var _P = _B.list[_i];
            if (_P.st == "open" && _P.exp <= _d) { if (quest_gen_is(_P)) quest_post_expire(_P, _d); else _P.st = "expired"; }
            if (_P.st != "open" && _P.st != "taken" && _P.st != "taken_by_npc" && _P.exp < _d - 2) {
                if (quest_gen_is(_P) && _P.inst != "" && _P.st != "done") quest_purge(_P.inst);   // Step 57: expired instances are purged
                array_delete(_B.list, _i, 1);                                                    // keep the save small
            }
        }
        _made += guild__fill(_H, _B, _d, _d == _today);
    }
    _B.last = _today;
    return _made;
}

/// Fills the open slots of one board for one day: Step 57's generated postings first (only for today: the signals are
/// today's), then authored quests, each free slot with settings.authored_fill_chance (30 %).
function guild__fill(_H, _B, _day, _gen = true) {
    var _G = global.__guild, _S = _G.st;
    var _made = 0;
    if (_gen && quest_gen_ready() && !_G.dry && _day == guild_today()) _made += quest_gen_fill(_H, _B, _day).made;   // never in isolated selftests
    var _free = guild_board_slots(_H);
    for (var _i = 0; _i < array_length(_B.list); _i++) if (_B.list[_i].st == "open" || _B.list[_i].st == "taken_by_npc") _free -= 1;
    if (_free <= 0) return _made;
    var _cand = guild_source_candidates(_H.id);
    if (array_length(_cand) == 0) return _made;
    var _r = rng_stream_create("guild_board", guild_board_seed(_H.id, _day));
    var _fill = quest_gen_ready() ? data_get(quest_gen_settings(), "authored_fill_chance", 0.3) : 1;
    var _wt = data_get(_G.HL, "rank_weight", {});
    var _life = data_get(_G.HL, "lifespan_days", [7, 14]);
    var _pool = [], _w = [];
    for (var _c = 0; _c < array_length(_cand); _c++) {
        var _open = false;
        for (var _i = 0; _i < array_length(_B.list); _i++) if (_B.list[_i].q == _cand[_c].q && _B.list[_i].st == "open") _open = true;
        if (_open) continue;
        array_push(_pool, _cand[_c]);
        array_push(_w, _wt[$ quest_def(_cand[_c].q).guild.rank] ?? 1);
    }
    var _slots = _free;
    _free = 0;
    for (var _s = 0; _s < _slots; _s++) if (_fill >= 1 || rng_chance(_r, _fill)) _free += 1;
    while (_free > 0 && array_length(_pool) > 0) {
        var _k = rng_pick_weighted(_r, _w);
        if (_k < 0) break;
        var _e = _pool[_k];
        array_delete(_pool, _k, 1);
        array_delete(_w, _k, 1);
        var _P = { pid: _S.next_pid, q: _e.q, hall: _H.id, zone: "", dest: "", day: _day,
                   exp: _day + rng_int(_r, _life[0], _life[1]), st: "open", inst: "", gen: "", esc: 0 };
        if (array_length(_e.dests) > 0) _P.dest = rng_pick(_r, _e.dests);
        else _P.zone = spawn_zones()[rng_pick(_r, _e.zones)].id;
        _S.next_pid += 1;
        array_push(_B.list, _P);
        _free -= 1;
        _made += 1;
        _G.stats.posted += 1;
        guild__emit("guild_quest_posted", { pid: _P.pid, quest: _P.q, hall: _H.id });
    }
    return _made;
}

/// @function guild_board_postings(hall_id, [day])
/// @description THE source contract: refresh, then every posting of the hall (shared: read only).
/// @returns {Array<Struct>}
function guild_board_postings(_hid, _day = -1) {
    guild_board_refresh(_hid, _day);
    return guild__board(_hid).list;
}

/// @function guild_posting(pid)
/// @returns {Struct|Undefined}
function guild_posting(_pid) {
    var _S = global.__guild.st;
    var _keys = variable_struct_get_names(_S.boards);
    for (var _h = 0; _h < array_length(_keys); _h++) {
        var _L = _S.boards[$ _keys[_h]].list;
        for (var _i = 0; _i < array_length(_L); _i++) if (_L[_i].pid == _pid) return _L[_i];
    }
    return undefined;
}

/// @function guild_active_postings()
/// @returns {Array<Struct>} Taken postings (the hero's running guild quests), oldest first
function guild_active_postings() {
    var _out = [];
    var _S = global.__guild.st;
    var _keys = variable_struct_get_names(_S.boards);
    array_sort(_keys, true);
    for (var _h = 0; _h < array_length(_keys); _h++) {
        var _L = _S.boards[$ _keys[_h]].list;
        for (var _i = 0; _i < array_length(_L); _i++) if (_L[_i].st == "taken") array_push(_out, _L[_i]);
    }
    array_sort(_out, function(_a, _b) { return _a.pid - _b.pid; });
    return _out;
}

function guild__drop_unknown_postings() {
    var _S = global.__guild.st;
    var _n = 0;
    var _keys = variable_struct_get_names(_S.boards);
    for (var _h = 0; _h < array_length(_keys); _h++) {
        var _L = _S.boards[$ _keys[_h]].list;
        for (var _i = array_length(_L) - 1; _i >= 0; _i--) if (quest_def(_L[_i].q) == undefined) { array_delete(_L, _i, 1); _n += 1; }
    }
    return _n;
}

/// Where a posting sends the hero (tiles).
/// @function guild_posting_target(P, out)
/// @returns {Array}
function guild_posting_target(_P, _out) {
    _out[0] = -1; _out[1] = -1;
    if (_P.dest != "") {
        var _H = guild_hall(_P.dest);
        if (_H != undefined) { _out[0] = _H.tx; _out[1] = _H.ty; }
        return _out;
    }
    var _Z = spawn_zones();
    if (_Z == undefined) return _out;
    for (var _i = 0; _i < array_length(_Z); _i++) if (_Z[_i].id == _P.zone) { _out[0] = _Z[_i].x / TILE; _out[1] = _Z[_i].y / TILE; break; }
    return _out;
}

/// @function guild_posting_place(posting)
/// @returns {String} The region / town name the text shows as {place}
function guild_posting_place(_P) {
    var _t = guild_posting_target(_P, [0, 0]);
    if (_t[0] < 0 || !world_loaded()) return "?";
    var _r = world_region(world_region_at(_t[0], _t[1]));
    return (_r == undefined) ? "?" : T(_r.name_key);
}

/// @function guild_posting_view(posting)
/// @description A board row: {pid, q, name, rank, rank_ix, kind, tiles, minutes, crowns, days, state, why, warn, n, gen,
///              rpt (repeat pay multiplier of the next completion), reason (why it was posted), payer (who pays)}.
/// @returns {Struct}
function guild_posting_view(_P) {
    var _G = global.__guild;
    var _d = quest_def(_P.q);
    var _g = quest_gen_pg(_P);
    var _H = guild_hall(_P.hall);
    var _t = guild_posting_target(_P, [0, 0]);
    var _tiles = (_H == undefined || _t[0] < 0) ? 0 : round(point_distance(_H.tx, _H.ty, _t[0], _t[1]) * data_get(_G.HL, "distance_mult", 1.25));
    var _chk = guild_accept_check(_P);
    var _gen = quest_gen_is(_P);
    var _payer = "";
    if (_gen) _payer = T(_P.wrap ? "questgen.board.request" : "questgen.board.funded", { town: quest_sig__town_name(_P.town) });
    return { pid: _P.pid, q: _P.q, name: dlg_text(_d.name, guild__params(_P)), rank: _g.rank, rank_ix: guild_rank_index(_g.rank),
             kind: _g.kind, tiles: _tiles, minutes: max(1, round(_tiles / max(1, data_get(_G.HL, "walk_tiles_per_s", 5)) / 60)),
             crowns: _g.crowns, days: max(0, _P.exp - guild_today()), state: _P.st, why: _chk.why, warn: _chk.warn, n: _chk.n,
             gen: _gen ? _P.gen : "", rpt: quest_gen_posting_mult(_P), reason: _gen ? quest_gen_why_text(_P) : "", payer: _payer };
}

// =====================================================================================
// Filters and sorting (pure over view rows)
// =====================================================================================

/// @function guild_board_filter_new()
/// @returns {Struct} Default filter: rank own -1 .. own +1, any type, any distance, any reward, no text
function guild_board_filter_new() {
    var _own = guild_registered() ? guild_rank() : 0;
    return { rank_lo: max(0, _own - 1), rank_hi: min(guild_rank_count() - 1, _own + 1), kind: "", max_tiles: -1, min_reward: 0, text: "", sort: "rank" };
}

/// @function guild_board_filter(rows, filter)
/// @description Pure: rows that pass the rank range, type, distance (100 / 250 / any = -1), minimum reward and text search.
/// @returns {Array<Struct>}
function guild_board_filter(_rows, _f) {
    var _out = [];
    var _txt = string_lower(_f.text);
    for (var _i = 0; _i < array_length(_rows); _i++) {
        var _r = _rows[_i];
        if (_r.rank_ix < _f.rank_lo || _r.rank_ix > _f.rank_hi) continue;
        if (_f.kind != "" && _r.kind != _f.kind) continue;
        if (_f.max_tiles >= 0 && _r.tiles > _f.max_tiles) continue;
        if (_r.crowns < _f.min_reward) continue;
        if (_txt != "" && string_pos(_txt, string_lower(_r.name)) == 0) continue;
        array_push(_out, _r);
    }
    guild_board_sort(_out, _f.sort);
    return _out;
}

/// @function guild_board_sort(rows, key)
/// @description Pure, stable by pid: "rank", "distance", "reward", "days".
/// @returns {Array}
function guild_board_sort(_rows, _key) {
    switch (_key) {
        case "distance": array_sort(_rows, function(_a, _b) { return (_a.tiles != _b.tiles) ? _a.tiles - _b.tiles : _a.pid - _b.pid; }); break;
        case "reward": array_sort(_rows, function(_a, _b) { return (_a.crowns != _b.crowns) ? _b.crowns - _a.crowns : _a.pid - _b.pid; }); break;
        case "days": array_sort(_rows, function(_a, _b) { return (_a.days != _b.days) ? _a.days - _b.days : _a.pid - _b.pid; }); break;
        default: array_sort(_rows, function(_a, _b) { return (_a.rank_ix != _b.rank_ix) ? _a.rank_ix - _b.rank_ix : _a.pid - _b.pid; });
    }
    return _rows;
}

// =====================================================================================
// Accept / abandon / turn in
// =====================================================================================

function guild__params(_P) {
    var _dn = "";
    if (_P.dest != "") { var _T = town_get(_P.dest); _dn = (_T == undefined) ? _P.dest : T(_T.name_key); }
    var _out = { hall: _P.hall, zone: (_P.zone != "") ? _P.zone : "none", place: guild_posting_place(_P), dest: (_P.dest != "") ? _P.dest : "none", dest_name: _dn };
    return quest_gen_params(_P, _out);                           // Step 57: pid, town_name and the template's own params
}

/// @function guild_accept_check(posting, [ignore_hours])
/// @returns {Struct} {why ("" = allowed, else guild.why.<key>), warn (above own rank), n}
function guild_accept_check(_P, _ignore_hours = false) {
    var _G = global.__guild, _S = _G.st;
    var _res = { why: "", warn: false, n: 0 };
    var _qr = guild_rank_index(quest_gen_pg(_P).rank);
    if (_P.st != "open") { _res.why = (_P.st == "taken_by_npc") ? "taken" : "taken"; return _res; }
    var _ra = guild_rank_allows(_qr, _S.rank, guild_on_probation());
    if (_ra == "needs_rank") { _res.why = "needs_rank"; _res.n = guild_rank_id(_qr - data_get(_G.AC, "above_own", 1)); return _res; }
    if (!_S.reg) { _res.why = "not_registered"; return _res; }
    if (_ra == "probation") { _res.why = "probation"; return _res; }
    if (guild_quest_locked(_P.q)) { _res.why = "locked"; return _res; }
    var _max = guild_max_active(_S.rank);
    if (array_length(guild_active_postings()) >= _max) { _res.why = "max_active"; _res.n = _max; return _res; }
    var _H = guild_hall(_P.hall);
    if (_H == undefined || !_H.built) { _res.why = "no_hall"; return _res; }
    if (!_ignore_hours && !guild_open_now()) { _res.why = "closed"; return _res; }
    _res.warn = (_ra == "warn");
    return _res;
}

/// @function guild_accept(pid, [ignore_hours])
/// @description Instantiates the template quest with the posting's params, a deadline in game days, and starts it.
/// @returns {String} "" or the why key
function guild_accept(_pid, _ignore_hours = false) {
    var _G = global.__guild, _S = _G.st;
    var _P = guild_posting(_pid);
    if (_P == undefined) return "taken";
    var _chk = guild_accept_check(_P, _ignore_hours);
    if (_chk.why != "") return _chk.why;
    var _d = quest_def(_P.q);
    var _hours = _d.guild.deadline_days * 24;
    if (quest_gen_is(_P)) _hours = max(1, ceil((_P.exp * CLOCK_DAY - clock_total()) / 60));    // Step 57: the posting's own deadline
    var _inst = quest_instantiate(_P.q, guild__params(_P), _hours);
    if (_inst == "" || !quest_start(_inst)) { log_warn("guild", "accept: could not start " + _P.q); return "taken"; }
    quest_track(_inst, true, true);                 // the player picked it: show it, even over an older side quest
    _P.st = "taken";
    _P.inst = _inst;
    _P[$ "taken_at"] = clock_total();
    _S.by_inst[$ _inst] = _P.pid;
    _G.stats.accepted += 1;
    if (_chk.warn) ui_toast(T("guild.msg.warn_above"), "warn", 5);
    ui_toast(T("guild.msg.accepted", { name: quest_title(_inst) }), "good", 5);
    guild__emit("guild_quest_accepted", { pid: _P.pid, quest: _P.q, inst: _inst, hall: _P.hall });
    return "";
}

/// @function guild_abandon(pid)
/// @description Through Step 39's quest_abandon; the penalty is applied by the quest_abandoned listener.
/// @returns {String} "" or a why key
function guild_abandon(_pid) {
    var _P = guild_posting(_pid);
    if (_P == undefined || _P.st != "taken") return "not_ready";
    return quest_abandon(_P.inst) ? "" : "not_ready";
}

/// The quest of a taken posting ended without the desk: failed (timeout, death...) or abandoned.
function guild__posting_closed(_P, _st, _reason) {
    var _G = global.__guild;
    var _d = quest_def(_P.q);
    _P.st = _st;
    variable_struct_remove(_G.st.by_inst, _P.inst);
    if (_d == undefined) return;
    if (_d.guild.trial) { guild_trial_failed(_P); return; }
    var _kind = (_st == "abandoned") ? "abandon" : "fail";
    var _pts = guild__penalise(quest_gen_is(_P) ? { qid: _d.qid, guild: quest_gen_pg(_P) } : _d, _kind);
    var _name = quest_title(_P.inst);
    if (_kind == "abandon") {
        _G.stats.abandoned += 1;
        ui_toast(T("guild.msg.abandoned", { name: _name, points: _pts }), "bad", 6);
        guild__emit("guild_quest_abandoned", { pid: _P.pid, quest: _P.q, points: _pts });
    } else {
        _G.stats.failed += 1;
        ui_toast(T("guild.msg.failed", { name: _name, points: _pts }), "bad", 6);
        guild__emit("guild_quest_failed", { pid: _P.pid, quest: _P.q, points: _pts, reason: _reason });
    }
    if (quest_gen_is(_P)) quest_post_hero_closed(_P, _st);      // Step 57: back on the board, or the final expiry
}

/// @function guild_posting_by_inst(inst)
/// @returns {Struct|Undefined} The posting a running quest instance was taken from
function guild_posting_by_inst(_inst) {
    if (!guild_ready()) return undefined;
    var _pid = global.__guild.st.by_inst[$ _inst];
    return (_pid == undefined) ? undefined : guild_posting(_pid);
}

/// @function guild_turn_in_place(inst, tx, ty)
/// @description Where a ready guild quest goes back (map pin, "Show on map"): its own hall when it must go there
///              (turn_in_hall "origin"), else the built hall nearest to tile (tx, ty).
/// @returns {Struct|Undefined} {map, x, y (tiles)}
function guild_turn_in_place(_inst, _tx, _ty) {
    var _pid = global.__guild.st.by_inst[$ _inst];
    var _P = (_pid == undefined) ? undefined : guild_posting(_pid);
    if (_P == undefined) return undefined;
    var _d = quest_def(_P.q);
    var _H = guild_hall(_P.hall);
    if (_d == undefined || _d.guild.turn_in_hall != "origin" || _H == undefined || !_H.built) _H = guild_hall_nearest(_tx, _ty);
    return (_H == undefined) ? undefined : { map: WMAPS_OVERWORLD, x: _H.tx, y: _H.ty };
}

/// @function guild_turn_in_check(pid, hall_id)
/// @returns {String} "" when the desk can take it, else the why key
function guild_turn_in_check(_pid, _hid) {
    var _P = guild_posting(_pid);
    if (_P == undefined || _P.st != "taken") return "not_ready";
    var _d = quest_def(_P.q);
    var _H = guild_hall(_hid);
    if (_H == undefined || !_H.built) return "no_hall";
    if (_d.guild.turn_in_hall == "origin" && _P.hall != _hid) return "wrong_hall";
    if (!quest_is_ready(_P.inst)) return "not_ready";
    var _take = _d.guild.take;
    for (var _i = 0; _i < array_length(_take); _i++) if (inv_count_def(inv_backpack(), _take[_i].item) < _take[_i].count) return "missing_items";
    return "";
}

/// @function guild_turn_in(pid, hall_id)
/// @description The desk: takes the items, completes the quest (its XP effects), pays crowns, points (rule 1 modifiers),
///              items and standing; a trial promotes.
/// @returns {String} "" or the why key
function guild_turn_in(_pid, _hid) {
    var _G = global.__guild, _S = _G.st;
    var _why = guild_turn_in_check(_pid, _hid);
    if (_why != "") return _why;
    var _P = guild_posting(_pid);
    var _d = quest_def(_P.q);
    var _g = quest_gen_pg(_P);
    var _gen = quest_gen_is(_P);
    var _mult = quest_gen_posting_mult(_P);                      // Step 57: repeat x1.0 / 0.7 / 0.5 / 0.35 / 0.25
    for (var _i = 0; _i < array_length(_g.take); _i++) inv_remove_def(inv_backpack(), _g.take[_i].item, _g.take[_i].count);
    var _rec = quest_get(_P.inst);
    var _dl = _g.deadline_days * CLOCK_DAY;
    var _early = (_rec != undefined && _rec.expires_at >= 0 && _dl > 0) && ((_rec.expires_at - clock_total()) >= data_get(_G.P, "early_frac", 0.5) * _dl);
    var _name = quest_title(_P.inst);
    variable_struct_remove(_S.by_inst, _P.inst);
    quest_complete(_P.inst);
    _P.st = "done";
    if (_g.trial) { guild_scan(_hid, "trial"); guild_trial_passed(_P); return ""; }
    var _h = actor_player_hero();
    var _qr = guild_rank_index(_g.rank);
    var _pts = guild_points_for(_qr, _S.rank, _g.risk, _early, (_h == undefined) ? 1 : stats_level(_h), _g.level);
    var _crowns = _g.crowns;
    if (_gen) {
        // Step 57: generated postings pay from the town's escrow (a transfer); wrapped requests were paid at the sale
        _pts = max(1, round(_pts * _mult));
        _crowns = quest_post_payout(_P, _mult);
        quest_post_hero_reward(_P, _mult);
        quest_post_complete(_P, guild_registered() ? _S.name : "?");
    } else econ_add(_crowns, "guild_quest");
    guild_points_add(_pts, "quest " + _P.q);
    for (var _k = 0; _k < array_length(_g.items); _k++) inv_give(item_create(_g.items[_k].item, _g.items[_k].count));
    guild_standing_add(data_get(data_get(_G.SD, "quest", {}), _g.rank, 1), "quest");
    _G.stats.completed += 1;
    ui_toast(T("guild.msg.completed", { name: _name, points: _pts, crowns: _crowns }), "good", 8);
    guild__emit("guild_quest_completed", { pid: _P.pid, quest: _P.q, points: _pts, crowns: _crowns, hall: _hid, early: _early, gen: _gen ? _P.gen : "" });
    guild_trial_offer_check();
    return "";
}

/// @function guild_ready_postings()
/// @returns {Array<Struct>} Taken postings whose quest waits at the desk
function guild_ready_postings() {
    var _out = [];
    var _L = guild_active_postings();
    for (var _i = 0; _i < array_length(_L); _i++) if (quest_is_ready(_L[_i].inst)) array_push(_out, _L[_i]);
    return _out;
}

// =====================================================================================
// Trials (rule 2): no rank is ever skipped
// =====================================================================================

/// @function guild_trial_check()
/// @returns {Struct} {why ("" = a trial is open), rank (target rank id), n}
function guild_trial_check() {
    var _G = global.__guild, _S = _G.st;
    var _res = { why: "", rank: "", n: 0 };
    if (!_S.reg) { _res.why = "not_registered"; return _res; }
    var _next = _S.rank + 1;
    if (_next >= guild_rank_count()) { _res.why = "no_trial"; return _res; }
    _res.rank = guild_rank_id(_next);
    if (_S.trial != undefined) { _res.why = "trial_active"; return _res; }
    if (_S.points < guild_rank_points(_next)) { _res.why = "needs_points"; _res.n = guild_rank_points(_next); return _res; }
    var _h = actor_player_hero();
    if (_h == undefined || stats_level(_h) < guild_rank_level(_next)) { _res.why = "needs_level"; _res.n = guild_rank_level(_next); return _res; }
    var _today = guild_today();
    if (_S.trial_retry > _today) { _res.why = "trial_wait"; _res.n = _S.trial_retry - _today; return _res; }
    return _res;
}

/// Toast once per rank when a trial becomes possible (the guildmaster's offer; dialogue is Part B).
/// @function guild_trial_offer_check()
function guild_trial_offer_check() {
    var _S = global.__guild.st;
    var _c = guild_trial_check();
    if (_c.why != "" || _S.offered == _S.rank + 1) return;
    _S.offered = _S.rank + 1;
    ui_toast(T("guild.msg.trial_offered", { rank: _c.rank }), "good", 8);
}

/// @function guild_trial_start(hall_id)
/// @description The guildmaster hands out the next rank's trial: an authored guild quest aimed at the nearest matching zone.
///              From D on it is observed (6d: exposure deltas count double while it runs).
/// @returns {String} "" or the why key
function guild_trial_start(_hid) {
    var _G = global.__guild, _S = _G.st;
    var _c = guild_trial_check();
    if (_c.why != "") return _c.why;
    var _H = guild_hall(_hid);
    if (_H == undefined || !_H.built) return "no_hall";
    var _qid = data_get(data_get(_G.TR, "quests", {}), _c.rank, "");
    var _d = quest_def(_qid);
    if (_d == undefined) return "no_trial";
    var _zs = guild_target_zones(_d, _H.tx, _H.ty, -1);
    if (array_length(_zs) == 0) return "no_zone";
    var _Z = spawn_zones();
    var _best = _zs[0], _bd = infinity;
    for (var _i = 0; _i < array_length(_zs); _i++) {
        var _dd = point_distance(_H.tx, _H.ty, _Z[_zs[_i]].x / TILE, _Z[_zs[_i]].y / TILE);
        if (_dd < _bd) { _bd = _dd; _best = _zs[_i]; }
    }
    var _P = { pid: _S.next_pid, q: _qid, hall: _hid, zone: _Z[_best].id, dest: "", day: guild_today(),
               exp: guild_today() + _d.guild.deadline_days, st: "open", inst: "" };
    _S.next_pid += 1;
    var _inst = quest_instantiate(_qid, guild__params(_P), _d.guild.deadline_days * 24);
    if (_inst == "" || !quest_start(_inst)) return "no_trial";
    _P.st = "taken";
    _P.inst = _inst;
    array_push(guild__board(_hid).list, _P);
    _S.by_inst[$ _inst] = _P.pid;
    _S.trial = { q: _qid, pid: _P.pid, rank: _c.rank, observed: _d.guild.observed, observer: -1 };
    // 6d: an instructor of this hall is assigned as the observer (named on the card; the doubled deltas apply). The body
    // does not walk along yet: Step 47's escort only pairs two NPCs. TODO(step-57): a hero escortee for the escort action.
    if (_d.guild.observed) _S.trial.observer = guild_observer_for(_H.town);
    guild__emit("guild_quest_accepted", { pid: _P.pid, quest: _qid, inst: _inst, hall: _hid });
    return "";
}

/// @function guild_trial_observed()
/// @returns {Bool} An observed trial is running (6d)
function guild_trial_observed() {
    var _t = global.__guild.st.trial;
    return _t != undefined && _t.observed;
}

/// @function guild_trial_passed(P)
function guild_trial_passed(_P) {
    var _G = global.__guild, _S = _G.st;
    var _ix = guild_rank_index(_S.trial.rank);
    _S.trial = undefined;
    guild_set_rank(_ix);
    guild_standing_add(data_get(_G.SD, "rank_up", 5), "rank up");
    ui_toast(T("guild.msg.rank_up", { rank: guild_rank_id(_ix) }), "good", 8);
    var _T = town_get(_P.hall);
    if (_T != undefined) chron_add("guild", chron_region_of(_T), _T.id, "guild.chron.rank_up", [_S.name, guild_rank_id(_ix)], 0.4);
    guild__emit("guild_quest_completed", { pid: _P.pid, quest: _P.q, points: 0, crowns: 0, hall: _P.hall, early: false });
}

/// @function guild_trial_failed(P)
function guild_trial_failed(_P) {
    var _G = global.__guild, _S = _G.st;
    var _days = data_get(_G.TR, "retry_days", 3);
    _S.trial = undefined;
    _S.trial_retry = guild_today() + _days;
    guild_standing_add(data_get(_G.SD, "trial_fail", -2), "trial failed");
    ui_toast(T("guild.msg.trial_failed", { n: _days }), "bad", 8);
    guild__emit("guild_quest_failed", { pid: _P.pid, quest: _P.q, points: 0, reason: "trial" });
}

// =====================================================================================
// Opening the board (Step 38's "open guild" effect)
// =====================================================================================

/// @function guild_board_open(hall_id)
/// @description Opens the quest board of a hall. Part B registers the board screen (guild_board_ui_set); without it the
///              board is printed to the log and a toast says so.
/// @returns {Bool}
function guild_board_open(_hid) {
    var _G = global.__guild;
    if (_hid == "") { var _h = actor_player_hero(); var _H0 = (_h == undefined) ? undefined : guild_hall_nearest(_h.pos_x / TILE, _h.pos_y / TILE); _hid = (_H0 == undefined) ? "" : _H0.id; }
    if (guild_hall(_hid) == undefined) { ui_toast(T("guild.why.no_hall"), "bad", 4); return false; }
    guild_board_refresh(_hid);
    if (is_callable(_G[$ "ui_open"])) { _G.ui_open(_hid); return true; }
    var _L = guild_board_postings(_hid);
    log_info("guild", "board " + _hid + ": " + string(array_length(_L)) + " postings (board screen: Part B; console `guild board`)");
    ui_toast(T("guild.board.title") + ": " + string(array_length(_L)), "text", 4);
    return true;
}

/// @function guild_board_ui_set(fn)
/// @description Part B: fn(hall_id) opens the quest-board screen.
function guild_board_ui_set(_fn) { global.__guild[$ "ui_open"] = _fn; }
