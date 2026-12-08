/// scr_gear_visuals (IDE folder Items) — Step 33 part B: worn gear changes how a humanoid looks (prefix gear_visual_).
/// An item's `visual` block {layer, style, tint_primary, tint_secondary, tint_accent} names the rig layer
/// `<layer>_<style>` and its colours. The actor's base look (anim.layers / anim.tints: what is saved) is never
/// changed; the drawn look is built from base + gear, and only when the gear changes (nothing per frame).
/// The Python twin used by the previews is `dress` in tools/art/rig/gear_previews.py. Docs: docs/systems/gear.md.

/// @function gear_visual_loadout(def_ids)
/// @description Item ids as a 13-slot loadout (actor defs with `equipment`, console `dress`). Rarity = the item's own.
/// @returns {Array} EQUIP_N entries of {def_id, rarity} or undefined
function gear_visual_loadout(_ids) {
    var _load = array_create(EQUIP_N, undefined);
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _d = item_def(_ids[_i]);
        if (_d == undefined) continue;
        var _ix = equip_slot_index(data_get(_d, "slot", ""));
        if (_ix >= 0) _load[_ix] = { def_id: _ids[_i], rarity: _d.rarity };
    }
    return _load;
}

/// Removes every layer with the prefix. Tools and shackles belong to their own clips and always stay.
function gear_visual__drop(_layers, _prefix) {
    for (var _i = array_length(_layers) - 1; _i >= 0; _i--) {
        var _l = _layers[_i];
        if (_l == "main_hand_fishing_rod" || _l == "main_hand_pick" || _l == "outfit_shackles") continue;
        if (string_starts_with(_l, _prefix)) array_delete(_layers, _i, 1);
    }
}

function gear_visual__add(_layers, _tints, _lid, _hex) {
    array_push(_layers, _lid);
    _tints[$ _lid] = asset_tint_colour(_hex);
}

/// True while the chest item is the starting clothes (`keep_dye`): the outfit chosen at creation is on show.
function gear_visual__own_clothes(_load) {
    var _s = _load[equip_slot_index("chest")];
    var _d = (_s == undefined) ? undefined : item_def(_s.def_id);
    var _v = (_d == undefined) ? undefined : _d[$ "visual"];
    return is_struct(_v) && (_v[$ "keep_dye"] ?? false);
}

/// @function gear_visual_compose(layers, tints, loadout)
/// @description The look of a base (layers, tints) wearing a loadout. Inputs are not changed. A chest replaces the
///              base robe; legs, boots and gloves recolour their own small layers; a worn two-hander empties the off
///              hand; a chest above Common gets its rarity colour as trim.
/// @param {Array<String>} _layers Base rig layers
/// @param {Struct} _tints Base tints {slot: colour}
/// @param {Array} _load EQUIP_N entries: ItemStack, {def_id, rarity} or undefined
/// @returns {Struct} {layers, tints}; tints also holds one colour per gear layer, keyed by layer id
function gear_visual_compose(_layers, _tints, _load) {
    var _out = array_create(array_length(_layers), "");
    array_copy(_out, 0, _layers, 0, array_length(_layers));
    var _t = util_struct_copy(_tints);
    if (equip__two_handed(_load[EQUIP_MAIN]) && _load[EQUIP_OFF] == undefined) gear_visual__drop(_out, "off_hand_");
    var _own = gear_visual__own_clothes(_load);
    for (var _ix = 0; _ix < EQUIP_N; _ix++) {
        var _s = _load[_ix];
        if (_s == undefined) continue;
        var _d = item_def(_s.def_id);
        if (_d == undefined) continue;
        var _v = _d[$ "visual"];
        if (!is_struct(_v)) continue;
        var _lid = _v.layer + "_" + _v.style;
        var _slot = _d.slot;
        // the clothes you start with are drawn as the outfit chosen at creation, not as separate pieces
        if (_slot != "chest" && _own && array_contains(data_bal("inventory.starting_equipment", []), _s.def_id)) continue;
        if (_slot == "chest" && (_v[$ "keep_dye"] ?? false)) continue;     // the starter robe is the robe chosen at creation
        if (_slot == "chest") {
            gear_visual__drop(_out, "outfit_robe");
            gear_visual__drop(_out, "outfit_start_");
            gear_visual__drop(_out, "outfit_wear_");          // Step 44: townsfolk clothes (overlays stay on top)
            gear_visual__add(_out, _t, _lid, _v.tint_primary);
            var _trim = _v.tint_secondary;
            if (_s.rarity != "common" && data_has("rarities", _s.rarity)) _trim = data_get(data_row("rarities", _s.rarity), "hex", _trim);
            gear_visual__add(_out, _t, _lid + "_trim", _trim);
        } else if (_slot == "legs") {
            gear_visual__add(_out, _t, _lid, _v.tint_secondary);
        } else if (_slot == "boots" || _slot == "gloves") {
            gear_visual__add(_out, _t, _lid, _v.tint_accent);
        } else {
            gear_visual__drop(_out, _v.layer + "_");
            gear_visual__add(_out, _t, _lid, _v.tint_primary);
        }
    }
    return { layers: _out, tints: _t };
}

/// @function gear_visual_bare_hands(layers)
/// @description A copy of a base look with nothing in either hand: the hero only holds what is equipped.
/// @returns {Array<String>}
function gear_visual_bare_hands(_layers) {
    var _out = array_create(array_length(_layers), "");
    array_copy(_out, 0, _layers, 0, array_length(_layers));
    gear_visual__drop(_out, "main_hand_");
    gear_visual__drop(_out, "off_hand_");
    return _out;
}

/// @function gear_visual_apply(actor, loadout)
/// @description Rebuilds a layered actor's drawn look from its base look and the loadout (allocates: call on a gear
///              change only). The animation keeps its clip and frame.
/// @returns {Bool} False for actors without a layered look
function gear_visual_apply(_a, _load) {
    var _N = _a[$ "anim"];
    if (_N == undefined || !_N.layered) return false;
    var _base = _N.layers;
    if (_a == equip_hero()) _base = gear_visual_bare_hands(_base);       // also cleans looks saved with the old staff
    var _c = gear_visual_compose(_base, _N.tints, _load);
    story_prologue_look(_a, _c.layers, _c.tints, _load);        // Step 40: prisoner rags, bruises, shackles
    _N.look = anim_look_create(_a.def.rig, _c.layers, _c.tints);
    if (_N.P != undefined) _N.P.look = _N.look;
    _N.dc_gen = -1;                                     // the cached draw parts belong to the old look
    _N.dressed = true;
    return true;
}
