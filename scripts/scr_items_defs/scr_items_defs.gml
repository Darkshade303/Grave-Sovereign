/// scr_items_defs (IDE folder Items) — Step 30 item definitions (prefix item_): data/items.json, affixes.json and
/// rarities.json through the data registry, the alias map for renamed ids, and the quality table (balance items.*).
/// Rows are shared and read only. `reload data` reloads the three types; the caches below rebuild on next use.
/// Docs: docs/systems/items.md, docs/schemas/items.md, docs/schemas/affixes.md.

#macro ITEM_FORMAT_VERSION 1

/// @function item_init()
/// @description Boot, after data_text_init and stats_init. A broken file logs file + reason and leaves that type empty;
///              the game keeps running (unknown items show as "[id]" with the magenta placeholder).
function item_init() {
    global.__item = { gen: -1, alias: {} };
    data_register_type("rarities", "data/rarities.json", item__validate_rarity);
    data_register_type("affixes", "data/affixes.json", item__validate_affix);
    data_register_type("items", ["data/items.json", "data/items_gear.json"], item__validate_item);     // Step 33: generated gear
    gear_effects_init();
}

function item__validate_rarity(_row, _errs) {
    data_check(_row, "order", "number", true, _errs);
    data_check(_row, "hex", "string", true, _errs);
    data_check(_row, "frame", "string", true, _errs);
    data_check(_row, "affix_count", "struct", true, _errs);
    data_check(_row, "value_mult", "number", true, _errs);
}

function item__validate_affix(_row, _errs) {
    if (data_check(_row, "kind", "string", true, _errs) && _row.kind != "prefix" && _row.kind != "suffix") {
        array_push(_errs, data_err("kind", "must be prefix or suffix"));
    }
    data_check(_row, "group", "string", true, _errs);
    data_check(_row, "ilvl_min", "number", true, _errs);
    data_check(_row, "ilvl_max", "number", true, _errs);
    data_check(_row, "weight", "number", true, _errs);
    data_check(_row, "rarity_min", "string", true, _errs);
    if (!data_check(_row, "effects", "array", true, _errs)) return;
    for (var _i = 0; _i < array_length(_row.effects); _i++) {
        var _e = _row.effects[_i];
        if (!is_struct(_e) || !is_string(_e[$ "stat"]) || !is_numeric(_e[$ "part"])) {
            array_push(_errs, data_err("effects", "effect " + string(_i) + " needs stat and part"));
        }
    }
}

function item__validate_item(_row, _errs) {
    data_check(_row, "type", "string", true, _errs);
    data_check(_row, "icon", "string", true, _errs);
    data_check(_row, "rarity", "string", true, _errs);
    data_check(_row, "ilvl", "number", true, _errs);
    data_check(_row, "stack_max", "number", true, _errs);
    data_check(_row, "value", "number", true, _errs);
    data_check(_row, "dur_max", "number", true, _errs);
    data_check(_row, "weapon", "struct", false, _errs);
    data_check(_row, "armor", "struct", false, _errs);
    data_check(_row, "use", "struct", false, _errs);
    data_check(_row, "stats", "array", false, _errs);
    data_check(_row, "aliases", "array", false, _errs);
    data_check(_row, "effects", "array", false, _errs);
    data_check(_row, "visual", "struct", false, _errs);           // Step 33 B (scr_gear_visuals)
}

/// Rebuilds the alias map after any data (re)load.
function item__sync() {
    var _I = global.__item;
    if (_I.gen == data_generation()) return;
    _I.gen = data_generation();
    _I.alias = {};
    var _ids = data_ids("items");
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _al = data_row("items", _ids[_i])[$ "aliases"];
        if (!is_array(_al)) continue;
        for (var _a = 0; _a < array_length(_al); _a++) _I.alias[$ string(_al[_a])] = _ids[_i];
    }
}

/// @function item_resolve_id(id)
/// @param {String} _id A current or old (alias) def id
/// @returns {String} The current def id, or the input unchanged when nothing matches
function item_resolve_id(_id) {
    item__sync();
    if (data_has("items", _id)) return _id;
    return global.__item.alias[$ _id] ?? _id;
}

/// @function item_def(id)
/// @param {String} _id Current or old def id
/// @returns {Struct|Undefined} The items.json row (read only)
function item_def(_id) {
    if (!is_string(_id)) return undefined;
    return data_row("items", item_resolve_id(_id));
}

/// @function item_def_name(id)
/// @param {String} _id Def id
/// @returns {String} Base name, or "[id]" for an unknown item
function item_def_name(_id) {
    var _d = item_def(_id);
    if (_d == undefined) return "[" + string(_id) + "]";
    return T("item." + item_resolve_id(_id) + ".name");
}

/// @function item_is_gear(def)
/// @param {Struct} _def Item row
/// @returns {Bool} True for types that can carry affixes and get a uid
function item_is_gear(_def) {
    switch (data_get(_def, "type", "")) {
        case "weapon": case "armor": case "accessory": case "soul_vessel": case "bag": return true;
    }
    return false;
}

/// @function item_rarity(id)
/// @param {String} _id Rarity id
/// @returns {Struct} The rarities.json row; a built-in Common stand-in when the file is broken or the id unknown
function item_rarity(_id) {
    static _fallback = { order: 0, hex: "#bab095", frame: "ui/rarity/common", affix_count: { min: 0, max: 0 }, value_mult: 1 };
    var _r = data_row("rarities", _id);
    if (_r == undefined) _r = data_row("rarities", "common");
    return _r ?? _fallback;
}

/// @function item_quality_ids()
/// @returns {Array<String>} Worst to best (shared: do not modify)
function item_quality_ids() {
    static _q = ["poor", "normal", "fine", "superior", "masterwork"];
    return _q;
}

/// @function item_quality_mult(quality, key)
/// @param {String} _q Quality id
/// @param {String} _key "stat" (stats and potency) or "value"
/// @returns {Real} balance items.quality.<q>.<key> (1 when missing)
function item_quality_mult(_q, _key) {
    return data_bal("items.quality." + string(_q) + "." + _key, 1);
}
