// scr_town_mine (Society): Step 51d. The ore reserve of the mining towns.
//
// Only a town under mountains (towns.json `ore` = rock and cliff tiles within 50 tiles, >= 800 gives the specialisation `mining`) has
// a mine. Its mine digs into a finite reserve: `ore x reserve_per_rock` units. The most it can dig in a day is `cap_frac` (2 %) of
// what is left, so a rich mountain never limits the mine and an old, nearly worked-out one slows down smoothly. Prospecting finds a
// little new ore every year (`prospect_year` of the first reserve, never above it). The day's `ore_made` of `econ_day_summary` is
// taken out of the reserve. Everyone else imports ore and ingots.
//
// Saved in module `mine` (v1). Nothing here is random.

#macro MINE_OWNER "town_mine"

/// @function town_mine_init()
function town_mine_init() {
    global.__mine = {
        towns: {}, per_rock: data_bal("mining.reserve_per_rock", 40), cap_frac: data_bal("mining.cap_frac", 0.02),
        prospect: data_bal("mining.prospect_year", 0.01), low: clamp(data_bal("mining.low_frac", 0.2), 0.01, 0.9)
    };
    save_register("mine", 1, town_mine__save, town_mine__load, undefined, 161, ["towns", "economy", "prosperity"]);
    sim_hook_register("town_mine", "day", 406, town_mine__day_hook);
    evt_on("econ_day_summary", MINE_OWNER, town_mine__on_summary);
}

/// @function town_mine_shutdown()
function town_mine_shutdown() {
    if (!variable_global_exists("__mine")) return;
    evt_off_owner(MINE_OWNER);
}

/// @function town_mine_reset()
function town_mine_reset() {
    if (variable_global_exists("__mine")) global.__mine.towns = {};
}

/// @function town_mine_is(town_id)
/// @returns {Bool} True when the town has the specialisation and a standing mine
function town_mine_is(_id) {
    var _T = town_get(_id);
    if (_T == undefined) return false;
    if (!array_contains(_T.specialisations, "mining")) return false;
    for (var _i = 0; _i < array_length(_T.plots); _i++) {
        var _P = _T.plots[_i];
        if (_P.def.type == "mine" && (_P.state == PlotState.BUILT || _P.state == PlotState.DAMAGED)) return true;
    }
    return false;
}

/// @function town_mine_state(town_id)
/// @returns {Struct|Undefined} {reserve, reserve0, dug, last_day}: the town's reserve (created on first use); undefined without mining
function town_mine_state(_id) {
    var _G = global.__mine;
    var _S = _G.towns[$ _id];
    if (_S != undefined) return _S;
    var _tw = town_get(_id);
    if (_tw == undefined || !array_contains(_tw.specialisations, "mining")) return undefined;
    var _r = max(0, floor(_tw.ore * _G.per_rock));
    _S = { reserve: _r, reserve0: _r, dug: 0, last_day: -1 };
    _G.towns[$ _id] = _S;
    return _S;
}

/// @function town_mine_cap(state)
/// @description The most ore a day the reserve allows. Pure.
/// @returns {Real}
function town_mine_cap(_S) { return _S.reserve * global.__mine.cap_frac; }

/// @function town_mine_dig(state, units)
/// @description Takes `units` out of the reserve (never below 0). Returns what was taken.
/// @returns {Real}
function town_mine_dig(_S, _units) {
    var _t = clamp(_units, 0, _S.reserve);
    _S.reserve -= _t;
    _S.dug += _t;
    return _t;
}

function town_mine__on_summary(_pl) {
    var _S = variable_global_exists("__mine") ? town_mine_state(_pl.town_id) : undefined;
    if (_S == undefined || !town_mine_is(_pl.town_id)) return;
    town_mine_dig(_S, data_get(_pl, "ore_made", 0));
}

/// @function town_mine_update(town_id, day)
/// @description One town's day: prospecting adds a little ore, the economy gets the day's limit. Once per game day.
function town_mine_update(_id, _day) {
    var _G = global.__mine;
    var _S = town_mine_state(_id);
    if (_S == undefined || _S.last_day >= _day) return;
    _S.last_day = _day;
    if (!town_mine_is(_id)) { econ_cap_set(_id, "ore", -1); return; }
    _S.reserve = min(_S.reserve0, _S.reserve + _S.reserve0 * _G.prospect / CLOCK_YEAR_DAYS);
    econ_cap_set(_id, "ore", town_mine_cap(_S));
}

function town_mine__day_hook(_now, _state) {
    if (!global.__npc.generated) return true;
    var _day = _now div CLOCK_DAY;
    var _ids = town_ids();
    for (var _i = 0; _i < array_length(_ids); _i++) if (town_mine_state(_ids[_i]) != undefined) town_mine_update(_ids[_i], _day);
    return true;
}

/// @function town_mine_export()
/// @returns {Struct}
function town_mine_export() {
    var _G = global.__mine;
    var _out = {};
    var _ids = variable_struct_get_names(_G.towns);
    array_sort(_ids, true);
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _S = _G.towns[$ _ids[_i]];
        _out[$ _ids[_i]] = { reserve: _S.reserve, reserve0: _S.reserve0, dug: _S.dug, last_day: _S.last_day };
    }
    return { format: 1, towns: _out };
}

function town_mine__save() { return town_mine_export(); }

/// @function town_mine_import(data)
function town_mine_import(_d) {
    town_mine_reset();
    if (!is_struct(_d)) return;
    var _tw = data_get(_d, "towns", {});
    var _ids = variable_struct_get_names(_tw);
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _S = town_mine_state(_ids[_i]);
        if (_S == undefined) continue;
        var _s = _tw[$ _ids[_i]];
        _S.reserve = data_get(_s, "reserve", _S.reserve);
        _S.reserve0 = data_get(_s, "reserve0", _S.reserve0);
        _S.dug = data_get(_s, "dug", 0);
        _S.last_day = data_get(_s, "last_day", -1);
    }
}

function town_mine__load(_d, _bufs) { town_mine_import(_d); }
