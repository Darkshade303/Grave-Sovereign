// scr_story_effects (IDE folder Story) — Step 38: the one effect registry of cutscenes (37), dialogue (38) and quests
// (39). An effect is {type, ...fields}. run(e, ctx) returns true on success; a failure is logged and never blocks the
// caller. ctx = {label, vars (run-local, for expr), undo (journal array or undefined), shop (set by open_shop)}.
// Undo entries are the ones cut__undo understands: {kind: "flag"|"var"|"give"|"take", key, was, scope}.
// quest_event / gold come from quest_init. open_guild {screen, hall} opens a guild screen (Step 56). Docs: docs/systems/dialogue.md.

/// @function story_effects_init()
/// @description Boot, after story_init.
function story_effects_init() {
    global.__fx_story = { types: {} };
    story_effect_register("flag", ["key"], story_fx__flag);
    story_effect_register("var", ["key"], story_fx__var);
    story_effect_register("give_item", ["item"], story_fx__give);
    story_effect_register("take_item", ["item"], story_fx__take);
    story_effect_register("grant_xp", ["amount"], story_fx__xp);
    story_effect_register("learn_recipe", ["recipe"], story_fx__recipe);
    story_effect_register("open_shop", ["shop"], story_fx__shop);
    story_effect_register("start_quest", ["quest"], function(_e, _ctx) { cut_quest_request(_e.quest); return true; });
    // `quest_event` and `gold` are registered by quest_init (Step 39)
    story_effect_register("rep", ["faction", "amount"], function(_e, _ctx) {        // Step 52: faction standing or town deeds
        return crime_rep_add(string(_e.faction), _e.amount);
    });
    story_effect_register("hear_rumours", [], function(_e, _ctx) {                   // Step 49: the person tells what they know about the hero
        var _c = dlg_active();
        if (_c == undefined) return true;
        var _n = npc_get(_c.npc);
        if (_n != undefined) rumour_hear(_n.npc_id);
        return true;
    });
    story_effect_register("open_guild", [], function(_e, _ctx) {                     // Step 56: a guild screen (default the board)
        if (!variable_global_exists("__guild") || global.__guild == undefined) return true;
        guild_open_screen(data_get(_e, "screen", "board"), data_get(_e, "hall", ""));  // "" = the hall the hero is in / nearest
        return true;
    });
}

/// @function story_effect_register(type, required_fields, fn)
function story_effect_register(_type, _required, _fn) {
    global.__fx_story.types[$ _type] = { required: _required, fn: _fn };
}

/// @function story_effect_check(effect)
/// @returns {String} "" or what is wrong with it
function story_effect_check(_e) {
    if (!is_struct(_e) || !is_string(_e[$ "type"])) return "an effect needs a type";
    var _T = global.__fx_story.types[$ _e[$ "type"]];
    if (_T == undefined) return "unknown effect type '" + _e[$ "type"] + "'";
    for (var _i = 0; _i < array_length(_T.required); _i++) {
        if (!variable_struct_exists(_e, _T.required[_i])) return _e[$ "type"] + " needs '" + _T.required[_i] + "'";
    }
    return "";
}

/// @function story_effect_ctx(label, [vars], [undo])
/// @returns {Struct}
function story_effect_ctx(_label, _vars = undefined, _undo = undefined) {
    return { label: _label, vars: _vars, undo: _undo, shop: undefined };
}

/// @function story_effect_run(effect, ctx)
/// @returns {Bool}
function story_effect_run(_e, _ctx) {
    var _err = story_effect_check(_e);
    var _ok = false;
    if (_err == "") {
        try { _ok = global.__fx_story.types[$ _e[$ "type"]].fn(_e, _ctx); }
        catch (_ex) { _err = log_exception_text(_ex); }
        if (!_ok && _err == "") _err = _e[$ "type"] + " failed";
    }
    if (_err != "") log_warn("story", _ctx.label + ": " + _err);
    return _ok;
}

/// @function story_effects_run(list, ctx)
/// @description Every effect once, in order. Returns how many failed.
/// @returns {Real}
function story_effects_run(_list, _ctx) {
    if (!is_array(_list)) return 0;
    var _bad = 0;
    for (var _i = 0; _i < array_length(_list); _i++) if (!story_effect_run(_list[_i], _ctx)) _bad += 1;
    return _bad;
}

// ---- built-ins --------------------------------------------------------------------------------------------------

function story_fx__flag(_e, _ctx) {
    var _scope = data_get(_e, "scope", "");
    if (_scope == "actor") _scope = (story_ctx_actor() >= 0) ? "actor:" + string(story_ctx_actor()) : STORY_GLOBAL;
    else if (_scope == "town") _scope = (story_ctx_town() != "") ? "town:" + story_ctx_town() : STORY_GLOBAL;
    else if (_scope == "") _scope = story_scope_of(_e.key);
    var _v = variable_struct_exists(_e, "value") ? _e.value : true;
    if (is_array(_ctx.undo)) array_push(_ctx.undo, { kind: "flag", key: _e.key, was: story_flag_raw_in(_scope, _e.key), scope: _scope });
    story_flag_set_in(_scope, _e.key, _v);
    if (_v != undefined && story_expr_truth(_v)) craft_flag_set(_e.key);     // Step 34: recipes taught by a flag
    return true;
}

/// key "$name" writes a run variable; any other key a saved story variable. `expr` wins over `value`.
function story_fx__var(_e, _ctx) {
    var _expr = data_get(_e, "expr", "");
    var _v = (_expr != "") ? story_expr_eval(_expr, _ctx.vars, _ctx.label) : data_get(_e, "value", 0);
    if (string_char_at(_e.key, 1) == "$") {
        if (!is_struct(_ctx.vars)) return false;
        _ctx.vars[$ string_delete(_e.key, 1, 1)] = _v;
        return true;
    }
    if (is_array(_ctx.undo)) array_push(_ctx.undo, { kind: "var", key: _e.key, was: story_var_raw(_e.key), scope: STORY_GLOBAL });
    story_var_set(_e.key, _v);
    return true;
}

function story_fx__give(_e, _ctx) {
    var _n = cut__give_items(_e.item, max(0, floor(data_get(_e, "count", 1))));
    if (_n > 0 && is_array(_ctx.undo)) array_push(_ctx.undo, { kind: "give", key: _e.item, was: _n });
    return _n > 0;
}

/// Taking what the hero does not have is not an error (Step 37 behaviour).
function story_fx__take(_e, _ctx) {
    var _n = inv_remove_def(inv_backpack(), _e.item, max(0, floor(data_get(_e, "count", 1))));
    if (_n > 0 && is_array(_ctx.undo)) array_push(_ctx.undo, { kind: "take", key: _e.item, was: _n });
    return true;
}

function story_fx__xp(_e, _ctx) {
    var _h = actor_player_hero();
    if (_h == undefined) return false;
    stats_add_xp(_h, max(0, floor(_e.amount)), "story");
    return true;
}

function story_fx__recipe(_e, _ctx) {
    if (craft_recipe(_e.recipe) == undefined) return false;
    craft_learn(_e.recipe);
    return true;
}

/// Only records the request; the conversation closes itself and opens the shop (dlg runtime).
function story_fx__shop(_e, _ctx) {
    if (shop_def(_e.shop) == undefined) return false;
    _ctx.shop = { shop: _e.shop, after: data_get(_e, "after_shop", "") };
    return true;
}
