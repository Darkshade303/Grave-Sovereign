// scr_dev_bestiary (IDE folder Debug) — Step 20 part B: the debug bestiary viewer. A pausing UI screen (no new game
// state or object): searchable species list, animated preview with clip / direction / speed, corpse stages, level
// stepper with computed stats, resistances, attacks, raise block, bestiary text, variant tabs and a Spawn button.
// Console: `bestiary` opens / closes it; Esc / B also closes. Docs: docs/systems/monsters.md.
// The player-facing bestiary is Step 77.

#macro BESTIARY_SCREEN "bestiary"
#macro BESTIARY_GROUP  "monsters_start"
#macro BESTIARY_SCALE  5           // largest preview zoom: bigger makes 16 px sprites unreadable blocks
#macro BESTIARY_WRAP   164         // wrap width of the data column texts (GUI px)

/// @function dev_bestiary_init()
/// @description Boot (after actor_dev_init): registers the `bestiary` command.
function dev_bestiary_init() {
    global.__best = undefined;
    con_register("bestiary", "open / close the monster viewer (Esc closes)", dev_bestiary__cmd);
}

function dev_bestiary__cmd(_a) {
    var _open = ui_find_screen(BESTIARY_SCREEN);
    if (_open != undefined) { ui_pop(_open); con_ok("bestiary closed"); return; }
    var _S = new UiScreen(BESTIARY_SCREEN, { modal: true, pauses_game: true });
    _S.on_push = dev_bestiary__build;
    _S.on_update = dev_bestiary__update;
    _S.on_pop = dev_bestiary__pop;
    ui_push(_S);
    con_ok("bestiary opened (close the console to use it)");
}

/// @function dev_bestiary_stats(row, level, elite)
/// @description Computed stats of a species row at a level (elite multipliers from balance monsters.elite).
/// @returns {Struct} {hp, damage}
function dev_bestiary_stats(_row, _lv, _elite) {
    var _bal = data_load_json("data/balance.json");
    var _E = (is_struct(_bal) && is_struct(_bal[$ "monsters"])) ? (_bal.monsters[$ "elite"] ?? {}) : {};
    var _g = _row[$ "growth"] ?? {};
    var _hp = actor_creature_stat(_row.base_stats.hp, _g[$ "hp"] ?? 0, _lv, _row.level_min);
    var _dmg = actor_creature_stat(_row.base_stats.damage, _g[$ "damage"] ?? 0, _lv, _row.level_min);
    if (_elite) { _hp *= _E[$ "hp"] ?? 2; _dmg *= _E[$ "damage"] ?? 1.3; }
    return { hp: round(_hp), damage: round(_dmg) };
}

function dev_bestiary__build(_S) {
    global.__best = {
        types: [], ids: [], filter: "", sel_type: "monsters", sel_id: "", level: 1,
        variants: [""], variant: 0, clips: ["idle"], clip: 0, dir: 2, speed: 1,
        player: new AnimPlayer(), preview: undefined,
        w_list: undefined, w_clips: undefined, w_var: undefined, w_level: undefined, w_speed: undefined,
        w_name: undefined, w_stats: undefined, w_text: undefined, var_box: undefined
    };
    var _B = global.__best;
    asset_group_request(BESTIARY_GROUP);
    var _panel = ui_box(_S.root, UiLayout.VSTACK, "panel_stone", 4);
    ui_set_size(_panel, 690, 372);
    ui_set_anchor(_panel, 0.5, 0.5);
    ui_label(_panel, "Bestiary  [c=muted](Esc closes)[/c]", FontSize.BODY, "title");
    var _cols = ui_box(_panel, UiLayout.HSTACK, "", 8);
    ui_set_size(_cols, -1, -1);

    // list
    var _left = ui_box(_cols, UiLayout.VSTACK, "", 4);
    ui_set_size(_left, 140, -1);
    var _in = ui_input(_left, "", 20, "search (Enter)", 140);
    _in.on_change = function(_w, _text) { global.__best.filter = string_lower(string_trim(_text)); dev_bestiary__fill(); };
    _B.w_list = ui_list(_left, []);
    ui_set_size(_B.w_list, 140, -1);
    _B.w_list.on_change = function(_w, _row) { dev_bestiary__select(_row); };

    // preview
    var _mid = ui_box(_cols, UiLayout.VSTACK, "", 4);
    ui_set_size(_mid, 250, -1);
    var _pv = ui_box(_mid, UiLayout.NONE, "panel_glass", 0);
    ui_set_size(_pv, 250, -1);
    _pv.on_draw = dev_bestiary__draw_preview;
    _B.preview = _pv;
    _B.var_box = ui_box(_mid, UiLayout.HSTACK, "", 0);
    _B.w_var = ui_tabs(_B.var_box, ["normal"], function(_w, _i) { global.__best.variant = _i; dev_bestiary__refresh(); });
    var _dirs = ui_tabs(_mid, ["down", "up", "right", "left"], function(_w, _i) { global.__best.dir = _i; dev_bestiary__play(); });
    _dirs.sel = _B.dir;
    var _row = ui_box(_mid, UiLayout.HSTACK, "", 4);
    ui_button(_row, "Slower", function(_w) { dev_bestiary__speed(-0.25); });
    ui_button(_row, "Faster", function(_w) { dev_bestiary__speed(0.25); });
    _B.w_speed = ui_label(_row, "x1.00", FontSize.BODY, "text");

    // clips
    var _cl = ui_box(_cols, UiLayout.VSTACK, "", 4);
    ui_set_size(_cl, 80, -1);
    ui_label(_cl, "Clips", FontSize.BODY, "muted");
    _B.w_clips = ui_list(_cl, []);
    ui_set_size(_B.w_clips, 80, -1);
    _B.w_clips.on_change = function(_w, _i) { global.__best.clip = _i; dev_bestiary__play(); };

    // data
    var _right = ui_box(_cols, UiLayout.VSTACK, "", 4);
    ui_set_size(_right, -1, -1);
    _B.w_name = ui_label(_right, "", FontSize.BODY, "title");
    var _lv = ui_box(_right, UiLayout.HSTACK, "", 2);
    ui_button(_lv, "-10", function(_w) { dev_bestiary__level(-10); });
    ui_button(_lv, "-1", function(_w) { dev_bestiary__level(-1); });
    ui_button(_lv, "+1", function(_w) { dev_bestiary__level(1); });
    ui_button(_lv, "+10", function(_w) { dev_bestiary__level(10); });
    _B.w_level = ui_label(_right, "", FontSize.BODY, "text");
    var _scroll = ui_scroll(_right, 4, 2);
    ui_set_size(_scroll, -1, -1);
    _B.w_stats = ui_label(_scroll, "", FontSize.BODY, "text", BESTIARY_WRAP);
    _B.w_text = ui_label(_scroll, "", FontSize.BODY, "muted", BESTIARY_WRAP);
    ui_button(_right, "Spawn", function(_w) { dev_bestiary__spawn(); });

    dev_bestiary__fill();
}

/// Rebuilds the species list from the search filter (id or name).
function dev_bestiary__fill() {
    var _B = global.__best;
    var _types = ["monsters", "animals"];
    var _names = [];
    _B.types = [];
    _B.ids = [];
    for (var _t = 0; _t < 2; _t++) {
        var _ids = data_ids(_types[_t]);
        for (var _i = 0; _i < array_length(_ids); _i++) {
            if (data_row(_types[_t], _ids[_i])[$ "minion_only"] == true) continue;       // evolved forms have no art of their own
            var _name = T(data_row(_types[_t], _ids[_i]).name_key);
            if (_B.filter != "" && string_pos(_B.filter, string_lower(_name)) == 0 && string_pos(_B.filter, _ids[_i]) == 0) continue;
            array_push(_names, _name);
            array_push(_B.types, _types[_t]);
            array_push(_B.ids, _ids[_i]);
        }
    }
    _B.w_list.sel = 0;
    ui_list_set_items(_B.w_list, _names);
    if (array_length(_B.ids) > 0) dev_bestiary__select(0);
}

function dev_bestiary__select(_i) {
    var _B = global.__best;
    if (_i < 0 || _i >= array_length(_B.ids)) return;
    _B.sel_type = _B.types[_i];
    _B.sel_id = _B.ids[_i];
    var _row = data_row(_B.sel_type, _B.sel_id);
    _B.level = _row.level_min;
    _B.variants = actor__creature_variants(_B.sel_id);
    _B.variant = 0;
    // variant tabs are rebuilt: species differ in which variants exist
    var _labels = [];
    for (var _v = 0; _v < array_length(_B.variants); _v++)
        array_push(_labels, (_B.variants[_v] == "") ? "normal" : string_delete(_B.variants[_v], string_length(_B.variants[_v]), 1));
    var _screen = _B.var_box.screen;
    if (_screen.tabs == _B.w_var) _screen.tabs = undefined;     // Q / E follow the new strip
    ui_remove(_B.w_var);
    _B.w_var = ui_tabs(_B.var_box, _labels, function(_w, _ix) { global.__best.variant = _ix; dev_bestiary__refresh(); });
    _B.clip = 0;
    dev_bestiary__refresh();
}

/// Clip list, data panel and preview for the current species / variant.
function dev_bestiary__refresh() {
    var _B = global.__best;
    if (_B.sel_id == "") return;
    var _row = data_row(_B.sel_type, _B.sel_id);
    var _art_id = _B.variants[_B.variant] + _B.sel_id;
    var _keep = (_B.clip < array_length(_B.clips)) ? _B.clips[_B.clip] : "idle";
    var _clips = [];
    var _src = _row.art.clips;
    for (var _i = 0; _i < array_length(_src); _i++)
        if (asset_anim_exists("creature/" + _art_id + "/" + _src[_i] + "_down")) array_push(_clips, _src[_i]);
    if (array_get_index(_clips, "rise") < 0 && asset_anim_exists("creature/" + _art_id + "/rise_down")) array_push(_clips, "rise");
    _B.clips = _clips;
    var _at = array_get_index(_clips, _keep);
    if (_at < 0) _at = max(0, array_get_index(_clips, "idle"));
    _B.clip = _at;
    _B.w_clips.sel = _at;
    ui_list_set_items(_B.w_clips, _clips);
    dev_bestiary__play();
    dev_bestiary__describe();
}

function dev_bestiary__describe() {
    var _B = global.__best;
    var _row = data_row(_B.sel_type, _B.sel_id);
    var _variant = _B.variants[_B.variant];
    var _st = dev_bestiary_stats(_row, _B.level, _variant == "elite_");
    ui_widget_set_text(_B.w_name, T(_row.name_key) + "  [c=muted]" + _variant + _B.sel_id + "[/c]");
    ui_widget_set_text(_B.w_level, "Level " + string(_B.level) + "  (" + string(_row.level_min) + " to " + string(_row.level_max) + ")");
    var _s = "HP " + string(_st.hp) + "   Damage " + string(_st.damage) + "   Speed " + string(_row.base_stats.move_speed)
        + "\nFamily " + _row.family + ", " + _row.size + ", " + _row.faction;
    var _res = variable_struct_get_names(_row.resists);
    _s += "\nResists: ";
    if (array_length(_res) == 0) _s += "none";
    for (var _i = 0; _i < array_length(_res); _i++) _s += _res[_i] + " " + string(_row.resists[$ _res[_i]]) + "  ";
    _s += "\nImmune: " + ((array_length(_row.immune) == 0) ? "none" : util_str_join(_row.immune, ", "));
    _s += "\nAttacks: " + ((array_length(_row.attacks) == 0) ? "none" : util_str_join(_row.attacks, ", "));
    var _r = _row[$ "raise"];
    _s += "\nRaise: " + (_r.allowed ? "yes" : ((_r.requires != "") ? ("needs " + _r.requires) : "no"));
    if (is_string(_r.undead_def)) _s += ", tier " + string(_r.tier) + ", " + _r.undead_def;
    if (array_length(_r.evolution_line) > 0) _s += ", line " + util_str_join(_r.evolution_line, ", ");
    ui_widget_set_text(_B.w_stats, _s);
    ui_widget_set_text(_B.w_text, T(_row.text_key));
}

/// (Re)starts the preview animation for the clip and direction (left mirrors right).
function dev_bestiary__play() {
    var _B = global.__best;
    if (_B.sel_id == "" || _B.clip >= array_length(_B.clips)) return;
    var _dir = (_B.dir == 3) ? "right" : actor_facing_name(_B.dir);
    _B.player.play(asset_anim("creature/" + _B.variants[_B.variant] + _B.sel_id + "/" + _B.clips[_B.clip] + "_" + _dir), false, true);
    _B.player.rate = _B.speed;
}

function dev_bestiary__speed(_d) {
    var _B = global.__best;
    _B.speed = clamp(_B.speed + _d, 0.25, 2);
    _B.player.rate = _B.speed;
    ui_widget_set_text(_B.w_speed, "x" + string_format(_B.speed, 1, 2));
}

function dev_bestiary__level(_d) {
    var _B = global.__best;
    if (_B.sel_id == "") return;
    _B.level = clamp(_B.level + _d, 1, 100);
    dev_bestiary__describe();
}

/// Spawns the shown def next to the hero (it appears once the viewer is closed and the game runs).
function dev_bestiary__spawn() {
    var _B = global.__best;
    if (_B.sel_id == "") return;
    var _def = _B.variants[_B.variant] + _B.sel_id;
    if (actor_dev__spawn(_def, 1, false) == 1) ui_toast("Spawned " + _def, "good");
    else ui_toast("Cannot spawn " + _def + " here", "bad");
}

function dev_bestiary__update(_S, _dt) {
    if (global.__best != undefined) global.__best.player.update();
}

function dev_bestiary__pop(_S) {
    asset_group_release(BESTIARY_GROUP);
    global.__best = undefined;
}

/// Preview box: the animation (integer scale) above the three corpse stages.
function dev_bestiary__draw_preview(_w, _x, _y) {
    var _B = global.__best;
    if (_B == undefined || _B.sel_id == "") return;
    var _row = data_row(_B.sel_type, _B.sel_id);
    var _fw = _row.art.frame[0], _fh = _row.art.frame[1];
    var _corpse_h = _fh * 3 + 8;
    var _scale = max(1, min(BESTIARY_SCALE, floor((_w.ww - 16) / _fw), floor((_w.wh - _corpse_h - 16) / _fh)));
    var _cx = floor(_x + _w.ww * 0.5);
    // big (zoomed) above, true game size (2x) beside it for comparison
    var _feet = floor(_y + (_w.wh - _corpse_h) * 0.5 + _fh * _scale * 0.5);
    _B.player.draw(_cx, _feet, _B.dir == 3, c_white, 1, _scale);
    _B.player.draw(floor(_x + _w.ww - _fw - 6), floor(_y + _fh * 2 + 4), _B.dir == 3, c_white, 1, 2);
    var _base = "creature/" + _B.variants[_B.variant] + _B.sel_id + "/corpse_";
    static _stages = ["fresh", "rotting", "bones"];
    for (var _i = 0; _i < 3; _i++)
        asset_draw(asset_frame(_base + _stages[_i]), _cx + (_i - 1) * floor(_w.ww / 3.2), floor(_y + _w.wh - 8), false, c_white, 1, 3);
}
