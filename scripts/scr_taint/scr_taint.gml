// scr_taint (IDE folder Actors) — Step 29: the Taint meter and the Disguise flag (prefix stats_taint_ / stats_disguise_).
// Taint 0..100: grows when the hero finishes a spell (the spell row's `taint`) and when a minion is summoned
// (0.5 x its tier cost, balance taint.legion_cost_mult), both scaled by the hero stat `taint_gain_mult`; decays 1.5 per
// game hour (balance taint.decay_per_hour, x the stat `taint_decay_mult`). It persists through death. Bands (data/game_rules.json
// taint_bands): clean 0-24, tainted 25-49, marked 50-74, defiled 75-100, with hysteresis 3 (a band is left only when
// the value is 3 below its start). Effects of the bands: Step 52 (scr_law_seen: suspicion, concealment). The HUD meter (hidden at 0) reads the
// `taint` provider. Disguise: sources {id, strength 0..100, expires_at (game minutes, -1 = none)}; active while any
// source is above 0, strength = the maximum; detection and breaking rules: Step 52 (scr_law_seen).
// Save module `taint` (order 15). Events: taint_changed (whole-number steps), taint_band_changed, disguise_changed.
// Docs: docs/systems/death_and_rules.md.

#macro TAINT_OWNER   "taint"

/// @function stats_taint_init()
/// @description Boot, after hud_init, spell_init, legion_init and data_rules_init (bands come from game_rules.json).
function stats_taint_init() {
    var _cfg = data_rules_cfg();
    var _bands = data_get(_cfg, "taint_bands", []);
    var _mins = [];
    var _ids = [];
    for (var _i = 0; _i < array_length(_bands); _i++) {
        array_push(_mins, data_get(_bands[_i], "min", 0));
        array_push(_ids, data_get(_bands[_i], "id", "band" + string(_i)));
    }
    if (array_length(_mins) == 0) { _mins = [0, 25, 50, 75]; _ids = ["clean", "tainted", "marked", "defiled"]; }
    global.__taint = {
        v: 0, band: 0, last: -1, whole: 0,
        mins: _mins, ids: _ids, hyst: data_get(_cfg, "taint_hysteresis", 3),
        decay: data_bal("taint.decay_per_hour", 1.5), legion_mult: data_bal("taint.legion_cost_mult", 0.5),
        dmax: floor(data_bal("taint.disguise_max", 16)),
        src: [], dis_on: false, dis_str: 0,
        gained: 0, decayed: 0, quiet: false              // quiet: selftests (no toasts)
    };
    save_register("taint", 1, stats_taint__save, stats_taint__load, stats_taint__migrate, 15);
    evt_on("spell_cast_completed", TAINT_OWNER, stats_taint__on_cast);
    evt_on("legion_summoned", TAINT_OWNER, stats_taint__on_summon);
    hud_provider_set("taint", stats_taint__prov_hud);
    log_info("taint", "init: " + string(array_length(_mins)) + " bands, decay " + string(global.__taint.decay) + " per game hour");
}

/// @function stats_taint_shutdown()
function stats_taint_shutdown() {
    if (!variable_global_exists("__taint") || global.__taint == undefined) return;
    evt_off_owner(TAINT_OWNER);
    global.__taint = undefined;
}

// =====================================================================================
// Pure helpers
// =====================================================================================

/// @function stats_taint_band_next(value, current, hysteresis, mins)
/// @description Pure band rule with hysteresis: rising enters a band at its minimum, falling leaves it only below
///              (minimum - hysteresis). Handles jumps over several bands.
/// @returns {Real} The band index
function stats_taint_band_next(_v, _cur, _hyst, _mins) {
    var _n = array_length(_mins);
    var _b = clamp(_cur, 0, max(0, _n - 1));
    while (_b < _n - 1 && _v >= _mins[_b + 1]) _b += 1;
    while (_b > 0 && _v < _mins[_b] - _hyst) _b -= 1;
    return _b;
}

/// @function stats_taint_decay_amount(rate_per_hour, decay_mult, minutes)
/// @description Pure: taint lost over `minutes` of game time.
/// @returns {Real}
function stats_taint_decay_amount(_rate, _mult, _minutes) {
    return max(0, _rate) * max(0, _mult) * max(0, _minutes) / 60;
}

// =====================================================================================
// Reads
// =====================================================================================

/// @function stats_taint_get()
/// @returns {Real} 0..100
function stats_taint_get() { return global.__taint.v; }

/// @function stats_taint_band()
/// @returns {Real} Band index (0 = clean)
function stats_taint_band() { return global.__taint.band; }

/// @function stats_taint_band_id()
/// @returns {String} clean / tainted / marked / defiled
function stats_taint_band_id() { return global.__taint.ids[global.__taint.band]; }

/// @function stats_taint_band_name(band)
/// @returns {String} The band's display name (T())
function stats_taint_band_name(_b) {
    var _T = global.__taint;
    return T("taint.band." + _T.ids[clamp(_b, 0, array_length(_T.ids) - 1)]);
}

/// @function stats_taint_band_count()
/// @returns {Real}
function stats_taint_band_count() { return array_length(global.__taint.mins); }

// =====================================================================================
// Changes
// =====================================================================================

/// @function stats_taint_set(value, [reason])
/// @description Sets the taint (clamped 0..100) and updates the band; emits `taint_changed` {value} when the whole
///              number changed and `taint_band_changed` {old, new, band_id, value}.
function stats_taint_set(_v, _reason = "") {
    var _T = global.__taint;
    _v = clamp(is_numeric(_v) ? _v : 0, 0, 100);
    _T.v = _v;
    var _w = floor(_v);
    if (_w != _T.whole) {
        _T.whole = _w;
        var _p = evt_scratch();
        _p.value = _w;
        _p.reason = _reason;
        evt_emit("taint_changed", _p);
    }
    var _nb = stats_taint_band_next(_v, _T.band, _T.hyst, _T.mins);
    if (_nb != _T.band) {
        var _old = _T.band;
        _T.band = _nb;
        var _q = evt_scratch();
        _q.old = _old; _q.new_band = _nb; _q.band_id = _T.ids[_nb]; _q.value = _v;
        evt_emit("taint_band_changed", _q);
        log_info("taint", "band " + _T.ids[_old] + " -> " + _T.ids[_nb] + " at " + string_format(_v, 1, 1));
        if (!_T.quiet && (_reason == "summon" || _reason == "decay" || string_pos("cast:", _reason) == 1))        // gameplay causes only (not `taint <n>`, load, tests)
            ui_toast(T((_nb > _old) ? "taint.toast_band" : "taint.toast_band_down", [stats_taint_band_name(_nb)]), (_nb > _old) ? "warn" : "text");
    }
}

/// @function stats_taint_add(amount, [reason])
/// @description Adds raw taint (no stat scaling; the cast / summon listeners scale by `taint_gain_mult` first).
function stats_taint_add(_amount, _reason = "") {
    if (!is_numeric(_amount) || _amount == 0) return;
    var _T = global.__taint;
    if (_amount > 0) _T.gained += _amount;
    stats_taint_set(_T.v + _amount, _reason);
}

/// Hero stat multiplier (1 without a hero).
function stats_taint__mult(_stat) {
    var _h = actor_player_hero();
    return (_h == undefined) ? 1 : actor_get_stat(_h, _stat);
}

function stats_taint__on_cast(_p) {
    if (_p.actor_id != actor_player_aid() || !spell_exists(_p.spell_id)) return;
    var _t = spell_taint(_p.spell_id);
    if (_t > 0) stats_taint_add(_t * stats_taint__mult("taint_gain_mult"), "cast:" + _p.spell_id);
}

function stats_taint__on_summon(_p) {
    var _c = (_p[$ "tier_cost"] ?? 0) * global.__taint.legion_mult;
    if (_c > 0) stats_taint_add(_c * stats_taint__mult("taint_gain_mult"), "summon");
}

/// @function stats_taint_update()
/// @description obj_game Step (every state): decays by the game minutes that passed since the last call (clock jumps,
///              rests and warps included) and expires Disguise sources. ~0 cost when nothing changed.
function stats_taint_update() {
    var _T = global.__taint;
    if (_T == undefined) return;
    var _now = clock_total();
    if (_T.last < 0 || _now < _T.last) _T.last = _now;           // first call / the clock went back (load)
    var _d = _now - _T.last;
    if (_d > 0) {
        _T.last = _now;
        if (_T.v > 0) {
            var _amt = stats_taint_decay_amount(_T.decay, stats_taint__mult("taint_decay_mult"), _d);
            if (_amt > 0) { _T.decayed += min(_amt, _T.v); stats_taint_set(max(0, _T.v - _amt), "decay"); }
        }
    }
    if (array_length(_T.src) > 0) stats_disguise__expire(_now);
}

// =====================================================================================
// Disguise
// =====================================================================================

/// @function stats_disguise_add(id, strength, [minutes])
/// @description Adds (or replaces, by id) a Disguise source: strength 0..100, minutes of game time (0 = until removed).
///              Emits `disguise_changed` {active, strength} when the result changed.
/// @returns {Bool} False when refused (too many sources)
function stats_disguise_add(_id, _strength, _minutes = 0) {
    var _T = global.__taint;
    _strength = clamp(is_numeric(_strength) ? _strength : 0, 0, 100);
    var _exp = (_minutes > 0) ? clock_total() + floor(_minutes) : -1;
    for (var _i = 0; _i < array_length(_T.src); _i++) {
        if (_T.src[_i].id == _id) { _T.src[_i].strength = _strength; _T.src[_i].expires_at = _exp; stats_disguise__refresh(); return true; }
    }
    if (array_length(_T.src) >= _T.dmax) { log_warn("taint", "disguise source '" + string(_id) + "' refused: " + string(_T.dmax) + " sources already"); return false; }
    array_push(_T.src, { id: _id, strength: _strength, expires_at: _exp });
    stats_disguise__refresh();
    return true;
}

/// @function stats_disguise_remove(id)
/// @returns {Bool} True if the source existed
function stats_disguise_remove(_id) {
    var _T = global.__taint;
    for (var _i = array_length(_T.src) - 1; _i >= 0; _i--) {
        if (_T.src[_i].id == _id) { array_delete(_T.src, _i, 1); stats_disguise__refresh(); return true; }
    }
    return false;
}

/// @function stats_disguise_clear()
function stats_disguise_clear() {
    global.__taint.src = [];
    stats_disguise__refresh();
}

/// @function stats_disguise_active()
/// @returns {Bool} Any source above 0
function stats_disguise_active() { return global.__taint.dis_on; }

/// @function stats_disguise_strength()
/// @returns {Real} The strongest source (0..100)
function stats_disguise_strength() { return global.__taint.dis_str; }

/// @function stats_disguise_sources()
/// @returns {Array<Struct>} The live sources {id, strength, expires_at} (read only)
function stats_disguise_sources() { return global.__taint.src; }

/// Recomputes active / strength; emits when either changed.
function stats_disguise__refresh() {
    var _T = global.__taint;
    var _s = 0;
    for (var _i = 0; _i < array_length(_T.src); _i++) _s = max(_s, _T.src[_i].strength);
    var _on = (_s > 0);
    if (_on != _T.dis_on || _s != _T.dis_str) {
        _T.dis_on = _on;
        _T.dis_str = _s;
        var _p = evt_scratch();
        _p.active = _on;
        _p.strength = _s;
        evt_emit("disguise_changed", _p);
    }
}

function stats_disguise__expire(_now) {
    var _T = global.__taint;
    var _gone = false;
    for (var _i = array_length(_T.src) - 1; _i >= 0; _i--) {
        var _e = _T.src[_i].expires_at;
        if (_e >= 0 && _now >= _e) { array_delete(_T.src, _i, 1); _gone = true; }
    }
    if (_gone) stats_disguise__refresh();
}

// =====================================================================================
// HUD provider + save module
// =====================================================================================

function stats_taint__prov_hud(_V) {
    var _T = global.__taint;
    _V.taint = _T.v;
    _V.taint_band = _T.band;
    _V.disguise = _T.dis_on ? _T.dis_str : 0;
    _V.conceal = variable_global_exists("__crime") ? crime_conceal() : 0;        // Step 52
}

function stats_taint__save() {
    var _T = global.__taint;
    var _src = [];
    for (var _i = 0; _i < array_length(_T.src); _i++) array_push(_src, { id: _T.src[_i].id, strength: _T.src[_i].strength, expires_at: _T.src[_i].expires_at });
    return { format: 1, value: _T.v, band: _T.band, last: _T.last, disguise: _src };
}

function stats_taint__load(_d, _bufs) {
    var _T = global.__taint;
    _T.src = [];
    _T.dis_on = false; _T.dis_str = 0;
    _T.v = 0; _T.band = 0; _T.whole = 0; _T.last = -1; _T.gained = 0; _T.decayed = 0;
    if (!is_struct(_d)) return;                    // new game / old save: clean
    var _v = clamp(is_numeric(_d[$ "value"]) ? _d.value : 0, 0, 100);
    _T.v = _v;
    _T.whole = floor(_v);
    _T.band = stats_taint_band_next(_v, clamp(is_numeric(_d[$ "band"]) ? floor(_d.band) : 0, 0, array_length(_T.mins) - 1), _T.hyst, _T.mins);
    _T.last = is_numeric(_d[$ "last"]) ? _d.last : -1;
    var _s = _d[$ "disguise"];
    if (is_array(_s)) {
        for (var _i = 0; _i < min(array_length(_s), _T.dmax); _i++) {
            var _e = _s[_i];
            if (!is_struct(_e) || !is_string(_e[$ "id"])) continue;
            array_push(_T.src, { id: _e.id, strength: clamp(is_numeric(_e[$ "strength"]) ? _e.strength : 0, 0, 100),
                                 expires_at: is_numeric(_e[$ "expires_at"]) ? _e.expires_at : -1 });
        }
        var _m = 0;
        for (var _j = 0; _j < array_length(_T.src); _j++) _m = max(_m, _T.src[_j].strength);
        _T.dis_on = _m > 0;
        _T.dis_str = _m;
    }
}

function stats_taint__migrate(_d, _from, _bufs) {
    return _d;
}
