/// scr_tree_ui (IDE folder UI) — Step 26 skill tree screen (action `skill_tree`, K; pauses the game).
/// One pannable / zoomable canvas per branch tab: nodes in six states (frame shape + overlay icon, never colour alone),
/// rank pips, connectors lit when satisfied, an overview minimap (cached surface) with the viewport box, a tooltip
/// (rank, cost, now -> next, prerequisites, gate progress, the first unmet requirement). Changes are STAGED on a copy
/// of the ranks (undo / redo / reset are free); Confirm commits, leaving asks Apply / Discard. BODY font only.
/// Budget: 250 nodes <= 1.5 ms per frame (grid culled, no allocation per frame; text only on change). Docs: docs/systems/skill_tree.md.

#macro UI_TREE_CELL     48
#macro UI_TREE_NODE     32
#macro UI_TREE_BUCKET   4
#macro UI_TREE_MINI_W   96
#macro UI_TREE_MINI_H   64
#macro UI_TREE_TIP_W    196
#macro UI_TREE_DRAG_PX  4

/// @function ui_tree_init()
/// @description Boot, after ui_init + tree_init.
function ui_tree_init() {
    global.__uitree = { opened: 0, frame_us: 0, frame_avg: 0, vis: 0, nodes: 0, h: undefined };
    dev_overlay_add_section("tree", ui_tree__overlay);
}

function ui_tree__overlay(_lines, _cols) {
    var _U = global.__uitree;
    array_push(_lines, "tree: " + string(tree_count()) + " nodes, recompute " + string(global.__tree.last_us) + " us, screen "
        + ((ui_find_screen("skill_tree") != undefined) ? string_format(_U.frame_avg / 1000, 1, 2) + " ms, " + string(_U.vis) + " visible" : "closed"));
    array_push(_cols, c_white);
}

/// Frame handles of the tree art, built once (after the art set preloaded).
function ui_tree__handles() {
    var _U = global.__uitree;
    if (_U.h != undefined) return _U.h;
    var _st = ["locked", "available", "learned", "maxed", "excluded", "planned"];
    var _ov = ["lock", "plus", "check", "star", "cross", "gear"];
    var _h = { frame: [], over: [], emblem: {}, pip_empty: asset_frame("ui/tree_pip/empty"), pip_full: asset_frame("ui/tree_pip/full"),
               check: asset_frame("ui/tree_over/check"), cross: asset_frame("ui/tree_over/cross") };
    for (var _i = 0; _i < array_length(_st); _i++) { array_push(_h.frame, asset_frame("ui/tree_frame/" + _st[_i])); array_push(_h.over, asset_frame("ui/tree_over/" + _ov[_i])); }
    var _b = tree_branches();
    for (var _j = 0; _j < array_length(_b); _j++) _h.emblem[$ _b[_j].id] = asset_frame("ui/tree_emblem/" + _b[_j].id);
    _U.h = _h;
    return _h;
}

// =====================================================================================
// Open / close
// =====================================================================================

/// @function ui_tree_toggle()
/// @description K: opens the screen over PLAYING (nothing else open, a hero exists) or asks to close it.
function ui_tree_toggle() {
    var _S = ui_find_screen("skill_tree");
    if (_S != undefined) { ui_tree__request_close(_S); return; }
    if (ui_top() != undefined) return;
    if (actor_player_hero() == undefined) return;
    ui_push(ui_tree_screen());
}

/// @function ui_tree_screen()
/// @returns {Struct} A new skill tree screen (modal, pauses the game)
function ui_tree_screen() {
    var _S = new UiScreen("skill_tree", { modal: true, pauses_game: true, dim: true });
    _S.data = ui_tree_model();
    _S.on_push = ui_tree__build;
    _S.on_update = ui_tree__update;
    _S.on_back = ui_tree__request_close;
    _S.on_pop = ui_tree__on_pop;
    global.__uitree.opened += 1;
    return _S;
}

/// @function ui_tree_model()
/// @returns {Struct} Screen state without widgets
function ui_tree_model() {
    var _n = tree_count();
    var _M = {
        stage: tree_stage_new(), ev: tree_eval_create(), br: 0, search: "", filter: 0,
        zoom: 1, tzoom: 1, cx: 0, cy: 0, tcx: 0, tcy: 0,
        s_ver: -1, s_stage: -1, s_pts: -1, s_gen: -1, ui_ver: 0,
        focus_ix: -1, hover_ix: -1, tip: undefined, tip_ix: -1, tip_sig: "", tip_x: 0, tip_y: 0,
        press: false, moved: false, px: 0, py: 0, mini_press: false,
        names_l: array_create(_n, ""), match: array_create(_n, true), vis: array_create(max(1, _n), 0), vis_n: 0,
        grid: [], grid_w: 0, grid_h: 0, gbr: -1, bx0: 0, by0: 0, bx1: 0, by1: 0,
        mini: -1, mini_ver: -1, mini_br: -1, mini_s: 1, mini_w: 0, mini_h: 0, mini_x: 0, mini_y: 0,
        pad_l: false, pad_r: false, panel: undefined, canvas: undefined, tabs: undefined, search_i: undefined, filter_b: undefined,
        pts_l: undefined, spent_l: undefined, status_l: undefined, empty_l: undefined,
        b_confirm: undefined, b_undo: undefined, b_redo: undefined, b_reset: undefined, b_all: undefined, b_close: undefined,
        gw: 0, gh: 0, pad_ok: true, clip: [0, 0, 0, 0], head_run: undefined, empty_run: undefined, count_run: undefined
    };
    for (var _i = 0; _i < _n; _i++) _M.names_l[_i] = string_lower(tree_node_name(_i));
    return _M;
}

function ui_tree__build(_S) {
    var _M = _S.data;
    ui_tree__handles();
    var _P = ui_box(_S.root, UiLayout.VSTACK, "panel_stone", 4, 6);
    ui_set_anchor(_P, 0.5, 0.5);
    _M.panel = _P;
    // row 1: title, branch tabs
    var _hd = ui_box(_P, UiLayout.HSTACK, "", 10, 0);
    ui_label(_hd, T("tree.ui.title"), FontSize.TITLE, "title");
    var _labels = [];
    var _br = tree_branches();
    for (var _b = 0; _b < array_length(_br); _b++) array_push(_labels, T("tree.tab." + _br[_b].id));
    _M.tabs = ui_tabs(_hd, _labels, ui_tree__on_tab);
    // row 2: points, search, filter
    var _r2 = ui_box(_P, UiLayout.HSTACK, "", 8, 0);
    _M.pts_l = ui_label(_r2, "", FontSize.BODY, "accent");
    _M.search_i = ui_input(_r2, "", 16, T("tree.ui.search"), 110);
    _M.search_i.on_change = function(_w, _t) { var _m = _w.screen.data; _m.search = string_lower(_t); _m.ui_ver += 1; };
    _M.filter_b = ui_button(_r2, "", ui_tree__on_filter);
    _M.spent_l = ui_label(_P, "", FontSize.BODY, "muted");
    // the canvas
    var _cv = ui_box(_P, UiLayout.NONE, "", 0, 0);
    ui_set_size(_cv, -1, -1);
    _cv.focusable = true;
    _cv.data = _M;
    _cv.on_draw = ui_tree__draw;
    _cv.on_nav = ui_tree__on_nav;
    _M.canvas = _cv;
    // footer
    var _ft = ui_box(_P, UiLayout.HSTACK, "", 4, 0);
    _M.b_confirm = ui_button(_ft, T("tree.ui.confirm"), ui_tree__on_confirm);
    _M.b_undo = ui_button(_ft, T("tree.ui.undo"), ui_tree__on_undo);
    _M.b_redo = ui_button(_ft, T("tree.ui.redo"), ui_tree__on_redo);
    _M.b_reset = ui_button(_ft, T("tree.ui.reset"), ui_tree__on_reset);
    _M.b_all = ui_button(_ft, T("tree.ui.reset_all"), ui_tree__on_reset_all);
    _M.b_close = ui_button(_ft, T("tree.ui.close"), ui_tree__on_close);
    _M.status_l = ui_label(_ft, "", FontSize.BODY, "muted");
    ui_tree__fit(_M);
    ui_tree__select_branch(_M, 0);
    ui_focus_set(_cv, false);
}

/// Panel size follows the logical GUI size (>= 640 x 360).
function ui_tree__fit(_M) {
    var _gw = render_gui_w(), _gh = render_gui_h();
    if (_gw == _M.gw && _gh == _M.gh) return;
    _M.gw = _gw; _M.gh = _gh;
    ui_set_size(_M.panel, min(_gw - 8, 760), min(_gh - 8, 460));
}

function ui_tree__on_pop(_S) {
    var _M = _S.data;
    if (_M != undefined && _M.mini >= 0 && surface_exists(_M.mini)) surface_free(_M.mini);
    if (_M != undefined) _M.mini = -1;
}

// ------------------------------------------------------------------ callbacks

function ui_tree__on_tab(_w, _i) { ui_tree__select_branch(_w.screen.data, _i); }

function ui_tree__on_filter(_w) {
    var _M = _w.screen.data;
    _M.filter = (_M.filter + 1) mod 4;
    _M.ui_ver += 1;
}

function ui_tree__on_confirm(_w) { ui_tree__commit(_w.screen); }
function ui_tree__on_undo(_w) { tree_stage_undo(_w.screen.data.stage); }
function ui_tree__on_redo(_w) { tree_stage_redo(_w.screen.data.stage); }
function ui_tree__on_reset(_w) { var _M = _w.screen.data; if (tree_stage_dirty(_M.stage)) tree_stage_reset(_M.stage); }
function ui_tree__on_reset_all(_w) { var _M = _w.screen.data; tree_stage_clear_all(_M.stage); }
function ui_tree__on_close(_w) { ui_tree__request_close(_w.screen); }

/// Commits the stage. Returns true when it went through.
function ui_tree__commit(_S) {
    var _M = _S.data;
    var _why = tree_stage_commit(_M.stage);
    if (_why == "") { ui_toast(T("tree.msg.applied"), "good", 2); return true; }
    ui_toast(T("tree.commit." + _why, [tree_price_of(tree_stage_refunded(_M.stage)), soul_count()]), "bad", 4);
    return false;
}

/// Back / Esc / K / Close: leaves at once when nothing is staged, else asks Apply / Discard / Keep editing.
function ui_tree__request_close(_S) {
    var _M = _S.data;
    if (!tree_stage_dirty(_M.stage)) { ui_pop(_S); return true; }
    var _top = ui_top();
    if (_top != undefined && _top != _S) return true;
    ui_legion_confirm(T("tree.leave.title"), T("tree.leave.body"), [T("tree.leave.apply"), T("tree.leave.discard"), T("tree.leave.keep")], function(_i) {
        var _sc = ui_find_screen("skill_tree");
        if (_sc == undefined) return;
        if (_i == 0) { if (ui_tree__commit(_sc)) ui_pop(_sc); }
        else if (_i == 1) ui_pop(_sc);
    });
    return true;
}

// =====================================================================================
// Branch, grid, view
// =====================================================================================

function ui_tree__select_branch(_M, _b) {
    var _nb = array_length(tree_branches());
    _M.br = clamp(_b, 0, max(0, _nb - 1));
    _M.gbr = -1;
    _M.focus_ix = -1;
    _M.hover_ix = -1;
    _M.ui_ver += 1;
    ui_tree__build_grid(_M);
    // start on the root (a node with no prerequisite and no gate), else the middle of the branch
    var _L = tree_branch_nodes(_M.br);
    var _root = -1;
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _N = tree_node(_L[_i]);
        if (array_length(_N.req_all) == 0 && array_length(_N.req_any) == 0 && _N.gate == 0) { _root = _L[_i]; break; }
    }
    if (_root >= 0) { _M.focus_ix = _root; _M.tcx = tree_node(_root).x * UI_TREE_CELL + UI_TREE_CELL * 0.5 + 120; _M.tcy = tree_node(_root).y * UI_TREE_CELL + UI_TREE_CELL * 0.5; }
    else { _M.tcx = (_M.bx0 + _M.bx1) * 0.5; _M.tcy = (_M.by0 + _M.by1) * 0.5; }
    _M.cx = _M.tcx; _M.cy = _M.tcy;
    ui_tree__clamp(_M);
}

/// Bucket grid + bounds of the current branch (4 x 4 cells per bucket).
function ui_tree__build_grid(_M) {
    var _L = tree_branch_nodes(_M.br);
    _M.gbr = _M.br;
    var _x0 = 1000000, _y0 = 1000000, _x1 = -1000000, _y1 = -1000000;
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _N = tree_node(_L[_i]);
        _x0 = min(_x0, _N.x); _y0 = min(_y0, _N.y); _x1 = max(_x1, _N.x); _y1 = max(_y1, _N.y);
    }
    if (array_length(_L) == 0) { _x0 = 0; _y0 = 0; _x1 = 0; _y1 = 0; }
    _M.bx0 = _x0 * UI_TREE_CELL + UI_TREE_CELL * 0.5; _M.by0 = _y0 * UI_TREE_CELL + UI_TREE_CELL * 0.5;
    _M.bx1 = _x1 * UI_TREE_CELL + UI_TREE_CELL * 0.5; _M.by1 = _y1 * UI_TREE_CELL + UI_TREE_CELL * 0.5;
    _M.grid_w = floor(_x1 / UI_TREE_BUCKET) + 1;
    _M.grid_h = floor(_y1 / UI_TREE_BUCKET) + 1;
    _M.grid = array_create(_M.grid_w * _M.grid_h, undefined);
    for (var _k = 0; _k < array_length(_M.grid); _k++) _M.grid[_k] = [];
    for (var _j = 0; _j < array_length(_L); _j++) {
        var _M2 = tree_node(_L[_j]);
        var _bi = max(0, floor(_M2.y / UI_TREE_BUCKET)) * _M.grid_w + max(0, floor(_M2.x / UI_TREE_BUCKET));
        array_push(_M.grid[_bi], _L[_j]);
    }
    _M.mini_ver = -1;
}

function ui_tree__clamp(_M) {
    _M.tcx = clamp(_M.tcx, _M.bx0 - 48, _M.bx1 + 48);
    _M.tcy = clamp(_M.tcy, _M.by0 - 48, _M.by1 + 48);
    _M.tzoom = clamp(round(_M.tzoom * 4) / 4, 0.5, 2);
}

/// Scissor to the canvas without allocating (the clip array is the model's).
function ui_tree__scissor(_M, _x, _y, _w, _h) {
    var _c = _M.clip;
    _c[0] = _x; _c[1] = _y; _c[2] = _x + _w; _c[3] = _y + _h;
    ui__scissor_set(_c, 0);
}

/// World position (tree px) under a GUI point of the canvas.
function ui_tree__to_world_x(_M, _cv, _gx) { return _M.cx + (_gx - (_cv.wx + _cv.ww * 0.5)) / _M.zoom; }
function ui_tree__to_world_y(_M, _cv, _gy) { return _M.cy + (_gy - (_cv.wy + _cv.wh * 0.5)) / _M.zoom; }

/// The node under a GUI point (-1 none); looks at the bucket and its neighbours.
function ui_tree__hit(_M, _cv, _gx, _gy) {
    if (_M.gbr < 0) return -1;
    var _wx = ui_tree__to_world_x(_M, _cv, _gx), _wy = ui_tree__to_world_y(_M, _cv, _gy);
    var _bx = floor(_wx / UI_TREE_CELL / UI_TREE_BUCKET), _by = floor(_wy / UI_TREE_CELL / UI_TREE_BUCKET);
    var _best = -1, _bd = 1000000;
    for (var _oy = -1; _oy <= 1; _oy++) {
        for (var _ox = -1; _ox <= 1; _ox++) {
            var _gxk = _bx + _ox, _gyk = _by + _oy;
            if (_gxk < 0 || _gyk < 0 || _gxk >= _M.grid_w || _gyk >= _M.grid_h) continue;
            var _lst = _M.grid[_gyk * _M.grid_w + _gxk];
            for (var _i = 0; _i < array_length(_lst); _i++) {
                var _N = tree_node(_lst[_i]);
                var _dx = abs(_N.x * UI_TREE_CELL + UI_TREE_CELL * 0.5 - _wx), _dy = abs(_N.y * UI_TREE_CELL + UI_TREE_CELL * 0.5 - _wy);
                if (_dx <= UI_TREE_NODE * 0.5 && _dy <= UI_TREE_NODE * 0.5 && _dx + _dy < _bd) { _bd = _dx + _dy; _best = _lst[_i]; }
            }
        }
    }
    return _best;
}

// =====================================================================================
// Update (input, easing, staged state refresh)
// =====================================================================================

function ui_tree__update(_S, _dt) {
    var _M = _S.data;
    ui_tree__fit(_M);
    var _cv = _M.canvas;
    var _top = (ui_top() == _S);
    var _pad = input_pad_index();
    if (_top && !ui_text_input_active()) {
        var _mx = render_mouse_gui_x(), _my = render_mouse_gui_y();
        var _in = (_cv.ww > 0) && _mx >= _cv.wx && _my >= _cv.wy && _mx < _cv.wx + _cv.ww && _my < _cv.wy + _cv.wh && !render_mouse_outside();
        var _over_mini = _in && ui_tree__in_mini(_M, _mx, _my);
        // wheel zoom around the pointer
        var _wheel = mouse_wheel_up() - mouse_wheel_down();
        if (_in && _wheel != 0) ui_tree__zoom_at(_M, _cv, _wheel * 0.25, _mx, _my);
        // left button: drag pans, a click acts
        if (_in && mouse_check_button_pressed(mb_left)) {
            _M.press = true; _M.moved = false; _M.px = _mx; _M.py = _my; _M.mini_press = _over_mini;
        }
        if (_M.press && mouse_check_button(mb_left)) {
            if (_M.mini_press) ui_tree__mini_jump(_M, _cv, _mx, _my);
            else {
                if (!_M.moved && (abs(_mx - _M.px) > UI_TREE_DRAG_PX || abs(_my - _M.py) > UI_TREE_DRAG_PX)) _M.moved = true;
                if (_M.moved) {
                    _M.tcx -= (_mx - _M.px) / _M.zoom; _M.tcy -= (_my - _M.py) / _M.zoom;
                    _M.cx = _M.tcx; _M.cy = _M.tcy;
                    _M.px = _mx; _M.py = _my;
                }
            }
        }
        if (_M.press && mouse_check_button_released(mb_left)) {
            if (!_M.moved && !_M.mini_press && _in) {
                var _hit = ui_tree__hit(_M, _cv, _mx, _my);
                if (_hit >= 0) { _M.focus_ix = _hit; ui_tree__click_node(_S, _M, _hit, 1); }
            }
            _M.press = false; _M.mini_press = false;
        }
        if (_in && mouse_check_button_pressed(mb_right)) {
            var _hr = ui_tree__hit(_M, _cv, _mx, _my);
            if (_hr >= 0) { _M.focus_ix = _hr; ui_tree__click_node(_S, _M, _hr, -1); }
        }
        if (_in && !_M.press) _M.hover_ix = ui_tree__hit(_M, _cv, _mx, _my);
        else if (!_in) _M.hover_ix = -1;
        // keyboard / pad on the focused node
        if (_cv.focused && _M.focus_ix >= 0) {
            if (input_pressed("ui_accept")) ui_tree__click_node(_S, _M, _M.focus_ix, 1);
            if (input_pressed("tree_refund")) ui_tree__click_node(_S, _M, _M.focus_ix, -1);
        }
        if (input_pressed("tree_confirm") && tree_stage_dirty(_M.stage)) ui_tree__commit(_S);
        if (input_pressed("tree_undo")) tree_stage_undo(_M.stage);
        if (input_pressed("tree_redo")) tree_stage_redo(_M.stage);
        // pad: right stick pans, triggers zoom
        if (_pad >= 0) {
            var _ax = gamepad_axis_value(_pad, gp_axisrh), _ay = gamepad_axis_value(_pad, gp_axisrv);
            if (abs(_ax) > 0.25 || abs(_ay) > 0.25) {
                _M.tcx += _ax * 360 * _dt / _M.zoom; _M.tcy += _ay * 360 * _dt / _M.zoom;
                _M.cx = _M.tcx; _M.cy = _M.tcy;
            }
            var _zl = gamepad_button_value(_pad, gp_shoulderlb) > 0.5, _zr = gamepad_button_value(_pad, gp_shoulderrb) > 0.5;
            if (_zr && !_M.pad_r) _M.tzoom += 0.25;
            if (_zl && !_M.pad_l) _M.tzoom -= 0.25;
            _M.pad_l = _zl; _M.pad_r = _zr;
        }
        ui_tree__clamp(_M);
    } else { _M.hover_ix = -1; if (_M.press && !mouse_check_button(mb_left)) _M.press = false; }
    // easing
    var _k = 1 - power(0.0001, _dt * 4);
    _M.zoom += (_M.tzoom - _M.zoom) * _k;
    if (abs(_M.tzoom - _M.zoom) < 0.003) _M.zoom = _M.tzoom;
    _M.cx += (_M.tcx - _M.cx) * _k;
    _M.cy += (_M.tcy - _M.cy) * _k;
    if (abs(_M.tcx - _M.cx) < 0.05) _M.cx = _M.tcx;
    if (abs(_M.tcy - _M.cy) < 0.05) _M.cy = _M.tcy;
    ui_tree__refresh(_M);
}

function ui_tree__zoom_at(_M, _cv, _d, _gx, _gy) {
    var _wx = ui_tree__to_world_x(_M, _cv, _gx), _wy = ui_tree__to_world_y(_M, _cv, _gy);
    var _z = clamp(round((_M.tzoom + _d) * 4) / 4, 0.5, 2);
    if (_z == _M.tzoom) return;
    _M.tzoom = _z;
    _M.tcx = _wx - (_gx - (_cv.wx + _cv.ww * 0.5)) / _z;
    _M.tcy = _wy - (_gy - (_cv.wy + _cv.wh * 0.5)) / _z;
}

function ui_tree__in_mini(_M, _mx, _my) {
    return _M.mini_w > 0 && _mx >= _M.mini_x && _my >= _M.mini_y && _mx < _M.mini_x + _M.mini_w && _my < _M.mini_y + _M.mini_h;
}

function ui_tree__mini_jump(_M, _cv, _mx, _my) {
    var _wx = _M.bx0 - 48 + (_mx - _M.mini_x) / _M.mini_s, _wy = _M.by0 - 48 + (_my - _M.mini_y) / _M.mini_s;
    _M.tcx = _wx; _M.tcy = _wy;
    _M.cx = _wx; _M.cy = _wy;
    ui_tree__clamp(_M);
}

/// Click / accept / refund key on a node: stage a buy (or offer the swap) or a refund; refusals say why.
function ui_tree__click_node(_S, _M, _ix, _dir) {
    var _N = tree_node(_ix);
    if (_dir > 0) {
        var _why = tree_stage_buy(_M.stage, _N.id);
        if (_why == "") return;
        if (_why == "excl") {
            var _hold = tree_excl_holder(_M.stage.ranks, _N.id);
            var _hix = tree_ix(_hold);
            _M.focus_ix = _ix;
            ui_legion_confirm(T("tree.swap.title"), T("tree.swap.body", [(_hix >= 0) ? tree_node_name(_hix) : _hold, tree_node_name(_ix)]), [T("tree.swap.yes"), T("tree.swap.no")],
                function(_i) {
                    var _sc = ui_find_screen("skill_tree");
                    if (_sc == undefined || _i != 0) return;
                    var _m = _sc.data;
                    var _w = tree_stage_swap(_m.stage, tree_node(_m.focus_ix).id);
                    if (_w != "") ui_toast(tree_reason_text(_w, tree_unmet_ref(), _m.focus_ix), "bad", 3);
                });
            return;
        }
        ui_toast(tree_reason_text(_why, tree_unmet_ref(), _ix), "bad", 3);
    } else {
        var _w2 = tree_stage_refund(_M.stage, _N.id);
        if (_w2 == "") return;
        if (_w2 == "none") return;
        var _bi = tree_ix(_w2);
        ui_toast(T("tree.msg.blocked", [(_bi >= 0) ? tree_node_name(_bi) : _w2]), "bad", 3);
    }
}

/// Re-evaluates the staged state and refreshes the labels when something changed (never per frame otherwise).
function ui_tree__refresh(_M) {
    var _pts = tree_stage_points(_M.stage);
    var _gen = _M.ui_ver;
    if (_M.s_ver == tree_version() && _M.s_stage == _M.stage.ver && _M.s_pts == _pts && _M.s_gen == _gen) return;
    if (_M.s_ver != tree_version() && _M.s_ver >= 0 && !tree_stage_dirty(_M.stage)) { var _f = tree_stage_new(); _M.stage.ranks = _f.ranks; }
    _M.s_ver = tree_version(); _M.s_stage = _M.stage.ver; _M.s_pts = _pts; _M.s_gen = _gen;
    tree_eval(_M.stage.ranks, _pts, _M.ev);
    var _n = tree_count();
    if (array_length(_M.vis) < _n) _M.vis = array_create(_n, 0);
    // search + filter
    var _q = _M.search;
    for (var _i = 0; _i < _n; _i++) {
        var _ok = (_q == "") || (string_pos(_q, _M.names_l[_i]) > 0);
        if (_ok) {
            switch (_M.filter) {
                case 1: _ok = _M.ev.rank[_i] > 0; break;
                case 2: _ok = _M.ev.state[_i] == TreeState.AVAILABLE; break;
                case 3: _ok = _M.ev.state[_i] == TreeState.PLANNED; break;
            }
        }
        _M.match[_i] = _ok;
    }
    var _live = tree_points_available();
    var _dirty = tree_stage_dirty(_M.stage);
    ui_widget_set_text(_M.pts_l, _dirty ? T("tree.ui.points_after", [_live, _pts]) : T("tree.ui.points", [_live]));
    var _fl = ["all", "learned", "available", "planned"];
    ui_widget_set_text(_M.filter_b, T("tree.ui.filter") + ": " + T("tree.ui.filter_" + _fl[_M.filter]));
    var _line = "";
    var _br = tree_branches();
    for (var _b = 0; _b < array_length(_br); _b++) _line += ((_b > 0) ? "   " : "") + T("tree.tab." + _br[_b].id) + " " + string(_M.ev.br_spent[_b]);
    ui_widget_set_text(_M.spent_l, T("tree.ui.spent") + ": " + _line);
    var _ref = tree_stage_refunded(_M.stage);
    ui_widget_set_text(_M.status_l, _dirty ? ((_ref > 0) ? T("tree.ui.staged_refund", [_ref, tree_price_of(_ref)]) : T("tree.ui.staged")) : "");
    ui_widget_set_enabled(_M.b_confirm, _dirty);
    ui_widget_set_enabled(_M.b_undo, array_length(_M.stage.hist) > 0);
    ui_widget_set_enabled(_M.b_redo, array_length(_M.stage.redo) > 0);
    ui_widget_set_enabled(_M.b_reset, _dirty);
    ui_widget_set_enabled(_M.b_all, tree_spent(_M.stage.ranks) > 0);
    _M.mini_ver = -1;
    _M.tip_sig = "";
    // header / empty-branch texts (built on change only)
    var _bid = (_M.br < array_length(_br)) ? _br[_M.br].id : "none";
    var _cnt = array_length(tree_branch_nodes(_M.br));
    _M.head_run = ui_text_run(T("tree.tab." + _bid) + "  " + T("tree.ui.node_count", [_cnt]), FontSize.BODY);
    _M.empty_run = ui_text_run(T("tree.ui.empty"), FontSize.BODY);
    _M.count_run = ui_text_run(T("tree.ui.node_count", [0]), FontSize.BODY);
}

// =====================================================================================
// Focus by direction
// =====================================================================================

function ui_tree__on_nav(_w, _dir) {
    var _M = _w.data;
    var _L = tree_branch_nodes(_M.br);
    if (array_length(_L) == 0) return false;
    if (_M.focus_ix < 0) { _M.focus_ix = _L[0]; return true; }
    var _f = tree_node(_M.focus_ix);
    var _dx = (_dir == UiDir.RIGHT) ? 1 : ((_dir == UiDir.LEFT) ? -1 : 0), _dy = (_dir == UiDir.DOWN) ? 1 : ((_dir == UiDir.UP) ? -1 : 0);
    var _best = -1, _bs = 1000000;
    for (var _i = 0; _i < array_length(_L); _i++) {
        if (_L[_i] == _M.focus_ix) continue;
        var _N = tree_node(_L[_i]);
        var _vx = _N.x - _f.x, _vy = _N.y - _f.y;
        var _along = _vx * _dx + _vy * _dy;
        var _across = abs(_vx * _dy) + abs(_vy * _dx);
        if (_along <= 0) continue;
        var _s = _along + 2 * _across;
        if (_s < _bs) { _bs = _s; _best = _L[_i]; }
    }
    if (_best < 0) return false;
    _M.focus_ix = _best;
    var _n2 = tree_node(_best);
    _M.tcx = lerp(_M.tcx, _n2.x * UI_TREE_CELL + UI_TREE_CELL * 0.5, 0.6);
    _M.tcy = lerp(_M.tcy, _n2.y * UI_TREE_CELL + UI_TREE_CELL * 0.5, 0.6);
    ui_tree__clamp(_M);
    _M.tip_sig = "";
    return true;
}

// =====================================================================================
// Drawing
// =====================================================================================

function ui_tree__draw(_w, _x, _y) {
    var _M = _w.data;
    var _t0 = get_timer();
    var _U = global.__uitree;
    var _H = _U.h;
    if (_H == undefined || _M == undefined) return;
    // the first draw can come before the first update has evaluated the tree (ev is still empty)
    if (_M.ev.n != tree_count() || array_length(_M.ev.rank) != tree_count()) return;
    var _ww = _w.ww, _wh = _w.wh;
    var _br = tree_branches();
    var _tint = (_M.br < array_length(_br)) ? asset_tint_colour(_br[_M.br].tint) : c_white;
    var _z = _M.zoom;
    // the minimap surface is rebuilt outside the scissor
    ui_tree__mini_update(_M, _ww, _wh);
    ui_tree__scissor(_M, _x, _y, _ww, _wh);
    render_rect(_x, _y, _ww, _wh, c_black, 0.45);
    var _ox = _x + _ww * 0.5 - _M.cx * _z, _oy = _y + _wh * 0.5 - _M.cy * _z;
    // visible buckets (one margin bucket so connectors reach in)
    var _wx0 = _M.cx - (_ww * 0.5) / _z, _wy0 = _M.cy - (_wh * 0.5) / _z, _wx1 = _M.cx + (_ww * 0.5) / _z, _wy1 = _M.cy + (_wh * 0.5) / _z;
    var _bw = UI_TREE_CELL * UI_TREE_BUCKET;
    var _gx0 = max(0, floor(_wx0 / _bw) - 1), _gy0 = max(0, floor(_wy0 / _bw) - 1);
    var _gx1 = min(_M.grid_w - 1, floor(_wx1 / _bw) + 1), _gy1 = min(_M.grid_h - 1, floor(_wy1 / _bw) + 1);
    _M.vis_n = 0;
    if (_M.gbr == _M.br) {
        for (var _gy = _gy0; _gy <= _gy1; _gy++) {
            for (var _gx = _gx0; _gx <= _gx1; _gx++) {
                var _lst = _M.grid[_gy * _M.grid_w + _gx];
                for (var _i = 0; _i < array_length(_lst); _i++) { _M.vis[_M.vis_n] = _lst[_i]; _M.vis_n += 1; }
            }
        }
    }
    var _ev = _M.ev;
    var _col_on = ui_theme_colour("accent"), _col_off = ui_theme_colour("muted");
    var _thick = max(1, round(2 * _z));
    // connectors
    for (var _v = 0; _v < _M.vis_n; _v++) {
        var _N = tree_node(_M.vis[_v]);
        for (var _k = 0; _k < 2; _k++) {
            var _L = (_k == 0) ? _N.req_all : _N.req_any;
            for (var _r = 0; _r < array_length(_L); _r++) {
                var _P = tree_node(_L[_r].ix);
                if (_P.br != _N.br || _P.ix == _N.ix) continue;
                var _lit = _ev.rank[_P.ix] >= _L[_r].min;
                var _ax = _ox + (_P.x * UI_TREE_CELL + UI_TREE_CELL * 0.5) * _z, _ay = _oy + (_P.y * UI_TREE_CELL + UI_TREE_CELL * 0.5) * _z;
                var _bx = _ox + (_N.x * UI_TREE_CELL + UI_TREE_CELL * 0.5) * _z, _by = _oy + (_N.y * UI_TREE_CELL + UI_TREE_CELL * 0.5) * _z;
                var _mx = floor((_ax + _bx) * 0.5);
                var _c = _lit ? _col_on : _col_off, _al = _lit ? 1 : (_M.match[_N.ix] ? 0.55 : 0.2);
                var _h = _thick;
                render_rect(min(_ax, _mx), floor(_ay - _h * 0.5), abs(_mx - _ax) + _h, _h, _c, _al);
                render_rect(_mx, min(_ay, _by), _h, abs(_by - _ay) + _h, _c, _al);
                render_rect(min(_mx, _bx), floor(_by - _h * 0.5), abs(_bx - _mx) + _h, _h, _c, _al);
            }
        }
    }
    // nodes
    var _fs = UI_TREE_NODE * _z;
    for (var _v2 = 0; _v2 < _M.vis_n; _v2++) {
        var _ix = _M.vis[_v2];
        var _N2 = tree_node(_ix);
        var _cx = _ox + (_N2.x * UI_TREE_CELL + UI_TREE_CELL * 0.5) * _z, _cy = _oy + (_N2.y * UI_TREE_CELL + UI_TREE_CELL * 0.5) * _z;
        if (_cx + _fs < _x || _cy + _fs < _y || _cx - _fs > _x + _ww || _cy - _fs > _y + _wh) continue;
        var _st = _ev.state[_ix];
        var _al2 = _M.match[_ix] ? 1 : 0.25;
        var _fx = floor(_cx - _fs * 0.5), _fy = floor(_cy - _fs * 0.5);
        asset_draw(_H.frame[_st], _fx, _fy, false, c_white, _al2, _z);
        var _ia = (_st == TreeState.LOCKED || _st == TreeState.EXCLUDED) ? 0.4 : ((_st == TreeState.PLANNED) ? 0.5 : 1);
        var _ic = (_st == TreeState.LOCKED || _st == TreeState.PLANNED || _st == TreeState.EXCLUDED) ? make_colour_rgb(150, 150, 160) : c_white;
        asset_draw(_N2.icon, floor(_cx - 12 * _z), floor(_cy - 12 * _z), false, _ic, _ia * _al2, _z);
        asset_draw(_H.over[_st], floor(_cx + _fs * 0.5 - 9 * _z), floor(_cy - _fs * 0.5 - 1 * _z), false, c_white, _al2, _z);
        if (_N2.max_rank > 1 && _z >= 0.75) {
            var _pw = 5 * _z, _tot = _N2.max_rank * _pw;
            var _px = _cx - _tot * 0.5, _py = _cy + _fs * 0.5 + 1;
            for (var _p = 0; _p < _N2.max_rank; _p++) asset_draw((_p < _ev.rank[_ix]) ? _H.pip_full : _H.pip_empty, floor(_px + _p * _pw), floor(_py), false, c_white, _al2, _z);
        }
        if (_ix == _M.focus_ix && _w.focused) render_rect_outline(_fx - 2, _fy - 2, _fs + 4, _fs + 4, ui_theme_colour("focus"), 1);
        if (_ix == _M.hover_ix) render_rect_outline(_fx - 1, _fy - 1, _fs + 2, _fs + 2, c_white, 0.8);
    }
    ui__scissor_reset();
    ui_tree__scissor(_M, _x, _y, _ww, _wh);
    // header watermark: emblem, branch, counts
    var _em = (_M.br < array_length(_br)) ? _H.emblem[$ _br[_M.br].id] : -1;
    if (_em != undefined && _em >= 0) asset_draw(_em, _x + 4, _y + 4, false, _tint, 1, 1);
    var _bn = tree_branch_nodes(_M.br);
    if (array_length(_bn) == 0 && _M.empty_run != undefined) {
        ui_text_draw_run(_M.empty_run, _x + _ww * 0.5 - _M.empty_run.w * 0.5, _y + _wh * 0.5 - 10, ui_theme_colour("muted"), 1, 0, 0, UiFx.SHADOW, ui_theme_colour("shadow"));
        ui_text_draw_run(_M.count_run, _x + _ww * 0.5 - _M.count_run.w * 0.5, _y + _wh * 0.5 + 2, ui_theme_colour("muted"), 1, 0, 0, UiFx.SHADOW, ui_theme_colour("shadow"));
    }
    if (_M.head_run != undefined) ui_text_draw_run(_M.head_run, _x + 24, _y + 6, _tint, 1, 0, 0, UiFx.SHADOW, ui_theme_colour("shadow"));
    // minimap with the viewport box
    if (_M.mini >= 0 && surface_exists(_M.mini) && array_length(_bn) > 0) {
        _M.mini_x = _x + _ww - _M.mini_w - 6; _M.mini_y = _y + _wh - _M.mini_h - 6;
        render_rect(_M.mini_x - 2, _M.mini_y - 2, _M.mini_w + 4, _M.mini_h + 4, c_black, 0.6);
        draw_surface(_M.mini, _M.mini_x, _M.mini_y);
        var _vx0 = _M.mini_x + (_wx0 - (_M.bx0 - 48)) * _M.mini_s, _vy0 = _M.mini_y + (_wy0 - (_M.by0 - 48)) * _M.mini_s;
        var _vw = (_wx1 - _wx0) * _M.mini_s, _vh = (_wy1 - _wy0) * _M.mini_s;
        var _cx0 = max(_M.mini_x, _vx0), _cy0 = max(_M.mini_y, _vy0);
        var _cx1 = min(_M.mini_x + _M.mini_w, _vx0 + _vw), _cy1 = min(_M.mini_y + _M.mini_h, _vy0 + _vh);
        if (_cx1 > _cx0 && _cy1 > _cy0) render_rect_outline(floor(_cx0), floor(_cy0), floor(_cx1 - _cx0), floor(_cy1 - _cy0), c_white, 0.9);
    } else _M.mini_w = (array_length(_bn) > 0) ? _M.mini_w : 0;
    // tooltip
    var _ti = (_M.hover_ix >= 0) ? _M.hover_ix : ((_w.focused) ? _M.focus_ix : -1);
    if (_ti >= 0) ui_tree__draw_tip(_M, _ti, _x, _y, _ww, _wh, _ox, _oy, _z);
    ui__scissor_reset();
    var _dt = get_timer() - _t0;
    _U.frame_us = _dt;
    _U.frame_avg = lerp(_U.frame_avg, _dt, 0.1);
    _U.vis = _M.vis_n;
}

// ------------------------------------------------------------------ minimap

function ui_tree__mini_update(_M, _ww, _wh) {
    var _L = tree_branch_nodes(_M.br);
    if (array_length(_L) == 0) { _M.mini_w = 0; return; }
    if (_M.mini >= 0 && surface_exists(_M.mini) && _M.mini_ver == _M.s_stage + _M.s_ver * 1000 + _M.br * 1000000 + _M.ui_ver * 7) return;
    var _bw = (_M.bx1 - _M.bx0) + 96, _bh = (_M.by1 - _M.by0) + 96;
    var _s = min(UI_TREE_MINI_W / max(1, _bw), UI_TREE_MINI_H / max(1, _bh));
    _M.mini_s = _s;
    _M.mini_w = max(8, ceil(_bw * _s)); _M.mini_h = max(8, ceil(_bh * _s));
    if (_M.mini >= 0 && surface_exists(_M.mini) && (surface_get_width(_M.mini) != _M.mini_w || surface_get_height(_M.mini) != _M.mini_h)) { surface_free(_M.mini); _M.mini = -1; }
    if (_M.mini < 0 || !surface_exists(_M.mini)) _M.mini = surface_create(_M.mini_w, _M.mini_h);
    surface_set_target(_M.mini);
    draw_clear_alpha(c_black, 0);
    var _ev = _M.ev;
    var _on = ui_theme_colour("accent"), _off = ui_theme_colour("muted");
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _N = tree_node(_L[_i]);
        var _px = (_N.x * UI_TREE_CELL + UI_TREE_CELL * 0.5 - (_M.bx0 - 48)) * _s, _py = (_N.y * UI_TREE_CELL + UI_TREE_CELL * 0.5 - (_M.by0 - 48)) * _s;
        for (var _k = 0; _k < array_length(_N.req_all); _k++) {
            var _P = tree_node(_N.req_all[_k].ix);
            if (_P.br != _N.br) continue;
            var _qx = (_P.x * UI_TREE_CELL + UI_TREE_CELL * 0.5 - (_M.bx0 - 48)) * _s, _qy = (_P.y * UI_TREE_CELL + UI_TREE_CELL * 0.5 - (_M.by0 - 48)) * _s;
            draw_set_colour((_ev.rank[_P.ix] >= _N.req_all[_k].min) ? _on : _off);
            draw_line(_qx, _qy, _px, _py);
        }
    }
    for (var _j = 0; _j < array_length(_L); _j++) {
        var _M2 = tree_node(_L[_j]);
        var _px2 = floor((_M2.x * UI_TREE_CELL + UI_TREE_CELL * 0.5 - (_M.bx0 - 48)) * _s), _py2 = floor((_M2.y * UI_TREE_CELL + UI_TREE_CELL * 0.5 - (_M.by0 - 48)) * _s);
        var _st = _ev.state[_L[_j]];
        var _c = (_st == TreeState.MAXED) ? make_colour_rgb(235, 200, 90) : ((_st == TreeState.LEARNED) ? make_colour_rgb(110, 210, 120)
              : ((_st == TreeState.AVAILABLE) ? c_white : ((_st == TreeState.PLANNED) ? make_colour_rgb(120, 120, 140) : make_colour_rgb(70, 70, 80))));
        draw_set_colour(_c);
        draw_rectangle(_px2 - 1, _py2 - 1, _px2 + 1, _py2 + 1, false);
    }
    draw_set_colour(c_white);
    surface_reset_target();
    _M.mini_ver = _M.s_stage + _M.s_ver * 1000 + _M.br * 1000000 + _M.ui_ver * 7;
}

// ------------------------------------------------------------------ tooltip

function ui_tree__tip_build(_M, _ix) {
    var _N = tree_node(_ix);
    var _ev = _M.ev;
    var _r = _ev.rank[_ix];
    var _rows = [];
    var _pts = tree_stage_points(_M.stage);
    var _wmax = UI_TREE_TIP_W - 10;
    var _h = 0;
    var _add = function(_rows_, _str, _wmax_, _icon) {
        var _run = ui_text_run(_str, FontSize.BODY, _wmax_ - ((_icon >= 0) ? 11 : 0));
        array_push(_rows_, { run: _run, icon: _icon, h: max(_run.lines * font_line_h(FontSize.BODY), (_icon >= 0) ? 9 : 0) });
    };
    var _head = "[c=accent]" + tree_node_name(_ix) + "[/c]  [c=muted]" + T("tree.tip.rank", [_r, _N.max_rank]) + "[/c]";
    _add(_rows, _head, _wmax, -1);
    var _d = tree_desc(_ix, _r);
    if (_d != "") _add(_rows, _d, _wmax, -1);
    var _vt = tree_value_text(_ix, _r), _vn = tree_value_text(_ix, min(_r + 1, _N.max_rank));
    if (_vt != "") _add(_rows, (_r >= _N.max_rank) ? T("tree.tip.now_max", [_vt]) : T("tree.tip.now_next", [_vt, _vn]), _wmax, -1);
    if (_r < _N.max_rank) _add(_rows, ((_N.cost[_r] > _pts) ? "[c=bad]" : "[c=text]") + T("tree.tip.cost", [_N.cost[_r]]) + "[/c]", _wmax, -1);
    var _H = global.__uitree.h;
    for (var _a = 0; _a < array_length(_N.req_all); _a++) {
        var _q = _N.req_all[_a];
        var _ok = _ev.rank[_q.ix] >= _q.min;
        _add(_rows, T("tree.tip.req", [tree_node_name(_q.ix), _q.min]), _wmax, _ok ? _H.check : _H.cross);
    }
    if (array_length(_N.req_any) > 0) {
        var _nm = "", _anyok = false;
        for (var _o = 0; _o < array_length(_N.req_any); _o++) { _nm += ((_o > 0) ? ", " : "") + tree_node_name(_N.req_any[_o].ix); if (_ev.rank[_N.req_any[_o].ix] >= _N.req_any[_o].min) _anyok = true; }
        _add(_rows, T("tree.tip.any", [_nm]), _wmax, _anyok ? _H.check : _H.cross);
    }
    if (_N.gate > 0) _add(_rows, T("tree.tip.gate", [_ev.br_spent[_N.br] - tree_spent_node(_N, _r), _N.gate]), _wmax, ((_ev.br_spent[_N.br] - tree_spent_node(_N, _r)) >= _N.gate) ? _H.check : _H.cross);
    if (_N.excl != "") {
        var _grp = global.__tree.excl[$ _N.excl], _en = "";
        for (var _g = 0; _g < array_length(_grp); _g++) if (_grp[_g] != _ix) _en += ((_en == "") ? "" : ", ") + tree_node_name(_grp[_g]);
        _add(_rows, T("tree.tip.excl", [_en]), _wmax, -1);
    }
    var _st = _ev.state[_ix];
    if (_st == TreeState.PLANNED) _add(_rows, "[c=warn]" + tree_reason_text("planned", -1, _ix) + "[/c]", _wmax, -1);
    else if (_r == 0 && _ev.reason[_ix] != "") _add(_rows, "[c=bad]" + tree_reason_text(_ev.reason[_ix], _ev.ref[_ix], _ix) + "[/c]", _wmax, -1);
    if (_r > 0) {
        var _blk = tree_refund_check(_M.stage.ranks, _N.id);
        if (_blk != "" && _blk != "none") { var _bi = tree_ix(_blk); _add(_rows, "[c=warn]" + T("tree.msg.blocked", [(_bi >= 0) ? tree_node_name(_bi) : _blk]) + "[/c]", _wmax, -1); }
    }
    for (var _i = 0; _i < array_length(_rows); _i++) _h += _rows[_i].h + 1;
    return { rows: _rows, w: UI_TREE_TIP_W, h: _h + 8 };
}

function ui_tree__draw_tip(_M, _ix, _x, _y, _ww, _wh, _ox, _oy, _z) {
    var _sig = string(_ix) + ":" + string(_M.s_stage) + ":" + string(_M.s_ver) + ":" + string(_M.s_pts);
    if (_M.tip == undefined || _M.tip_sig != _sig || _M.tip_ix != _ix) { _M.tip = ui_tree__tip_build(_M, _ix); _M.tip_sig = _sig; _M.tip_ix = _ix; }
    var _T = _M.tip;
    var _N = tree_node(_ix);
    var _nx = _ox + (_N.x * UI_TREE_CELL + UI_TREE_CELL * 0.5) * _z, _ny = _oy + (_N.y * UI_TREE_CELL + UI_TREE_CELL * 0.5) * _z;
    var _tx = _nx + UI_TREE_NODE * _z * 0.5 + 6, _ty = _ny - _T.h * 0.5;
    if (_tx + _T.w > _x + _ww - 2) _tx = _nx - UI_TREE_NODE * _z * 0.5 - 6 - _T.w;
    _tx = clamp(_tx, _x + 2, max(_x + 2, _x + _ww - _T.w - 2));
    _ty = clamp(_ty, _y + 2, max(_y + 2, _y + _wh - _T.h - 2));
    ui_nine_draw("panel_glass", "base", _tx, _ty, _T.w, _T.h, 0.96);
    var _cy = _ty + 4;
    for (var _i = 0; _i < array_length(_T.rows); _i++) {
        var _R = _T.rows[_i];
        var _ix2 = _tx + 5;
        if (_R.icon >= 0) { asset_draw(_R.icon, _ix2, _cy, false, c_white, 1, 1); _ix2 += 11; }
        ui_text_draw_run(_R.run, _ix2, _cy, ui_theme_colour("text"));
        _cy += _R.h + 1;
    }
}
