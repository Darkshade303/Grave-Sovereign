// scr_npc_presence (IDE folder Society) — Step 44 / 45: people as Sim agents (when they may have a body and how it is
// made), the idle brain and the inspector. TODO(step-46): schedules.
// Presence actors use aid = npc_id and are transient (module `npcs` is the truth; module `actors` skips them).

#macro NPC_DEF "npc_person"
#macro NPC_PRES_OWNER "npc_presence"

/// @function npc_register_brains()
/// @description Before actor_init (npc_person names the brain).
function npc_register_brains() {
    actor_brain_register("npc_idle", npc__brain_idle);
}

/// @function npc_presence_init()
/// @description After sim_init.
function npc_presence_init() {
    global.__npc_pres = { dirty: true, screen: undefined };
    sim_source_register("npc", { cap: data_bal("npc.max_present", 100), valid: npc__sim_valid, allowed: npc__sim_allowed,
        materialise: npc__sim_materialise, dematerialise: npc__sim_dematerialise });
    evt_on("npc_created", NPC_PRES_OWNER, npc__on_created);
    evt_on("npc_removed", NPC_PRES_OWNER, npc__on_removed);
}

/// @function npc_presence_reset()
/// @description Forgets every person's agent and actor (load, new game); npc_update registers them again.
function npc_presence_reset() {
    if (!variable_global_exists("__npc_pres") || global.__sim == undefined) return;
    sim_remove_source("npc");
    global.__npc_pres.dirty = true;
}

/// @function npc_present_count()
/// @returns {Real}
function npc_present_count() { return sim_body_count("npc"); }

/// @function npc_update(run)
/// @description obj_game Step: fills an empty world once and registers everyone as a Sim agent. Bodies are the Sim
///              manager's business.
function npc_update(_run) {
    var _P = global.__npc_pres;
    npc__pick_key();
    if (!_run || !world_maps_active() || world_maps_current_id() != WMAPS_OVERWORLD) return;
    npc_presence_register_all();
    npc_life_lamps();                   // Step 46
}

/// @function npc_presence_register_all()
/// @description Registers every living person as a Sim agent if that is still to be done (also used by `simrun`).
function npc_presence_register_all() {
    var _P = global.__npc_pres;
    if (!global.__npc.generated) npc_generate_all(save_session().world_seed);
    if (!_P.dirty) return;
    _P.dirty = false;
    var _ids = town_ids();
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _L = npc_town_list(_ids[_i]);
        for (var _j = 0; _j < array_length(_L); _j++) npc__register(_L[_j]);
    }
    sim_roster_changed();
    log_info("npc", string(sim_agent_count()) + " sim agents");
}

/// The tile a person stands on now.
function npc__spot(_n) {
    var _s = npc_stand_tile(_n);
    return (_s == undefined) ? undefined : npc__room_spot(_n, _s);
}

function npc__register(_n) {
    if (_n.dead) return;
    var _s = npc__spot(_n);
    if (_s == undefined) return;
    var _hpf = sim_saved_wounds(_n.npc_id);
    sim_agent_add("npc", _n.npc_id, ActorKind.NPC, NPC_DEF, WMAPS_OVERWORLD, (_s[0] + 0.5) * TILE, (_s[1] + 0.5) * TILE, _n.level, _hpf);
}

function npc__on_created(_pl) {
    if (global.__npc_pres.dirty) return;                // the full registration is still to come
    var _n = npc_get(_pl.npc_id);
    if (_n != undefined) npc__register(_n);
}

function npc__on_removed(_pl) {
    sim_agent_remove(_pl.npc_id, false);                // a falling body finishes on its own
}

function npc__sim_valid(_g) {
    var _n = npc_get(_g.aid);
    return _n != undefined && !_n.dead;
}

/// Story people and, during the prologue, Mournvale belong to the cutscenes.
function npc__sim_allowed(_g) {
    var _n = npc_get(_g.aid);
    if (_n == undefined || _n.dead) return false;
    var _calm = story_prologue_active();
    if (_n.def_id != "" && (_calm || data_get(global.__npc.named_by[$ _n.def_id], "story", false))) return false;
    if (npc_life_indoors(_n)) return npc_life_entering(_g, _n);   // Step 46: indoors, once the body has reached the door
    _g.enter_t = undefined;
    return !(_calm && _n.town == "mournvale");
}

function npc__sim_dematerialise(_g, _a) {
    _g.hpf = actor_get_hp(_a) / max(1, actor_get_hp_max(_a));
}

/// Where the body appears [px, py]: on the route, at the activity's spot, else at the person's own anchor.
function npc__body_pos(_g, _n) {
    var _own = npc__spot(_n);                                     // asked again: buildings change
    if (_own == undefined) return undefined;
    var _hx = (_own[0] + 0.5) * TILE, _hy = (_own[1] + 0.5) * TILE;
    var _act = _g.act;
    if (_act != undefined && _act.kind == "idle_at") {
        var _key = (_n.act == "sleep" && npc_life_has_home(_n)) ? _n.bed : _n.poi;
        if (_key >= 0) return [(_key mod NPC_TILES) * TILE + 8, (_key div NPC_TILES) * TILE + 8];
    }
    if (_act == undefined || (_act.kind == "idle_at" && data_get(_act.params, "home", 0) == 1)) return [_hx, _hy];
    return sim_spot(_g, _g.px, _g.py, _hx, _hy);
}

/// Creates the actor of one record, or undefined when not possible yet.
function npc__sim_materialise(_g) {
    var _n = npc_get(_g.aid);
    var _s = (_n == undefined) ? undefined : npc__body_pos(_g, _n);
    if (_s == undefined) return undefined;
    if (!map_chunk_resident(world_maps_map(), floor(_s[0] / CHUNK_PX), floor(_s[1] / CHUNK_PX))) return undefined;
    var _def = NPC_DEF;
    var _opts = { aid: _g.aid, transient: true };
    if (_n.def_id != "" && actor_def(_n.def_id) != undefined) _def = _n.def_id;
    else _opts.look = npc_look(_n);
    var _a = actor_create(_def, WMAPS_OVERWORLD, _s[0], _s[1], _opts);
    if (_a == undefined) return undefined;
    _a.blocker = true;                  // solid to the hero
    // Step 46: named people's own defs have no brain; their town bodies walk like anyone's (cutscene actors do not)
    if (_def != NPC_DEF) _a.ai = { brain: npc__brain_idle, mode: 0, tx: 0, ty: 0, wait: 0, stall: 0 };
    stats_set_npc(_a, _n.level, npc_attributes(_n));
    ai_npc_equip(_a, _n.cls, _n.level, npc_goal_gear(_n), ai_trip_retreat_hp(_n));     // Step 47
    var _gear = npc_equipment(_n);
    if (_def == NPC_DEF && global.__npc.job_by[$ _n.job].guard && array_length(_gear) > 0) gear_visual_apply(_a, gear_visual_loadout(_gear));
    if (_g.hpf < 1) actor_set_hp(_a, max(1, actor_get_hp_max(_a) * _g.hpf));
    return _a;
}

/// @function npc_stand_tile(record)
/// @description Where a person stands: work place, else outside their door, else the bed.
/// @returns {Array|Undefined} [tile x, tile y]
function npc_stand_tile(_n) {
    var _key = _n.work;
    if (_key < 0) {
        var _T = town_get(_n.town);
        if (_T != undefined && _n.home >= 0 && _n.home < array_length(_T.plots)) {
            var _door = _T.plots[_n.home].def.door;
            // outside, two or three tiles to one side: never on the doorstep
            if (is_array(_door)) return [_door[0] + (((_n.serial mod 2) == 0) ? -1 : 1) * (2 + ((_n.serial div 2) mod 2)), _door[1] + 1 + ((_n.serial div 4) mod 2)];
        }
        _key = _n.bed;
        if (_key < 0) return (_T == undefined) ? undefined : _T.plan.centre;
    }
    return [_key mod NPC_TILES, _key div NPC_TILES];
}

/// @function npc_room_tiles(structure_row)
/// @description The places to stand inside a building, relative to its top-left corner: free interior floor at least
///              two rows behind the door, farthest from the door first. A building too small for that gives any free
///              floor except the tile just inside the door.
/// @returns {Array} [[x, y], ...] (may be empty)
function npc_room_tiles(_row) {
    static _cache = {};                                              // shared result: read only
    var _id = data_get(_row, "id", "");
    if (_id != "" && _cache[$ _id] != undefined) return _cache[$ _id];
    var _foot = data_get(_row, "footprint", []);
    var _doors = data_get(_row, "doors", []);
    if (array_length(_doors) == 0) return [];
    var _dx = _doors[0].at[0], _dy = _doors[0].at[1];
    var _deep = [], _any = [];
    for (var _y = 0; _y < array_length(_foot); _y++) {
        for (var _x = 0; _x < string_length(_foot[_y]); _x++) {
            var _c = _row.legend[$ string_char_at(_foot[_y], _x + 1)];
            if (_c == undefined || _c[$ "interior"] != true || _c[$ "furniture"] != undefined || _c[$ "door"] != undefined) continue;
            if (_x == _dx && _y == _dy - 1) continue;
            var _e = [_x, _y, point_distance(_x, _y, _dx, _dy)];
            array_push(_any, _e);
            if (_y <= _dy - 2) array_push(_deep, _e);
        }
    }
    var _out = (array_length(_deep) > 0) ? _deep : _any;
    array_sort(_out, function(_a, _b) {
        if (_a[2] != _b[2]) return sign(_b[2] - _a[2]);
        return (_a[1] != _b[1]) ? sign(_a[1] - _b[1]) : sign(_a[0] - _b[0]);
    });
    if (_id != "") _cache[$ _id] = _out;
    return _out;
}

/// A work or bed tile inside a building becomes a place at the back or in the middle of the room (the doorway stays
/// clear). Everyone with their own work anchor gets their own place. Other tiles are returned unchanged.
function npc__room_spot(_n, _tile) {
    var _T = town_get(_n.town);
    if (_T == undefined) return _tile;
    for (var _i = 0; _i < array_length(_T.plots); _i++) {
        var _P = _T.plots[_i];
        if (_P.state != PlotState.BUILT && _P.state != PlotState.DAMAGED) continue;
        var _def = _P.def;
        var _c = _def.chain[clamp(_P.level, 0, array_length(_def.chain) - 1)];
        var _sid = data_get(_c, "structure", "");
        if (_sid == "") continue;
        var _rx = _tile[0] - (_def.pos[0] + _c.dx), _ry = _tile[1] - (_def.pos[1] + _c.dy);
        if (_rx < 0 || _ry < 0) continue;
        var _row = data_row("structures", _sid);
        if (_row == undefined || _ry >= array_length(_row.footprint) || _rx >= string_length(_row.footprint[0])) continue;
        var _cell = _row.legend[$ string_char_at(_row.footprint[_ry], _rx + 1)];
        if (_cell == undefined || _cell[$ "interior"] != true) continue;
        if (data_get(_row, "roof_id", "") == "none") return _tile;       // an open yard (Step 51b): the anchor is the place
        var _spots = npc_room_tiles(_row);
        if (array_length(_spots) == 0) return _tile;
        var _ix = _n.serial, _k = 0;
        var _an = data_get(_row, "anchors", []);
        for (var _a = 0; _a < array_length(_an); _a++) {
            if (_an[_a].type != "work" && _an[_a].type != "counter") continue;
            if (_an[_a].at[0] == _rx && _an[_a].at[1] == _ry) { _ix = _k; break; }
            _k += 1;
        }
        var _s = _spots[_ix mod array_length(_spots)];
        return [_tile[0] - _rx + _s[0], _tile[1] - _ry + _s[1]];
    }
    return _tile;
}

/// @function npc_look(record)
/// @description The look of a person in their own town: class and town tier choose the clothes, the culture and the
///              job add an overlay, the record's `app` rolls choose colours, hair, beard and hat. Notables dress one
///              tier finer.
/// @returns {Struct|Undefined} {layers, tints}; undefined without wardrobe data (the actor def's look is used)
function npc_look(_n) {
    var _T = town_get(_n.town);
    var _tier = (_T == undefined) ? 2 : _T.tier;
    if (_n.tier == NpcTier.NOTABLE) _tier += 1;
    return npc_look_for(_n, _tier, (_T == undefined) ? "peasant" : _T.culture);
}

/// @function npc_look_for(record, tier, culture)
/// @description npc_look with the town given. Python twin used by the previews: dress_person in
///              tools/art/rig/wardrobe_previews.py (keep the two the same).
/// @returns {Struct|Undefined} {layers, tints}; tints also holds one colour per overlay layer, keyed by layer id
function npc_look_for(_n, _tier, _culture) {
    var _ap = global.__npc.appearance;
    var _w = global.__npc.wardrobe;
    if (!is_struct(_w)) return undefined;
    var _t = clamp(_tier, 1, 5);
    var _row = _w.classes[$ _n.cls][_t - 1];
    var _sex = (_n.sex == 0) ? "male" : "female";
    var _garment = "outfit_wear_" + _row.garment[_n.sex] + "_" + _w.bodies[_n.body];
    var _styles = [];
    for (var _i = 0; _i < array_length(_ap.hair_styles); _i++) if (_ap.hair_styles[_i].sex == _sex) array_push(_styles, _ap.hair_styles[_i].layer);
    var _layers = ["body", _garment, _garment + "_trim", _styles[_n.app[1] mod array_length(_styles)]];
    var _tints = {
        skin: asset_tint_colour(_ap.skins[_n.app[0] mod array_length(_ap.skins)].hex),
        hair: asset_tint_colour(_ap.hair_colours[_n.app[2] mod array_length(_ap.hair_colours)].hex),
        dye_a: asset_tint_colour(_row.a[_n.app[5] mod array_length(_row.a)]),
        dye_b: asset_tint_colour(_row.b[_n.app[6] mod array_length(_row.b)])
    };
    if (_n.sex == 0) {
        var _beard = _w.beards[(_n.app[3] + _n.app[1] * 4) mod array_length(_w.beards)];
        if (_beard != "") array_push(_layers, _beard);
    }
    var _job = _w.jobs[$ _n.job];
    var _cul = _w.cultures[$ _culture];
    if (_cul != undefined && _t >= _cul.min_tier && _t <= _cul.max_tier && (_n.app[6] mod _cul.every) == 0) {
        var _covered = _job != undefined && (_job.layer == "outfit_npc_surcoat" || _job.layer == "outfit_npc_apron");
        if (!(_covered && _cul.layer == "outfit_npc_tabard")) {
            array_push(_layers, _cul.layer);
            _tints[$ _cul.layer] = asset_tint_colour(_cul.colours[_n.app[5] mod array_length(_cul.colours)]);
        }
    }
    if (_job != undefined && _job.layer != "") {
        array_push(_layers, _job.layer);
        _tints[$ _job.layer] = asset_tint_colour((_job.colour != "") ? _job.colour : (_w.guard_colours[$ _culture] ?? "#d8d2c0"));
    }
    if (_row.head != "" && (_row.head_always || _n.app[7] > 0)) {
        array_push(_layers, _row.head);
        _tints[$ _row.head] = (_row.head == "headgear_great_helm") ? asset_tint_colour("#c8ccd8") : _tints.dye_a;
    }
    var _hand = (_job != undefined && is_string(_job[$ "hand"])) ? _job.hand : _row.hand;     // Step 51b: a job tool replaces the class's
    if (_hand != "") {
        array_push(_layers, _hand);
        var _wood = string_pos("bow", _hand) > 0 || string_pos("staff", _hand) > 0 || string_pos("axe", _hand) > 0;
        _tints[$ _hand] = asset_tint_colour(_wood ? "#967046" : "#bec4d0");
    }
    return { layers: _layers, tints: _tints };
}

/// Walk the current trip; stand still otherwise. People only stop and turn to the hero while talking to someone (a dialogue is open) and close.
function npc__brain_idle(_a, _steps) {
    if (ai_npc_watch(_a, _steps)) return;             // Step 47: a threat
    var _h = actor_player();
    var _close = false;
    var _dx = 0, _dy = 0;
    if (_h != undefined && _h.map_id == _a.map_id) {
        _dx = _h.pos_x - _a.pos_x;
        _dy = _h.pos_y - _a.pos_y;
        _close = _dx * _dx + _dy * _dy <= 48 * 48;
    }
    if (npc_life_walk_in(_a)) return;                  // going indoors: walk to the door first
    var _talk = _close && dlg_active() != undefined;
    if (!_talk && sim_walk_brain(_a)) { _a.clip_ovr = -1; return; }
    _a.vel_x = 0;
    _a.vel_y = 0;
    if (!_talk) { npc_life_pose(_a); return; }       // Step 46: sit, sleep, work (the hero walking past changes nothing)
    _a.clip_ovr = -1;
    var _f = (abs(_dx) > abs(_dy)) ? ((_dx > 0) ? ActorFacing.RIGHT : ActorFacing.LEFT) : ((_dy > 0) ? ActorFacing.DOWN : ActorFacing.UP);
    if (_f != _a.facing) actor_turn(_a, _f);
}

// =====================================================================================
// Inspector (DEBUG: F10 over a person; F10 or Esc closes)
// =====================================================================================

/// @function npc_describe(record)
/// @returns {Array<String>} The lines shown by the inspector and `npc info`
function npc_describe(_n) {
    var _T = town_get(_n.town);
    var _traits = "";
    for (var _i = 0; _i < array_length(_n.traits); _i++) _traits += ((_i > 0) ? ", " : "") + T("npc.trait." + _n.traits[_i]);
    var _a = npc_attributes(_n);
    var _gear = npc_equipment(_n);
    var _tiers = ["generic", "notable", "essential"];
    var _tile = function(_k) { return (_k < 0) ? "none" : string(_k mod NPC_TILES) + "," + string(_k div NPC_TILES); };
    var _out = [
        _n.name + "  (#" + string(_n.npc_id) + ((_n.def_id != "") ? " " + _n.def_id : "") + ")" + (_n.dead ? "  DEAD" : ""),
        T("npc.class." + _n.cls) + ", " + T("npc.job." + _n.job) + ", level " + string(_n.level) + ", " + T("npc.tier." + _tiers[_n.tier]),
        ((_n.sex == 0) ? "Man" : "Woman") + ", age " + string(_n.age) + ", " + ((_T == undefined) ? "no town" : T(_T.name_key)),
        "Traits: " + _traits,
        "Might " + string(_a[0]) + "  Vigor " + string(_a[1]) + "  Agility " + string(_a[2]),
        "Intellect " + string(_a[3]) + "  Willpower " + string(_a[4]) + "  Command " + string(_a[5]),
        "Home plot " + string(_n.home) + "   bed " + _tile(_n.bed) + "   work " + _tile(_n.work),
        "Crowns " + string(_n.gold) + "   inventory " + string(array_length(_n.inv)) + "/12   gear " + string(array_length(_gear))
    ];
    array_push(_out, "Workplace: " + npc__workplace_name(_n));
    array_push(_out, "Doing " + ((_n.act == "") ? "nothing" : _n.act));
    var _needs = "";
    for (var _q = 0; _q < NPCLIFE_NEEDS; _q++) _needs += global.__npclife.names[_q] + " " + string(round(_n.needs[_q])) + "  ";
    array_push(_out, _needs);
    return _out;
}

/// "none", or the kind of plot the work tile belongs to.
function npc__workplace_name(_n) {
    if (_n.work < 0) return "none (does rounds in town)";
    var _T = town_get(_n.town);
    var _x = _n.work mod NPC_TILES, _y = _n.work div NPC_TILES;
    if (_T != undefined) {
        for (var _i = 0; _i < array_length(_T.plots); _i++) {
            var _d = _T.plots[_i].def;
            if (_x >= _d.pos[0] && _y >= _d.pos[1] && _x < _d.pos[0] + _d.w && _y <= _d.pos[1] + _d.h) {
                return string_replace_all(_d.type, "_", " ") + " at " + string(_x) + "," + string(_y);
            }
        }
    }
    return "at " + string(_x) + "," + string(_y);
}

function npc__pick_key() {
    if (!DEBUG || !keyboard_check_pressed(vk_f10)) return;
    var _P = global.__npc_pres;
    if (_P.screen != undefined && _P.screen.alive) { ui_pop(_P.screen); _P.screen = undefined; return; }
    var _mx = render_win_to_world_x(window_mouse_get_x());
    var _my = render_win_to_world_y(window_mouse_get_y());
    var _best = undefined, _bd = 20 * 20;
    var _ids = sim_body_ids("npc");
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _a = actor_get(_ids[_i]);
        if (_a == undefined) continue;
        var _d = sqr(_a.pos_x - _mx) + sqr(_a.pos_y - 10 - _my);
        if (_d < _bd) { _bd = _d; _best = npc_get(_a.aid); }
    }
    if (_best == undefined) { ui_toast("No townsperson under the cursor"); return; }
    npc_inspect(_best);
}

/// @function npc_inspect(record)
/// @description Opens the inspector panel (pauses the game).
function npc_inspect(_n) {
    var _S = new UiScreen("npc_inspect", { pauses_game: true, close_outside: true });
    var _box = ui_box(_S.root, UiLayout.VSTACK, "panel_stone", 4, 12);
    ui_set_anchor(_box, 0.5, 0.5);
    var _L = npc_describe(_n);
    ui_label(_box, _L[0], FontSize.TITLE, "title");
    for (var _i = 1; _i < array_length(_L); _i++) ui_label(_box, _L[_i], FontSize.BODY, "text");
    ui_label(_box, npc_bio(_n), FontSize.BODY, "text", 320);
    global.__npc_pres.screen = _S;
    ui_push(_S);
}
