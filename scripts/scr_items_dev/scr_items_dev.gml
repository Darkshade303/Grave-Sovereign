/// scr_items_dev (IDE folder Items) — Step 30 console commands, the temporary dev holding list and the item gallery.
///   give <def_id> [count] [rarity] [ilvl]     full pipeline; parks the stacks in the dev list (not saved)
///   iteminfo <def_id>        itemlist [type|tag]        itemroll <def_id> <ilvl> <rarity> <n> [seed]
///   itemgallery              paged icon grid (Left / Right page, Esc closes)
/// TODO(step-31): `give` moves to the real backpack and the dev list goes away.
/// Selftests: scr_items_selftests. Docs: docs/systems/items.md.

#macro ITEM_GAL_COLS    6
#macro ITEM_GAL_ROWS    4
#macro ITEM_GAL_CELL_W  100
#macro ITEM_GAL_CELL_H  60

/// @function item_dev_init()
/// @description Boot, after item_init and con_init.
function item_dev_init() {
    global.__itemdev = { held: [] };
    con_register("give", "give <def_id> [count] [rarity] [ilvl]: create an item (dev holding list)", item_dev__cmd_give,
        [{ name: "def_id", type: "string" }, { name: "count", type: "int", optional: true, def: 1 },
         { name: "rarity", type: "string", optional: true, def: "" }, { name: "ilvl", type: "int", optional: true, def: 0 }]);
    con_register("iteminfo", "iteminfo <def_id>: definition and tooltip lines", item_dev__cmd_info, [{ name: "def_id", type: "string" }]);
    con_register("itemlist", "itemlist [type|tag]: item ids (all, or one type / tag)", item_dev__cmd_list,
        [{ name: "filter", type: "string", optional: true, def: "" }]);
    con_register("itemroll", "itemroll <def_id> <ilvl> <rarity> <n> [seed]: roll n items from a private stream", item_dev__cmd_roll,
        [{ name: "def_id", type: "string" }, { name: "ilvl", type: "int" }, { name: "rarity", type: "string" },
         { name: "n", type: "int" }, { name: "seed", type: "int", optional: true, def: 1 }]);
    con_register("itemgallery", "itemgallery: every item icon with names and rarity frames", item_dev__cmd_gallery);
}

/// @function item_dev_held()
/// @returns {Array<Struct>} The dev holding list (not saved)
function item_dev_held() {
    return global.__itemdev.held;
}

/// @function item_dev_hold(stack)
/// @description Merges into matching held stacks first; what is left becomes its own stack.
/// @param {Struct} _s ItemStack (its count shrinks by what was merged)
/// @returns {Real} Units that did not fit into existing stacks
function item_dev_hold(_s) {
    var _held = global.__itemdev.held;
    var _left = _s.count;
    for (var _i = 0; _i < array_length(_held) && _left > 0; _i++) {
        if (item_can_merge(_held[_i], _s)) _left = item_merge(_held[_i], _s);
    }
    if (_left > 0) array_push(_held, _s);
    return _left;
}

/// Affix lines of a stack for the console.
function item_dev__print_affixes(_s) {
    var _fx = item_stat_effects(_s);
    var _k = 0;
    for (var _i = 0; _i < array_length(_s.affixes); _i++) {
        var _aid = _s.affixes[_i][$ "id"];
        var _row = data_row("affixes", _aid);
        var _n = (_row == undefined) ? 0 : array_length(_row.effects);
        var _txt = "";
        var _seen = 0;
        for (var _e = 0; _e < array_length(_fx); _e++) {
            if (_fx[_e].source != "affix") continue;
            if (_seen >= _k && _seen < _k + _n) _txt += (_txt == "" ? "" : ", ") + item__stat_text(_fx[_e]);
            _seen += 1;
        }
        _k += _n;
        con_print("    " + _aid + ": " + _txt);
    }
}

function item_dev__cmd_give(_a) {
    var _def = item_def(_a.def_id);
    if (_def == undefined) { con_error("unknown item '" + _a.def_id + "' (itemlist)"); return; }
    if (_a.rarity != "" && !data_has("rarities", _a.rarity)) { con_error("unknown rarity '" + _a.rarity + "'"); return; }
    var _left = clamp(_a.count, 1, 9999);
    var _made = 0;
    while (_left > 0) {
        var _opts = {};
        if (_a.rarity != "") _opts.rarity = _a.rarity;
        if (_a.ilvl > 0) _opts.ilvl = _a.ilvl;
        var _s = item_create(_a.def_id, min(_left, _def.stack_max), _opts);
        var _n = _s.count;
        _left -= _n;
        _made += _n;
        var _rest = item_dev_hold(_s);
        con_ok(item_name(_s) + ((_n > 1) ? " x" + string(_n) : "") + " [" + _s.rarity + ", ilvl " + string(_s.ilvl) + "]");
        if (_def.stack_max > 1 && _rest > 0 && _rest < _n) log_info("item", "give " + _s.def_id + ": " + string(_n - _rest) + " merged, remainder " + string(_rest));
        item_dev__print_affixes(_s);
    }
    var _held = item_dev_held();
    var _stacks = "";
    var _id = item_resolve_id(_a.def_id);
    for (var _i = 0; _i < array_length(_held); _i++) if (_held[_i].def_id == _id) _stacks += (_stacks == "" ? "" : " + ") + string(_held[_i].count);
    con_print("held " + _id + ": " + _stacks + " (stack_max " + string(_def.stack_max) + ", added " + string(_made) + ")");
}

function item_dev__cmd_info(_a) {
    var _def = item_def(_a.def_id);
    if (_def == undefined) { con_error("unknown item '" + _a.def_id + "' (itemlist)"); return; }
    var _id = item_resolve_id(_a.def_id);
    con_print(_id + ": " + _def.type + " / " + data_get(_def, "subtype", "-") + ", slot " + data_get(_def, "slot", "-") + ", icon " + _def.icon
        + ", stack " + string(_def.stack_max) + ", value " + string(_def.value) + ", dur " + string(_def.dur_max));
    var _s = new ItemStack(_id, 1);
    _s.ilvl = _def.ilvl; _s.rarity = _def.rarity; _s.dur = _def.dur_max;
    var _lines = item_describe(_s);
    for (var _i = 0; _i < array_length(_lines); _i++) con_print("  " + _lines[_i].text);
}

function item_dev__cmd_list(_a) {
    var _ids = data_ids("items");
    var _f = string_lower(_a.filter);
    var _row_txt = "", _n = 0;
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _d = data_row("items", _ids[_i]);
        if (_f != "" && _d.type != _f && !array_contains(data_get(_d, "tags", []), _f)) continue;
        _n += 1;
        _row_txt += _ids[_i] + "  ";
        if (string_length(_row_txt) > 70) { con_print(_row_txt); _row_txt = ""; }
    }
    if (_row_txt != "") con_print(_row_txt);
    con_print(string(_n) + " items" + ((_f != "") ? " of type / tag '" + _f + "'" : ""));
}

function item_dev__cmd_roll(_a) {
    var _def = item_def(_a.def_id);
    if (_def == undefined) { con_error("unknown item '" + _a.def_id + "' (itemlist)"); return; }
    if (!data_has("rarities", _a.rarity)) { con_error("unknown rarity '" + _a.rarity + "'"); return; }
    var _stream = rng_stream_create("itemroll", _a.seed);
    var _next = global.idgen.next_id;
    for (var _i = 0; _i < clamp(_a.n, 1, 50); _i++) {
        var _s = item_create(_a.def_id, 1, { ilvl: _a.ilvl, rarity: _a.rarity, quality: "roll", stream: _stream });
        con_print(string(_i + 1) + ". " + item_name(_s) + " (" + _s.quality + ", " + string(item_unit_value(_s)) + " crowns)");
        item_dev__print_affixes(_s);
    }
    global.idgen.next_id = _next;      // preview rolls use up no item ids
}

function item_dev__cmd_gallery(_a) {
    if (ui_find_screen("itemgallery") != undefined) { con_print("itemgallery already open"); return; }
    ui_push(item_dev_gallery_screen());
    con_ok("itemgallery open (close the console; Left / Right page, Esc closes)");
}

// =====================================================================================
// Gallery
// =====================================================================================

/// @function item_dev_gallery_entries()
/// @description One entry per item definition, then one per icon no definition uses.
/// @returns {Array<Struct>} [{key, label, rarity}]
function item_dev_gallery_entries() {
    var _out = [];
    var _used = {};
    var _ids = data_ids("items");
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _d = data_row("items", _ids[_i]);
        var _key = "icons/item/" + _d.icon;
        _used[$ _key] = true;
        array_push(_out, { key: _key, label: item_def_name(_ids[_i]), rarity: _d.rarity });
    }
    var _keys = asset_keys("icons/item/");
    for (var _k = 0; _k < array_length(_keys); _k++) {
        if (variable_struct_exists(_used, _keys[_k])) continue;
        array_push(_out, { key: _keys[_k], label: string_replace_all(string_delete(_keys[_k], 1, string_length("icons/item/")), "_", " "), rarity: "" });
    }
    return _out;
}

/// @function item_dev_gallery_screen()
/// @returns {Struct} The gallery screen
function item_dev_gallery_screen() {
    var _S = new UiScreen("itemgallery", { modal: true, pauses_game: true, dim: true });
    _S.data = { entries: item_dev_gallery_entries(), page: 0, pages: 1, page_l: undefined, grid: undefined };
    _S.data.pages = max(1, ceil(array_length(_S.data.entries) / (ITEM_GAL_COLS * ITEM_GAL_ROWS)));
    _S.on_push = item_dev__gallery_build;
    _S.on_update = item_dev__gallery_update;
    return _S;
}

function item_dev__gallery_build(_S) {
    var _M = _S.data;
    var _P = ui_box(_S.root, UiLayout.VSTACK, "panel_stone", 4, 8);
    ui_set_anchor(_P, 0.5, 0.5);
    ui_label(_P, T("itemgallery.title"), FontSize.TITLE, "title");
    _M.grid = ui_box(_P, UiLayout.NONE, "", 0, 0);
    ui_set_size(_M.grid, ITEM_GAL_COLS * ITEM_GAL_CELL_W, ITEM_GAL_ROWS * ITEM_GAL_CELL_H);
    _M.grid.on_draw = item_dev__gallery_draw;
    var _row = ui_box(_P, UiLayout.HSTACK, "", 8, 0);
    ui_button(_row, T("itemgallery.prev"), function(_w) { item_dev_gallery_page(_w.screen, -1); });
    ui_button(_row, T("itemgallery.next"), function(_w) { item_dev_gallery_page(_w.screen, 1); });
    ui_button(_row, T("itemgallery.close"), function(_w) { ui_pop(_w.screen); });
    _M.page_l = ui_label(_row, "", FontSize.BODY, "text");
    ui_label(_P, T("itemgallery.hint"), FontSize.BODY, "muted");
    item_dev_gallery_page(_S, 0);
}

/// @function item_dev_gallery_page(screen, delta)
/// @param {Struct} _S Gallery screen
/// @param {Real} _d Pages to move (wraps)
function item_dev_gallery_page(_S, _d) {
    var _M = _S.data;
    _M.page = ((_M.page + _d) mod _M.pages + _M.pages) mod _M.pages;
    if (_M.page_l != undefined) ui_widget_set_text(_M.page_l, T("itemgallery.page", [_M.page + 1, _M.pages, array_length(_M.entries)]));
}

function item_dev__gallery_update(_S) {
    var _nx = input_nav_x("ui_nav");
    if (_nx != 0 && ui_top() == _S) item_dev_gallery_page(_S, _nx);
}

function item_dev__gallery_draw(_w, _x, _y) {
    var _M = _w.screen.data;
    var _per = ITEM_GAL_COLS * ITEM_GAL_ROWS;
    var _first = _M.page * _per;
    var _n = min(_per, array_length(_M.entries) - _first);
    var _text = ui_theme_colour("text");
    for (var _i = 0; _i < _n; _i++) {
        var _e = _M.entries[_first + _i];
        var _cx = _x + (_i mod ITEM_GAL_COLS) * ITEM_GAL_CELL_W + ITEM_GAL_CELL_W div 2;
        var _cy = _y + (_i div ITEM_GAL_COLS) * ITEM_GAL_CELL_H;
        asset_draw(asset_frame(_e.key), _cx - 12, _cy + 2);
        var _col = _text;
        if (_e.rarity != "") {
            var _r = item_rarity(_e.rarity);
            asset_draw(asset_frame(_r.frame), _cx - 14, _cy);
            _col = asset_tint_colour(_r.hex);
        }
        ui_text_draw(_cx, _cy + 30, _e.label, FontSize.BODY, _col, 0.5, ITEM_GAL_CELL_W - 4);
    }
}
