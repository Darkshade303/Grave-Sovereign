// scr_story_prologue (IDE folder Story) — Step 40: Prologue I (prefix story_prologue_). The five beats are cutscene
// scripts data/cutscenes/prologue_*.json; each ends by writing the next one into flag `prologue.stage`, and this
// controller plays whatever stage is set while no scene runs (so a skip, a load or an abort all recover). It also owns
// the cell's examine spots, the escort, the prisoner look and the shackled walk. The scene ops those scripts use are
// in scr_story_prologue_ops. Saved state is flags (`prologue.*`), story variables and stat modifiers (sources
// `background`, `trait`). Events: prologue_beat_done {beat}. Step 41 adds the Mournvale scenes (scr_story_gauntlet,
// scr_story_raid, scr_story_tutorial). Docs: docs/systems/prologue.md.

#macro PROLOGUE_OWNER    "prologue"
#macro PROLOGUE_CELLS    "halvern_cells"
#macro PROLOGUE_FAILS    5
#macro PROLOGUE_EXAMINE  "prologue_examine"

/// @function story_prologue_init()
/// @description Boot, after cut_init, dlg_init, story_grudge_init, story_pelt_init, actor_interact_init.
function story_prologue_init() {
    global.__prologue = {
        pending: undefined, wait: 0, fails: 0, warm: false, escort: [], trail: [], dir_x: 0, dir_y: 1, spots: false,
        card: undefined, card_token: 0, look_key: "", look_aid: -1, backgrounds: [], traits: []
    };
    var _doc = data_load_json("data/backgrounds.json");
    if (is_struct(_doc)) {
        global.__prologue.backgrounds = data_get(_doc, "rows", []);
        global.__prologue.traits = data_get(_doc, "traits", []);
    } else log_error("prologue", "data/backgrounds.json :: - :: missing or invalid");
    actor_interact_handler_register(PROLOGUE_EXAMINE, story_prologue__examine);
    evt_on("cutscene_ended", PROLOGUE_OWNER, story_prologue__on_scene_ended);
    evt_on("save_new_game_started", PROLOGUE_OWNER, story_prologue__on_new_game);
    evt_on("cutscene_retry", PROLOGUE_OWNER, story_prologue__on_retry);
    evt_on("level_up", PROLOGUE_OWNER, story_prologue__on_level_up);
    render_register(RenderPass.GUI, PROLOGUE_OWNER, story_prologue__draw, 457);
}

// =====================================================================================
// Backgrounds and traits
// =====================================================================================

/// @function story_prologue_backgrounds()
/// @returns {Array<Struct>} Rows of data/backgrounds.json (read only)
function story_prologue_backgrounds() { return global.__prologue.backgrounds; }

function story_prologue__row(_rows, _id) {
    for (var _i = 0; _i < array_length(_rows); _i++) if (data_get(_rows[_i], "id", "") == _id) return _rows[_i];
    return undefined;
}

/// @function story_prologue_apply_mods(actor, row, source)
/// @description Replaces every modifier of `source` by the row's (values from balance).
function story_prologue_apply_mods(_a, _row, _src) {
    stats_mod_remove(_a, _src);
    var _mods = (_row == undefined) ? [] : data_get(_row, "mods", []);
    for (var _i = 0; _i < array_length(_mods); _i++) {
        var _m = _mods[_i];
        stats_mod_add(_a, _m.stat, _m.op, data_bal(_m.bal, (_m.op == "mul") ? 1 : 0), _src);
    }
}

/// @function story_prologue_apply_background(actor, id)
function story_prologue_apply_background(_a, _id) {
    var _row = story_prologue__row(global.__prologue.backgrounds, _id);
    story_flag_set("prologue.background", _id);
    story_flag_set("bg.cunning_liar", _row != undefined && data_get(_row, "flag", "") == "bg.cunning_liar");
    var _haggle = (_row == undefined) ? "" : data_get(_row, "haggle_bal", "");
    econ_haggle_set("background", (_haggle == "") ? 1 : data_bal(_haggle, 1));
    story_prologue_apply_mods(_a, _row, "background");
}

/// @function story_prologue_trait_of(replies)
/// @description The reply given at least twice, else the third one's (empty = defiant). Pure apart from the data.
/// @param {Array<String>} _r Three of defiant | silent | begging
/// @returns {String} Trait id
function story_prologue_trait_of(_r) {
    var _reply = _r[2];
    if (_r[0] == _r[1] || _r[0] == _r[2]) _reply = _r[0];
    else if (_r[1] == _r[2]) _reply = _r[1];
    if (_reply == "") _reply = "defiant";
    var _t = global.__prologue.traits;
    for (var _i = 0; _i < array_length(_t); _i++) if (data_get(_t[_i], "reply", "") == _reply) return _t[_i][$ "id"];
    return "unbroken";
}

/// Sets the trait flag from the three beats and gives the hero its modifiers.
function story_prologue__take_trait(_headless) {
    var _id = story_prologue_trait_of([string(story_flag_get("prologue.beat_1")), string(story_flag_get("prologue.beat_2")),
        string(story_flag_get("prologue.beat_3"))]);
    story_flag_set("prologue.trait", _id);
    if (_headless) return;
    var _h = actor_player_hero();
    if (_h == undefined) return;
    var _row = story_prologue__row(global.__prologue.traits, _id);
    story_prologue_apply_mods(_h, _row, "trait");
    if (_row != undefined) ui_toast(T("prologue.trait.gained", [T(_row.name_key)]), "text");
}

/// Bruises and bandages; hp down to prologue.injured_hp of the maximum.
function story_prologue__injure(_headless) {
    story_flag_set("prologue.injured", true);
    if (_headless) return;
    var _h = actor_player_hero();
    if (_h == undefined) return;
    var _want = ceil(actor_get_hp_max(_h) * data_bal("prologue.injured_hp", 0.7));
    if (actor_get_hp(_h) > _want) actor_set_hp(_h, _want);
}

// =====================================================================================
// State queries
// =====================================================================================

/// @function story_prologue_active()
/// @returns {Bool} The opening runs (false once `prologue.complete` is reached)
function story_prologue_active() {
    return variable_global_exists("__story") && global.__story != undefined && story_flag_get("prologue.active") == true;
}

/// @function story_prologue_shackled()
/// @returns {Bool}
function story_prologue_shackled() { return story_prologue_active() && story_flag_get("prologue.shackled") == true; }

/// @function story_prologue_calm()
/// @returns {Bool} A beat is playing or waiting to play: no monsters spawn
function story_prologue_calm() { return story_prologue_active() && string(story_flag_get("prologue.stage")) != ""; }

/// @function story_prologue_walk_mult(walk_speed)
/// @returns {Real} Factor on the hero's walk speed while shackled
function story_prologue_walk_mult(_walk) { return data_bal("prologue.march_speed", 28) / max(1, _walk); }

// =====================================================================================
// Start, skip, replay
// =====================================================================================

/// @function story_prologue_request(background_id)
/// @description Character creation: the opening starts as soon as the new game's hero stands in the world.
function story_prologue_request(_bg) { global.__prologue.pending = _bg; }

function story_prologue__on_new_game(_p) {
    var _S = global.__prologue;
    _S.pending = undefined;
    story_prologue__clear_scene();
    story_raid_reset();
    _S.fails = 0;
    _S.wait = 0;
    _S.warm = false;
    _S.look_key = "";
}

/// @function story_prologue_reset_flags()
/// @description Every prologue flag and grudge back to nothing (start and replay).
function story_prologue_reset_flags() {
    var _bools = ["started", "active", "complete", "tobin_met", "corwin_met", "sentenced", "march_done", "injured", "shackled",
        "gauntlet_done", "gallows_done", "villager_turned_away",
        "raid_done", "escape_done", "mournvale_burned", "first_kill", "looted", "first_choice"];
    for (var _i = 0; _i < array_length(_bools); _i++) story_flag_set("prologue." + _bools[_i], false);
    var _strings = ["background", "trait", "beat_1", "beat_2", "beat_3", "stage"];
    for (var _k = 0; _k < array_length(_strings); _k++) story_flag_set("prologue." + _strings[_k], "");
    story_flag_set("bg.cunning_liar", false);
    story_grudge_clear();
}

/// @function story_prologue_begin(background_id, [new_game])
/// @description The start state (Autumn day 18 05:30 on a new game, bare, no spells, full health) and the first beat.
/// @returns {Bool}
function story_prologue_begin(_bg, _new_game = false) {
    var _h = actor_player_hero();
    if (_h == undefined) return false;
    var _S = global.__prologue;
    story_flag_set("prologue.stage", "");
    if (cut_active() != undefined) cut_abort(undefined, "the prologue restarts");
    story_prologue__clear_scene();
    if (_new_game) {
        var _t = clock_compose(1, data_bal("prologue.start_season", 2), data_bal("prologue.start_day", 18), 0, 0)
            + clock_parse_hm(data_bal("prologue.start_hm", "05:30"), 330);
        if (_t > clock_total()) clock_import({ total: _t, frac: 0 });
    }
    story_prologue_reset_flags();
    story_var_set("prologue.day0", clock_day_index());
    story_flag_set("prologue.started", true);
    story_flag_set("prologue.active", true);
    stats_mod_remove(_h, "trait");
    story_prologue_apply_background(_h, _bg);
    inv_strip();
    tree_learn_free("bone_shard_node", 0);          // a replay starts with no spells
    tree_learn_free("death_attunement", 0);
    for (var _i = 0; _i < SPELL_SLOTS; _i++) spell_hotbar_set(_i, "");
    stats_heal_full(_h);
    world_travel_lock_add(PROLOGUE_OWNER, "prologue.travel_lock");
    story_flag_set("prologue.stage", "prologue_rebirth");
    _S.fails = 0;
    _S.wait = 0;
    log_info("prologue", "begin, background " + _bg);
    return true;
}

/// @function story_prologue_play(beat)
/// @description Dev replay: prepares what the beat needs from the earlier ones, then sets it as the stage.
/// @param {String} _beat rebirth | cell | interrogation | sentence | march | gauntlet | gallows | raid | escape | awakening
/// @returns {Bool}
function story_prologue_play(_beat) {
    static _order = ["rebirth", "cell", "interrogation", "sentence", "march", "gauntlet", "gallows",
        "raid", "escape", "awakening"];
    var _n = array_get_index(_order, _beat);
    if (_n < 0) return false;
    var _bg = string(story_flag_get("prologue.background"));
    if (!story_prologue_begin((_bg == "") ? "scholar" : _bg)) return false;
    if (_n >= 2) {
        story_flag_set("prologue.corwin_met", true);
        story_flag_set("prologue.shackled", true);
        story_grudge_add("brother_corwin");
    }
    if (_n >= 3) {
        for (var _b = 1; _b <= 3; _b++) story_flag_set("prologue.beat_" + string(_b), "defiant");
        story_prologue__take_trait(false);
        story_prologue__injure(false);
    }
    if (_n >= 4) {
        story_flag_set("prologue.sentenced", true);
        story_grudge_add("inquisitor_vane");
    }
    if (_n >= 5) {
        story_flag_set("prologue.march_done", true);
        story_flag_set("prologue.shackled", true);
    }
    if (_n >= 6) story_prologue__gauntlet_state();
    if (_n >= 7) story_flag_set("prologue.gallows_done", true);
    if (_n >= 8) {
        story_flag_set("prologue.raid_done", true);
        story_raid_free();
    }
    if (_n >= 9) {
        story_flag_set("prologue.escape_done", true);
        story_flag_set("prologue.first_kill", true);
        story_flag_set("prologue.mournvale_burned", true);
    }
    if (_n >= 7) {
        var _at = world_marker("overworld", (_n == 7) ? "block" : ((_n == 8) ? "key_guard" : "escape_west"));
        if (_at != undefined) story_prologue__place("overworld", _at.x * TILE + TILE / 2, _at.y * TILE + TILE / 2, _at.facing, false);
    }
    story_flag_set("prologue.stage", "prologue_" + _beat);
    return true;
}

/// What the gauntlet leaves behind (dev replay and skip).
function story_prologue__gauntlet_state() {
    static _g = ["grudge_first_rock", "grudge_butcher", "grudge_bakers_wife", "grudge_haldane", "grudge_marek"];
    for (var _i = 0; _i < array_length(_g); _i++) story_grudge_add(_g[_i]);
    story_flag_set("prologue.villager_turned_away", true);
    story_flag_set("prologue.gauntlet_done", true);
}

/// @function story_prologue_skip_all()
/// @description The end state of the whole prologue with defaults (your background, defiant replies), from anywhere.
/// @returns {Bool}
function story_prologue_skip_all() {
    var _S = global.__prologue;
    var _h = actor_player_hero();
    if (_h == undefined || world_job_active()) return false;
    if (!story_prologue_active()) {
        var _fresh = _S.pending != undefined;
        var _bg = _fresh ? _S.pending : "scholar";
        _S.pending = undefined;
        story_prologue_begin(_bg, _fresh);
    }
    story_flag_set("prologue.stage", "");
    if (cut_active() != undefined) cut_abort(undefined, "prologue skip");
    story_prologue__clear_scene();
    for (var _b = 1; _b <= 3; _b++) {
        if (string(story_flag_get("prologue.beat_" + string(_b))) == "") story_flag_set("prologue.beat_" + string(_b), "defiant");
    }
    story_prologue__take_trait(false);
    story_prologue__injure(false);
    story_flag_set("prologue.tobin_met", true);
    story_flag_set("prologue.corwin_met", true);
    story_flag_set("prologue.sentenced", true);
    story_grudge_add("brother_corwin");
    story_grudge_add("inquisitor_vane");
    var _target = (story_var_get("prologue.day0") + 5) * CLOCK_DAY + clock_parse_hm("06:30", 390);
    if (_target > clock_total()) clock_add(_target - clock_total());
    weather_clear_force();
    var _m = world_marker("overworld", "awakening");
    if (_m != undefined) story_prologue__place("overworld", _m.x * TILE + TILE / 2, _m.y * TILE + TILE / 2, _m.facing, false);
    story_flag_set("prologue.march_done", true);
    story_prologue__gauntlet_state();
    static _done = ["gallows_done", "raid_done", "escape_done", "first_kill", "mournvale_burned"];
    for (var _d = 0; _d < array_length(_done); _d++) story_flag_set("prologue." + _done[_d], true);
    story_raid_free();
    actor_set_hp(_h, ceil(actor_get_hp_max(_h) * 0.5));
    actor_set_mana(_h, actor_get_mana_max(_h));
    story_prologue__complete();
    return true;
}

/// No spell is given. Level 2 pays one point and most spells need two (the branch, then the spell), so the first
/// choice comes with a bonus point, once (balance prologue.first_choice_points).
function story_prologue__first_choice() {
    if (story_flag_get("prologue.complete") != true || story_flag_get("prologue.first_choice") == true) return;
    var _h = actor_player_hero();
    if (_h == undefined || stats_level(_h) < 2) return;
    story_flag_set("prologue.first_choice", true);
    tree_grant(data_bal("prologue.first_choice_points", 1));
    ui_toast(T("tree.msg.unspent", [tree_points_available(), input_action_label("skill_tree", "kbm")]), "accent", 6);
}

function story_prologue__on_level_up(_p) {
    if (_p.actor_id == actor_player_aid()) story_prologue__first_choice();
}

/// The end of the opening: free to travel, the world is yours. TODO(step-42): Greymoor's quest starts on the flag.
function story_prologue__complete() {
    story_flag_set("prologue.shackled", false);
    story_flag_set("prologue.stage", "");
    story_flag_set("prologue.active", false);
    story_flag_set("prologue.complete", true);
    world_travel_lock_remove(PROLOGUE_OWNER);
    var _h = actor_player_hero();
    if (_h != undefined) actor_set_faction_override(_h, "");
    story_prologue__first_choice();
    save_autosave_request("checkpoint");
}

/// The Mournvale beat still owed when no stage is set ("" = none): a load or an abort between two scenes recovers.
function story_prologue__owed() {
    if (story_flag_get("prologue.march_done") != true || story_flag_get("prologue.complete") == true) return "";
    if (story_flag_get("prologue.gauntlet_done") != true) return "prologue_gauntlet";
    if (story_flag_get("prologue.gallows_done") != true) return "prologue_gallows";
    if (story_flag_get("prologue.raid_done") != true) return "prologue_raid";
    return (story_flag_get("prologue.escape_done") != true) ? "prologue_escape" : "prologue_awakening";
}

/// A fall inside a prologue scene: back at the checkpoint, mana full. No death screen, no penalty.
function story_prologue__on_retry(_p) {
    var _h = actor_player_hero();
    if (_h == undefined || string_pos("prologue_", _p[$ "id"]) != 1) return;
    actor_set_mana(_h, actor_get_mana_max(_h));
    ui_toast(T("prologue.cannot_die"), "text");
}

// =====================================================================================
// Per Step
// =====================================================================================

/// Escort, throwers and card belong to the running scene.
function story_prologue__clear_scene() {
    var _S = global.__prologue;
    _S.escort = [];
    _S.card = undefined;
    story_pelt_clear();
    story_gauntlet_clear();
    story_raid_clear_scene();
    story_tutorial_clear();
}

/// @function story_prologue_update(playing, tick)
/// @description obj_game Step, before cut_update. playing = state PLAYING; tick = the simulation runs.
function story_prologue_update(_playing, _tick) {
    var _S = global.__prologue;
    story_pelt_update(_tick);
    if (!_playing) return;
    var _h = actor_player_hero();
    if (_h == undefined || !world_maps_active() || world_job_active()) return;
    if (_S.pending != undefined) {
        var _bg = _S.pending;
        _S.pending = undefined;
        story_prologue_begin(_bg, true);
        return;
    }
    story_raid_update(_tick);                       // also after the opening: the village keeps smoking
    story_tutorial_update(_tick);                   // also after it: Step 42 reuses the prompts
    var _on = story_prologue_active();
    if (_S.spots && (!_on || world_maps_current_id() != PROLOGUE_CELLS)) story_prologue__spots(false);
    if (!_on) {
        if (_S.look_key != "") story_prologue__sync_look(_h);
        return;
    }
    if (_S.warm && !world_maps_busy()) {
        _S.warm = false;
        world_teleport(_h.pos_x / TILE, _h.pos_y / TILE);
        return;
    }
    story_gauntlet_update(_playing);
    var _stage = string(story_flag_get("prologue.stage"));
    var _R = cut_active();
    if (_R == undefined && !cut_resuming()) {
        if (_stage == "") {
            _stage = story_prologue__owed();
            if (_stage != "") story_flag_set("prologue.stage", _stage);
        }
        if (array_length(_S.escort) > 0 || _S.card != undefined) story_prologue__clear_scene();
        if (_stage != "" && _h.alive && !world_maps_busy() && _S.fails < PROLOGUE_FAILS && !con_is_open()) {
            if (_S.wait > 0) _S.wait -= 1;
            else if (cut_play(_stage) == undefined) {
                _S.fails += 1;
                _S.wait = 60;
                if (_S.fails >= PROLOGUE_FAILS) log_error("prologue", "cannot play '" + _stage + "' - `prologue skip` moves on");
            } else _S.fails = 0;
        }
    }
    var _want = (_stage == "prologue_cell") && world_maps_current_id() == PROLOGUE_CELLS && _R != undefined && _R.interactive;
    if (_want != _S.spots) story_prologue__spots(_want);
    if (_tick) {
        story_prologue__escort_step(_h);
        story_prologue__hobble(_h);
    }
    story_prologue__sync_look(_h);
}

/// The shackled walk replaces the walk clip while the hero moves (a scripted pose wins).
function story_prologue__hobble(_h) {
    if (_h.anim == undefined || !_h.anim.layered) return;
    var _clip = anim_clip(_h.def.rig, "shackled_walk");
    if (_clip < 0 || (_h.clip_ovr >= 0 && _h.clip_ovr != _clip)) return;
    var _go = story_prologue_shackled() && _h.state != ActorState.HURT && point_distance(0, 0, _h.vel_x, _h.vel_y) > 4;
    _h.clip_ovr = _go ? _clip : -1;
}

/// The captain walks ahead, the guards around.
function story_prologue__escort_step(_h) {
    var _S = global.__prologue;
    var _n = array_length(_S.escort);
    if (_n == 0) return;
    var _v = point_distance(0, 0, _h.vel_x, _h.vel_y);
    if (_v > 4) {
        _S.dir_x = lerp(_S.dir_x, _h.vel_x / _v, 0.05);
        _S.dir_y = lerp(_S.dir_y, _h.vel_y / _v, 0.05);
    }
    // breadcrumbs, newest first, 4 px apart: the rear guards keep to the street round every bend
    var _T = _S.trail;
    var _tn = array_length(_T);
    if (_tn == 0 || point_distance(_h.pos_x, _h.pos_y, _T[0][0], _T[0][1]) >= 4) {
        array_insert(_T, 0, [_h.pos_x, _h.pos_y]);
        if (_tn >= 12) array_pop(_T);
    }
    var _len = max(0.01, point_distance(0, 0, _S.dir_x, _S.dir_y));
    var _fx = _S.dir_x / _len, _fy = _S.dir_y / _len;
    var _speed = data_bal("prologue.march_speed", 28) * 1.6;
    for (var _i = _n - 1; _i >= 0; _i--) {
        var _e = _S.escort[_i];
        var _a = actor_get(_e.aid);
        if (_a == undefined || _a.map_id != _h.map_id) {
            array_delete(_S.escort, _i, 1);
            continue;
        }
        var _tx = _h.pos_x + _fx * 26, _ty = _h.pos_y + _fy * 26;
        if (!_e.lead) {
            var _k = _e.back div 4;
            if (_k < array_length(_T)) { _tx = _T[_k][0]; _ty = _T[_k][1]; }
            else { _tx = _h.pos_x - _fx * _e.back; _ty = _h.pos_y - _fy * _e.back; }
            _tx -= _fy * _e.side;
            _ty += _fx * _e.side;
        }
        var _d = point_distance(_a.pos_x, _a.pos_y, _tx, _ty);
        if (_d > 96) {
            actor_set_pos(_a, _tx, _ty);
            _d = 0;
        }
        if (_d > 4) {
            var _s = min(_speed, _d * 3);
            _a.vel_x = (_tx - _a.pos_x) / _d * _s;
            _a.vel_y = (_ty - _a.pos_y) / _d * _s;
            _a.facing = cut__facing_to(_a.vel_x, _a.vel_y);
        } else {
            _a.vel_x = 0;
            _a.vel_y = 0;
        }
    }
}

/// In the summoning hall the hero still wears their own clothes; rags come with the cell.
function story_prologue__in_rags() { return string(story_flag_get("prologue.stage")) != "prologue_rebirth"; }

/// Rebuilds the hero's drawn look when what the story puts on it changes.
function story_prologue__sync_look(_h) {
    var _S = global.__prologue;
    if (_h.anim == undefined || !_h.anim.layered) return;
    var _key = story_prologue_active()
        ? ((story_prologue__in_rags() ? "r" : "p") + (story_flag_get("prologue.injured") ? "i" : "") + (story_flag_get("prologue.shackled") ? "s" : ""))
        : "";
    if (_key == _S.look_key && _S.look_aid == _h.aid) return;
    _S.look_key = _key;
    _S.look_aid = _h.aid;
    var _load = array_create(EQUIP_N, undefined);
    for (var _i = 0; _i < EQUIP_N; _i++) _load[_i] = equip_get(_i);
    gear_visual_apply(_h, _load);
}

/// @function story_prologue_look(actor, layers, tints, loadout)
/// @description gear_visual_apply calls this: prisoner rags (while no chest item is worn), bruises and shackles.
///              Changes the composed arrays in place.
function story_prologue_look(_a, _layers, _tints, _load) {
    if (!story_prologue_active() || _a != actor_player_hero()) return;
    if (story_prologue__in_rags() && _load[equip_slot_index("chest")] == undefined) {
        gear_visual__drop(_layers, "outfit_robe");
        gear_visual__drop(_layers, "outfit_start_");
        gear_visual__add(_layers, _tints, "outfit_prisoner_rags", "#8d877c");
        gear_visual__add(_layers, _tints, "outfit_prisoner_rags_trim", "#a8967a");
    }
    if (story_flag_get("prologue.injured")) {
        gear_visual__add(_layers, _tints, "outfit_injured_bruise", "#7a4a78");
        gear_visual__add(_layers, _tints, "outfit_injured_bandage", "#e6dcc4");
    }
    if (story_flag_get("prologue.shackled") && !array_contains(_layers, "outfit_shackles")) array_push(_layers, "outfit_shackles");
}

// =====================================================================================
// The cell's examine spots
// =====================================================================================

function story_prologue__spots(_on) {
    var _S = global.__prologue;
    _S.spots = _on;
    actor_interact_unregister_owner(PROLOGUE_OWNER);
    if (!_on) return;
    static _names = ["bed", "window", "tally", "bucket", "chains"];
    for (var _i = 0; _i < array_length(_names); _i++) {
        var _m = world_marker(PROLOGUE_CELLS, "cell_ex_" + _names[_i]);
        if (_m == undefined) continue;
        actor_interact_register(InteractKind.GENERIC, PROLOGUE_CELLS, _m.x * TILE + TILE / 2, _m.y * TILE + TILE / 2,
            [actor_interact_verb(PROLOGUE_EXAMINE, "prologue.verb.examine", PROLOGUE_EXAMINE)],
            { owner: PROLOGUE_OWNER, range_px: 18, data: { spot: _names[_i] } });
    }
}

/// @function story_prologue_examined(spot)
/// @description Counts a spot once (story variable prologue.seen).
function story_prologue_examined(_spot) {
    if (story_var_get("prologue.ex_" + _spot) != 0) return;
    story_var_set("prologue.ex_" + _spot, 1);
    story_var_set("prologue.seen", story_var_get("prologue.seen") + 1);
}

function story_prologue__examine(_I, _V, _hero) {
    if (dlg_active() != undefined) return "";
    story_prologue_examined(_I.data.spot);
    dlg_start("prologue_examine", { node: _I.data.spot, source: "talk" });
    return "";
}

// =====================================================================================
// Events and the overlay
// =====================================================================================

function story_prologue__on_scene_ended(_p) {
    var _name = _p[$ "id"];
    if (string_pos("prologue_", _name) != 1) return;
    var _aborted = _p.aborted;
    story_prologue__clear_scene();
    if (_aborted) return;
    var _e = evt_scratch();
    _e.beat = string_delete(_name, 1, 9);
    evt_emit("prologue_beat_done", _e);
}

/// Black between two beats, and the text cards.
function story_prologue__draw() {
    var _S = global.__prologue;
    if (_S == undefined || !instance_exists(obj_game) || (obj_game.state != GameState.PLAYING && obj_game.state != GameState.PAUSED)) return;
    var _gw = render_gui_w(), _gh = render_gui_h();
    if (_S.pending != undefined || (story_prologue_calm() && cut_active() == undefined && _S.fails < PROLOGUE_FAILS))
        render_rect(0, 0, _gw, _gh, c_black, 1);
    story_gauntlet_draw_wash(_gw, _gh);
    if (_S.card == undefined) return;
    var _run = _S.card.run;
    var _h = _run.lines * font_line_h(FontSize.TITLE);
    ui_text_draw_run(_run, (_gw - _run.w) div 2, (_gh - _h) div 2, ui_theme_colour("text"), 1, 0, 0, UiFx.SHADOW, ui_theme_colour("shadow"));
}
