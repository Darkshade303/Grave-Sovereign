/// scr_inv_screens (IDE folder UI) — Step 31 Inventory + Equipment screen (action `inventory`, I; pauses the game),
/// with an optional stash panel, tooltips with comparison, context menu, quantity selector and drag-and-drop.
/// Layout fits 640x360: paper-doll | backpack (tabs, grid, buttons, hotbar) | stash. Text is BODY (never SMALL).
/// Slot contents, runs and tooltips are rebuilt only when inv_version(), the tab or the compare toggle changes; the
/// per-frame path allocates nothing. Docs: docs/systems/inventory.md.

#macro INV_UI_COLS       8
#macro INV_UI_STASH_COLS 6
#macro INV_UI_GRID_H     178     // six rows of slots
#macro INV_UI_STAT_ROWS  6
#macro INV_UI_DOUBLE_MS  350

/// @function ui_inv_init()
function ui_inv_init() {
    global.__uiinv = { tab: 0, compare: true };
}

/// @function ui_inv_toggle()
/// @description I: opens over PLAYING (no other screen open), or closes the inventory and everything above it.
function ui_inv_toggle() {
    var _S = ui_find_screen("inventory");
    if (_S != undefined) { ui_pop(_S); return; }
    if (ui_top() != undefined || actor_player_hero() == undefined) return;
    ui_push(ui_inv_screen(undefined));
}

/// @function ui_inv_open(stash)
/// @description Opens the screen with a container beside the backpack (stash now, chests in Step 32).
function ui_inv_open(_stash) {
    var _S = ui_find_screen("inventory");
    if (_S != undefined) ui_pop(_S);
    ui_push(ui_inv_screen(_stash));
}

/// @function ui_inv_screen(stash)
/// @returns {Struct} A new screen
function ui_inv_screen(_stash) {
    var _S = new UiScreen("inventory", { modal: true, pauses_game: true, dim: true });
    _S.data = {
        stash: _stash, seen: -1, tab: global.__uiinv.tab,
        bag_w: [], stash_w: [], eq_w: array_create(EQUIP_N, undefined), hot_w: [], tab_b: [],
        stat_l: [], count_l: undefined, panel: undefined, stat_for: undefined, stat_ver: -1,
        look: undefined, player: undefined, last_w: undefined, last_ms: 0
    };
    _S.on_push = ui_inv__build;
    _S.on_update = ui_inv__update;
    return _S;
}

/// @function ui_inv_tab_of(stack)
/// @returns {Real} Tab of a stack: 1 gear, 2 consumables, 3 materials, 4 quest (0 is the All tab)
function ui_inv_tab_of(_s) {
    var _d = item_def(_s.def_id);
    if (_d == undefined) return 3;
    if (item_is_gear(_d) || _d.type == "tool") return 1;
    if (_d.type == "consumable" || _d.type == "food" || _d.type == "tome") return 2;
    if (_d.type == "quest" || _d.type == "key") return 4;
    return 3;
}

function ui_inv__tab_icon(_i) {
    static _n = ["tab_all", "tab_gear", "tab_consumables", "tab_materials", "tab_quest"];
    return _n[_i];
}

function ui_inv__slot(_parent, _kind, _ix) {
    var _w = ui_slot(_parent);
    _w.data = { kind: _kind, ix: _ix, icon: -1, frame: -1, run: undefined, lock: false, fav: false, dur: -1, broken: false, red: false,
                ghost: -1, has: false, equip_ix: -1 };
    _w.on_draw = ui_inv__draw_slot;
    _w.on_activate = ui_inv__activate;
    _w.on_context = ui_inv__context;
    _w.drag_source = ui_inv__drag;
    _w.drop_accepts = ui_inv__accepts;
    _w.on_drop = ui_inv__drop;
    _w.on_drag_end = ui_inv__drag_end;
    return _w;
}

function ui_inv__equip_slot(_M, _parent, _ix) {
    var _w = ui_inv__slot(_parent, "equip", _ix);
    _w.data.ghost = asset_frame("ui/equip_slot/" + equip_slot_id(_ix));
    _M.eq_w[_ix] = _w;
}

function ui_inv__build(_S) {
    var _M = _S.data;
    var _P = ui_box(_S.root, UiLayout.HSTACK, "panel_stone", 10, 8);
    ui_set_anchor(_P, 0.5, 0.5);
    _M.panel = _P;
    // ---------------- paper-doll: five slots | hero | five slots, three below, then the stat panel
    var _L = ui_box(_P, UiLayout.VSTACK, "", 2, 0);
    ui_label(_L, T("inv.title.equipment"), FontSize.BODY, "title");
    var _doll = ui_box(_L, UiLayout.HSTACK, "", 4, 0);
    var _left = ui_box(_doll, UiLayout.VSTACK, "", 2, 0);
    var _pv = ui_box(_doll, UiLayout.NONE, "panel_glass", 0, 0);
    ui_set_size(_pv, 66, 148);
    _pv.data = _M;
    _pv.on_draw = function(_w, _x, _y) {
        var _m = _w.data;
        if (_m.player != undefined) anim_player_draw(_m.player, _w.wx + _w.ww / 2, _w.wy + _w.wh / 2 + 24, 1, 2);
    };
    var _right = ui_box(_doll, UiLayout.VSTACK, "", 2, 0);
    static _lc = [2, 8, 3, 6, 4];       // head, amulet, chest, gloves, legs
    static _rc = [7, 0, 1, 9, 10];      // cloak, main hand, off hand, ring 1, ring 2
    for (var _i = 0; _i < 5; _i++) { ui_inv__equip_slot(_M, _left, _lc[_i]); ui_inv__equip_slot(_M, _right, _rc[_i]); }
    var _bottom = ui_box(_L, UiLayout.HSTACK, "", 4, 0);
    _bottom.ax = 0.5;
    ui_inv__equip_slot(_M, _bottom, 5);
    ui_inv__equip_slot(_M, _bottom, EQUIP_VESSEL);
    ui_inv__equip_slot(_M, _bottom, EQUIP_BAG);
    for (var _r = 0; _r < INV_UI_STAT_ROWS; _r++) {
        var _l = ui_label(_L, " ", FontSize.BODY, "text");
        array_push(_M.stat_l, _l);
    }
    // ---------------- backpack
    var _C = ui_box(_P, UiLayout.VSTACK, "", 4, 0);
    ui_label(_C, T("inv.title.backpack"), FontSize.BODY, "title");
    var _tabs = ui_box(_C, UiLayout.HSTACK, "", 2, 0);
    for (var _t = 0; _t < 5; _t++) {
        var _b = ui_button(_tabs, "0", ui_inv__on_tab, ui_inv__tab_icon(_t));
        _b.data = _t;
        _b.on_draw = function(_w, _x, _y) { if (_w.selected) render_rect_outline(_x, _y, _w.ww, _w.wh, ui_theme_colour("accent"), 1); };
        _b.tooltip = T("inv.tab." + string(_t));
        array_push(_M.tab_b, _b);
    }
    var _sc = ui_scroll(_C, 0, 2);
    ui_set_size(_sc, INV_UI_COLS * 30 + 9, INV_UI_GRID_H + 4);
    var _grid = ui_grid(_sc, INV_UI_COLS, 2);
    var _max = data_bal("inventory.max_slots", 60);
    for (var _k = 0; _k < _max; _k++) array_push(_M.bag_w, ui_inv__slot(_grid, "bag", _k));
    var _row = ui_box(_C, UiLayout.HSTACK, "", 6, 0);
    ui_button(_row, T("inv.btn.sort"), ui_inv__on_sort);
    _M.count_l = ui_label(_row, " ", FontSize.BODY, "muted");
    ui_label(_C, T("inv.title.hotbar"), FontSize.BODY, "muted");
    var _hot = ui_box(_C, UiLayout.HSTACK, "", 2, 0);
    for (var _h = 0; _h < SPELL_SLOTS; _h++) array_push(_M.hot_w, ui_inv__slot(_hot, "hot", _h));
    // ---------------- stash
    if (_M.stash != undefined) {
        var _R = ui_box(_P, UiLayout.VSTACK, "", 4, 0);
        ui_label(_R, T("inv.title." + _M.stash.kind), FontSize.BODY, "title");
        var _ssc = ui_scroll(_R, 0, 2);
        ui_set_size(_ssc, INV_UI_STASH_COLS * 30 + 9, INV_UI_GRID_H + 4);
        var _sg = ui_grid(_ssc, INV_UI_STASH_COLS, 2);
        for (var _s = 0; _s < _M.stash.capacity; _s++) array_push(_M.stash_w, ui_inv__slot(_sg, "stash", _s));
        ui_label(_R, T("inv.hint.quick"), FontSize.BODY, "muted", INV_UI_STASH_COLS * 30);
    }
    // hero preview: the drawn look, worn gear included (ui_inv__refresh follows later changes)
    var _hero = equip_hero();
    if (_hero != undefined && _hero.anim != undefined && _hero.anim.layered && _hero.def != undefined) {
        var _rig = _hero.def.rig;
        _M.look = _hero.anim.look;
        _M.player = anim_player_create(_M.look);
        anim_player_play(_M.player, anim_clip(_rig, "idle"));
        anim_player_set_dir(_M.player, max(0, anim_dir(_rig, "down")));
    }
    ui_inv__refresh(_S);
}

// =====================================================================================
// Refresh (on change only)
// =====================================================================================

/// The stack a slot widget shows.
function ui_inv__stack(_M, _w) {
    var _d = _w.data;
    switch (_d.kind) {
        case "bag": return inv_get(inv_backpack(), _d.ix);
        case "stash": return inv_get(_M.stash, _d.ix);
        case "equip": return equip_get(_d.ix);
    }
    return undefined;
}

function ui_inv__container(_M, _w) {
    return (_w.data.kind == "stash") ? _M.stash : inv_backpack();
}

/// Item text can hold "[", which the text engine reads as a tag.
function ui_inv__esc(_t) { return string_replace_all(_t, "[", "[["); }

function ui_inv__tag(_token, _text) { return "[c=" + _token + "]" + _text + "[/c]"; }

/// @function ui_inv_tooltip(stack, compare)
/// @returns {String} Tagged tooltip text: name in the rarity colour, details, requirements, comparison
function ui_inv_tooltip(_s, _compare) {
    var _lines = item_describe(_s);
    var _out = "";
    var _lv_req = (equip_requirement(_s) != undefined);
    for (var _i = 0; _i < array_length(_lines); _i++) {
        var _l = _lines[_i];
        var _t = ui_inv__esc(_l.text);
        switch (_l.kind) {
            case "name": _t = ui_inv__tag(item_rarity(_s.rarity).hex, _t); break;
            case "kind": case "flavor": case "value": _t = ui_inv__tag("muted", _t); break;
            case "affix": _t = ui_inv__tag("accent", _t); break;
            case "req": if (_lv_req) _t = ui_inv__tag("bad", _t); break;
            case "durability": if (item_is_broken(_s)) _t = ui_inv__tag("bad", _t); break;
        }
        _out += ((_i > 0) ? "\n" : "") + _t;        // TODO(step-35): the value line becomes buy / sell prices
    }
    if (_compare && equip_target_slot(_s) >= 0) {
        var _slot = equip_compare_slot(_s);
        if (equip_get(_slot) != _s) {
            var _d = equip_preview(_s);
            _out += "\n" + ui_inv__tag("title", T("inv.tip.compare"));
            if (array_length(_d) == 0) _out += "\n" + ui_inv__tag("muted", T("inv.tip.same"));
            for (var _k = 0; _k < array_length(_d); _k++) {
                _out += "\n" + ui_inv__tag((_d[_k].delta > 0) ? "good" : "bad", stats_format_delta(_d[_k].ix, _d[_k].delta) + " " + ui_inv__esc(stats_name(_d[_k].ix)));
            }
        }
    }
    return _out;
}

function ui_inv__fill(_M, _w, _s) {
    var _d = _w.data;
    _d.has = (_s != undefined);
    _d.run = undefined; _d.lock = false; _d.fav = false; _d.dur = -1; _d.broken = false; _d.red = false; _d.frame = -1; _d.icon = -1;
    if (_s == undefined) return;
    var _def = item_def(_s.def_id);
    _d.icon = inv_icon(_s);
    _d.frame = asset_frame(item_rarity(_s.rarity).frame);
    if (_s.count > 1) _d.run = ui_text_run(string(_s.count), FontSize.BODY);
    _d.lock = inv_is_locked(_s);
    _d.fav = inv_is_fav(_s);
    _d.broken = item_is_broken(_s);
    if (_def != undefined && _def.dur_max > 0 && _s.dur < _def.dur_max) _d.dur = _s.dur / _def.dur_max;
    if (_def != undefined && item_is_gear(_def)) _d.red = (equip_requirement(_s) != undefined);
}

function ui_inv__refresh(_S) {
    var _M = _S.data;
    var _who = equip_hero();
    if (_who != undefined && _who[$ "anim"] != undefined && _who.anim.layered && _M[$ "player"] != undefined) {
        _M.look = _who.anim.look;                    // Step 33: gear changes build a new look
        _M.player.look = _M.look;
    }
    _M.seen = inv_version();
    _M.stat_for = undefined;
    _M.stat_ver = -1;
    var _bag = inv_backpack();
    var _counts = [0, 0, 0, 0, 0];
    for (var _i = 0; _i < _bag.capacity; _i++) {
        var _s = _bag.slots[_i];
        if (_s == undefined) continue;
        _counts[0] += 1;
        _counts[ui_inv_tab_of(_s)] += 1;
    }
    for (var _t = 0; _t < 5; _t++) {
        ui_widget_set_text(_M.tab_b[_t], string(_counts[_t]));
        _M.tab_b[_t].selected = (_t == _M.tab);
        _M.tab_b[_t].tooltip = T("inv.tab." + string(_t)) + " (" + string(_counts[_t]) + ")";
    }
    // "All" maps cell = slot; a filtered tab packs the matching stacks into the first cells
    var _cell = 0;
    if (_M.tab > 0) {
        for (var _j = 0; _j < _bag.capacity; _j++) {
            var _q = _bag.slots[_j];
            if (_q != undefined && ui_inv_tab_of(_q) == _M.tab) { _M.bag_w[_cell].data.ix = _j; _cell += 1; }
        }
    } else {
        _cell = _bag.capacity;
        for (var _a = 0; _a < _cell; _a++) _M.bag_w[_a].data.ix = _a;
    }
    for (var _w = 0; _w < array_length(_M.bag_w); _w++) {
        var _wd = _M.bag_w[_w];
        var _show = (_w < _cell);
        if (_wd.shown != _show) ui_widget_set_shown(_wd, _show);
        if (!_show) continue;
        var _bs = inv_get(_bag, _wd.data.ix);
        ui_inv__fill(_M, _wd, _bs);
        _wd.tooltip = (_bs == undefined) ? "" : ui_inv_tooltip(_bs, global.__uiinv.compare);
    }
    for (var _k = 0; _k < array_length(_M.stash_w); _k++) {
        var _ss = inv_get(_M.stash, _k);
        ui_inv__fill(_M, _M.stash_w[_k], _ss);
        _M.stash_w[_k].tooltip = (_ss == undefined) ? "" : ui_inv_tooltip(_ss, global.__uiinv.compare);
    }
    for (var _e = 0; _e < EQUIP_N; _e++) {
        var _es = equip_get(_e);
        ui_inv__fill(_M, _M.eq_w[_e], _es);
        _M.eq_w[_e].tooltip = (_es == undefined) ? T("inv.slot." + equip_slot_id(_e)) : ui_inv_tooltip(_es, false);
    }
    for (var _h = 0; _h < SPELL_SLOTS; _h++) ui_inv__fill_hot(_M, _M.hot_w[_h]);
    ui_widget_set_text(_M.count_l, T("inv.slots", { used: _counts[0], max: _bag.capacity }));
}

function ui_inv__fill_hot(_M, _w) {
    var _d = _w.data;
    var _e = spell_hotbar_get(_d.ix);
    var _it = spell_bar_item(_e);
    _d.has = (_e != "");
    _d.icon = -1; _d.run = undefined; _d.red = false;
    if (_it != "" && item_def(_it) != undefined) {
        var _n = inv_count_def(inv_backpack(), _it);
        _d.icon = asset_frame("icons/item/" + item_def(_it).icon);
        _d.run = ui_text_run(string(_n), FontSize.BODY);
        _d.red = (_n == 0);
    } else if (_e != "" && spell_def(_e) != undefined) _d.icon = spell_def(_e).icon;
    _w.tooltip = (_e == "") ? T("inv.hot.empty", { n: _d.ix + 1 }) : ui_inv__esc(spell_bar_name(_e));
}

/// The stat panel: deltas of the hovered item, else the headline values.
function ui_inv__stats(_S, _w) {
    var _M = _S.data;
    var _h = equip_hero();
    var _s = (_w == undefined || !is_struct(_w.data) || _w.data.kind == "equip" || _w.data.kind == "hot") ? undefined : ui_inv__stack(_M, _w);
    if (_s != undefined && equip_target_slot(_s) < 0) _s = undefined;
    if (_s == _M.stat_for && _M.stat_ver == _M.seen) return;
    _M.stat_for = _s;
    _M.stat_ver = _M.seen;
    var _rows = [];
    if (_h != undefined) {
        static _head = ["hp_max", "mana_max", "stamina_max", "armor", "crit_chance", "move_speed"];
        var _delta = (_s == undefined) ? [] : equip_preview(_s);
        for (var _i = 0; _i < array_length(_delta) && array_length(_rows) < INV_UI_STAT_ROWS; _i++) {
            var _ix = _delta[_i].ix;
            array_push(_rows, stats_name(_ix) + "  " + stats_format_value(_ix, stats_val(_h, _ix)) + " "
                + ui_inv__tag((_delta[_i].delta > 0) ? "good" : "bad", stats_format_delta(_ix, _delta[_i].delta)));
        }
        for (var _k = 0; _k < array_length(_head) && array_length(_rows) < INV_UI_STAT_ROWS; _k++) {
            var _hx = stats_index(_head[_k]);
            var _seen = false;
            for (var _q = 0; _q < array_length(_delta); _q++) if (_delta[_q].ix == _hx) _seen = true;
            if (_hx >= 0 && !_seen) array_push(_rows, stats_name(_hx) + "  " + stats_format_value(_hx, stats_val(_h, _hx)));
        }
    }
    for (var _r = 0; _r < INV_UI_STAT_ROWS; _r++) ui_widget_set_text(_M.stat_l[_r], (_r < array_length(_rows)) ? _rows[_r] : " ");
}

function ui_inv__update(_S, _dt) {
    var _M = _S.data;
    if (_M.player != undefined) anim_player_update(_M.player);
    if (ui_top() != _S) return;
    if (input_pressed("ui_tab_prev")) ui_inv__set_tab(_S, (_M.tab + 4) mod 5);
    if (input_pressed("ui_tab_next")) ui_inv__set_tab(_S, (_M.tab + 1) mod 5);
    if (input_pressed("inv_sort")) ui_inv__sort(_S);
    if (input_pressed("inv_compare")) { global.__uiinv.compare = !global.__uiinv.compare; _M.seen = -1; }
    var _f = ui_focus_get(_S);
    if (_f != undefined && _f.kind == UiKind.SLOT && is_struct(_f.data)) {
        if (input_pressed("inv_menu")) ui_inv__context(_f, _f.wx + _f.ww, _f.wy);
        if (input_pressed("inv_split")) ui_inv__split_prompt(_M, _f);
        if (input_pressed("inv_fav")) ui_inv__flag(_M, _f, "fav");
    }
    if (_M.seen != inv_version()) ui_inv__refresh(_S);
    var _hov = (global.__ui.nav_mode == UiNavMode.POINTER) ? global.__ui.hover : _f;
    ui_inv__stats(_S, (_hov != undefined && _hov.kind == UiKind.SLOT) ? _hov : undefined);
}

function ui_inv__set_tab(_S, _t) {
    _S.data.tab = _t;
    _S.data.seen = -1;
    global.__uiinv.tab = _t;
}

function ui_inv__on_tab(_w) { ui_inv__set_tab(_w.screen, _w.data); }

function ui_inv__sort(_S) {
    inv_sort(inv_backpack());
    if (_S.data.stash != undefined) inv_sort(_S.data.stash);
}

function ui_inv__on_sort(_w) { ui_inv__sort(_w.screen); }

// =====================================================================================
// Drawing (no allocation)
// =====================================================================================

function ui_inv__draw_slot(_w, _x, _y) {
    var _d = _w.data;
    var _s = _w.ww;
    var _a = _w.dragging ? 0.35 : 1;
    if (_d.icon < 0) {
        if (_d.ghost >= 0) asset_draw(_d.ghost, _x + 2, _y + 2, false, c_white, 0.55, 1);
    } else {
        asset_draw(_d.icon, _x + 2, _y + 2, false, c_white, _a, 1);
        if (_d.frame >= 0) asset_draw(_d.frame, _x, _y, false, c_white, _a, 1);
        if (_d.red) render_rect(_x + 2, _y + 2, _s - 4, _s - 4, c_red, 0.3);
        if (_d.broken) { render_rect(_x + 2, _y + 2, _s - 4, _s - 4, c_red, 0.45); asset_draw(ui_icon("broken"), _x + 8, _y + 8, false, c_white, 1, 1); }
        if (_d.lock) asset_draw(ui_icon("lock"), _x - 1, _y - 1, false, c_white, 1, 1);
        if (_d.fav) asset_draw(ui_icon("star"), _x + _s - 11, _y - 1, false, c_white, 1, 1);
        if (_d.dur >= 0) {
            render_rect(_x + 3, _y + _s - 4, _s - 6, 2, c_black, 0.8);
            render_rect(_x + 3, _y + _s - 4, (_s - 6) * _d.dur, 2, ui_theme_colour((_d.dur > 0.25) ? "good" : "bad"), 1);
        }
        if (_d.run != undefined) ui_text_draw_run(_d.run, _x + _s - 2 - _d.run.w, _y + _s - 11, ui_theme_colour("text"), _a, 0, 0, UiFx.OUTLINE, ui_theme_colour("shadow"));
    }
    // during a drag every equipment slot that would take the item glows
    if (_d.kind == "equip" && ui_drag_active()) {
        var _p = ui_drag_payload();
        if (_p.type == "item" && _p.target == _d.ix) render_rect_outline(_x, _y, _s, _s, ui_theme_colour("good"), 0.9);
    }
}

// =====================================================================================
// Actions
// =====================================================================================

/// Toasts a result code of inv_ / equip_ operations.
function ui_inv__report(_why, _s = undefined) {
    if (_why == "") return;
    if (_why == "compacted") { ui_toast(T("inv.msg.compacted"), "warn", 3); return; }
    if (_why == "empty" || _why == "invalid") return;
    ui_toast(equip_reason_text(_why, _s), "bad", 3);
}

/// Use, wear or take off: the double-click action.
function ui_inv__primary(_M, _w) {
    var _s = ui_inv__stack(_M, _w);
    if (_s == undefined) return;
    if (_w.data.kind == "equip") { ui_inv__report(equip_unequip(_w.data.ix), _s); return; }
    var _c = ui_inv__container(_M, _w);
    if (equip_target_slot(_s) >= 0) ui_inv__report(equip_from(_c, _w.data.ix), _s);
    else ui_inv__report(inv_use(_c, _w.data.ix), _s);
}

/// Shift+click: to the other open container, else to / from the equipment.
function ui_inv__quick(_M, _w) {
    var _s = ui_inv__stack(_M, _w);
    if (_s == undefined) return;
    var _ix = _w.data.ix;
    if (_w.data.kind == "equip") ui_inv__report(equip_unequip(_ix, (_M.stash != undefined) ? _M.stash : undefined), _s);
    else if (_w.data.kind == "stash") ui_inv__report(inv_quick_move(_M.stash, _ix, inv_backpack()), _s);
    else if (_M.stash != undefined) ui_inv__report(inv_quick_move(inv_backpack(), _ix, _M.stash), _s);
    else if (equip_target_slot(_s) >= 0) ui_inv__report(equip_from(inv_backpack(), _ix), _s);
}

function ui_inv__activate(_w) {
    var _M = _w.screen.data;
    if (_w.data.kind == "hot") return;
    if (keyboard_check(vk_shift)) { ui_inv__quick(_M, _w); _M.last_w = undefined; return; }
    if (_M.last_w == _w && current_time - _M.last_ms <= INV_UI_DOUBLE_MS) {
        _M.last_w = undefined;
        ui_inv__primary(_M, _w);
        return;
    }
    _M.last_w = _w;
    _M.last_ms = current_time;
}

function ui_inv__flag(_M, _w, _flag) {
    if (_w.data.kind != "bag" && _w.data.kind != "stash") return;
    inv_flag_toggle(ui_inv__container(_M, _w), _w.data.ix, _flag);
}

function ui_inv__split_prompt(_M, _w) {
    if (_w.data.kind != "bag" && _w.data.kind != "stash") return;
    var _s = ui_inv__stack(_M, _w);
    if (_s == undefined || _s.count < 2) return;
    ui_inv_quantity(T("inv.menu.split"), 1, _s.count - 1, max(1, _s.count div 2), method({ c: ui_inv__container(_M, _w), i: _w.data.ix }, function(_n) {
        ui_inv__report(inv_split(c, i, _n));
    }));
}

/// Drop to the ground; stacks ask how many.
function ui_inv__drop_prompt(_c, _i) {
    var _s = inv_get(_c, _i);
    if (_s == undefined) return;
    if (inv_is_locked(_s)) { ui_inv__report("locked"); return; }
    if (_s.count < 2) { ui_inv__report(inv_drop(_c, _i)); return; }
    ui_inv_quantity(T("inv.menu.drop"), 1, _s.count, _s.count, method({ c: _c, i: _i }, function(_n) {
        ui_inv__report(inv_drop(c, i, _n));
    }));
}

function ui_inv__context(_w, _x, _y) {
    var _M = _w.screen.data;
    var _d = _w.data;
    var _items = [], _acts = [];
    if (_d.kind == "hot") {
        if (spell_hotbar_get(_d.ix) == "") return;
        array_push(_items, T("inv.menu.clear")); array_push(_acts, "clear");
    } else {
        var _s = ui_inv__stack(_M, _w);
        if (_s == undefined) return;
        var _def = item_def(_s.def_id);
        if (_d.kind == "equip") { array_push(_items, T("inv.menu.unequip")); array_push(_acts, "primary"); }
        else {
            if (equip_target_slot(_s) >= 0) { array_push(_items, T("inv.menu.equip")); array_push(_acts, "primary"); }
            else if (_def != undefined && is_struct(_def[$ "use"])) { array_push(_items, T("inv.menu.use")); array_push(_acts, "primary"); }
            if (_s.count > 1) { array_push(_items, T("inv.menu.split")); array_push(_acts, "split"); }
            if (_M.stash != undefined) { array_push(_items, T((_d.kind == "stash") ? "inv.menu.to_bag" : "inv.menu.to_stash")); array_push(_acts, "quick"); }
            array_push(_items, T("inv.menu.drop")); array_push(_acts, "drop");
            array_push(_items, T(inv_is_locked(_s) ? "inv.menu.unlock" : "inv.menu.lock")); array_push(_acts, "lock");
            array_push(_items, T(inv_is_fav(_s) ? "inv.menu.unfav" : "inv.menu.fav")); array_push(_acts, "fav");
        }
        array_push(_items, T("inv.menu.inspect")); array_push(_acts, "inspect");
    }
    ui_context_open(_x, _y, _items, method({ M: _M, w: _w, acts: _acts }, function(_ix) {
        if (_ix >= 0) ui_inv__do(M, w, acts[_ix]);
    }));
}

function ui_inv__do(_M, _w, _act) {
    var _ix = _w.data.ix;
    switch (_act) {
        case "primary": ui_inv__primary(_M, _w); break;
        case "split": ui_inv__split_prompt(_M, _w); break;
        case "quick": ui_inv__quick(_M, _w); break;
        case "drop": ui_inv__drop_prompt(ui_inv__container(_M, _w), _ix); break;
        case "lock": ui_inv__flag(_M, _w, "lock"); break;
        case "fav": ui_inv__flag(_M, _w, "fav"); break;
        case "clear": spell_hotbar_clear(_ix); _M.seen = -1; break;
        case "inspect":
            var _s = ui_inv__stack(_M, _w);
            if (_s != undefined) ui_inv_inspect(_s);
            break;
    }
}

// ---- drag and drop ----------------------------------------------------------------------------------------------

function ui_inv__drag(_w) {
    var _M = _w.screen.data;
    var _d = _w.data;
    if (_d.kind == "hot") {
        if (spell_hotbar_get(_d.ix) == "") return undefined;
        return { type: "bar", id: spell_hotbar_get(_d.ix), count: 1, icon: _d.icon, from: _d.ix, target: -1 };
    }
    var _s = ui_inv__stack(_M, _w);
    if (_s == undefined) return undefined;
    var _t = (_d.kind == "equip" || equip_check(_s) != "") ? -1 : equip_target_slot(_s);
    return { type: "item", id: _s.def_id, count: _s.count, icon: _d.icon, from: _d.ix, target: _t, kind: _d.kind };
}

function ui_inv__accepts(_w, _p) {
    var _M = _w.screen.data;
    var _d = _w.data;
    if (_d.kind == "hot") {
        if (_p.type == "bar") return true;
        var _def = item_def(_p.id);
        return _p.type == "item" && _def != undefined && is_struct(_def[$ "use"]);
    }
    if (_p.type != "item") return false;
    if (_d.kind == "equip") {
        if (_p.kind == "equip") return false;
        var _c = (_p.kind == "stash") ? _M.stash : inv_backpack();
        var _s = inv_get(_c, _p.from);
        return _s != undefined && equip_check(_s, _d.ix) == "";
    }
    return true;
}

function ui_inv__drop(_w, _p, _src) {
    var _M = _w.screen.data;
    var _d = _w.data;
    _M.last_w = undefined;
    if (_d.kind == "hot") {
        if (_p.type == "bar") spell_hotbar_swap(_p.from, _d.ix);
        else spell_hotbar_assign(_d.ix, "item:" + _p.id);
        _M.seen = -1;
        return true;
    }
    var _dst = ui_inv__container(_M, _w);
    if (_p.kind == "equip") {
        var _s = equip_get(_p.from);
        var _there = inv_get(_dst, _d.ix);
        // onto an item that fits the same slot: swap; else take off into that slot
        if (_there != undefined && equip_check(_there, _p.from) == "") ui_inv__report(equip_from(_dst, _d.ix, _p.from), _there);
        else ui_inv__report(equip_unequip(_p.from, _dst, _d.ix), _s);
        return true;
    }
    var _from = (_p.kind == "stash") ? _M.stash : inv_backpack();
    if (_d.kind == "equip") {
        var _it = inv_get(_from, _p.from);
        ui_inv__report(equip_from(_from, _p.from, _d.ix), _it);
        return true;
    }
    ui_inv__report(inv_move(_from, _p.from, _dst, _d.ix));
    return true;
}

/// A drag released outside the window drops to the ground (hotbar entries are just cleared).
function ui_inv__drag_end(_w, _ok) {
    if (_ok || !mouse_check_button_released(mb_left)) return;
    var _M = _w.screen.data;
    var _P = _M.panel;
    var _mx = render_mouse_gui_x(), _my = render_mouse_gui_y();
    if (_mx >= _P.wx && _mx < _P.wx + _P.ww && _my >= _P.wy && _my < _P.wy + _P.wh) return;
    var _d = _w.data;
    switch (_d.kind) {
        case "hot": spell_hotbar_clear(_d.ix); _M.seen = -1; break;
        case "bag": case "stash": ui_inv__drop_prompt(ui_inv__container(_M, _w), _d.ix); break;
    }
}

// =====================================================================================
// Quantity selector and inspect
// =====================================================================================

/// @function ui_inv_quantity(title, lo, hi, start, callback)
/// @description Small modal: -10 -1 [n] +1 +10, OK / Cancel. callback(n) only on OK.
/// @returns {Struct} The screen
function ui_inv_quantity(_title, _lo, _hi, _start, _cb) {
    var _S = new UiScreen("quantity", { modal: true, transparent: true, dim: true });
    _S.data = { title: _title, lo: _lo, hi: _hi, n: clamp(_start, _lo, _hi), cb: _cb, label: undefined };
    _S.on_push = function(_s) {
        var _P = ui_box(_s.root, UiLayout.VSTACK, "panel_stone", 8, 10);
        ui_set_anchor(_P, 0.5, 0.5);
        ui_label(_P, _s.data.title, FontSize.TITLE, "title");
        _s.data.label = ui_label(_P, string(_s.data.n) + " / " + string(_s.data.hi), FontSize.TITLE, "text");
        var _row = ui_box(_P, UiLayout.HSTACK, "", 4, 0);
        static _steps = [-10, -1, 1, 10];
        static _names = ["-10", "-1", "+1", "+10"];
        for (var _i = 0; _i < 4; _i++) {
            var _b = ui_button(_row, _names[_i], function(_w) {
                var _m = _w.screen.data;
                _m.n = clamp(_m.n + _w.data, _m.lo, _m.hi);
                ui_widget_set_text(_m.label, string(_m.n) + " / " + string(_m.hi));
            });
            _b.data = _steps[_i];
            _b.req_w = 30;
        }
        var _row2 = ui_box(_P, UiLayout.HSTACK, "", 8, 0);
        ui_button(_row2, T("inv.btn.ok"), function(_w) {
            var _m = _w.screen.data;
            ui_pop(_w.screen);
            _m.cb(_m.n);
        });
        ui_button(_row2, T("inv.btn.cancel"), function(_w) { ui_pop(_w.screen); });
    };
    ui_push(_S);
    return _S;
}

/// @function ui_inv_inspect(stack)
/// @returns {Struct} The screen
function ui_inv_inspect(_s) {
    var _S = new UiScreen("inspect", { modal: true, transparent: true, dim: true });
    _S.close_outside = true;
    _S.data = ui_inv_tooltip(_s, false);
    _S.on_push = function(_sc) {
        var _P = ui_box(_sc.root, UiLayout.VSTACK, "panel_stone", 8, 12);
        ui_set_anchor(_P, 0.5, 0.5);
        ui_label(_P, _sc.data, FontSize.BODY, "text", 240);
        ui_button(_P, T("inv.btn.close"), function(_w) { ui_pop(_w.screen); });
    };
    ui_push(_S);
    return _S;
}
