/// scr_econ_currency (IDE folder Economy) — Step 35 currency (prefix econ_): the hero's carried crowns, the haggle
/// multipliers and the save module `econ`. Replaces the Step 21 purse. Docs: docs/systems/shops.md.

/// @function econ_init()
/// @description Boot, after save_init and evt_init, before hud_init.
function econ_init() {
    global.__econ = { gold: 0, haggle: {} };
    save_register("econ", 1, econ__save, econ__load, undefined, 6);
}

/// @function econ_gold()
/// @returns {Real} Carried crowns (integer >= 0)
function econ_gold() { return global.__econ.gold; }

/// @function econ_can_afford(amount)
/// @returns {Bool}
function econ_can_afford(_n) { return _n <= global.__econ.gold; }

/// Stores a new total and emits `currency_changed` {delta, total, reason} when it differs.
function econ__apply(_total, _reason) {
    var _E = global.__econ;
    var _v = max(0, floor(_total));
    var _d = _v - _E.gold;
    if (_d == 0) return _v;
    _E.gold = _v;
    evt_emit("currency_changed", { delta: _d, total: _v, reason: _reason });
    return _v;
}

/// @function econ_add(amount, [reason])
/// @description Adds crowns (negative amounts are ignored: use econ_spend).
/// @returns {Real} The new total
function econ_add(_n, _reason = "") {
    return econ__apply(global.__econ.gold + max(0, floor(_n)), _reason);
}

/// @function econ_spend(amount, [reason])
/// @description Takes crowns, all or nothing.
/// @returns {Bool} False when the hero cannot afford it (nothing is taken)
function econ_spend(_n, _reason = "") {
    var _c = max(0, floor(_n));
    if (_c > global.__econ.gold) return false;
    econ__apply(global.__econ.gold - _c, _reason);
    return true;
}

/// @function econ_set(total, [reason])
/// @description Dev and tests.
/// @returns {Real} The new total
function econ_set(_n, _reason = "set") {
    return econ__apply(_n, _reason);
}

/// @function econ_haggle_set(source, mult)
/// @description One price multiplier per source (Step 40's background); 1 removes the entry.
///              TODO(step-44): the trading skill.
function econ_haggle_set(_source, _mult) {
    if (_mult == 1) variable_struct_remove(global.__econ.haggle, _source);
    else global.__econ.haggle[$ _source] = _mult;
}

/// @function econ_haggle_mult()
/// @returns {Real} Product of every source, clamped to economy.haggle_min .. haggle_max
function econ_haggle_mult() {
    var _H = global.__econ.haggle;
    var _n = variable_struct_get_names(_H);
    var _m = 1;
    for (var _i = 0; _i < array_length(_n); _i++) _m *= _H[$ _n[_i]];
    return clamp(_m, data_bal("economy.haggle_min", 0.8), data_bal("economy.haggle_max", 1.2));
}

// ---- save module `econ` -----------------------------------------------------------------------------------------

function econ__save() {
    return { gold: global.__econ.gold, haggle: util_struct_copy(global.__econ.haggle) };
}

function econ__load(_d, _bufs) {
    var _E = global.__econ;
    _E.gold = 0;
    _E.haggle = {};
    if (!is_struct(_d)) return;
    var _g = _d[$ "gold"];
    if (is_numeric(_g)) _E.gold = max(0, floor(_g));
    var _h = _d[$ "haggle"];
    if (is_struct(_h)) _E.haggle = util_struct_copy(_h);
}

/// Global save migration v1 -> v2: the purse of the `spawn` module moves into the new `econ` module.
function econ__migrate_v1(_file) {
    var _mods = _file[$ "mods"];
    if (!is_struct(_mods)) return;
    var _sp = _mods[$ "spawn"];
    if (!is_struct(_sp) || !is_struct(_sp[$ "data"])) return;
    var _g = _sp.data[$ "gold"];
    if (!is_numeric(_g)) return;
    if (_mods[$ "econ"] == undefined) _mods[$ "econ"] = { version: 1, data: { gold: max(0, floor(_g)) }, bufs: {} };
    variable_struct_remove(_sp.data, "gold");
}
