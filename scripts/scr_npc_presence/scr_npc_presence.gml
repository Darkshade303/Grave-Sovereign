// scr_npc_presence (IDE folder Society) — Step 44: which NPC records have an Actor right now, the idle brain and the
// inspector. TODO(step-45): replaced by the LOD manager. TODO(step-46): tick_abstract and schedules.
// Presence actors use aid = npc_id and are transient (module `npcs` is the truth; module `actors` skips them).

#macro NPC_DEF "npc_person"

/// @function npc_register_brains()
/// @description Before actor_init (npc_person names the brain).
function npc_register_brains() {
    actor_brain_register("npc_idle", npc__brain_idle);
}

/// @function npc_presence_init()
function npc_presence_init() {
    global.__npc_pres = {
        radius: data_bal("npc.present_radius_chunks", 2), cap: data_bal("npc.max_present", 100),
        per_frame: data_bal("npc.spawns_per_frame", 4), scan_every: data_bal("npc.scan_frames", 30),
        present: [], queue: [], t: 0, screen: undefined
    };
}

/// @function npc_presence_reset()
/// @description Forgets and removes every presence actor (load, new game, leaving the overworld).
function npc_presence_reset() {
    if (!variable_global_exists("__npc_pres")) return;
    var _P = global.__npc_pres;
    for (var _i = 0; _i < array_length(_P.present); _i++) actor_destroy(_P.present[_i]);
    _P.present = [];
    _P.queue = [];
    _P.t = 0;
}

/// @function npc_present_count()
function npc_present_count() { return array_length(global.__npc_pres.present); }

/// @function npc_update(run)
/// @description obj_game Step: fills an empty world once, then keeps actors around the hero. A scan every
///              npc.scan_frames, at most npc.spawns_per_frame new actors per frame.
function npc_update(_run) {
    var _P = global.__npc_pres;
    npc__pick_key();
    if (!_run) return;
    if (!world_maps_active() || world_maps_current_id() != WMAPS_OVERWORLD) {
        if (array_length(_P.present) > 0) npc_presence_reset();
        return;
    }
    if (!global.__npc.generated) npc_generate_all(save_session().world_seed);
    var _h = actor_player();
    if (_h == undefined) return;
    _P.t -= 1;
    if (_P.t <= 0) {
        _P.t = _P.scan_every;
        npc__scan(_P, _h);
        return;
    }
    var _made = 0;
    while (array_length(_P.queue) > 0 && _made < _P.per_frame) {
        if (npc__materialise(_P, array_pop(_P.queue))) _made += 1;
    }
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
            if (is_array(_door)) return [_door[0] + (_n.serial mod 3) - 1, _door[1] + (_n.serial mod 2)];
        }
        _key = _n.bed;
        if (_key < 0) return (_T == undefined) ? undefined : _T.plan.centre;
    }
    return [_key mod NPC_TILES, _key div NPC_TILES];
}

/// Nearest people within the chunk radius (capped): remove the others, queue the missing ones.
function npc__scan(_P, _h) {
    var _hx = floor(_h.pos_x / TILE), _hy = floor(_h.pos_y / TILE);
    var _hcx = _hx >> 5, _hcy = _hy >> 5;
    var _R = _P.radius;
    var _calm = story_prologue_active();
    var _near = [];
    var _ids = town_ids();
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _r = town_get(_ids[_i]).plan.rect;
        if ((_r[0] >> 5) > _hcx + _R || ((_r[0] + _r[2]) >> 5) < _hcx - _R) continue;
        if ((_r[1] >> 5) > _hcy + _R || ((_r[1] + _r[3]) >> 5) < _hcy - _R) continue;
        if (_calm && _ids[_i] == "mournvale") continue;           // the cutscenes own those actors
        var _L = npc_town_list(_ids[_i]);
        for (var _j = 0; _j < array_length(_L); _j++) {
            var _n = _L[_j];
            if (_n.dead) continue;
            if (_n.def_id != "" && (_calm || data_get(global.__npc.named_by[$ _n.def_id], "story", false))) continue;
            var _s = npc_stand_tile(_n);
            if (_s == undefined) continue;
            if (abs((_s[0] >> 5) - _hcx) > _R || abs((_s[1] >> 5) - _hcy) > _R) continue;
            array_push(_near, { npc_id: _n.npc_id, d: sqr(_s[0] - _hx) + sqr(_s[1] - _hy) });
        }
    }
    array_sort(_near, function(_a, _b) { return (_a.d != _b.d) ? sign(_a.d - _b.d) : sign(_a.npc_id - _b.npc_id); });
    var _want = {};
    _P.queue = [];
    var _count = min(_P.cap, array_length(_near));
    for (var _k = _count - 1; _k >= 0; _k--) {                    // reversed: array_pop takes the nearest first
        _want[$ string(_near[_k].npc_id)] = true;
        if (!actor_exists(_near[_k].npc_id)) array_push(_P.queue, _near[_k].npc_id);
    }
    for (var _p = array_length(_P.present) - 1; _p >= 0; _p--) {
        var _aid = _P.present[_p];
        if (_want[$ string(_aid)] == true && actor_exists(_aid)) continue;
        var _a = actor_get(_aid);
        if (_a != undefined && _a.alive) actor_destroy(_a);       // a falling body finishes on its own
        array_delete(_P.present, _p, 1);
    }
}

/// Creates the actor of one record (placeholder looks until Part B). False when not possible yet.
function npc__materialise(_P, _npc_id) {
    var _n = npc_get(_npc_id);
    if (_n == undefined || _n.dead || actor_exists(_npc_id)) return false;
    var _s = npc_stand_tile(_n);
    if (_s == undefined) return false;
    if (!map_chunk_resident(world_maps_map(), _s[0] >> 5, _s[1] >> 5)) return false;
    var _def = NPC_DEF;
    var _opts = { aid: _npc_id, transient: true };
    if (_n.def_id != "" && actor_def(_n.def_id) != undefined) _def = _n.def_id;
    else _opts.look = npc_look(_n);
    var _a = actor_create(_def, WMAPS_OVERWORLD, (_s[0] + 0.5) * TILE, (_s[1] + 0.5) * TILE, _opts);
    if (_a == undefined) return false;
    _a.blocker = true;                  // solid to the hero
    stats_set_npc(_a, _n.level, npc_attributes(_n));
    var _gear = npc_equipment(_n);
    if (_def == NPC_DEF && global.__npc.job_by[$ _n.job].guard && array_length(_gear) > 0) gear_visual_apply(_a, gear_visual_loadout(_gear));
    array_push(_P.present, _npc_id);
    return true;
}

/// @function npc_look(record)
/// @description Placeholder look: hero layers, main cloth tinted by class colour.
/// @returns {Struct} {layers, tints}
function npc_look(_n) {
    var _ap = global.__npc.appearance;
    var _sex = (_n.sex == 0) ? "male" : "female";
    var _build = (_n.body == 0) ? "slim" : ((_n.body == 1) ? "broad" : "average");
    var _outfits = (_n.sex == 0) ? ["m_tunic", "m_jerkin"] : ["f_dress", "f_leathers"];
    var _o = "outfit_start_" + _outfits[_n.app[4] mod 2] + "_" + _build;
    var _styles = [];
    for (var _i = 0; _i < array_length(_ap.hair_styles); _i++) if (_ap.hair_styles[_i].sex == _sex) array_push(_styles, _ap.hair_styles[_i].layer);
    var _layers = ["body", "body_smallclothes", _o, _o + "_trim", _styles[_n.app[1] mod array_length(_styles)]];
    var _beard = _ap.beards[_n.app[3] mod array_length(_ap.beards)].layer;
    if (_n.sex == 0 && _beard != "") array_push(_layers, _beard);
    if (_n.app[7] == 1) array_push(_layers, "headgear_cap");
    else if (_n.app[7] == 2) array_push(_layers, "headgear_hood_up");
    return {
        layers: _layers,
        tints: {
            skin: asset_tint_colour(_ap.skins[_n.app[0] mod array_length(_ap.skins)].hex),
            hair: asset_tint_colour(_ap.hair_colours[_n.app[2] mod array_length(_ap.hair_colours)].hex),
            dye_a: asset_tint_colour(global.__npc.class_by[$ _n.cls].color),
            dye_b: asset_tint_colour(_ap.dyes[_n.app[6] mod array_length(_ap.dyes)].hex)
        }
    };
}

/// Stand still; look at the hero when close.
function npc__brain_idle(_a, _steps) {
    _a.vel_x = 0;
    _a.vel_y = 0;
    var _h = actor_player();
    if (_h == undefined || _h.map_id != _a.map_id) return;
    var _dx = _h.pos_x - _a.pos_x, _dy = _h.pos_y - _a.pos_y;
    if (_dx * _dx + _dy * _dy > 48 * 48) return;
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
    return _out;
}

function npc__pick_key() {
    if (!DEBUG || !keyboard_check_pressed(vk_f10)) return;
    var _P = global.__npc_pres;
    if (_P.screen != undefined && _P.screen.alive) { ui_pop(_P.screen); _P.screen = undefined; return; }
    var _mx = render_win_to_world_x(window_mouse_get_x());
    var _my = render_win_to_world_y(window_mouse_get_y());
    var _best = undefined, _bd = 20 * 20;
    for (var _i = 0; _i < array_length(_P.present); _i++) {
        var _a = actor_get(_P.present[_i]);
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
