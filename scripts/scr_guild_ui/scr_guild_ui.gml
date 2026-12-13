// scr_guild_ui (IDE folder UI) — Step 56 part B: the guild screens on the Step 17 kit. Quest board (filters, sort,
// search, locked rows greyed with the reason, accept / abandon; keyboard and pad through the kit's focus), the desk
// (registration, turn-in, card, vault, broker, training, roster, supply table), the registration form, the turn-in list,
// the card, the roster and the broker report. Readable text uses the BODY / TITLE fonts only. Logic: scr_guild*.

#macro GUILD_UI_W 600

// =====================================================================================
// Quest board
// =====================================================================================

/// @function guild_ui_board_open(hall_id)
/// @description Registered with guild_board_ui_set: Part A's guild_board_open (refresh first) calls it.
function guild_ui_board_open(_hid) {
    if (ui_find_screen("guild_board") != undefined) return;
    var _S = new UiScreen("guild_board", { modal: true, pauses_game: true, dim: true });
    _S.data = { hall: _hid, f: guild_board_filter_new(), rank_mode: 0, rows: [], shown: [], sel_pid: -1 };
    _S.on_push = guild_ui__board_build;
    ui_push(_S);
}

function guild_ui__board_build(_S) {
    var _M = _S.data;
    var _H = guild_hall(_M.hall);
    var _P = ui_box(_S.root, UiLayout.VSTACK, "panel_stone", 6, 10);
    ui_set_anchor(_P, 0.5, 0.5);
    ui_label(_P, T("guild.ui.board_title", { hall: (_H == undefined) ? _M.hall : guild_hall_name(_H) }), FontSize.TITLE, "title");
    var _fr = ui_box(_P, UiLayout.HSTACK, "", 4, 0);
    _M.b_rank = ui_button(_fr, "", guild_ui__on_rank);
    _M.b_type = ui_button(_fr, "", guild_ui__on_type);
    _M.b_dist = ui_button(_fr, "", guild_ui__on_dist);
    _M.b_reward = ui_button(_fr, "", guild_ui__on_reward);
    _M.b_sort = ui_button(_fr, "", guild_ui__on_sort);
    _M.search = ui_input(_fr, "", 24, T("guild.ui.search"), 96);
    _M.search.on_change = function(_w, _v) { var _m = _w.screen.data; _m.f.text = _v; guild_ui__board_refresh(_m); };
    _M.count = ui_label(_P, "", FontSize.BODY, "muted");
    _M.list = ui_list(_P, [], undefined);
    ui_set_size(_M.list, GUILD_UI_W, 132);
    _M.list.on_change = function(_w, _ix) { guild_ui__board_select(_w.screen.data, _ix); };
    var _hd = ui_box(_P, UiLayout.HSTACK, "", 4, 0);
    _M.i_rank = ui_icon_w(_hd, -1, 12, "");
    _M.i_type = ui_icon_w(_hd, -1, 12, "");
    _M.detail = ui_label(_hd, T("guild.ui.detail_none"), FontSize.BODY, "text", GUILD_UI_W - 40);
    _M.note = ui_label(_P, "", FontSize.BODY, "warn", GUILD_UI_W);
    var _br = ui_box(_P, UiLayout.HSTACK, "", 8, 0);
    _M.b_accept = ui_button(_br, T("guild.ui.accept"), guild_ui__on_accept);
    _M.b_abandon = ui_button(_br, T("guild.ui.abandon"), guild_ui__on_abandon);
    ui_button(_br, T("guild.ui.close"), function(_w) { ui_pop(_w.screen); });
    guild_ui__board_refresh(_M);
}

function guild_ui__rank_label(_M) {
    switch (_M.rank_mode) {
        case 0: return T("guild.ui.own");
        case 1: return T("guild.ui.any");
    }
    return guild_rank_id(_M.rank_mode - 2);
}

/// Re-reads the postings, filters and sorts them, rebuilds the list (keeps the selected posting when it is still shown).
function guild_ui__board_refresh(_M) {
    var _L = guild_board_postings(_M.hall);
    _M.rows = [];
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _st = _L[_i].st;
        if (_st == "open" || _st == "taken" || _st == "taken_by_npc") array_push(_M.rows, guild_posting_view(_L[_i]));
    }
    _M.shown = guild_board_filter(_M.rows, _M.f);
    var _items = array_create(array_length(_M.shown), "");
    var _sel = 0;
    for (var _j = 0; _j < array_length(_M.shown); _j++) {
        var _r = _M.shown[_j];
        var _nm = (_r.rpt < 1) ? _r.name + " " + T("questgen.board.repeat", { m: string_format(_r.rpt, 1, 2) }) : _r.name;     // Step 57
        var _line = T("guild.board.row", { rank: _r.rank, name: _nm, kind: T("guild.type." + _r.kind), tiles: _r.tiles, min: _r.minutes,
            crowns: _r.crowns, days: _r.days, state: T("guild.state." + _r.state) });
        if (_r.why != "" && _r.why != "closed" && _r.state == "open") _line = "[c=muted]" + _line + " - " + guild_why_text(_r.why, _r.n) + "[/c]";
        else if (_r.state == "taken") _line = "[c=good]" + _line + "[/c]";
        _items[_j] = _line;
        if (_r.pid == _M.sel_pid) _sel = _j;
    }
    _M.list.sel = _sel;
    ui_list_set_items(_M.list, _items);
    ui_widget_set_text(_M.count, T("guild.ui.shown", { n: array_length(_M.shown), m: array_length(_M.rows) }) + ((array_length(_M.rows) == 0) ? "  " + T("guild.board.empty") : ""));
    ui_widget_set_text(_M.b_rank, T("guild.ui.rank", { v: guild_ui__rank_label(_M) }));
    ui_widget_set_text(_M.b_type, T("guild.ui.type", { v: (_M.f.kind == "") ? T("guild.ui.any") : T("guild.type." + _M.f.kind) }));
    ui_widget_set_text(_M.b_dist, T("guild.ui.dist", { v: (_M.f.max_tiles < 0) ? T("guild.ui.any") : T("guild.ui.tiles", { n: _M.f.max_tiles }) }));
    ui_widget_set_text(_M.b_reward, T("guild.ui.reward", { v: string(_M.f.min_reward) }));
    ui_widget_set_text(_M.b_sort, T("guild.ui.sort", { v: T("guild.ui.sort_by." + _M.f.sort) }));
    ui_widget_set_text(_M.note, guild_open_now() ? "" : T("guild.ui.closed_note"));
    guild_ui__board_select(_M, _sel);
}

function guild_ui__board_select(_M, _ix) {
    if (_ix < 0 || _ix >= array_length(_M.shown) || guild_posting(_M.shown[_ix].pid) == undefined) {
        _M.sel_pid = -1;
        ui_widget_set_text(_M.detail, T("guild.ui.detail_none"));
        _M.i_rank.icon = -1;
        _M.i_type.icon = -1;
        ui_widget_set_enabled(_M.b_accept, false);
        ui_widget_set_enabled(_M.b_abandon, false);
        return;
    }
    var _r = _M.shown[_ix];
    _M.sel_pid = _r.pid;
    var _P = guild_posting(_r.pid);
    var _d = quest_def(_r.q);
    var _g = quest_gen_pg(_P);                                    // Step 57: a generated posting's own rank, risk, level
    var _st = T("guild.state." + _r.state);
    if (_r.why != "" && _r.state == "open") _st += "  " + T("guild.ui.locked", { why: guild_why_text(_r.why, _r.n) });
    else if (_r.warn) _st += "  [c=warn]" + T("guild.msg.warn_above") + "[/c]";
    var _desc = (_d.summary != "") ? dlg_text(_d.summary, guild__params(_P)) : "";
    if (_r.gen != "") {                                           // Step 57: why it was posted, who pays, the repeat rate
        _desc += "\n" + T("questgen.board.reason", { why: _r.reason }) + "\n" + _r.payer;
        if (_r.rpt < 1) _desc += "  " + T("questgen.board.repeat", { m: string_format(_r.rpt, 1, 2) });
    }
    ui_widget_set_text(_M.detail, T("guild.ui.detail", { name: _r.name, kind: T("guild.type." + _r.kind), rank: _r.rank,
        lv: string(_g.level) + "-" + string(_g.level_max), risk: string_format(_g.risk, 1, 1), desc: _desc, place: guild_posting_place(_P),
        tiles: _r.tiles, min: _r.minutes, crowns: _r.crowns, points: round(guild_base_points(_r.rank, _g.risk) * _r.rpt), days: _r.days, state: _st }));
    _M.i_rank.icon = asset_frame("status/guild_rank/" + string_lower(_r.rank));
    _M.i_type.icon = asset_frame("status/guild_type/" + _r.kind);
    ui_widget_set_enabled(_M.b_accept, _r.state == "open" && _r.why == "");
    ui_widget_set_enabled(_M.b_abandon, _r.state == "taken" && !_g.trial);
}

function guild_ui__on_rank(_w) {
    var _M = _w.screen.data;
    _M.rank_mode = (_M.rank_mode + 1) mod (guild_rank_count() + 2);
    var _n = guild_rank_count();
    if (_M.rank_mode == 0) { var _d = guild_board_filter_new(); _M.f.rank_lo = _d.rank_lo; _M.f.rank_hi = _d.rank_hi; }
    else if (_M.rank_mode == 1) { _M.f.rank_lo = 0; _M.f.rank_hi = _n - 1; }
    else { _M.f.rank_lo = _M.rank_mode - 2; _M.f.rank_hi = _M.rank_mode - 2; }
    guild_ui__board_refresh(_M);
}

function guild_ui__on_type(_w) {
    var _M = _w.screen.data;
    var _T = global.__guild.types;
    var _ix = array_get_index(_T, _M.f.kind);
    var _next = (_ix < 0) ? 0 : _ix + 1;
    if (_next < array_length(_T) && _T[_next] == "trial") _next += 1;            // trials are not posted
    _M.f.kind = (_next >= array_length(_T)) ? "" : _T[_next];
    guild_ui__board_refresh(_M);
}

function guild_ui__on_dist(_w) {
    var _M = _w.screen.data;
    _M.f.max_tiles = (_M.f.max_tiles < 0) ? 100 : ((_M.f.max_tiles == 100) ? 250 : -1);
    guild_ui__board_refresh(_M);
}

function guild_ui__on_reward(_w) {
    static _steps = [0, 25, 50, 100, 250];
    var _M = _w.screen.data;
    var _ix = array_get_index(_steps, _M.f.min_reward);
    _M.f.min_reward = _steps[(_ix + 1) mod array_length(_steps)];
    guild_ui__board_refresh(_M);
}

function guild_ui__on_sort(_w) {
    static _keys = ["rank", "distance", "reward", "days"];
    var _M = _w.screen.data;
    var _ix = array_get_index(_keys, _M.f.sort);
    _M.f.sort = _keys[(_ix + 1) mod array_length(_keys)];
    guild_ui__board_refresh(_M);
}

function guild_ui__on_accept(_w) {
    var _M = _w.screen.data;
    if (_M.sel_pid < 0) return;
    var _why = guild_accept(_M.sel_pid);
    if (_why != "") ui_toast(guild_why_text(_why, 0), "bad", 5);
    guild_ui__board_refresh(_M);
}

function guild_ui__on_abandon(_w) {
    var _M = _w.screen.data;
    if (_M.sel_pid < 0) return;
    var _pid = _M.sel_pid;
    ui_modal_open(T("guild.ui.abandon"), T("guild.ui.abandon_q"), [T("guild.ui.abandon"), T("guild.ui.close")], method({ M: _M, pid: _pid }, function(_i) {
        if (_i != 0) return;
        var _why = guild_abandon(pid);
        if (_why != "") ui_toast(guild_why_text(_why, 0), "bad", 5);
        guild_ui__board_refresh(M);
    }));
}

// =====================================================================================
// Desk (the clerk's counter)
// =====================================================================================

/// @function guild_ui_desk_open(hall_id)
function guild_ui_desk_open(_hid) {
    if (ui_find_screen("guild_desk") != undefined) return;
    var _S = new UiScreen("guild_desk", { modal: true, pauses_game: true, dim: true });
    _S.data = { hall: _hid };
    _S.on_push = guild_ui__desk_build;
    _S.on_focus = function(_s) { if (_s.data[$ "status"] != undefined) guild_ui__desk_refresh(_s.data); };
    ui_push(_S);
}

function guild_ui__desk_build(_S) {
    var _M = _S.data;
    var _H = guild_hall(_M.hall);
    var _P = ui_box(_S.root, UiLayout.VSTACK, "panel_stone", 5, 10);
    ui_set_anchor(_P, 0.5, 0.5);
    ui_label(_P, T("guild.ui.desk_title", { hall: (_H == undefined) ? _M.hall : guild_hall_name(_H) }), FontSize.TITLE, "title");
    _M.status = ui_label(_P, "", FontSize.BODY, "text", 360);
    var _big = (_H != undefined && _H.type != "outpost");
    var _hid = _M.hall;
    var _add = function(_parent, _text, _screen, _hid) {
        var _b = ui_button(_parent, _text, function(_w) { guild_open_screen(_w.data.screen, _w.data.hall); });
        _b.data = { screen: _screen, hall: _hid };
        _b.req_w = 240;
        return _b;
    };
    _M.b_register = _add(_P, T("guild.ui.b_register"), "register", _hid);
    _M.b_turnin = _add(_P, T("guild.ui.b_turnin"), "turnin", _hid);
    _add(_P, T("guild.ui.b_board"), "board", _hid);
    _M.b_card = _add(_P, T("guild.ui.b_card"), "card", _hid);
    _M.b_reissue = ui_button(_P, "", function(_w) {
        var _why = guild_card_reissue();
        if (_why != "") ui_toast(guild_why_text(_why, data_get(global.__guild.RG, "reissue_fee", 25)), "bad", 5);
        guild_ui__desk_refresh(_w.screen.data);
    });
    _M.b_reissue.req_w = 240;
    _M.b_vault = undefined; _M.b_broker = undefined; _M.b_train = undefined;
    if (_big) {
        _M.b_vault = _add(_P, T("guild.ui.b_vault"), "vault", _hid);
        _M.b_broker = _add(_P, T("guild.ui.b_broker"), "broker", _hid);
        _M.b_train = _add(_P, "", "training", _hid);
        _add(_P, T("guild.ui.b_roster"), "roster", _hid);
        _add(_P, T("guild.ui.b_shop"), "shop", _hid);
        _add(_P, T("guild.ui.b_repair"), "repair", _hid);
    } else ui_label(_P, T("guild.ui.outpost_note"), FontSize.BODY, "muted", 360);
    var _c = ui_button(_P, T("guild.ui.close"), function(_w) { ui_pop(_w.screen); });
    _c.req_w = 240;
    guild_ui__desk_refresh(_M);
}

function guild_ui__desk_refresh(_M) {
    var _reg = guild_registered();
    ui_widget_set_text(_M.status, _reg ? guild_card_line() : T("guild.ui.not_member"));
    ui_widget_set_shown(_M.b_register, !_reg);
    var _ready = _reg ? array_length(guild_ready_postings()) : 0;
    ui_widget_set_text(_M.b_turnin, T("guild.ui.b_turnin") + ((_ready > 0) ? " (" + string(_ready) + ")" : ""));
    ui_widget_set_enabled(_M.b_turnin, _reg);
    ui_widget_set_enabled(_M.b_card, _reg);
    ui_widget_set_text(_M.b_reissue, T("guild.ui.b_reissue", { n: data_get(global.__guild.RG, "reissue_fee", 25) }));
    ui_widget_set_shown(_M.b_reissue, _reg && !guild_card_has());
    if (_M.b_vault != undefined) ui_widget_set_enabled(_M.b_vault, _reg);
    if (_M.b_broker != undefined) ui_widget_set_enabled(_M.b_broker, _reg);
    if (_M.b_train != undefined) {
        var _C = data_get(global.__guild.BN, "training", {});
        ui_widget_set_text(_M.b_train, T("guild.ui.b_train", { price: data_get(_C, "price", 40), left: guild_training_left() }));
        ui_widget_set_enabled(_M.b_train, _reg && guild_training_left() > 0);
    }
}

// =====================================================================================
// Registration form
// =====================================================================================

/// @function guild_ui_register_open(hall_id)
function guild_ui_register_open(_hid) {
    if (ui_find_screen("guild_register") != undefined) return;
    var _S = new UiScreen("guild_register", { modal: true, pauses_game: true, dim: true });
    _S.data = { hall: _hid, alias: data_get(global.__guild.RG, "default_alias", "mage"), name: guild__hero_name() };
    if (global.__guild.st.expelled && global.__guild.st.alias != "") _S.data.alias = global.__guild.st.alias;
    _S.on_push = guild_ui__register_build;
    ui_push(_S);
}

function guild_ui__register_build(_S) {
    var _M = _S.data;
    var _P = ui_box(_S.root, UiLayout.VSTACK, "panel_stone", 6, 10);
    ui_set_anchor(_P, 0.5, 0.5);
    ui_label(_P, T("guild.ui.reg_title"), FontSize.TITLE, "title");
    var _nr = ui_box(_P, UiLayout.HSTACK, "", 6, 0);
    ui_label(_nr, T("guild.ui.reg_name"), FontSize.BODY, "text");
    _M.name_w = ui_input(_nr, _M.name, 24, T("guild.ui.reg_name"), 180);
    _M.name_w.on_change = function(_w, _v) { _w.screen.data.name = string_trim(_v); };
    _M.b_alias = ui_button(_P, "", function(_w) {
        var _m = _w.screen.data;
        var _A = guild_aliases();
        var _ix = array_get_index(_A, _m.alias);
        _m.alias = _A[(_ix + 1) mod max(1, array_length(_A))];
        guild_ui__register_refresh(_m);
    });
    _M.b_alias.req_w = 240;
    ui_label(_P, T("guild.ui.reg_alias_note"), FontSize.BODY, "muted", 300);
    _M.fee = ui_label(_P, "", FontSize.BODY, "text");
    _M.why = ui_label(_P, "", FontSize.BODY, "bad", 300);
    var _br = ui_box(_P, UiLayout.HSTACK, "", 8, 0);
    _M.b_go = ui_button(_br, T("guild.ui.reg_go"), function(_w) {
        var _m = _w.screen.data;
        var _why = guild_register(_m.alias, _m.hall, _m.name);
        if (_why != "") { ui_toast(guild_why_text(_why, guild_fee()), "bad", 5); guild_ui__register_refresh(_m); return; }
        ui_pop(_w.screen);
    });
    ui_button(_br, T("guild.ui.close"), function(_w) { ui_pop(_w.screen); });
    guild_ui__register_refresh(_M);
}

function guild_ui__register_refresh(_M) {
    ui_widget_set_text(_M.b_alias, T("guild.ui.reg_alias", { v: T("guild.alias." + _M.alias) }));
    ui_widget_set_text(_M.fee, T("guild.ui.reg_fee", { n: guild_fee() }));
    var _c = guild_register_check(_M.alias, _M.hall);
    ui_widget_set_text(_M.why, (_c.why == "") ? "" : guild_why_text(_c.why, _c.n));
    ui_widget_set_enabled(_M.b_go, _c.why == "" && guild_open_now());
    if (_c.why == "" && !guild_open_now()) ui_widget_set_text(_M.why, T("guild.why.closed"));
}

// =====================================================================================
// Turn-in list
// =====================================================================================

/// @function guild_ui_turnin_open(hall_id)
function guild_ui_turnin_open(_hid) {
    if (ui_find_screen("guild_turnin") != undefined) return;
    var _S = new UiScreen("guild_turnin", { modal: true, pauses_game: true, dim: true });
    _S.data = { hall: _hid, rows: [] };
    _S.on_push = function(_s) {
        var _M = _s.data;
        var _P = ui_box(_s.root, UiLayout.VSTACK, "panel_stone", 6, 10);
        ui_set_anchor(_P, 0.5, 0.5);
        ui_label(_P, T("guild.ui.turnin_title"), FontSize.TITLE, "title");
        _M.list = ui_list(_P, [], undefined);
        ui_set_size(_M.list, 440, 120);
        _M.list.on_change = function(_w, _ix) { guild_ui__turnin_select(_w.screen.data); };
        _M.why = ui_label(_P, "", FontSize.BODY, "bad", 440);
        var _br = ui_box(_P, UiLayout.HSTACK, "", 8, 0);
        _M.b_go = ui_button(_br, T("guild.ui.turnin_go"), function(_w) {
            var _m = _w.screen.data;
            if (_m.list.sel < 0 || _m.list.sel >= array_length(_m.rows)) return;
            var _why = guild_turn_in(_m.rows[_m.list.sel].pid, _m.hall);
            if (_why != "") ui_toast(guild_why_text(_why, 0), "bad", 5);
            guild_ui__turnin_refresh(_m);
        });
        ui_button(_br, T("guild.ui.close"), function(_w) { ui_pop(_w.screen); });
        guild_ui__turnin_refresh(_M);
    };
    ui_push(_S);
}

function guild_ui__turnin_refresh(_M) {
    _M.rows = guild_active_postings();
    var _items = [];
    for (var _i = 0; _i < array_length(_M.rows); _i++) {
        var _P = _M.rows[_i];
        var _ok = guild_turn_in_check(_P.pid, _M.hall) == "";
        array_push(_items, (_ok ? "[c=good]" : "[c=muted]") + quest_title(_P.inst) + "[/c]");
    }
    if (array_length(_items) == 0) _items = [T("guild.ui.turnin_none")];
    ui_list_set_items(_M.list, _items);
    guild_ui__turnin_select(_M);
}

function guild_ui__turnin_select(_M) {
    var _ix = _M.list.sel;
    if (_ix < 0 || _ix >= array_length(_M.rows)) { ui_widget_set_text(_M.why, ""); ui_widget_set_enabled(_M.b_go, false); return; }
    var _why = guild_turn_in_check(_M.rows[_ix].pid, _M.hall);
    ui_widget_set_text(_M.why, (_why == "") ? "" : guild_why_text(_why, 0));
    ui_widget_set_enabled(_M.b_go, _why == "");
}

// =====================================================================================
// Card
// =====================================================================================

/// @function guild_ui_card_open()
function guild_ui_card_open() {
    if (ui_find_screen("guild_card") != undefined) return;
    var _S = new UiScreen("guild_card", { modal: true, pauses_game: true, dim: true });
    _S.on_push = function(_s) {
        var _G = global.__guild, _St = _G.st;
        var _P = ui_box(_s.root, UiLayout.VSTACK, "panel_parchment", 5, 12);
        ui_set_anchor(_P, 0.5, 0.5);
        ui_label(_P, T("guild.ui.card_title"), FontSize.TITLE, "title");
        if (!_St.reg || !guild_card_has()) {
            ui_label(_P, T("guild.ui.card_none"), FontSize.BODY, "text", 260);
        } else {
            var _rid = guild_rank_id(_St.rank);
            var _top = ui_box(_P, UiLayout.HSTACK, "", 8, 0);
            ui_icon_w(_top, asset_frame("icons/guild/card_" + string_lower(_rid)), 24, "");
            var _col = ui_box(_top, UiLayout.VSTACK, "", 2, 0);
            ui_label(_col, _St.name, FontSize.TITLE, "text");
            ui_label(_col, T("guild.ui.card_alias", { alias: T("guild.alias." + _St.alias) }), FontSize.BODY, "muted");
            var _rr = ui_box(_P, UiLayout.HSTACK, "", 4, 0);
            ui_icon_w(_rr, asset_frame("status/guild_rank/" + string_lower(_rid)), 12, "");
            ui_label(_rr, T("guild.ui.card_rank", { rank: _rid }), FontSize.BODY, "text");
            var _lo = guild_rank_points(_St.rank);
            var _top_rank = (_St.rank + 1 >= guild_rank_count());
            var _hi = _top_rank ? _lo : guild_rank_points(_St.rank + 1);
            ui_label(_P, T("guild.ui.card_points", { points: _St.points, next: _hi }), FontSize.BODY, "text");
            ui_bar(_P, "xp", _top_rank ? 1 : clamp((_St.points - _lo) / max(1, _hi - _lo), 0, 1), false, 220);
            var _sv = guild_standing();
            ui_label(_P, T("guild.ui.card_standing", { band: T("law.band." + guild_standing_band()), v: round(_sv) }), FontSize.BODY, "text");
            ui_label(_P, T("guild.ui.card_vault", { n: guild_vault_slots(_St.rank) }), FontSize.BODY, "text");
            ui_label(_P, T("guild.ui.card_discount", { n: round(guild_discount() * 100) }), FontSize.BODY, "text");
            if (guild_on_probation()) ui_label(_P, T("guild.ui.card_probation", { n: _St.probation_until + 1 }), FontSize.BODY, "text");
            var _t = _St.trial;
            if (_t != undefined) {
                var _ob = "";
                var _oid = _t[$ "observer"] ?? -1;
                if (_t.observed && _oid >= 0) { var _on = npc_get(_oid); _ob = T("guild.ui.card_observed", { name: (_on == undefined) ? "?" : _on.name }); }
                ui_label(_P, T("guild.ui.card_trial", { rank: _t.rank, obs: _ob }), FontSize.BODY, "warn", 260);
            }
        }
        ui_button(_P, T("guild.ui.close"), function(_w) { ui_pop(_w.screen); });
    };
    ui_push(_S);
}

// =====================================================================================
// Roster and broker (text screens)
// =====================================================================================

/// @function guild_ui_roster_open(hall_id)
/// @description Branches list the adventurers registered at that hall; the HQ lists everyone.
function guild_ui_roster_open(_hid) {
    var _H = guild_hall(_hid);
    var _all = (_H == undefined || _H.hq);
    var _rows = guild_roster(_all ? "" : _hid);
    var _items = [];
    for (var _i = 0; _i < array_length(_rows); _i++) {
        var _r = _rows[_i];
        array_push(_items, T("guild.ui.roster_row", { rank: guild_rank_id(_r.rank), name: _r.name, cls: T("npc.class." + _r.cls), lv: _r.level,
            dead: _r.dead ? T("guild.ui.roster_dead") : "" }));
    }
    if (array_length(_items) == 0) _items = [T("guild.ui.roster_empty")];
    guild_ui__list_screen("guild_roster", T("guild.ui.roster_title", { hall: (_H == undefined) ? _hid : guild_hall_name(_H) }), _items);
}

/// @function guild_ui_broker_open(hall_id)
function guild_ui_broker_open(_hid) {
    var _R = guild_broker_report(_hid);
    var _items = ["[c=title]" + T("guild.ui.broker_market") + "[/c]"];
    for (var _i = 0; _i < array_length(_R.market); _i++) array_push(_items, _R.market[_i]);
    array_push(_items, "[c=title]" + T("guild.ui.broker_danger") + "[/c]");
    for (var _j = 0; _j < array_length(_R.danger); _j++) array_push(_items, _R.danger[_j]);
    array_push(_items, "[c=title]" + T("guild.ui.broker_rumours") + "[/c]");
    for (var _k = 0; _k < array_length(_R.rumours); _k++) array_push(_items, _R.rumours[_k]);
    guild_ui__list_screen("guild_broker", T("guild.ui.broker_title"), _items);
}

/// A titled list of text rows with a Close button.
function guild_ui__list_screen(_name, _title, _items) {
    if (ui_find_screen(_name) != undefined) return;
    var _S = new UiScreen(_name, { modal: true, pauses_game: true, dim: true });
    _S.data = { title: _title, items: _items };
    _S.on_push = function(_s) {
        var _P = ui_box(_s.root, UiLayout.VSTACK, "panel_stone", 6, 10);
        ui_set_anchor(_P, 0.5, 0.5);
        ui_label(_P, _s.data.title, FontSize.TITLE, "title");
        var _l = ui_list(_P, _s.data.items, undefined);
        ui_set_size(_l, 520, 200);
        ui_button(_P, T("guild.ui.close"), function(_w) { ui_pop(_w.screen); });
    };
    ui_push(_S);
}

// =====================================================================================
// Training confirmation
// =====================================================================================

/// @function guild_ui_training_open(hall_id)
function guild_ui_training_open(_hid) {
    var _C = data_get(global.__guild.BN, "training", {});
    ui_modal_open(T("guild.ui.train_title"), T("guild.ui.train_body", { price: data_get(_C, "price", 40), left: guild_training_left() }),
        [T("guild.ui.train_go"), T("guild.ui.train_no")], method({ hid: _hid }, function(_i) {
            if (_i != 0) return;
            var _why = guild_training_start(hid);
            if (_why != "") ui_toast(guild_why_text(_why, 0), "bad", 5);
            else { var _d = ui_find_screen("guild_desk"); if (_d != undefined) ui_pop(_d); }
        }));
}
