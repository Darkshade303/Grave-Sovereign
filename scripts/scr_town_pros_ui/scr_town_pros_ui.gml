// scr_town_pros_ui (IDE folder UI) — Step 51: the "Town" page of the notice board (the board is Step 49's newsboard screen in
// scr_chron_ui; it now has two tabs). The page reads town_pros_info, the same struct the console `town info` prints, so the two
// always agree. Widgets are Step 17's: labels, a bar, icons, a button. Docs: docs/systems/prosperity.md.
// Step 56 follow-up: the "buildings" map marker provider (service buildings of known towns on the minimap and world map,
// icon status/map_bld/<sign>, label "<building> (<town>)"). Docs: docs/systems/towns.md.

#macro TOWN_UI_OWNER "town_ui"

/// @function town_ui_markers_init()
/// @description obj_game Create (after quest_ui_init): registers the provider; the list is rebuilt only after a plot
///              changed, a place was discovered, a load or a new game.
function town_ui_markers_init() {
    global.__townui = { marks: [], none: [], dirty: true, icons: {} };
    var _dirty = function(_p) { global.__townui.dirty = true; };
    evt_on("town_plot_changed", TOWN_UI_OWNER, _dirty);
    evt_on("poi_discovered", TOWN_UI_OWNER, _dirty);
    evt_on("load_finished", TOWN_UI_OWNER, _dirty);
    evt_on("save_new_game_started", TOWN_UI_OWNER, _dirty);
    hud_marker_register("buildings", town_ui_markers);
}

/// @function town_ui_markers_shutdown()
function town_ui_markers_shutdown() {
    if (!variable_global_exists("__townui") || global.__townui == undefined) return;
    evt_off_owner(TOWN_UI_OWNER);
    if (variable_global_exists("__minimap") && global.__minimap != undefined) hud_marker_unregister("buildings");
    global.__townui = undefined;
}

/// @function town_ui_markers(map_id)
/// @description Marker provider: one marker per standing (built or damaged) plot whose plot type has a `sign`, in towns
///              the player knows. Kind "building" (the world map shows them from zoom 3).
/// @returns {Array<Struct>} {x, y (tiles: plot centre), kind, icon, tint, label} (shared: read only)
function town_ui_markers(_map) {
    var _U = global.__townui;
    if (_map != WMAPS_OVERWORLD || !variable_global_exists("__town") || global.__town == undefined) return _U.none;
    if (!_U.dirty) return _U.marks;
    _U.dirty = false;
    _U.marks = [];
    var _types = global.__town.types;
    var _ids = town_ids();
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _T = town_get(_ids[_i]);
        if (_T == undefined || !world_disc_found(_T.id)) continue;
        var _tn = T(_T.name_key);
        for (var _p = 0; _p < array_length(_T.plots); _p++) {
            var _P = _T.plots[_p];
            if (_P.state != PlotState.BUILT && _P.state != PlotState.DAMAGED) continue;
            var _row = _types[$ _P.def.type];
            var _k = (_row == undefined) ? undefined : _row[$ "sign"];
            if (!is_string(_k)) continue;
            var _h = _U.icons[$ _k];
            if (_h == undefined) { _h = asset_frame("status/map_bld/" + _k); _U.icons[$ _k] = _h; }
            array_push(_U.marks, { x: _P.def.pos[0] + _P.def.w / 2, y: _P.def.pos[1] + _P.def.h / 2, kind: "building", icon: _h,
                tint: c_white, label: T("town.sign.label", { name: T("town.sign." + _k), town: _tn }) });
        }
    }
    return _U.marks;
}

/// @function town_pros_ui_lines(town_id)
/// @description The text of the page as [ [kind, text] ] (shared by the page and the tests): title, points, trend, strengths,
///              weaknesses, people, guards, treasury, requests, sites, stall, decline.
/// @returns {Array}
function town_pros_ui_lines(_id) {
    var _I = town_pros_info(_id);
    var _out = [];
    if (_I == undefined) return _out;
    var _T = town_get(_id);
    array_push(_out, ["title", T("pros.ui.title", { town: T(_T.name_key), tier: T("pros.tier." + _I.tier_name) })]);
    array_push(_out, ["points", T("pros.ui.points", { points: floor(_I.points), next: _I.next })]);
    var _word = T("pros.ui.trend_" + _I.arrow);
    array_push(_out, ["trend", T("pros.ui.trend", { word: _word, value: string_format(_I.trend, 1, 1) })]);
    var _s = "", _w = "";
    for (var _i = 0; _i < array_length(_I.strengths); _i++) _s += ((_i > 0) ? ", " : "") + T("pros.input." + _I.strengths[_i]);
    for (var _j = 0; _j < array_length(_I.weaknesses); _j++) _w += ((_j > 0) ? ", " : "") + T("pros.input." + _I.weaknesses[_j]);
    array_push(_out, ["strengths", T("pros.ui.strengths") + ": " + _s]);
    array_push(_out, ["weaknesses", T("pros.ui.weaknesses") + ": " + _w]);
    array_push(_out, ["people", T("pros.ui.people", { pop: _I.pop, target: _I.pop_target })]);
    array_push(_out, ["guards", T("pros.ui.guards", { n: _I.guards, lo: _I.g_lo, hi: _I.g_hi, posts: _I.posts })]);
    array_push(_out, ["treasury", T("pros.ui.treasury", { n: floor(_I.treasury) })]);
    array_push(_out, ["requests", T("pros.ui.requests", { n: _I.requests })]);
    if (_I.sites > 0) array_push(_out, ["sites", T("pros.ui.sites", { n: _I.sites })]);
    if (_I.stall != "") {
        var _k = "pros.stall." + _I.stall;
        array_push(_out, ["stall", T("pros.ui.stall", { what: data_text_has(_k) ? T(_k) : _I.stall })]);
    }
    if (_I.declining) array_push(_out, ["decline", T("pros.ui.decline")]);
    return _out;
}

/// @function town_pros_ui_fill(parent, town_id)
/// @description Builds the Town page into `parent` (a VSTACK box). Returns the label a donation updates.
/// @returns {Struct} The status label
function town_pros_ui_fill(_P, _id) {
    var _I = town_pros_info(_id);
    if (_I == undefined) return undefined;
    var _L = town_pros_ui_lines(_id);
    ui_label(_P, _L[0][1], FontSize.BODY, "title", 380);
    ui_bar(_P, "xp", _I.progress, false, 200);
    ui_label(_P, _L[1][1], FontSize.BODY, "muted", 380);
    var _row = ui_box(_P, UiLayout.HSTACK, "", 4, 0);
    ui_icon_w(_row, ui_icon("trend_" + _I.arrow), 12, "");
    ui_label(_row, _L[2][1], FontSize.BODY, "text", 340);
    for (var _i = 3; _i < array_length(_L); _i++) {
        var _tok = (_L[_i][0] == "decline" || _L[_i][0] == "stall" || _L[_i][0] == "weaknesses") ? "bad" : ((_L[_i][0] == "strengths") ? "good" : "text");
        ui_label(_P, _L[_i][1], FontSize.BODY, _tok, 380);
    }
    var _status = ui_label(_P, "", FontSize.BODY, "accent", 380);
    ui_button(_P, T("pros.ui.donate"), town_pros_ui__donate, "coin");
    return _status;
}

function town_pros_ui__donate(_w) {
    var _d = _w.screen.data;
    var _p = town_pros_donate(_d.town, 100);
    if (_d[$ "status"] == undefined) return;
    ui_widget_set_text(_d.status, (_p > 0) ? T("pros.ui.donated", { n: _p }) : T("pros.ui.donate_no"));
}
