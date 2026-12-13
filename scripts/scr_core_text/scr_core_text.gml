// scr_core_text (IDE folder Data) — player-visible text lookup: T(key, args).
// Owner: Step 02. Dependency rule: may call util_, log_, assert_ and the data_ file loader only.
// Files: datafiles/data/text/<lang>.json (docs/schemas/text.md). Nested objects are flattened to dotted keys
// ("debug.boot.title"); the top-level "schema" key is ignored. A key defined in two files is an error (first wins).
// Placeholders: "{name}" reads args[$ "name"] (struct args), "{0}" reads args[0] (array args).

/// @function data_text_init(lang)
/// @description Loads the text files of a language, replacing any previous table. Returns errors found.
/// @returns {Real}
function data_text_init(_lang = "en") {
    global.__text = { lang: _lang, map: {}, source: {}, count: 0 };
    var _files = ["data/text/" + _lang + ".json"];
    // Step 11: generated world names (tools/worldgen writes <lang>_world.json: regions, settlements)
    if (file_exists(data_path("data/text/" + _lang + "_world.json"))) array_push(_files, "data/text/" + _lang + "_world.json");
    // Step 26: skill tree node + UI text (<lang>_tree.json)
    if (file_exists(data_path("data/text/" + _lang + "_tree.json"))) array_push(_files, "data/text/" + _lang + "_tree.json");
    // Step 27: Skill Book, evolutions and passives (<lang>_book.json)
    if (file_exists(data_path("data/text/" + _lang + "_book.json"))) array_push(_files, "data/text/" + _lang + "_book.json");
    // Step 29: death, Remains, shrines, Taint and game rules (<lang>_death.json)
    if (file_exists(data_path("data/text/" + _lang + "_death.json"))) array_push(_files, "data/text/" + _lang + "_death.json");
    // Step 32: loot, chests (<lang>_loot.json)
    if (file_exists(data_path("data/text/" + _lang + "_loot.json"))) array_push(_files, "data/text/" + _lang + "_loot.json");
    // Step 31: inventory, equipment and stash (<lang>_inv.json)
    if (file_exists(data_path("data/text/" + _lang + "_inv.json"))) array_push(_files, "data/text/" + _lang + "_inv.json");
    // Step 33: generated gear names (tools/items/gen_gear.py writes <lang>_gear.json)
    if (file_exists(data_path("data/text/" + _lang + "_greymoor.json"))) array_push(_files, "data/text/" + _lang + "_greymoor.json");   // Step 42
    if (file_exists(data_path("data/text/" + _lang + "_gear.json"))) array_push(_files, "data/text/" + _lang + "_gear.json");
    // Step 34: crafting (<lang>_craft.json)
    if (file_exists(data_path("data/text/" + _lang + "_craft.json"))) array_push(_files, "data/text/" + _lang + "_craft.json");
    // Step 35: shops and trading (<lang>_shop.json)
    if (file_exists(data_path("data/text/" + _lang + "_shop.json"))) array_push(_files, "data/text/" + _lang + "_shop.json");
    // Step 36: world map and fast travel (<lang>_map.json)
    if (file_exists(data_path("data/text/" + _lang + "_map.json"))) array_push(_files, "data/text/" + _lang + "_map.json");
    // Step 37: cutscenes (<lang>_cut.json)
    if (file_exists(data_path("data/text/" + _lang + "_cut.json"))) array_push(_files, "data/text/" + _lang + "_cut.json");
    // Step 38: dialogue, barks and the dialogue box (<lang>_dlg.json)
    if (file_exists(data_path("data/text/" + _lang + "_dlg.json"))) array_push(_files, "data/text/" + _lang + "_dlg.json");
    // Step 39: quests, journal and tracker (<lang>_quest.json)
    if (file_exists(data_path("data/text/" + _lang + "_quest.json"))) array_push(_files, "data/text/" + _lang + "_quest.json");
    // Step 40: the prologue (<lang>_prologue.json)
    if (file_exists(data_path("data/text/" + _lang + "_prologue.json"))) array_push(_files, "data/text/" + _lang + "_prologue.json");
    // character creator (<lang>_creator.json)
    if (file_exists(data_path("data/text/" + _lang + "_creator.json"))) array_push(_files, "data/text/" + _lang + "_creator.json");
    // Step 49: memory, gossip, Chronicle (<lang>_memory.json)
    if (file_exists(data_path("data/text/" + _lang + "_memory.json"))) array_push(_files, "data/text/" + _lang + "_memory.json");
    // Step 52: law, crime, standings (<lang>_law.json)
    if (file_exists(data_path("data/text/" + _lang + "_law.json"))) array_push(_files, "data/text/" + _lang + "_law.json");
    // Step 53: raids, threats, the event director (<lang>_raid.json)
    if (file_exists(data_path("data/text/" + _lang + "_raid.json"))) array_push(_files, "data/text/" + _lang + "_raid.json");
    // Step 55: killing, grudges and the fallen (<lang>_grudge.json)
    if (file_exists(data_path("data/text/" + _lang + "_grudge.json"))) array_push(_files, "data/text/" + _lang + "_grudge.json");
    // Step 56: the Adventurers' Guild (<lang>_guild.json)
    if (file_exists(data_path("data/text/" + _lang + "_guild.json"))) array_push(_files, "data/text/" + _lang + "_guild.json");
    // Step 57: dynamic quests (<lang>_questgen.json)
    if (file_exists(data_path("data/text/" + _lang + "_questgen.json"))) array_push(_files, "data/text/" + _lang + "_questgen.json");
    // Step 44: townspeople (<lang>_npc.json)
    if (file_exists(data_path("data/text/" + _lang + "_npc.json"))) array_push(_files, "data/text/" + _lang + "_npc.json");
    return data_text_load_files(_files);
}

/// @function data_text_load_files(files)
/// @description Adds every file's flattened keys to the table. Duplicate keys across (or within re-loaded) files are
///              logged as errors; the first definition is kept.
/// @param {Array<String>} _files Paths under datafiles/
/// @returns {Real} Errors found
function data_text_load_files(_files) {
    var _errors = 0;
    var _n = array_length(_files);
    for (var _i = 0; _i < _n; _i++) {
        var _rel = _files[_i];
        var _doc = data_load_json(_rel);
        if (!is_struct(_doc)) {
            log_error("text", _rel + " :: - :: - :: missing or not an object");
            _errors += 1;
            continue;
        }
        _errors += data_text__flatten(_doc, "", _rel);
    }
    log_info("text", "language '" + global.__text.lang + "': " + string(global.__text.count) + " keys");
    return _errors;
}

/// Recursively flattens a struct into global.__text.map. Returns errors found.
function data_text__flatten(_node, _prefix, _rel) {
    var _T = global.__text;
    var _errors = 0;
    var _names = variable_struct_get_names(_node);
    array_sort(_names, true);   // deterministic order for error messages
    var _n = array_length(_names);
    for (var _i = 0; _i < _n; _i++) {
        var _k = _names[_i];
        if (_prefix == "" && _k == "schema") continue;
        var _key = (_prefix == "") ? _k : (_prefix + "." + _k);
        var _v = _node[$ _k];
        if (is_struct(_v)) {
            _errors += data_text__flatten(_v, _key, _rel);
        } else if (is_string(_v)) {
            if (variable_struct_exists(_T.map, _key)) {
                log_error("text", _rel + " :: " + _key + " :: - :: duplicate key (first defined in " + _T.source[$ _key] + ")");
                _errors += 1;
            } else {
                _T.map[$ _key] = _v;
                _T.source[$ _key] = _rel;
                _T.count += 1;
            }
        } else {
            log_error("text", _rel + " :: " + _key + " :: - :: value must be a string or an object, got " + data_type_name(_v));
            _errors += 1;
        }
    }
    return _errors;
}

/// @function T(key, [args])
/// @description Looks up player-visible text. Without args the stored string is returned directly (no work).
///              Missing key -> "[key]" and one log line per key.
/// @param {String} _key Dotted key, e.g. "debug.boot.title"
/// @param {Struct|Array} _args Optional placeholder values
/// @returns {String}
function T(_key, _args = undefined) {
    var _s = global.__text.map[$ _key];
    if (_s == undefined) {
        log_once("text_missing:" + string(_key), LogLevel.WARN, "text", "missing text key '" + string(_key) + "'");
        return "[" + string(_key) + "]";
    }
    if (_args == undefined) return _s;
    return data_text_format(_s, _args, _key);
}

/// @function data_text_has(key)
/// @returns {Bool}
function data_text_has(_key) {
    return variable_struct_exists(global.__text.map, _key);
}

/// @function data_text_format(str, args, [key])
/// @description Replaces {name} (struct args) and {0} (array args). Unknown placeholders stay as written and are
///              logged once per key+placeholder. "{" without a closing "}" is copied literally.
/// @returns {String}
function data_text_format(_str, _args, _key = "?") {
    var _len = string_length(_str);
    var _out = "";
    var _seg_start = 1;     // start of the literal segment not yet copied
    var _i = 1;
    while (_i <= _len) {
        if (string_char_at(_str, _i) != "{") { _i += 1; continue; }
        // find the closing brace
        var _j = _i + 1;
        while (_j <= _len && string_char_at(_str, _j) != "}") _j += 1;
        if (_j > _len) break;   // no closing brace: rest is literal
        var _name = string_copy(_str, _i + 1, _j - _i - 1);
        var _val = undefined;
        if (is_array(_args)) {
            if (string_length(_name) > 0 && string_digits(_name) == _name) {
                var _idx = real(_name);
                if (_idx < array_length(_args)) _val = _args[_idx];
            }
        } else if (is_struct(_args)) {
            _val = _args[$ _name];
        }
        _out += string_copy(_str, _seg_start, _i - _seg_start);
        if (_val == undefined) {
            log_once("text_arg:" + string(_key) + ":" + _name, LogLevel.WARN, "text",
                "text '" + string(_key) + "': no value for placeholder {" + _name + "}");
            _out += "{" + _name + "}";
        } else {
            _out += string(_val);
        }
        _i = _j + 1;
        _seg_start = _i;
    }
    if (_seg_start <= _len) _out += string_copy(_str, _seg_start, _len - _seg_start + 1);
    return _out;
}
