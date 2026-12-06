// scr_rules (IDE folder Data) — Step 29: the game rules (prefix data_rules_). Difficulty presets (normal / hard /
// hardcore), the Ironman flag, three sliders (learning intensity, world aggression, death penalty), the death counter,
// Soul Fractures and `run_over`. Content: data/game_rules.json (presets, slider options + multipliers, Taint bands);
// the death-penalty numbers live in balance.json `death.penalty`. The rules are saved with the game (module `rules`,
// order 5, v1) and are the single truth: the save header's difficulty / mode are written from them at a new game.
// Mode (difficulty) and Ironman lock after creation; the sliders stay editable except in Hardcore. Multipliers for
// later steps: data_rules_learning_mult() (Step 60 owns the final numbers), data_rules_aggression_mult().
// Docs: docs/systems/death_and_rules.md, docs/schemas/game_rules.md.

#macro RULES_OWNER  "rules"
#macro RULES_FILE   "data/game_rules.json"

/// @function data_rules_init()
/// @description Boot, after save_init and evt_init. Loads game_rules.json (a built-in copy is used, with an error line,
///              when it is missing or invalid) and registers the save module `rules`.
function data_rules_init() {
    var _doc = data_load_json(RULES_FILE);
    if (!is_struct(_doc) || !is_struct(_doc[$ "sliders"]) || !is_struct(_doc[$ "presets"])) {
        log_error("rules", RULES_FILE + " :: - :: - :: missing or invalid - built-in rules in use");
        _doc = data_rules_fallback();
    }
    global.__rules = { cfg: _doc, r: undefined, pending: undefined, changes: 0 };
    global.__rules.r = data_rules_make(_doc, "normal");
    save_register("rules", 1, data_rules__save, data_rules__load, data_rules__migrate, 5);
    log_info("rules", "init: " + string(array_length(data_get(_doc, "difficulties", []))) + " difficulties, "
        + string(variable_struct_names_count(_doc.sliders)) + " sliders");
}

/// @function data_rules_shutdown()
function data_rules_shutdown() {
    global.__rules = undefined;
}

/// @function data_rules_fallback()
/// @description The built-in copy of game_rules.json (used only when the file cannot be read). Allocates.
/// @returns {Struct}
function data_rules_fallback() {
    // JSON text, so the data keys (e.g. `min`) are exactly the file's
    return json_parse("{\"schema\":\"game_rules\",\"version\":1,\"difficulties\":[\"normal\",\"hard\",\"hardcore\"],"
        + "\"presets\":{\"normal\":{\"learning_intensity\":\"normal\",\"world_aggression\":\"normal\",\"death_penalty\":\"normal\",\"fractures_max\":0},"
        + "\"hard\":{\"learning_intensity\":\"high\",\"world_aggression\":\"hostile\",\"death_penalty\":\"harsh\",\"fractures_max\":0},"
        + "\"hardcore\":{\"learning_intensity\":\"high\",\"world_aggression\":\"hostile\",\"death_penalty\":\"normal\",\"fractures_max\":3}},"
        + "\"sliders\":{\"learning_intensity\":{\"default\":\"normal\",\"options\":[{\"id\":\"off\",\"mult\":0},{\"id\":\"low\",\"mult\":0.5},{\"id\":\"normal\",\"mult\":1},{\"id\":\"high\",\"mult\":1.5},{\"id\":\"brutal\",\"mult\":2}]},"
        + "\"world_aggression\":{\"default\":\"normal\",\"options\":[{\"id\":\"peaceful\",\"mult\":0},{\"id\":\"normal\",\"mult\":1},{\"id\":\"hostile\",\"mult\":1.5}]},"
        + "\"death_penalty\":{\"default\":\"normal\",\"options\":[{\"id\":\"light\"},{\"id\":\"normal\"},{\"id\":\"harsh\"}]}},"
        + "\"taint_hysteresis\":3,\"taint_bands\":[{\"id\":\"clean\",\"min\":0},{\"id\":\"tainted\",\"min\":25},{\"id\":\"marked\",\"min\":50},{\"id\":\"defiled\",\"min\":75}]}");
}

/// @function data_rules_sliders()
/// @returns {Array<String>} The slider ids in display order
function data_rules_sliders() {
    static _s = ["learning_intensity", "world_aggression", "death_penalty"];
    return _s;
}

/// @function data_rules_make(cfg, difficulty)
/// @description Pure: a fresh rules struct for a difficulty (sliders + fractures_max from its preset; no deaths, no
///              Ironman). An unknown difficulty falls back to "normal".
/// @returns {Struct} {difficulty, ironman, soul_fractures, deaths, run_over, learning_intensity, world_aggression, death_penalty, fractures_max}
function data_rules_make(_cfg, _diff) {
    var _r = { difficulty: "normal", ironman: false, soul_fractures: 0, deaths: 0, run_over: false,
               learning_intensity: "normal", world_aggression: "normal", death_penalty: "normal", fractures_max: 0 };
    data_rules_apply_preset(_cfg, _r, _diff);
    return _r;
}

/// @function data_rules_apply_preset(cfg, rules, difficulty)
/// @description Pure: writes a preset into a rules struct (difficulty, the three sliders, fractures_max). Counters and
///              Ironman are untouched.
function data_rules_apply_preset(_cfg, _r, _diff) {
    var _list = data_get(_cfg, "difficulties", ["normal"]);
    if (array_get_index(_list, _diff) < 0) _diff = "normal";
    var _p = data_get(data_get(_cfg, "presets", {}), _diff, {});
    _r.difficulty = _diff;
    var _sl = data_rules_sliders();
    for (var _i = 0; _i < array_length(_sl); _i++) {
        var _def = data_get(data_get(data_get(_cfg, "sliders", {}), _sl[_i], {}), "default", "normal");
        var _v = data_get(_p, _sl[_i], _def);
        _r[$ _sl[_i]] = data_rules_option_ok(_cfg, _sl[_i], _v) ? _v : _def;
    }
    _r.fractures_max = max(0, floor(data_get(_p, "fractures_max", 0)));
}

/// @function data_rules_option_ok(cfg, slider, value)
/// @returns {Bool} True if `value` is an option id of the slider
function data_rules_option_ok(_cfg, _slider, _v) {
    var _o = data_get(data_get(data_get(_cfg, "sliders", {}), _slider, {}), "options", []);
    for (var _i = 0; _i < array_length(_o); _i++) if (_o[_i][$ "id"] == _v) return true;
    return false;
}

/// @function data_rules_normalize(cfg, raw)
/// @description Pure: any parsed JSON -> a valid rules struct. Unknown difficulty / option ids become the default of
///              their field, counters are clamped to whole numbers >= 0, flags are booleans.
/// @returns {Struct}
function data_rules_normalize(_cfg, _raw) {
    var _in = is_struct(_raw) ? _raw : {};
    var _d = _in[$ "difficulty"];
    var _r = data_rules_make(_cfg, is_string(_d) ? _d : "normal");
    var _sl = data_rules_sliders();
    for (var _i = 0; _i < array_length(_sl); _i++) {
        var _v = _in[$ _sl[_i]];
        if (is_string(_v) && data_rules_option_ok(_cfg, _sl[_i], _v)) _r[$ _sl[_i]] = _v;
    }
    _r.ironman = (_in[$ "ironman"] == true);
    _r.soul_fractures = is_numeric(_in[$ "soul_fractures"]) ? max(0, floor(_in.soul_fractures)) : 0;
    _r.deaths = is_numeric(_in[$ "deaths"]) ? max(0, floor(_in.deaths)) : 0;
    _r.run_over = (_in[$ "run_over"] == true);
    if (is_numeric(_in[$ "fractures_max"])) _r.fractures_max = max(0, floor(_in.fractures_max));
    return _r;
}

// =====================================================================================
// Reads
// =====================================================================================

/// @function data_rules_cfg()
/// @returns {Struct} The loaded game_rules.json (read only)
function data_rules_cfg() { return global.__rules.cfg; }

/// @function data_rules_all()
/// @returns {Struct} The live rules (read only; change through data_rules_set)
function data_rules_all() { return global.__rules.r; }

/// @function data_rules_get(key)
/// @returns {Any} One rules field (undefined for an unknown key)
function data_rules_get(_key) { return global.__rules.r[$ _key]; }

/// @function data_rules_difficulty()
/// @returns {String}
function data_rules_difficulty() { return global.__rules.r.difficulty; }

/// @function data_rules_ironman()
/// @returns {Bool}
function data_rules_ironman() { return global.__rules.r.ironman; }

/// @function data_rules_is_hardcore()
/// @returns {Bool} The Hardcore difficulty (sliders locked)
function data_rules_is_hardcore() { return global.__rules.r.difficulty == "hardcore"; }

/// @function data_rules_deaths()
/// @returns {Real}
function data_rules_deaths() { return global.__rules.r.deaths; }

/// @function data_rules_fractures()
/// @returns {Real} Soul Fractures suffered
function data_rules_fractures() { return global.__rules.r.soul_fractures; }

/// @function data_rules_fractures_max()
/// @returns {Real} 0 = this mode has no Soul Fractures
function data_rules_fractures_max() { return global.__rules.r.fractures_max; }

/// @function data_rules_run_over()
/// @returns {Bool}
function data_rules_run_over() { return global.__rules.r.run_over; }

/// @function data_rules_options(slider)
/// @returns {Array<String>} Option ids of a slider, in order (a new array)
function data_rules_options(_slider) {
    var _o = data_get(data_get(data_get(global.__rules.cfg, "sliders", {}), _slider, {}), "options", []);
    var _out = [];
    for (var _i = 0; _i < array_length(_o); _i++) array_push(_out, _o[_i][$ "id"]);
    return _out;
}

/// @function data_rules_mult_of(slider, option_id)
/// @description Pure lookup of an option's multiplier in the loaded data (1 when it has none).
/// @returns {Real}
function data_rules_mult_of(_slider, _id) {
    var _o = data_get(data_get(data_get(global.__rules.cfg, "sliders", {}), _slider, {}), "options", []);
    for (var _i = 0; _i < array_length(_o); _i++) if (_o[_i][$ "id"] == _id) return data_get(_o[_i], "mult", 1);
    return 1;
}

/// @function data_rules_learning_mult()
/// @description Learning intensity multiplier (off 0 / low 0.5 / normal 1 / high 1.5 / brutal 2.0; placeholders: Step 60
///              owns the final table and reads this).
/// @returns {Real}
function data_rules_learning_mult() { return data_rules_mult_of("learning_intensity", global.__rules.r.learning_intensity); }

/// @function data_rules_aggression_mult()
/// @description World aggression multiplier (peaceful 0 / normal 1 / hostile 1.5; consumed by the living world later).
/// @returns {Real}
function data_rules_aggression_mult() { return data_rules_mult_of("world_aggression", global.__rules.r.world_aggression); }

/// @function data_rules_penalty()
/// @description The death penalty of the current setting from balance `death.penalty`: {pct 0..1 of the carried crowns
///              left in the Remains, days = their lifetime in game days}.
/// @returns {Struct}
function data_rules_penalty() { return data_rules_penalty_of(global.__rules.r.death_penalty); }

/// @function data_rules_penalty_of(option_id)
/// @returns {Struct} {pct, days} (built-in numbers when balance.json lacks the row)
function data_rules_penalty_of(_id) {
    var _def = (_id == "light") ? { pct: 0.25, days: 5 } : ((_id == "harsh") ? { pct: 0.75, days: 2 } : { pct: 0.5, days: 3 });
    return { pct: clamp(data_bal("death.penalty." + _id + ".pct", _def.pct), 0, 1), days: max(0.1, data_bal("death.penalty." + _id + ".days", _def.days)) };
}

/// @function data_rules_summary()
/// @returns {String} One line: preset, sliders, counters
function data_rules_summary() {
    var _r = global.__rules.r;
    return _r.difficulty + (_r.ironman ? " + ironman" : "") + " | learning " + _r.learning_intensity + " | aggression "
        + _r.world_aggression + " | death penalty " + _r.death_penalty + " | deaths " + string(_r.deaths)
        + " | fractures " + string(_r.soul_fractures) + "/" + string(_r.fractures_max) + (_r.run_over ? " | RUN OVER" : "");
}

// =====================================================================================
// Changes
// =====================================================================================

/// @function data_rules_step_option(slider, current, delta)
/// @description Pure: the option id `delta` steps from `current` (wraps).
/// @returns {String}
function data_rules_step_option(_slider, _cur, _delta) {
    var _o = data_rules_options(_slider);
    var _n = array_length(_o);
    if (_n == 0) return _cur;
    var _i = max(0, array_get_index(_o, _cur));
    return _o[(((_i + _delta) mod _n) + _n) mod _n];
}

/// @function data_rules_set(key, value, [force])
/// @description Changes a rule. Sliders: allowed during a game except in Hardcore. `difficulty` (applies its preset)
///              and `ironman` only with force (dev console `rules set`; the New Game panel builds its own model).
///              Emits `rules_changed` {key, value}.
/// @returns {String} "" or the reason it was refused
function data_rules_set(_key, _value, _force = false) {
    var _R = global.__rules;
    var _r = _R.r;
    var _sl = data_rules_sliders();
    if (array_get_index(_sl, _key) >= 0) {
        if (!_force) {
            if (_r.difficulty == "hardcore") return "Hardcore: the sliders are fixed";
            if (!save_game_active()) return "no game is running";
        }
        if (!data_rules_option_ok(_R.cfg, _key, _value)) return "unknown option '" + string(_value) + "' for " + _key;
        _r[$ _key] = _value;
    } else if (_key == "difficulty") {
        if (!_force) return "the difficulty is fixed once the game has started";
        if (array_get_index(data_get(_R.cfg, "difficulties", []), _value) < 0) return "unknown difficulty '" + string(_value) + "'";
        data_rules_apply_preset(_R.cfg, _r, _value);
    } else if (_key == "ironman") {
        if (!_force) return "Ironman is fixed once the game has started";
        _r.ironman = (_value == true || _value == "on" || _value == "true" || _value == 1);
    } else if (_force && (_key == "fractures_max" || _key == "soul_fractures" || _key == "deaths")) {
        if (!is_numeric(_value) || _value < 0) return "a whole number >= 0 is required";
        _r[$ _key] = floor(_value);
    } else if (_force && _key == "run_over") {
        _r.run_over = (_value == true || _value == "on" || _value == "true" || _value == 1);
    } else return "unknown rule '" + string(_key) + "'";
    _R.changes += 1;
    var _p = evt_scratch();
    _p.key = _key;
    _p.value = _r[$ _key];
    evt_emit("rules_changed", _p);
    log_info("rules", "set " + string(_key) + " = " + string(_r[$ _key]) + (_force ? " (forced)" : ""));
    return "";
}

/// @function data_rules_record_death()
/// @description Counts a hero death (every mode). Where the mode has Soul Fractures (fractures_max > 0) it also adds one
///              (`soul_fracture` {count, max}) and, at the maximum, ends the run (`run_over`, `hardcore_run_ended`
///              {deaths, fractures}). TODO(step-82): memorial, save lock.
/// @returns {Struct} {deaths, fracture (Bool), fractures, run_over (Bool)}
function data_rules_record_death() {
    var _r = global.__rules.r;
    _r.deaths += 1;
    var _out = { deaths: _r.deaths, fracture: false, fractures: _r.soul_fractures, run_over: false };
    if (_r.fractures_max > 0) {
        _r.soul_fractures += 1;
        _out.fracture = true;
        _out.fractures = _r.soul_fractures;
        var _p = evt_scratch();
        _p.count = _r.soul_fractures;
        _p.max = _r.fractures_max;
        evt_emit("soul_fracture", _p);
        if (_r.soul_fractures >= _r.fractures_max && !_r.run_over) {
            _r.run_over = true;
            _out.run_over = true;
            var _q = evt_scratch();
            _q.deaths = _r.deaths;
            _q.fractures = _r.soul_fractures;
            evt_emit("hardcore_run_ended", _q);
            log_info("rules", "hardcore run ended after " + string(_r.deaths) + " deaths");
        }
    }
    return _out;
}

// =====================================================================================
// New game (pending model from character creation) and the save module
// =====================================================================================

/// @function data_rules_default_model()
/// @description The New Game panel's model: the default preset as a plain rules struct. Allocates.
/// @returns {Struct}
function data_rules_default_model() {
    return data_rules_make(global.__rules.cfg, "normal");
}

/// @function data_rules_set_pending(model)
/// @description Rules for the NEXT new game (call before save_new_game; its module reset takes them). undefined clears.
function data_rules_set_pending(_m) {
    global.__rules.pending = is_struct(_m) ? data_rules_normalize(global.__rules.cfg, _m) : undefined;
    if (global.__rules.pending != undefined) { global.__rules.pending.deaths = 0; global.__rules.pending.soul_fractures = 0; global.__rules.pending.run_over = false; }
}

/// @function data_rules_pending()
/// @returns {Struct|Undefined}
function data_rules_pending() { return global.__rules.pending; }

function data_rules__save() {
    var _r = global.__rules.r;
    return { format: 1, difficulty: _r.difficulty, ironman: _r.ironman, soul_fractures: _r.soul_fractures, deaths: _r.deaths,
             run_over: _r.run_over, learning_intensity: _r.learning_intensity, world_aggression: _r.world_aggression,
             death_penalty: _r.death_penalty, fractures_max: _r.fractures_max };
}

function data_rules__load(_d, _bufs) {
    var _R = global.__rules;
    if (_d == undefined) {                       // new game, or a save from before Step 29
        _R.r = (_R.pending != undefined) ? _R.pending : data_rules_make(_R.cfg, "normal");
        _R.pending = undefined;
    } else _R.r = data_rules_normalize(_R.cfg, _d);
}

function data_rules__migrate(_d, _from, _bufs) {
    return _d;
}
