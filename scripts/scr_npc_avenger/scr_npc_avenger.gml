// scr_npc_avenger (IDE folder Society) — Step 55: the family that comes for you. At a murder a hash of (victim, minute)
// decides whether the victim's closest relative takes the road (chance = 0.25 x family strength / 100 x temper, capped
// 0.9). At most `grudge.avenger_cap` (3) parties are on their way or near; the rest wait. After at least 3 game days
// the party steps out near the hero; the leader offers to take blood money once, otherwise they attack (Step 52's
// relation hook). State lives in global.__avenger.st, saved inside the `grudge` module. Docs: docs/systems/grudges.md.

#macro AVENGER_SALT 5521

/// @function npc_avenger_init()
function npc_avenger_init() {
    global.__avenger = {
        cfg: {
            cap: data_bal("grudge.avenger_cap", 3), chance: data_bal("grudge.avenger_chance", 0.25), max_chance: data_bal("grudge.avenger_chance_max", 0.9),
            vengeful: data_bal("grudge.vengeful_mult", 2), forgiving: data_bal("grudge.forgiving_mult", 0.3),
            days: data_bal("grudge.avenger_days", 3), speed: max(1, data_bal("grudge.avenger_tiles_h", 150)),
            money: data_bal("grudge.blood_money_per_level", 50), lvl_over: data_bal("grudge.avenger_level_over", 5),
            party: data_bal("grudge.avenger_party", 3), contact: data_bal("grudge.avenger_contact_tiles", 6) * TILE,
            expire: data_bal("grudge.avenger_expire_days", 20)
        },
        st: npc_avenger__fresh(), by_npc: {}, t: 0, asking: undefined
    };
    sim_hook_register("npc_avenger_hour", "hour", 510, npc_avenger__hour);
}

function npc_avenger__fresh() { return { list: [], next: 1, rolls: [] }; }

/// @function npc_avenger_reset()
function npc_avenger_reset() {
    var _G = global.__avenger;
    _G.st = npc_avenger__fresh();
    _G.by_npc = {};
    _G.asking = undefined;
}

/// @function npc_avenger_export()
/// @returns {Struct} A copy of the saved state
function npc_avenger_export() { return util_deep_copy(global.__avenger.st); }

/// @function npc_avenger_import(data)
function npc_avenger_import(_d) {
    npc_avenger_reset();
    var _G = global.__avenger;
    if (!is_struct(_d)) return;
    _G.st.list = util_deep_copy(data_get(_d, "list", []));
    _G.st.next = data_get(_d, "next", 1);
    _G.st.rolls = util_deep_copy(data_get(_d, "rolls", []));
    npc_avenger__index();
}

function npc_avenger__index() {
    var _G = global.__avenger;
    _G.by_npc = {};
    for (var _i = 0; _i < array_length(_G.st.list); _i++) {
        var _A = _G.st.list[_i];
        for (var _m = 0; _m < array_length(_A.ids); _m++) _G.by_npc[$ string(_A.ids[_m])] = _A.id;
    }
}

/// @function npc_avenger_list()
/// @returns {Array<Struct>} {id, victim, victim_name, leader, ids, level, due, state: queued|travel|near, hostile, asked}
function npc_avenger_list() { return global.__avenger.st.list; }

/// @function npc_avenger_of(npc_id)
/// @returns {Struct|Undefined} The hunt this person belongs to
function npc_avenger_of(_npc_id) {
    if (!variable_global_exists("__avenger")) return undefined;
    var _id = global.__avenger.by_npc[$ string(_npc_id)];
    if (_id == undefined) return undefined;
    var _L = global.__avenger.st.list;
    for (var _i = 0; _i < array_length(_L); _i++) if (_L[_i].id == _id) return _L[_i];
    return undefined;
}

/// @function npc_avenger_hostile(npc_id)
/// @returns {Bool} Step 52's relation hook: this person is attacking the hero
function npc_avenger_hostile(_npc_id) {
    var _A = npc_avenger_of(_npc_id);
    return _A != undefined && _A.state == "near" && _A.hostile;
}

/// @function npc_avenger_chance(strength_sum, vengeful, forgiving)
/// @description Pure: clamp(0.25 x strength / 100 x temper, 0, 0.9).
/// @returns {Real}
function npc_avenger_chance(_sum, _vengeful, _forgiving) {
    var _C = global.__avenger.cfg;
    var _t = 1;
    if (_vengeful) _t *= _C.vengeful;
    if (_forgiving) _t *= _C.forgiving;
    return clamp(_C.chance * _sum / 100 * _t, 0, _C.max_chance);
}

/// The living family and how strongly they feel. {sum, who (strongest), chance}
function npc_avenger__family(_n) {
    var _edges = npc_rel_edges(_n.npc_id);
    var _sum = 0, _best = undefined, _s = -infinity;
    for (var _i = 0; _i < array_length(_edges); _i++) {
        if (_edges[_i].k != NpcRel.FAMILY) continue;
        var _o = npc_get(_edges[_i].o);
        if (_o == undefined || _o.dead || _o.def_id != "" || npc_avenger_of(_o.npc_id) != undefined) continue;
        _sum += max(0, _edges[_i].s);
        if (_edges[_i].s > _s || (_edges[_i].s == _s && _o.npc_id < _best.npc_id)) { _best = _o; _s = _edges[_i].s; }
    }
    var _c = (_best == undefined) ? 0
        : npc_avenger_chance(_sum, array_contains(_best.traits, "vengeful"), array_contains(_best.traits, "forgiving"));
    return { sum: _sum, who: _best, chance: _c };
}

/// @function npc_avenger_roll(victim_record, [minute])
/// @description One roll per victim. The roll and the chance are kept so a later desecration can double the chance.
/// @returns {Struct|Undefined} The hunt that began
function npc_avenger_roll(_n, _now = undefined) {
    var _G = global.__avenger;
    _now ??= clock_total();
    for (var _r = 0; _r < array_length(_G.st.rolls); _r++) if (_G.st.rolls[_r].victim == _n.npc_id) return undefined;
    var _F = npc_avenger__family(_n);
    if (_F.who == undefined) return undefined;
    var _u = rng_hash01(rng_hash(_n.npc_id, _now, AVENGER_SALT), 1, AVENGER_SALT);
    var _row = { victim: _n.npc_id, u: _u, chance: _F.chance, minute: _now, who: _F.who.npc_id, level: _n.level, name: _n.name };
    array_push(_G.st.rolls, _row);
    while (array_length(_G.st.rolls) > 200) array_delete(_G.st.rolls, 0, 1);
    if (_u >= _F.chance) return undefined;
    return npc_avenger_create(_row);
}

/// @function npc_avenger_desecrated(victim_npc_id)
/// @description The body was raised: the family's chance doubles, so a roll that had missed may now hit.
function npc_avenger_desecrated(_victim) {
    var _G = global.__avenger;
    for (var _r = 0; _r < array_length(_G.st.rolls); _r++) {
        var _row = _G.st.rolls[_r];
        if (_row.victim != _victim) continue;
        var _had = (_row.u < _row.chance);
        _row.chance = min(_G.cfg.max_chance, _row.chance * 2);
        if (!_had && _row.u < _row.chance) npc_avenger_create(_row);
        return;
    }
}

/// @function npc_avenger_create(roll_row)
/// @returns {Struct|Undefined}
function npc_avenger_create(_row) {
    var _G = global.__avenger;
    var _C = _G.cfg;
    var _w = npc_get(_row.who);
    if (_w == undefined || _w.dead || npc_avenger_of(_w.npc_id) != undefined) return undefined;
    var _h = rng_hash(_row.victim, _row.minute, AVENGER_SALT + 1);
    var _lvl = clamp(_row.level + floor(rng_hash01(_h, 2, AVENGER_SALT) * (_C.lvl_over + 1)), 1, 100);
    var _dist = 0;
    var _T = town_get(_w.town);
    var _hero = actor_player_hero();
    if (_T != undefined && _hero != undefined && _hero.map_id == WMAPS_OVERWORLD)
        _dist = point_distance(_T.plan.centre[0], _T.plan.centre[1], _hero.pos_x / TILE, _hero.pos_y / TILE);
    var _due = _row.minute + _C.days * 1440 + floor(rng_hash01(_h, 3, AVENGER_SALT) * 1440) + ceil(_dist / _C.speed * 60);
    var _A = { id: _G.st.next, victim: _row.victim, victim_name: _row.name, leader: _w.npc_id, ids: [_w.npc_id], level: _lvl,
               victim_level: _row.level, due: _due, state: "queued", hostile: false, asked: false };
    _G.st.next += 1;
    array_push(_G.st.list, _A);
    _G.by_npc[$ string(_w.npc_id)] = _A.id;
    npc_avenger__promote(clock_total());
    evt_emit("avenger_created", { npc_id: _w.npc_id, target: "hero" });
    return _A;
}

function npc_avenger__active() {
    var _L = global.__avenger.st.list;
    var _n = 0;
    for (var _i = 0; _i < array_length(_L); _i++) if (_L[_i].state != "queued") _n += 1;
    return _n;
}

/// Fills the free places (oldest first): the leader arms, adventurers go alone, others hire up to two.
function npc_avenger__promote(_now) {
    var _G = global.__avenger;
    var _C = _G.cfg;
    for (var _i = 0; _i < array_length(_G.st.list); _i++) {
        if (npc_avenger__active() >= _C.cap) return;
        var _A = _G.st.list[_i];
        if (_A.state != "queued") continue;
        var _w = npc_get(_A.leader);
        if (_w == undefined || _w.dead) continue;
        _A.state = "travel";
        _A.due = max(_A.due, _now + 60);
        _w.level = _A.level;
        npc_goal_grudge_set(_w.npc_id, true);
        var _cls = global.__npc.class_by[$ _w.cls];
        if (_cls != undefined && _cls.mode != "adventurer" && town_get(_w.town) != undefined) {
            var _extra = 1 + floor(rng_hash01(rng_hash(_A.id, _w.npc_id, AVENGER_SALT + 2), 1, AVENGER_SALT) * (_C.party - 1));
            for (var _k = 0; _k < _extra; _k++) {
                var _r = npc_spawn((_k mod 2 == 0) ? "rogue" : "ranger", _w.town);
                if (!is_struct(_r)) continue;
                _r.job = "bounty_hunter";
                _r.level = max(1, _A.level - 2);
                array_push(_A.ids, _r.npc_id);
                _G.by_npc[$ string(_r.npc_id)] = _A.id;
            }
        }
    }
}

function npc_avenger__drop(_ix) {
    var _G = global.__avenger;
    var _A = _G.st.list[_ix];
    for (var _m = 0; _m < array_length(_A.ids); _m++) {
        variable_struct_remove(_G.by_npc, string(_A.ids[_m]));
        npc_goal_grudge_set(_A.ids[_m], false);
    }
    array_delete(_G.st.list, _ix, 1);
}

/// @function npc_avenger_on_death(record, by_hero)
/// @description A member of a hunt died. The hunt ends with its last member.
function npc_avenger_on_death(_n, _by_hero) {
    var _A = npc_avenger_of(_n.npc_id);
    if (_A == undefined) return;
    var _G = global.__avenger;
    array_delete(_A.ids, array_get_index(_A.ids, _n.npc_id), 1);
    variable_struct_remove(_G.by_npc, string(_n.npc_id));
    npc_goal_grudge_set(_n.npc_id, false);
    if (array_length(_A.ids) > 0) return;
    if (_by_hero) global.__fallout.st.avengers_down += 1;
    npc_avenger__drop(array_get_index(_G.st.list, _A));
    npc_avenger__promote(clock_total());
}

/// Hourly: hunts give up, and waiting ones move into free places.
function npc_avenger__hour(_now, _state) {
    var _G = global.__avenger;
    for (var _i = array_length(_G.st.list) - 1; _i >= 0; _i--) {
        var _A = _G.st.list[_i];
        var _w = npc_get(_A.leader);
        var _gone = (_w == undefined || _w.dead) && array_length(_A.ids) == 0;
        if (_gone || (_A.state != "queued" && _now - _A.due > _G.cfg.expire * 1440)) npc_avenger__drop(_i);
    }
    npc_avenger__promote(_now);
    return true;
}

/// @function npc_avenger_money(hunt)
/// @returns {Real} Crowns that buy forgiveness (victim level x 50)
function npc_avenger_money(_A) { return _A.victim_level * global.__avenger.cfg.money; }

/// @function npc_avenger_update(tick)
/// @description obj_game Step, 2 Hz: arrival near the hero and the blood money question.
function npc_avenger_update(_tick) {
    var _G = global.__avenger;
    if (!_tick) return;
    _G.t += 1;
    if (_G.t < 30) return;
    _G.t = 0;
    var _h = actor_player_hero();
    if (_h == undefined || !_h.alive || _h.map_id != WMAPS_OVERWORLD || cut_hero_locked() || array_length(_G.st.list) == 0) return;
    var _now = clock_total();
    var _in_town = (town_at(floor(_h.pos_x / TILE), floor(_h.pos_y / TILE)) != undefined);
    for (var _i = 0; _i < array_length(_G.st.list); _i++) {
        var _A = _G.st.list[_i];
        if (_A.state == "travel" && _now >= _A.due && !_in_town) {
            _A.state = "near";
            var _ang = rng_hash01(rng_hash(_A.id, _now, AVENGER_SALT + 3), 1, AVENGER_SALT) * 360;
            for (var _m = 0; _m < array_length(_A.ids); _m++)
                sim_agent_place(_A.ids[_m], _h.pos_x + lengthdir_x(14 * TILE + _m * 12, _ang), _h.pos_y + lengthdir_y(14 * TILE + _m * 12, _ang));
            hud_feed(T("grudge.msg.avenger_near", [_A.victim_name]), "warn");
        }
        if (_A.state != "near" || _A.hostile || _A.asked || _G.asking != undefined || ui_top() != undefined) continue;
        for (var _k = 0; _k < array_length(_A.ids); _k++) {
            var _a = actor_get(_A.ids[_k]);
            if (_a == undefined || !_a.alive || _a.map_id != _h.map_id) continue;
            if (point_distance(_a.pos_x, _a.pos_y, _h.pos_x, _h.pos_y) > _G.cfg.contact) continue;
            npc_avenger__ask(_A);
            break;
        }
    }
}

function npc_avenger__ask(_A) {
    var _G = global.__avenger;
    _A.asked = true;
    _G.asking = _A.id;
    var _w = npc_get(_A.leader);
    ui_modal_open(T("grudge.avenger.title"), T("grudge.avenger.text", [(_w == undefined) ? "?" : _w.name, _A.victim_name, npc_avenger_money(_A)]),
        [T("grudge.avenger.pay", [npc_avenger_money(_A)]), T("grudge.avenger.refuse")], npc_avenger__answer);
}

function npc_avenger__answer(_i) {
    var _G = global.__avenger;
    var _id = _G.asking;
    _G.asking = undefined;
    for (var _k = 0; _k < array_length(_G.st.list); _k++) {
        var _A = _G.st.list[_k];
        if (_A.id != _id) continue;
        if (_i == 0 && npc_avenger_pay(_k)) return;
        _A.hostile = true;
        return;
    }
}

/// @function npc_avenger_pay(index)
/// @description Blood money: the hunt ends for good (the victim's roll stays, so nobody else starts it again).
/// @returns {Bool} False when the hero cannot pay
function npc_avenger_pay(_ix) {
    var _A = global.__avenger.st.list[_ix];
    var _cost = npc_avenger_money(_A);
    if (!econ_spend(_cost, "blood_money")) { ui_toast(T("grudge.avenger.poor", [_cost]), "bad"); return false; }
    var _w = npc_get(_A.leader);
    if (_w != undefined) _w.gold += _cost;
    ui_toast(T("grudge.avenger.paid"), "good");
    npc_avenger__drop(_ix);
    return true;
}
