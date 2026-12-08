// scr_dev_playlog (IDE folder Debug) — Step 42: the `playlog` CSV for the M3 fun check, the Greymoor console commands
// (greymoor, warden, qa_greymoor, pacing) and 3 selftests. The CSV is read by tools/playtest_report.py.

#macro PLAYLOG_OWNER "playlog"
#macro PLAYLOG_FILE  "playlog.csv"

/// @function dev_playlog_init()
/// @description Boot, after story_greymoor_init and the console.
function dev_playlog_init() {
    global.__playlog = { on: false, t0: 0, rows: 0 };
    evt_on("level_up", PLAYLOG_OWNER, function(_p) { dev_playlog_add("level", string(_p.level)); });
    evt_on("actor_killed", PLAYLOG_OWNER, function(_p) { if (_p[$ "abstract"] != true) dev_playlog_add("kill", _p.def_id); });
    evt_on("hero_died", PLAYLOG_OWNER, function(_p) { dev_playlog_add("death", _p.map_id); });
    evt_on("ui_screen_opened", PLAYLOG_OWNER, function(_p) { dev_playlog_add("screen", _p.screen); });
    evt_on("item_picked_up", PLAYLOG_OWNER, function(_p) { dev_playlog_add("pickup", string(_p[$ "item"] ?? "")); });
    evt_on("quest_stage", PLAYLOG_OWNER, function(_p) { dev_playlog_add("stage", _p[$ "id"] + ":" + _p.stage); });
    con_register("playlog", "playlog on|off|mark <text>: record the session to a CSV", dev_playlog__cmd, [
        { name: "action", type: "string", optional: true, def: "" }, { name: "text", type: "string", optional: true, def: "", rest: true }]);
    con_register("pacing", "target minutes per level against this session", dev_playlog__pacing);
    con_register("greymoor", "greymoor [place]: teleport (no place: list them)", dev_playlog__goto, [
        { name: "place", type: "string", optional: true, def: "" }]);
    con_register("warden", "go to the Barrow arena (run twice: enter, then jump to the boss)", dev_playlog__warden);
    con_register("qa_greymoor", "run the 9 stages of Whispers of the Grave, PASS per stage", dev_playlog__qa);
}

/// @function selftest_register_greymoor()
function selftest_register_greymoor() {
    selftest_register("greymoor.data", selftest_greymoor_data);
    selftest_register("greymoor.zones", selftest_greymoor_zones);
    selftest_register("greymoor.chain", selftest_greymoor_chain);
}

/// @function dev_playlog_add(kind, detail)
/// @description Appends `seconds,kind,detail,map,tile_x,tile_y,level` while the log is on.
function dev_playlog_add(_kind, _detail) {
    var _L = global.__playlog;
    if (!_L.on) return;
    var _h = actor_player_hero();
    var _line = string(floor((current_time - _L.t0) / 1000)) + "," + _kind + "," + string_replace_all(_detail, ",", ";");
    if (_h != undefined) _line += "," + _h.map_id + "," + string(floor(_h.pos_x / TILE)) + "," + string(floor(_h.pos_y / TILE)) + "," + string(stats_level(_h));
    else _line += ",,0,0,0";
    var _f = file_text_open_append(game_save_id + PLAYLOG_FILE);
    if (_f < 0) return;
    file_text_write_string(_f, _line);
    file_text_writeln(_f);
    file_text_close(_f);
    _L.rows += 1;
}

function dev_playlog__cmd(_a) {
    var _L = global.__playlog;
    switch (_a.action) {
        case "on":
            _L.on = true;
            _L.t0 = current_time;
            _L.rows = 0;
            if (file_exists(game_save_id + PLAYLOG_FILE)) file_delete(game_save_id + PLAYLOG_FILE);
            dev_playlog_add("start", "seed " + string(global.__playlog.t0));
            con_print("on: " + game_save_id + PLAYLOG_FILE);
            break;
        case "off":
            dev_playlog_add("stop", "");
            _L.on = false;
            con_print("off: " + string(_L.rows) + " rows in " + game_save_id + PLAYLOG_FILE);
            break;
        case "mark":
            dev_playlog_add("mark", _a.text);
            con_print("marked");
            break;
        default:
            con_print((_L.on ? "on" : "off") + ", " + string(_L.rows) + " rows, " + game_save_id + PLAYLOG_FILE);
    }
}

function dev_playlog__pacing(_a) {
    var _h = actor_player_hero();
    var _lv = (_h == undefined) ? 1 : stats_level(_h);
    var _target = [0, 0, 5, 15, 30, 45, 65, 90, 110, 130, 150];
    var _min = global.__playlog.on ? (current_time - global.__playlog.t0) / 60000 : -1;
    con_print("level " + string(_lv) + ((_min < 0) ? " (playlog is off)" : ", " + string(floor(_min)) + " min since `playlog on`")
        + ((_lv < 10) ? "; target for level " + string(_lv + 1) + ": " + string(_target[_lv + 1]) + " min" : ""));
}

function dev_playlog__goto(_a) {
    var _places = { fields: [356, 1600], hermit: [301, 1580], traveller: [328, 1606], trader: [178, 1562],
                    crypt: [258, 1525], camp: [82, 1428], barrow: [54, 1754] };
    var _name = _a.place;
    var _p = _places[$ _name];
    if (_p == undefined) { con_print("places: " + string(variable_struct_get_names(_places))); return; }
    var _h = actor_player_hero();
    if (_h == undefined) return;
    if (world_maps_current_id() != WMAPS_OVERWORLD) world_maps_switch_now(WMAPS_OVERWORLD);
    _h = actor_player_hero();
    world_teleport(_p[0] + 0.5, _p[1] + 0.5);      // loads the ground there first
    con_print("teleported to " + _name);
}

function dev_playlog__warden(_a) {
    story_flag_set("greymoor.barrow_gate_open", true);
    map_enter("weeping_barrow", "door");
    con_print("entering the Weeping Barrow; walk north to the arena (or run `warden` again once inside)");
    var _h = actor_player_hero();
    if (_h != undefined && _h.map_id == "weeping_barrow") actor_set_pos(_h, 36.5 * TILE, 21.5 * TILE);
}

/// Drives the chain through the quest system: real XP for the level stage, quest_advance for the rest.
function dev_playlog__qa(_a) {
    var _h = actor_player_hero();
    if (_h == undefined) { con_error("qa_greymoor: start a game first"); return; }
    quest_reset("whispers");
    quest_start("whispers");
    quest_flush();
    var _d = quest_def("whispers");
    var _passed = 0;
    for (var _s = 0; _s < array_length(_d.stages); _s++) {
        var _sid = _d.stages[_s][$ "id"];
        if (quest_state("whispers") == "active" && quest_stage("whispers") == _sid) {
            if (_sid == "grow" && stats_level(_h) < 3) stats_add_xp(_h, 276, "qa");
            var _objs = quest_stage_objectives("whispers");
            for (var _o = array_length(_objs) - 1; _o >= 0; _o--) {
                if (quest_stage("whispers") != _sid) break;
                quest_advance("whispers", _objs[_o][$ "id"], 99);
            }
            quest_flush();
        }
        // a stage already satisfied is passed on entry (no-stall rule)
        var _ok = (quest_state("whispers") != "active" || quest_stage("whispers") != _sid);
        if (_ok) _passed += 1;
        con_print("qa stage " + string(_s + 1) + " " + _sid + ": " + (_ok ? "PASS" : "FAIL"));
    }
    con_print("qa_greymoor: " + string(_passed) + "/" + string(array_length(_d.stages)) + " stages, quest " + quest_state("whispers"));
}

// =====================================================================================
// Selftests
// =====================================================================================

function selftest_greymoor_data() {
    var _ids = data_ids("greymoor");
    assert_true(array_length(_ids) > 50, "placements loaded");
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _r = data_row("greymoor", _ids[_i]);
        if (_r.kind == "npc") assert_true(actor_def(_r[$ "def"]) != undefined, "npc def " + _r[$ "def"]);
        if (_r.kind == "pack") for (var _k = 0; _k < array_length(_r.defs); _k++) assert_true(actor_def(_r.defs[_k]) != undefined, "pack def " + _r.defs[_k]);
        if (_r.kind == "prop") assert_true(asset_frame(_r.sprite) >= 0, "sprite " + _r.sprite);
    }
    assert_true(quest_def("whispers") != undefined && array_length(quest_def("whispers").stages) == 9, "the 9-stage chain");
    assert_true(quest_def("gm_herbs") != undefined && quest_def("gm_bandage") != undefined && quest_def("gm_camp") != undefined, "3 side quests");
    return true;
}

function selftest_greymoor_zones() {
    var _ids = data_ids("greymoor");
    var _n = 0;
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _z = story_greymoor_zone(_ids[_i]);
        if (_z == undefined) continue;
        _n += 1;
        assert_true(_z.levels[0] >= 1 && _z.levels[1] <= 10, _ids[_i] + " band inside 1-10");
        for (var _k = 0; _k < array_length(_z.species); _k++) assert_true(data_row("monsters", _z.species[_k]) != undefined, "species " + _z.species[_k]);
    }
    assert_true(_n >= 25, "Greymoor zones overridden");
    return true;
}

function selftest_greymoor_chain() {
    assert_true(story_expr_compile("spell_known('raise_dead') && legion_count() >= 0 && unspent_points() >= 0").ok, "expression functions");
    assert_true(craft_recipe("bone_charm").unlock.type == "quest", "bone charm is taught, not known");
    assert_true(loot_rarity_weights(data_row("loot_tables", "pool_gear_rare"), { luck: 0, rank: "normal" })[2] > 0, "the boss pool rolls Rare");
    return true;
}
