// scr_econ_inspect (IDE folder Debug) — Step 50 part B: the economy inspector (`econ inspect`). Left: the route graph
// (roads coloured by danger, towns, caravans). Right: one town's 30-day price chart of one good, its shortages and
// requests, its recent trades (goods flows), CPI and money supply. Rectangles only. Docs: docs/systems/economy.md.

#macro ECONINS_OWNER "econ_inspect"
#macro ECONINS_X     8
#macro ECONINS_Y     40
#macro ECONINS_MAP   240
#macro ECONINS_RX    268
#macro ECONINS_CW    330
#macro ECONINS_CH    80

/// @function econ_inspect_init()
function econ_inspect_init() {
    global.__econins = { open: false, town: 0, good: 0, age: 1000, runs: [], buttons: [], box: [0, 0, 1, 1], pts: {}, title: undefined };
    var _labels = ["< Town", "Town >", "< Good", "Good >", "Close"];
    for (var _i = 0; _i < array_length(_labels); _i++) {
        array_push(global.__econins.buttons, { label: _labels[_i], run: undefined, bx: ECONINS_RX + _i * 72, by: ECONINS_Y + 4, bw: 68, bh: 20 });
    }
    render_register(RenderPass.GUI, ECONINS_OWNER, econ_inspect__draw, 861);
    con_register("econ inspect", "econ inspect: route graph, caravans, price charts, shortages, CPI and money supply (again to close)", econ_inspect__cmd);
}

/// @function econ_inspect_shutdown()
function econ_inspect_shutdown() {
    if (!variable_global_exists("__econins")) return;
    render_unregister_owner(ECONINS_OWNER);
    if (global.__econins.open) input_ctx_remove(ECONINS_OWNER);
}

function econ_inspect__cmd(_a) {
    var _I = global.__econins;
    if (_I.open) { econ_inspect__set_open(false); return; }
    if (!econ_ready()) econ_ensure();
    if (!econ_trade_ensure_graph()) { con_error("no route graph yet: the world is not loaded"); return; }
    econ_inspect__set_open(true);
    con_ok("economy inspector open (click a town square; buttons pick town and good)");
}

function econ_inspect__set_open(_on) {
    var _I = global.__econins;
    if (_on == _I.open) return;
    _I.open = _on;
    _I.age = 1000;
    if (_on) { econ_inspect__layout(); input_ctx_push(InputCtx.UI, ECONINS_OWNER); }
    else input_ctx_remove(ECONINS_OWNER);
}

/// Map box from the towns' road points.
function econ_inspect__layout() {
    var _I = global.__econins;
    var _order = global.__ecs.order;
    var _x0 = infinity, _y0 = infinity, _x1 = -infinity, _y1 = -infinity;
    _I.pts = {};
    for (var _i = 0; _i < array_length(_order); _i++) {
        var _p = econ_town_point(_order[_i]);
        _I.pts[$ _order[_i]] = _p;
        _x0 = min(_x0, _p[0]); _y0 = min(_y0, _p[1]); _x1 = max(_x1, _p[0]); _y1 = max(_y1, _p[1]);
    }
    if (_x0 > _x1) { _x0 = 0; _y0 = 0; _x1 = WORLD_TILES * TILE; _y1 = WORLD_TILES * TILE; }
    var _pad = 32 * TILE;
    _I.box = [_x0 - _pad, _y0 - _pad, max(1, _x1 - _x0 + 2 * _pad), max(1, _y1 - _y0 + 2 * _pad)];
}

function econ_inspect__mx(_px) { var _b = global.__econins.box; return ECONINS_X + 8 + floor((_px - _b[0]) / max(_b[2], _b[3]) * ECONINS_MAP); }
function econ_inspect__my(_py) { var _b = global.__econins.box; return ECONINS_Y + 28 + floor((_py - _b[1]) / max(_b[2], _b[3]) * ECONINS_MAP); }

/// @function econ_inspect_update()
/// @description obj_game Step. Free while the inspector is closed.
function econ_inspect_update() {
    var _I = global.__econins;
    if (!_I.open) return;
    if (mouse_check_button_pressed(mb_left)) econ_inspect__click(render_win_to_gui_x(window_mouse_get_x()), render_win_to_gui_y(window_mouse_get_y()));
    if (!_I.open) return;
    _I.age += 1;
    if (_I.age >= 30) { _I.age = 0; econ_inspect__refresh(); }
}

function econ_inspect__click(_mx, _my) {
    var _I = global.__econins;
    var _nt = max(1, array_length(global.__ecs.order)), _ng = max(1, econ_good_count());
    for (var _i = 0; _i < array_length(_I.buttons); _i++) {
        var _b = _I.buttons[_i];
        if (_mx < _b.bx || _my < _b.by || _mx >= _b.bx + _b.bw || _my >= _b.by + _b.bh) continue;
        switch (_i) {
            case 0: _I.town = (_I.town - 1 + _nt) mod _nt; break;
            case 1: _I.town = (_I.town + 1) mod _nt; break;
            case 2: _I.good = (_I.good - 1 + _ng) mod _ng; break;
            case 3: _I.good = (_I.good + 1) mod _ng; break;
            default: econ_inspect__set_open(false); return;
        }
        _I.age = 1000;
        return;
    }
    var _order = global.__ecs.order;
    for (var _t = 0; _t < array_length(_order); _t++) {
        var _p = _I.pts[$ _order[_t]];
        if (_p == undefined) continue;
        if (abs(_mx - econ_inspect__mx(_p[0])) <= 4 && abs(_my - econ_inspect__my(_p[1])) <= 4) { _I.town = _t; _I.age = 1000; return; }
    }
}

function econ_inspect__refresh() {
    var _I = global.__econins;
    var _G = global.__ecs;
    var _order = _G.order;
    if (array_length(_order) == 0) return;
    _I.town = clamp(_I.town, 0, array_length(_order) - 1);
    var _id = _order[_I.town];
    var _E = econ_town(_id);
    var _T = town_get(_id);
    var _gid = econ_good(_I.good).id;
    var _lines = [];
    if (_E == undefined || _T == undefined) array_push(_lines, _id + ": no economy yet");
    else {
        array_push(_lines, T(_T.name_key) + "  pop " + string(_E.pop) + "  treasury " + string(_T.treasury) + "  trade score " + string(_E.trade));
        array_push(_lines, _gid + ": stock " + string(round(_E.stock[_I.good])) + " / target " + string(round(_E.tg[_I.good])) + ", price "
            + string(round(econ_price(_id, _gid) * 100) / 100) + " cr (x" + string(round(_E.pm[_I.good] * 100) / 100) + ")");
        var _sh = econ_shortages(_id);
        array_push(_lines, "short: " + ((array_length(_sh) == 0) ? "nothing" : util_str_join(_sh, ", ")));
        var _rq = econ_requests(_id);
        var _rs = "";
        for (var _r = 0; _r < array_length(_rq); _r++) _rs += ((_r > 0) ? ", " : "") + econ_good(_rq[_r].g).id + " " + string(_rq[_r].qty) + " @" + string(_rq[_r].unit);
        array_push(_lines, "requests: " + ((_rs == "") ? "none" : _rs));
        var _log = econ_trade_log();
        var _fl = "";
        var _shown = 0;
        for (var _l = array_length(_log) - 1; _l >= 0 && _shown < 2; _l--) {
            if (_log[_l].from != _id && _log[_l].to != _id) continue;
            _fl += ((_shown > 0) ? "; " : "") + _log[_l].good + " " + string(_log[_l].qty) + ((_log[_l].from == _id) ? " to " + _log[_l].to : " from " + _log[_l].from);
            _shown += 1;
        }
        array_push(_lines, "flows: " + ((_fl == "") ? "none yet" : _fl));
    }
    var _S = global.__ectr.stats;
    array_push(_lines, "CPI " + string(round(_G.cpi * 1000) / 1000) + ", money " + string(econ_money_supply()) + ", caravans " + string(array_length(econ_caravans()))
        + ", trips " + string(_S.done) + ", lost " + string(econ_trade__metric_loss()) + "%");
    _I.runs = [];
    for (var _k = 0; _k < array_length(_lines); _k++) array_push(_I.runs, ui_text_build(_lines[_k], FontSize.BODY, 0));
    for (var _b = 0; _b < array_length(_I.buttons); _b++) if (_I.buttons[_b].run == undefined) _I.buttons[_b].run = ui_text_build(_I.buttons[_b].label, FontSize.BODY, 0);
}

function econ_inspect__draw() {
    var _I = global.__econins;
    if (_I == undefined || !_I.open || array_length(_I.runs) == 0) return;
    render_rect(ECONINS_X - 4, ECONINS_Y - 4, 628, 318, c_black, 0.85);
    // roads: dots along every route, green (safe) to red (danger 0.5 or more)
    var _keys = econ_route_keys();
    for (var _k = 0; _k < array_length(_keys); _k++) {
        var _E = econ_route_by_key(_keys[_k]);
        if (_E == undefined || _E.a > _E.b) continue;                 // one direction is enough
        var _col = merge_colour(c_lime, c_red, clamp(_E.danger * 2, 0, 1));
        for (var _p = 0; _p + 1 < array_length(_E.pts); _p += 4) render_rect(econ_inspect__mx(_E.pts[_p]), econ_inspect__my(_E.pts[_p + 1]), 1, 1, _col, 1);
    }
    // towns: white = selected, orange = something in shortage
    var _order = global.__ecs.order;
    for (var _t = 0; _t < array_length(_order); _t++) {
        var _pt = _I.pts[$ _order[_t]];
        if (_pt == undefined) continue;
        var _short = array_length(econ_shortages(_order[_t])) > 0;
        render_rect(econ_inspect__mx(_pt[0]) - 2, econ_inspect__my(_pt[1]) - 2, 5, 5, _short ? make_colour_rgb(230, 140, 40) : make_colour_rgb(150, 150, 170), 1);
        if (_t == _I.town) render_rect_outline(econ_inspect__mx(_pt[0]) - 4, econ_inspect__my(_pt[1]) - 4, 9, 9, c_white, 1);
    }
    // caravans
    var _cvs = econ_caravans();
    var _now = clock_total();
    for (var _c = 0; _c < array_length(_cvs); _c++) {
        var _at = econ_trade__pos(_cvs[_c], _now);
        render_rect(econ_inspect__mx(_at[0]) - 1, econ_inspect__my(_at[1]) - 1, 3, 3, c_yellow, 1);
    }
    // 30-day chart of the chosen good in the chosen town (multiplier 0.5 .. 3.0, line at 1.0)
    var _cx = ECONINS_RX, _cy = ECONINS_Y + 34;
    render_rect(_cx, _cy, ECONINS_CW, ECONINS_CH, make_colour_rgb(30, 30, 40), 1);
    var _id = (array_length(_order) > 0) ? _order[clamp(_I.town, 0, array_length(_order) - 1)] : "";
    var _h = econ_history(_id, econ_good(_I.good).id);
    var _bw = max(2, floor(ECONINS_CW / 30));
    for (var _d = 0; _d < array_length(_h); _d++) {
        var _f = clamp((_h[_d] - 0.5) / 2.5, 0, 1);
        var _bh = max(1, floor(_f * ECONINS_CH));
        render_rect(_cx + _d * _bw, _cy + ECONINS_CH - _bh, _bw - 1, _bh, (_h[_d] > 1.05) ? make_colour_rgb(210, 110, 70) : make_colour_rgb(90, 170, 110), 1);
    }
    render_rect(_cx, _cy + ECONINS_CH - floor(0.2 * ECONINS_CH), ECONINS_CW, 1, c_white, 0.6);
    // buttons and text
    for (var _i = 0; _i < array_length(_I.buttons); _i++) {
        var _b = _I.buttons[_i];
        if (_b.run == undefined) continue;
        render_rect(_b.bx, _b.by, _b.bw, _b.bh, make_colour_rgb(50, 50, 60), 1);
        ui_text_draw_run(_b.run, _b.bx + (_b.bw - _b.run.w) div 2, _b.by + 3, c_white);
    }
    for (var _r = 0; _r < array_length(_I.runs); _r++) ui_text_draw_run(_I.runs[_r], ECONINS_RX, _cy + ECONINS_CH + 8 + _r * 18, c_white);
}
