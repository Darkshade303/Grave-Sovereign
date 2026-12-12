// scr_actor (IDE folder Actors) — Step 15 actor framework, core: the Actor constructor, actor / faction definitions,
// lifecycle (create -> active -> dead -> destroyed -> pooled), registries (id, kind, map, chunk), the stats and
// relation hooks and the `actor_` accessors. Spatial hash + queries: scr_actor_hash. Update loop, movement,
// brains, animation, drawing and the save module: scr_actor_update. Docs: docs/systems/actors.md.
//
// Rules: no GM instances; other systems store actor ids (`aid`), never references (actor_get(aid) resolves; a
// destroyed or unknown id gives undefined). The id field is `aid`, not `id` (built-in instance variable, GM1008).

#macro ACTOR_OWNER          "actors"
#macro ACTOR_KIND_ALL       31          // kind mask: every kind
#macro ACTOR_REL_ALL        7           // relation mask: hostile | neutral | friendly
#macro ACTOR_KEY_OFF        32768       // chunk / cell key offset (keys stay positive for negative coordinates)
#macro ACTOR_MAX_LOOK       16
#macro ACTOR_SELFTEST_MAP   "@selftest"
#macro ACTOR_F_ROOTED       1           // Step 16: flags bits read by the player controller (Step 19/23 set them)
#macro ACTOR_F_STUNNED      2
#macro ACTOR_F_FEARED       4           // Step 19: fear status (blocks hero attacks; AI flees in Step 21)

enum ActorKind { PLAYER, NPC, MONSTER, ANIMAL, MINION, COUNT }
enum ActorTier { ACTIVE, NEAR, FAR }
enum ActorState { IDLE, WALK, HURT, CAST, DEAD, DODGE, ATTACK, COUNT }   // DODGE: Step 16 (player controller); ATTACK: Step 19 (combat)
enum ActorFacing { DOWN, UP, RIGHT, LEFT }
enum ActorRel { HOSTILE, NEUTRAL, FRIENDLY }

/// @function Actor()
/// @description One moving thing (hero, NPC, monster, animal, minion). Created only through the pool by
///              actor_create; every field is re-initialised there. Methods are static (shared, no per-actor closures).
function Actor() constructor {
    aid = 0; kind = ActorKind.NPC; def_id = ""; def = undefined; map_id = "";
    pos_x = 0; pos_y = 0; vel_x = 0; vel_y = 0; kb_x = 0; kb_y = 0; sep_x = 0; sep_y = 0;
    facing = ActorFacing.DOWN; aim_angle = 270; radius = 6; hit_radius = 8;
    state = ActorState.IDLE; state_time = 0; tier = ActorTier.FAR; alive = true; flags = 0; transient = false; blocker = false;
    pending = false;                       // destroy requested (deferred to the end of the frame)
    chunk_key = -1; cell_key = -1; in_hash = false;
    ix_map = -1; ix_kind = -1; ix_chunk = -1; ix_cell = -1;
    last_tick = 0; starved = false; abstract_calls = 0; abstract_frame = 0; spawn_x = 0; spawn_y = 0;
    move_speed = 0; pushable = true; faction_override = ""; on_frame_event = undefined;
    brawl = false;                         // Step 41: raid fighter, neutral to the hero
    pins = 0; max_tier = 0; tier_frame = 0; prio = 0; d_ref = 0;     // Step 45: Sim manager (SIM_PIN_*, best tier allowed)
    invuln_t = 0;                          // Step 16: seconds of damage immunity left (actor_set_invuln; Step 19 respects it)
    face_ctl = false;                      // Step 16: true = a controller sets facing / aim_angle (movement does not)
    hitstop = 0;                           // Step 19: frames frozen by hit-stop (the whole tick is skipped)
    clip_ovr = -1;                         // Step 19: rig clip forced by combat (attack swings), -1 = state clip
    anim_rate = 1;                         // Step 19: animation speed multiplier (attack speed)
    cb = undefined;                        // Step 19: combat component (scr_combat: statuses, poise, credit), kept across pooling
    // components (created lazily from the def, kept across pooling)
    stats = undefined; ai = undefined; anim = undefined; faction = ""; inventory = undefined;   // inventory: TODO(step-30)

    /// Detailed update: think hook -> state machine -> movement -> animation. steps = Steps since the last tick (1 for
    /// Active actors, ~6 for Near actors at 10 Hz). Near actors skip soft separation (tile collision only).
    static tick_detailed = function(_steps) {
        if (hitstop > 0) { hitstop = max(0, hitstop - _steps); return; }     // Step 19: hit-stop freezes the actor
        state_time += _steps * DT;
        if (invuln_t > 0) invuln_t = max(0, invuln_t - _steps * DT);
        if (stats != undefined && global.__actor.hook_stat_tick != undefined) global.__actor.hook_stat_tick(self, _steps);  // Step 18: expiry, regen
        if (global.__actor.hook_combat_tick != undefined) global.__actor.hook_combat_tick(self, _steps);   // Step 19: statuses, poise
        if (pending) return;
        if (global.__actor.prof) { actor__tick_prof(self, _steps); return; }       // `actor prof on`: timed copy
        if (alive && ai != undefined && ai.brain != undefined) ai.brain(self, _steps);  // think hook (inlined)
        actor__state_machine(self, _steps);
        if (pending) return;
        actor__move(self, _steps, tier == ActorTier.ACTIVE);
        // Step 45: a Near actor that is off screen and only standing or walking does not animate
        if (tier == ActorTier.NEAR && alive && (state == ActorState.IDLE || state == ActorState.WALK) && !actor__on_screen(self)) return;
        actor__anim_update(self, _steps);
    };

    /// Abstract update for Far actors that are not Sim agents (Step 21 monsters until they become agents).
    /// TODO(step-45) part B: abstract actions (routes, ETAs, outcomes).
    static tick_abstract = function(_dt_big) {
        if (ai != undefined && ai.brain == ai_brain) ai_tick_abstract(self, _dt_big);     // Step 21
        abstract_calls += 1;
        global.__actor.abstract_calls += 1;
    };
}

// =====================================================================================
// Init / shutdown
// =====================================================================================

/// @function actor_init(cfg)
/// @description Boot, after anim_init (rigs), asset_init, map_init, nav_init and save_init. cfg = balance `actors`.
function actor_init(_cfg) {
    var _c = is_struct(_cfg) ? _cfg : {};
    global.__actor = {
        cfg: {
            budget_ms: data_get(_c, "budget_ms", 2.0), cell: max(16, data_get(_c, "hash_cell", 64)),
            active_px: data_bal("sim.radius.active", 400), near_px: data_bal("sim.radius.near", 1280),     // Step 45: sim.* owns the tiers
            hyst: max(1, data_bal("sim.hyst", 1.15)), push_speed: data_get(_c, "push_speed", 30),
            near_period: max(1, round(60 / max(1, data_get(_c, "near_hz", 10)))), starve_frames: data_get(_c, "starve_frames", 30),
            check_every: max(1, data_get(_c, "check_every", 8)), kb_decay: data_get(_c, "knockback_decay", 12),
            view_margin: data_get(_c, "view_margin", 32), facing_bias: max(1, data_get(_c, "facing_bias", 1.25)),
            nudge_tiles: data_get(_c, "spawn_nudge_tiles", 4), death_timeout_s: data_get(_c, "death_timeout_s", 5),
            shadow_alpha: data_get(_c, "shadow_alpha", 0.3), max_steps: 12
        },
        by_id: ds_map_create(),
        kinds: array_create(ActorKind.COUNT, 0),
        maps: {}, map_ids: [],
        pool: util_pool_create(function() { return new Actor(); }),
        destroy_q: [],
        defs: {}, def_ids: [], def_errors: 0,
        fac_index: {}, fac_ids: [], fac_rel: [],
        brains: actor__brains(),           // Step 19: brains may be registered before actor_init (combat_register_brains)
        hook_stat_get: actor__stat_get_default, hook_stat_set: actor__stat_set_default,
        hook_stat_init: undefined, hook_stat_tick: undefined,        // Step 18: stats record init / per-tick (scr_stats)
        hook_combat_init: undefined, hook_combat_tick: undefined,    // Step 19: combat component init / per-tick (scr_combat)
        hook_relation: actor__relation_default,
        frame: 0, live: false, near_cursor: 0, far_cursor: 0,
        cur_map: "", cur_M: undefined, cur_R: undefined, cur_map_name: "", cur_demo_id: "", ref_x: 0, ref_y: 0,
        max_radius: 4, list_pool: [],
        // stats (F3 / `actors`)
        created_total: 0, destroyed_total: 0, starve: 0, in_solid: 0, in_solid_frame: 0, abstract_calls: 0,
        queries_frame: 0, queries_last: 0, query_us: 0, query_n: 0, query_us_avg: 0,
        upd_us: 0, us_active: 0, us_near: 0, draw_us: 0, ticked_active: 0, ticked_near: 0, tiers: [0, 0, 0], tier_counts_frame: 0,
        // `actor prof`: per-phase microseconds summed over 60 frames (think+state, separation, collision move, anim,
        // rq draw), averaged per frame into pf_avg; part cache rebuilds per frame
        prof: false, pf: array_create(5, 0), pf_avg: array_create(5, 0), pf_frames: 0, dc_builds: 0, dc_builds_last: 0,
        load_skipped: 0,
        // scratch (no allocation in hot paths)
        q_out: array_create(64, undefined), q_d: array_create(64, 0), vis: array_create(256, undefined), vis_n: 0,
        sep: array_create(32, undefined),
        appearance: undefined, shadow_spr: -1, drawer: -1, pending_load: undefined
    };
    var _A = global.__actor;
    dev_count_create(DevRes.DS);
    for (var _k = 0; _k < ActorKind.COUNT; _k++) _A.kinds[_k] = [];
    dev_pool_watch("actors", _A.pool);
    actor__appearance_load(_A);
    actor_brain_register("dummy_wander", actor__brain_dummy_wander);     // brains before defs (defs check names)
    data_register_type("factions", "data/factions.json", actor__validate_faction);
    actor__factions_build();
    data_register_type("actor_defs", "data/actor_defs.json", actor__validate_def);
    data_register_type("monsters", "data/monsters.json", actor__validate_creature);
    data_register_type("animals", "data/animals.json", actor__validate_creature);
    actor__defs_build();
    actor__render_init(_A);
    actor__save_init();
}

/// @function actor_shutdown()
/// @description Destroys every actor (no events), frees the registries' ds_maps and the shadow sprite.
function actor_shutdown() {
    if (!variable_global_exists("__actor") || global.__actor == undefined) return;
    var _A = global.__actor;
    actor__destroy_all_now();
    var _ids = _A.map_ids;
    for (var _i = 0; _i < array_length(_ids); _i++) actor__mapreg_free(_A.maps[$ _ids[_i]]);
    if (ds_exists(_A.by_id, ds_type_map)) { ds_map_destroy(_A.by_id); dev_count_destroy(DevRes.DS); }
    if (_A.shadow_spr != -1) { sprite_delete(_A.shadow_spr); dev_count_destroy(DevRes.SPRITE, 16 * 6 * 4); }
    dev_pool_unwatch("actors");
    render_unregister_owner(ACTOR_OWNER);
    global.__actor = undefined;
}

// =====================================================================================
// Definitions (datafiles/data/actor_defs.json, docs/schemas/actor_defs.md)
// =====================================================================================

/// @function actor_kind_name(kind)
/// @returns {String} "player" | "npc" | "monster" | "animal" | "minion" ("?" if invalid)
function actor_kind_name(_k) {
    static _names = ["player", "npc", "monster", "animal", "minion"];
    return (_k >= 0 && _k < ActorKind.COUNT) ? _names[_k] : "?";
}

/// @function actor_kind_from_name(name)
/// @returns {Real} ActorKind, or -1
function actor_kind_from_name(_n) {
    for (var _k = 0; _k < ActorKind.COUNT; _k++) if (actor_kind_name(_k) == _n) return _k;
    return -1;
}

/// @function actor_state_name(state)
/// @returns {String} anim_map key / save name of an ActorState
function actor_state_name(_s) {
    static _names = ["idle", "walk", "hurt", "cast", "death", "dodge", "attack"];
    return (_s >= 0 && _s < ActorState.COUNT) ? _names[_s] : "idle";
}

/// @function actor_state_from_name(name)
/// @returns {Real} ActorState (unknown = IDLE)
function actor_state_from_name(_n) {
    for (var _s = 0; _s < ActorState.COUNT; _s++) if (actor_state_name(_s) == _n) return _s;
    return ActorState.IDLE;
}

/// @function actor_facing_name(facing)
/// @returns {String} down | up | right | left
function actor_facing_name(_f) {
    static _names = ["down", "up", "right", "left"];
    return (_f >= 0 && _f < 4) ? _names[_f] : "down";
}

/// @function actor_tier_name(tier)
/// @returns {String} active | near | far
function actor_tier_name(_t) {
    static _names = ["active", "near", "far"];
    return (_t >= 0 && _t < 3) ? _names[_t] : "?";
}

/// Row validator (data_register_type): file :: id :: field :: message. Faction / art / brain references are checked
/// at compile time (actor__defs_build) because those registries may load later.
function actor__validate_def(_row, _errs) {
    if (!is_string(_row[$ "name_key"])) array_push(_errs, data_err("name_key", "missing string"));
    if (actor_kind_from_name(_row[$ "kind"] ?? "") < 0) array_push(_errs, data_err("kind", "must be player|npc|monster|animal|minion"));
    var _art = _row[$ "art"];
    if (!is_struct(_art)) array_push(_errs, data_err("art", "missing object"));
    else {
        var _t = _art[$ "type"] ?? "";
        if (_t == "layered") {
            if (!is_string(_art[$ "rig"])) array_push(_errs, data_err("art.rig", "layered art needs a rig id"));
            if (!is_array(_art[$ "layers"]) || array_length(_art.layers) == 0) array_push(_errs, data_err("art.layers", "layered art needs a non-empty layer list"));
        } else if (_t != "sheet") array_push(_errs, data_err("art.type", "must be layered|sheet"));
    }
    if (_row[$ "art_group"] != undefined && !is_string(_row.art_group)) array_push(_errs, data_err("art_group", "must be a string"));
    var _lv = _row[$ "level"] ?? 1;
    if (!is_numeric(_lv) || _lv < 1 || _lv > 100) array_push(_errs, data_err("level", "must be 1..100"));
    var _bs = _row[$ "base_stats"];
    if (!is_struct(_bs)) array_push(_errs, data_err("base_stats", "missing object {hp, mana, move_speed}"));
    else {
        if (!is_numeric(_bs[$ "hp"]) || _bs.hp <= 0) array_push(_errs, data_err("base_stats.hp", "must be > 0"));
        if (!is_numeric(_bs[$ "mana"]) || _bs.mana < 0) array_push(_errs, data_err("base_stats.mana", "must be >= 0"));
        if (!is_numeric(_bs[$ "move_speed"]) || _bs.move_speed < 0 || _bs.move_speed > 400) array_push(_errs, data_err("base_stats.move_speed", "must be 0..400 px/s"));
    }
    if (!is_string(_row[$ "faction"])) array_push(_errs, data_err("faction", "missing string"));
    var _r = _row[$ "radius"];
    if (!is_numeric(_r) || _r < NAV_R_MIN || _r > NAV_R_MAX) array_push(_errs, data_err("radius", "must be " + string(NAV_R_MIN) + ".." + string(NAV_R_MAX) + " px"));
    var _hr = _row[$ "hit_radius"];
    if (!is_numeric(_hr) || _hr <= 0 || _hr > 96) array_push(_errs, data_err("hit_radius", "must be 1..96 px"));
    var _sh = _row[$ "shadow"] ?? 0;
    if (!is_numeric(_sh) || _sh < 0 || _sh > 96) array_push(_errs, data_err("shadow", "must be 0..96 px (0 = none)"));
    if (!is_struct(_row[$ "anim_map"])) array_push(_errs, data_err("anim_map", "missing object {state: clip}"));
    else if (!is_string(_row.anim_map[$ "idle"])) array_push(_errs, data_err("anim_map.idle", "idle is required (fallback of every state)"));
    if (!is_string(_row[$ "brain"])) array_push(_errs, data_err("brain", "missing string (\"none\" for no brain)"));
    if (_row[$ "equipment"] != undefined && !is_array(_row.equipment)) array_push(_errs, data_err("equipment", "must be a list of item ids"));
    return _errs;
}

/// Compiles every loaded def (cross-checks factions, rigs, layers, brains; resolves clips per state).
function actor__defs_build() {
    var _A = global.__actor;
    _A.defs = {};
    _A.def_ids = [];
    _A.def_errors = 0;
    var _ids = data_ids("actor_defs");
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _D = actor__def_compile(data_row("actor_defs", _ids[_i]));
        if (_D == undefined) { _A.def_errors += 1; continue; }
        _A.defs[$ _D.id] = _D;
        array_push(_A.def_ids, _D.id);
        _A.max_radius = max(_A.max_radius, _D.radius);
    }
    actor__creatures_build(_A, "monsters", "monster");        // Step 20: species + variants as actor defs
    actor__creatures_build(_A, "animals", "animal");
    log_info("actor", "defs: " + string(array_length(_A.def_ids)) + " compiled, " + string(_A.def_errors) + " refused");
}

/// @function actor__def_add(row)
/// @description Compiles and registers one def row (selftests add private defs; content uses actor_defs.json).
/// @returns {Bool}
function actor__def_add(_row) {
    var _errs = actor__validate_def(_row, []);
    if (array_length(_errs) > 0) { log_warn("actor", "def '" + string(_row[$ "id"]) + "' refused: " + string(_errs[0].field) + " " + string(_errs[0].message)); return false; }
    var _D = actor__def_compile(_row);
    if (_D == undefined) return false;
    var _A = global.__actor;
    if (!variable_struct_exists(_A.defs, _D.id)) array_push(_A.def_ids, _D.id);
    _A.defs[$ _D.id] = _D;
    _A.max_radius = max(_A.max_radius, _D.radius);
    return true;
}

/// @function actor__def_remove(id)
function actor__def_remove(_id) {
    var _A = global.__actor;
    if (!variable_struct_exists(_A.defs, _id)) return;
    variable_struct_remove(_A.defs, _id);
    var _ix = array_get_index(_A.def_ids, _id);
    if (_ix >= 0) array_delete(_A.def_ids, _ix, 1);
    // the query widening follows the largest radius still registered (never below a live actor's radius)
    var _m = 4;
    for (var _i = 0; _i < array_length(_A.def_ids); _i++) _m = max(_m, _A.defs[$ _A.def_ids[_i]].radius);
    for (var _k = 0; _k < ActorKind.COUNT; _k++) {
        var _l = _A.kinds[_k];
        for (var _j = 0; _j < array_length(_l); _j++) _m = max(_m, _l[_j].radius);
    }
    _A.max_radius = _m;
}

/// One row -> compiled def struct, or undefined (logged with file / id / field).
function actor__def_compile(_row) {
    var _id = _row.id;
    var _err = function(_id, _field, _msg) { log_error("actor", "data/actor_defs.json :: " + _id + " :: " + _field + " :: " + _msg); return undefined; };
    var _fac = _row.faction;
    if (!variable_struct_exists(global.__actor.fac_index, _fac)) return _err(_id, "faction", "unknown faction '" + _fac + "' (data/factions.json)");
    var _brain = _row.brain;
    var _art = _row.art;
    var _D = {
        id: _id, name_key: _row.name_key, kind: actor_kind_from_name(_row.kind), level: _row[$ "level"] ?? 1,
        hp: _row.base_stats.hp, mana: _row.base_stats.mana, stamina: _row.base_stats[$ "stamina"] ?? 100,
        move_speed: _row.base_stats.move_speed, faction: _fac, radius: _row.radius, hit_radius: _row.hit_radius,
        shadow: _row[$ "shadow"] ?? 0, pushable: _row[$ "pushable"] ?? true, brain: _brain, transient: _row[$ "transient"] ?? false,
        art_group: _row[$ "art_group"] ?? "core", group_core: false,
        layered: (_art.type == "layered"), rig: _art[$ "rig"] ?? "", layers: [], tints: {}, random_look: _art[$ "random_look"] ?? false,
        clip: array_create(ActorState.COUNT, -1), clip_name: array_create(ActorState.COUNT, ""),
        corpse: -1, corpse_key: "", combat_row: _row[$ "combat"], creature: "", variant: "", damage: _row[$ "damage"] ?? 0,   // Step 20
        ai_row: _row[$ "ai"], attacks: _row[$ "attacks"] ?? [], limp: _row[$ "limp"] ?? false,             // Step 21
        equipment: _row[$ "equipment"] ?? [],                              // Step 33: item ids this actor wears
        shop: _row[$ "shop"] ?? "",                                       // Step 35: shopkeeper
        dialogue: data_get(_row[$ "dialogue"] ?? {}, "set", ""),           // Step 38: Talk verb + barks
        traits: _row[$ "traits"] ?? [], job: _row[$ "job"] ?? "",           // Step 38; TODO(step-44): NPC records
        growth_hp: _row[$ "growth_hp"] ?? 0, growth_dmg: _row[$ "growth_dmg"] ?? 0, xp_mult: 1,  // Step 21 B; Step 55 fallen
        dirs: array_create(4, 0), sheet: array_create(ActorState.COUNT * 4, -1), sheet_flip: array_create(ActorState.COUNT * 4, false)
    };
    _D.group_core = (_D.art_group == "core");
    var _amap = _row.anim_map;
    if (_D.layered) {
        if (!anim_rig_exists(_D.rig)) return _err(_id, "art.rig", "rig '" + _D.rig + "' is not loaded (art/index.json rigs)");
        var _known = anim_rig_layers(_D.rig);
        var _n = min(ACTOR_MAX_LOOK, array_length(_art.layers));
        for (var _i = 0; _i < _n; _i++) {
            if (array_get_index(_known, _art.layers[_i]) < 0) return _err(_id, "art.layers", "layer '" + string(_art.layers[_i]) + "' is not in rig '" + _D.rig + "'");
            array_push(_D.layers, _art.layers[_i]);
        }
        var _t = _art[$ "tints"];
        if (is_struct(_t)) {
            var _tk = variable_struct_get_names(_t);
            for (var _j = 0; _j < array_length(_tk); _j++) _D.tints[$ _tk[_j]] = asset_tint_colour(_t[$ _tk[_j]]);
        }
        for (var _d = 0; _d < 4; _d++) _D.dirs[_d] = max(0, anim_dir(_D.rig, actor_facing_name(_d)));
        // state -> clip with a fallback chain: anim_map[state] -> anim_map.idle -> "idle"; death has no fallback
        var _idle = anim_clip(_D.rig, _amap.idle);
        if (_idle < 0) _idle = anim_clip(_D.rig, "idle");
        if (_idle < 0) return _err(_id, "anim_map.idle", "clip '" + _amap.idle + "' not in rig '" + _D.rig + "'");
        for (var _s = 0; _s < ActorState.COUNT; _s++) {
            var _nm = _amap[$ actor_state_name(_s)];
            var _ci = is_string(_nm) ? anim_clip(_D.rig, _nm) : -1;
            if (_ci < 0 && _s != ActorState.DEAD) {
                if (is_string(_nm)) log_debug("actor", _id + ": clip '" + _nm + "' for state " + actor_state_name(_s) + " not in rig, falls back to idle");
                _ci = _idle;
            }
            _D.clip[_s] = _ci;
            _D.clip_name[_s] = (_ci >= 0) ? anim_clip_name(_D.rig, _ci) : "";
        }
    } else {
        // sheet: anim_map values are animation keys; "{dir}" is replaced by down/up/right (left = right mirrored)
        var _idle_key = _amap.idle;
        for (var _s2 = 0; _s2 < ActorState.COUNT; _s2++) {
            var _key = _amap[$ actor_state_name(_s2)];
            if (!is_string(_key)) { if (_s2 == ActorState.DEAD) continue; _key = _idle_key; }
            for (var _f = 0; _f < 4; _f++) {
                var _k = _key, _flip = false;
                if (string_pos("{dir}", _key) > 0) {
                    _flip = (_f == ActorFacing.LEFT);
                    _k = string_replace_all(_key, "{dir}", actor_facing_name(_flip ? ActorFacing.RIGHT : _f));
                }
                if (!asset_anim_exists(_k)) {
                    if (_s2 == ActorState.DEAD) break;
                    log_once("actor.sheet." + _id + "." + _k, LogLevel.WARN, "actor", "data/actor_defs.json :: " + _id + " :: anim_map :: animation '" + _k + "' not loaded (placeholder)");
                }
                _D.sheet[_s2 * 4 + _f] = asset_anim(_k);
                _D.sheet_flip[_s2 * 4 + _f] = _flip;
            }
            if (_s2 == ActorState.DEAD && _D.sheet[_s2 * 4] >= 0) _D.clip[_s2] = 0;   // has a death animation
        }
    }
    if (_brain != "none" && !variable_struct_exists(global.__actor.brains, _brain))
        return _err(_id, "brain", "unknown brain '" + _brain + "'");
    return _D;
}

// =====================================================================================
// Creatures (Step 20): monsters.json / animals.json rows -> actor defs <id>, elite_<id>, mutant_<id>, undead_<id>
// (sheet art creature/<variant id>/<clip>_<dir>). docs/systems/monsters.md.
// =====================================================================================

function actor__validate_creature(_row, _errs) {
    var _need = ["name_key", "text_key", "family", "faction", "art_group"];
    for (var _i = 0; _i < array_length(_need); _i++) if (!is_string(_row[$ _need[_i]])) array_push(_errs, data_err(_need[_i], "missing string"));
    var _l0 = _row[$ "level_min"], _l1 = _row[$ "level_max"];
    if (!is_numeric(_l0) || !is_numeric(_l1) || _l0 < 1 || _l1 > 100 || _l0 > _l1) array_push(_errs, data_err("level_min", "1 <= level_min <= level_max <= 100"));
    var _bs = _row[$ "base_stats"];
    if (!is_struct(_bs) || !is_numeric(_bs[$ "hp"]) || !is_numeric(_bs[$ "damage"]) || !is_numeric(_bs[$ "mana"]) || !is_numeric(_bs[$ "move_speed"]))
        array_push(_errs, data_err("base_stats", "object {hp, damage, mana, move_speed} required"));
    if (!is_numeric(_row[$ "radius"]) || !is_numeric(_row[$ "hit_radius"])) array_push(_errs, data_err("radius", "radius and hit_radius required"));
    if (!is_struct(_row[$ "raise"])) array_push(_errs, data_err("raise", "missing object"));
    if (!is_struct(_row[$ "ai"])) array_push(_errs, data_err("ai", "missing object"));
    return _errs;
}

/// @function actor_creature_stat(base, growth, level, level_min)
/// @returns {Real} stat(L) = base x (1 + growth x (L - level_min))
function actor_creature_stat(_base, _growth, _lv, _lv_min) {
    return _base * (1 + _growth * max(0, _lv - _lv_min));
}

/// Variant ids a species row has art for ("" = the normal species).
function actor__creature_variants(_id) {
    var _out = [""];
    var _try = ["elite_", "mutant_", "undead_"];
    for (var _i = 0; _i < 3; _i++) if (asset_anim_exists("creature/" + _try[_i] + _id + "/idle_down")) array_push(_out, _try[_i]);
    return _out;
}

/// The `raise.minion` block (damage, attacks) of an animal's undead form; undefined for every other def.
function actor__creature_minion(_row, _prefix) {
    if (_prefix != "undead_" || !is_struct(_row[$ "raise"])) return undefined;
    return _row.raise[$ "minion"];
}

/// The actor-def row of one species variant (elite: balance monsters.elite multipliers).
function actor__creature_row(_row, _kind, _prefix, _elite) {
    var _id = _prefix + _row.id;
    var _mm = actor__creature_minion(_row, _prefix);           // raised animal: it can fight, but only weakly
    var _base = "creature/" + _prefix + (_row[$ "art_from"] ?? _row.id) + "/";       // Step 25 part B: evolved forms reuse a species' art
    var _bs = _row.base_stats;
    var _hp = _bs.hp * ((_prefix == "elite_") ? (_elite[$ "hp"] ?? 2) : 1);
    var _tags = _row[$ "tags"] ?? [];
    if (_prefix == "undead_") _tags = ["undead", "fearless"];
    return {
        id: _id, name_key: _row.name_key, kind: _kind, art: { type: "sheet" }, art_group: _row.art_group,
        level: _row.level_min, base_stats: { hp: _hp, mana: _bs.mana, move_speed: _bs.move_speed },
        faction: _row.faction, radius: _row.radius, hit_radius: _row.hit_radius, shadow: _row[$ "shadow"] ?? 0,
        pushable: _row[$ "pushable"] ?? true,
        anim_map: { idle: _base + "idle_{dir}", walk: _base + "move_{dir}", hurt: _base + "hurt_{dir}",
                    death: _base + "death_{dir}", attack: _base + "attack_{dir}", cast: _base + "attack_{dir}" },
        brain: "monster", attacks: (_mm != undefined) ? _mm.attacks : (_row[$ "attacks"] ?? []),     // Step 21 (scr_ai)
        ai: (_mm == undefined) ? _row.ai : { profile: "melee", sight: 160, hearing: 140, home_range: 64, leash: 288, aggro: "on_sight", flee_hp_pct: 0 },
        combat: { resists: _row[$ "resists"] ?? {}, immune: _row[$ "immune"] ?? [], tags: _tags,
                  ichor: (_prefix == "undead_") ? "bone" : (_row[$ "ichor"] ?? "ichor") }
    };
}

function actor__creatures_build(_A, _type, _kind) {
    var _bal = data_load_json("data/balance.json");
    var _elite = (is_struct(_bal) && is_struct(_bal[$ "monsters"])) ? (_bal.monsters[$ "elite"] ?? {}) : {};
    var _ids = data_ids(_type);
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _row = data_row(_type, _ids[_i]);
        var _mo = (_row[$ "minion_only"] == true);       // evolved minion form: only the undead variant, art of art_from
        var _vars = _mo ? ["undead_"] : actor__creature_variants(_row.id);
        for (var _v = 0; _v < array_length(_vars); _v++) {
            var _mm = actor__creature_minion(_row, _vars[_v]);
            var _r = actor__creature_row(_row, _kind, _vars[_v], _elite);
            if (variable_struct_exists(_A.defs, _r.id)) { log_error("actor", "data/" + _type + ".json :: " + _row.id + " :: id :: '" + _r.id + "' already defined"); _A.def_errors += 1; continue; }
            var _D = actor__def_compile(_r);
            if (_D == undefined) { _A.def_errors += 1; continue; }
            _D.creature = _row.id;
            _D.variant = _vars[_v];
            _D.damage = _row.base_stats.damage * ((_vars[_v] == "elite_") ? (_elite[$ "damage"] ?? 1.3) : 1);   // Step 21: monster attack base
            if (_mm != undefined) _D.damage = _mm.damage;
            var _gr = _row[$ "growth"] ?? {};
            _D.growth_hp = _gr[$ "hp"] ?? 0;
            _D.growth_dmg = _gr[$ "damage"] ?? 0;
            _D.xp_mult = (_vars[_v] == "elite_") ? (_elite[$ "xp"] ?? 3) : 1;
            _D.art_id = _vars[_v] + (_row[$ "art_from"] ?? _row.id);
            _D.minion_only = _mo;
            _D.draw_col = (_row[$ "tint"] != undefined) ? asset_tint_colour(_row.tint) : c_white;
            _D.draw_scale = _row[$ "scale"] ?? 1;
            _D.corpse_key = "creature/" + _D.art_id + "/corpse_fresh";
            _D.corpse = asset_frame(_D.corpse_key);
            _A.defs[$ _D.id] = _D;
            array_push(_A.def_ids, _D.id);
            _A.max_radius = max(_A.max_radius, _D.radius);
        }
    }
}

/// @function actor_def(id)
/// @returns {Struct|Undefined} Compiled def (read-only)
function actor_def(_id) {
    return global.__actor.defs[$ _id];
}

/// @function actor_def_ids()
/// @returns {Array<String>} Compiled def ids (shared, do not modify)
function actor_def_ids() { return global.__actor.def_ids; }

/// appearance.json (Step 14) -> colour tables for random looks.
function actor__appearance_load(_A) {
    var _doc = data_load_json("data/appearance.json");
    var _ap = { skins: [], hair: [], styles: [], dyes: {}, robes: [] };
    if (is_struct(_doc)) {
        var _arr = _doc[$ "skins"] ?? [];
        for (var _i = 0; _i < array_length(_arr); _i++) array_push(_ap.skins, asset_tint_colour(_arr[_i][$ "hex"]));
        _arr = _doc[$ "hair_colours"] ?? [];
        for (var _i2 = 0; _i2 < array_length(_arr); _i2++) array_push(_ap.hair, asset_tint_colour(_arr[_i2][$ "hex"]));
        _arr = _doc[$ "hair_styles"] ?? [];
        for (var _i3 = 0; _i3 < array_length(_arr); _i3++) array_push(_ap.styles, string(_arr[_i3][$ "layer"]));
        _arr = _doc[$ "dyes"] ?? [];
        for (var _i4 = 0; _i4 < array_length(_arr); _i4++) _ap.dyes[$ string(_arr[_i4][$ "id"])] = asset_tint_colour(_arr[_i4][$ "hex"]);
        _arr = _doc[$ "robe_presets"] ?? [];
        for (var _i5 = 0; _i5 < array_length(_arr); _i5++) array_push(_ap.robes, [_ap.dyes[$ string(_arr[_i5][$ "dye_a"])] ?? c_white, _ap.dyes[$ string(_arr[_i5][$ "dye_b"])] ?? c_white]);
    } else log_warn("actor", "data/appearance.json unreadable: random looks use white tints");
    if (array_length(_ap.skins) == 0) array_push(_ap.skins, c_white);
    if (array_length(_ap.hair) == 0) array_push(_ap.hair, c_white);
    if (array_length(_ap.robes) == 0) array_push(_ap.robes, [c_white, c_white]);
    _A.appearance = _ap;
}

// =====================================================================================
// Factions (datafiles/data/factions.json) and the relation hook
// =====================================================================================

function actor__validate_faction(_row, _errs) {
    var _r = _row[$ "relations"];
    if (!is_struct(_r)) { array_push(_errs, data_err("relations", "missing object {faction: hostile|neutral|friendly}")); return _errs; }
    var _k = variable_struct_get_names(_r);
    for (var _i = 0; _i < array_length(_k); _i++) {
        var _v = _r[$ _k[_i]];
        if (_v != "hostile" && _v != "neutral" && _v != "friendly") array_push(_errs, data_err("relations." + _k[_i], "must be hostile|neutral|friendly"));
    }
    return _errs;
}

/// Builds the faction index and the relation matrix (missing pairs = neutral; unknown targets logged).
function actor__factions_build() {
    var _A = global.__actor;
    var _ids = data_ids("factions");
    var _n = array_length(_ids);
    _A.fac_index = {};
    _A.fac_ids = [];
    for (var _i = 0; _i < _n; _i++) { _A.fac_index[$ _ids[_i]] = _i; array_push(_A.fac_ids, _ids[_i]); }
    _A.fac_rel = array_create(max(1, _n * _n), ActorRel.NEUTRAL);
    for (var _a = 0; _a < _n; _a++) {
        var _row = data_row("factions", _ids[_a]);
        _A.fac_rel[_a * _n + _a] = ActorRel.FRIENDLY;
        var _r = _row.relations;
        var _k = variable_struct_get_names(_r);
        for (var _j = 0; _j < array_length(_k); _j++) {
            var _b = _A.fac_index[$ _k[_j]];
            if (_b == undefined) { log_error("actor", "data/factions.json :: " + _ids[_a] + " :: relations." + _k[_j] + " :: unknown faction"); continue; }
            var _v = _r[$ _k[_j]];
            _A.fac_rel[_a * _n + _b] = (_v == "hostile") ? ActorRel.HOSTILE : ((_v == "friendly") ? ActorRel.FRIENDLY : ActorRel.NEUTRAL);
        }
    }
}

/// @function actor_faction_of(actor)
/// @returns {String} The per-actor override (charm, minion ownership) if set, else the def's faction
function actor_faction_of(_a) {
    return (_a.faction_override != "") ? _a.faction_override : _a.faction;
}

/// @function actor_faction_relation(fa, fb)
/// @returns {Real} ActorRel between two faction ids (unknown = NEUTRAL). Standings / reputation: TODO(step-52).
function actor_faction_relation(_fa, _fb) {
    var _A = global.__actor;
    var _ia = _A.fac_index[$ _fa], _ib = _A.fac_index[$ _fb];
    if (_ia == undefined || _ib == undefined) return ActorRel.NEUTRAL;
    return _A.fac_rel[_ia * array_length(_A.fac_ids) + _ib];
}

function actor__relation_default(_a, _b) {
    if (_b.kind == ActorKind.PLAYER && _a[$ "brawl"] == true) return ActorRel.NEUTRAL;      // Step 41: raid fighters ignore the hero
    return actor_faction_relation(actor_faction_of(_a), actor_faction_of(_b));
}

/// @function actor_relation(a, b)
/// @returns {Real} ActorRel of a towards b through the replaceable relation hook
function actor_relation(_a, _b) {
    return global.__actor.hook_relation(_a, _b);
}

/// @function actor_set_relation_hook(fn)
/// @description fn(a, b) -> ActorRel. undefined restores the faction-matrix default.
function actor_set_relation_hook(_fn) {
    global.__actor.hook_relation = (_fn == undefined) ? actor__relation_default : _fn;
}

/// @function actor_set_faction_override(actor, faction_id)
/// @description "" clears. TODO(step-52): standings / reputation.
function actor_set_faction_override(_a, _fac) {
    _a.faction_override = (is_string(_fac) && variable_struct_exists(global.__actor.fac_index, _fac)) ? _fac : "";
}

// =====================================================================================
// Stats hook + accessors (hp / mana / stamina only through these). Step 18: scr_stats installs the real record.
// =====================================================================================

function actor__stat_get_default(_a, _name) {
    var _s = _a.stats;
    if (_s == undefined) return (_name == "move_mult") ? 1 : 0;
    return _s[$ _name] ?? ((_name == "move_mult") ? 1 : 0);
}

function actor__stat_set_default(_a, _name, _v) {
    var _s = _a.stats;
    if (_s == undefined) return;
    var _max = _s[$ _name + "_max"] ?? _v;
    _s[$ _name] = clamp(_v, 0, _max);
}

/// @function actor_set_stats_hook(get_fn, set_fn, [init_fn], [tick_fn])
/// @description get_fn(actor, name) -> value ("hp"|"mana"|"stamina", "*_max", "move_mult", any stat id);
///              set_fn(actor, name, value); init_fn(actor, def) (re)initialises actor.stats when an actor is created
///              or reused from the pool; tick_fn(actor, steps) runs in the detailed tick. undefined = the default
///              (a plain struct from the def's base_stats). Step 18: scr_stats installs all four.
function actor_set_stats_hook(_get, _set, _init = undefined, _tick = undefined) {
    var _A = global.__actor;
    _A.hook_stat_get = (_get == undefined) ? actor__stat_get_default : _get;
    _A.hook_stat_set = (_set == undefined) ? actor__stat_set_default : _set;
    _A.hook_stat_init = _init;
    _A.hook_stat_tick = _tick;
}

/// @function actor_set_combat_hook(init, tick)
/// @description Step 19: init(actor, def) runs at the end of every (re)initialisation, tick(actor, steps) in the
///              detailed tick after the stats tick and before the brain (scr_combat: statuses, poise, stagger).
function actor_set_combat_hook(_init, _tick) {
    global.__actor.hook_combat_init = _init;
    global.__actor.hook_combat_tick = _tick;
}

/// The brain table (shared struct): created on first use so brains can be registered before actor_init.
function actor__brains() {
    if (!variable_global_exists("__actor_brains") || !is_struct(global.__actor_brains)) global.__actor_brains = {};
    return global.__actor_brains;
}

/// @function actor_get_stat(actor, name)
/// @description Step 18: any stat by id through the stats hook (e.g. "stamina_regen", "crit_chance"). Allocation-free
///              but a struct lookup: hot paths cache stats_index and call stats_val.
/// @returns {Real}
function actor_get_stat(_a, _name) {
    var _v = global.__actor.hook_stat_get(_a, _name);
    return is_numeric(_v) ? _v : 0;
}

/// @function actor_get_hp(actor)
/// @returns {Real}
function actor_get_hp(_a) { return global.__actor.hook_stat_get(_a, "hp"); }
/// @function actor_set_hp(actor, v)
function actor_set_hp(_a, _v) { global.__actor.hook_stat_set(_a, "hp", _v); }
/// @function actor_get_mana(actor)
/// @returns {Real}
function actor_get_mana(_a) { return global.__actor.hook_stat_get(_a, "mana"); }
/// @function actor_set_mana(actor, v)
function actor_set_mana(_a, _v) { global.__actor.hook_stat_set(_a, "mana", _v); }
/// @function actor_get_stamina(actor)
/// @returns {Real}
function actor_get_stamina(_a) { return global.__actor.hook_stat_get(_a, "stamina"); }
/// @function actor_set_stamina(actor, v)
function actor_set_stamina(_a, _v) { global.__actor.hook_stat_set(_a, "stamina", _v); }
/// @function actor_get_hp_max(actor)
/// @returns {Real}
function actor_get_hp_max(_a) { return global.__actor.hook_stat_get(_a, "hp_max"); }
/// @function actor_get_mana_max(actor)
/// @returns {Real} Mana cap through the stats hook (Step 17 part B HUD; the def's base_stats until Step 18)
function actor_get_mana_max(_a) { return global.__actor.hook_stat_get(_a, "mana_max"); }
/// @function actor_get_stamina_max(actor)
/// @returns {Real} Stamina cap through the stats hook (Step 16; the def's base_stats until Step 18)
function actor_get_stamina_max(_a) { return global.__actor.hook_stat_get(_a, "stamina_max"); }

/// @function actor_get_move_mult(actor)
/// @description Movement speed multiplier through the stats hook (stat name "move_mult" = the move_speed stat,
///              Step 18: Agility + modifiers, clamped 0..2). 0 is valid (an override freezes the actor); a
///              non-numeric or negative value (default hook, actors without a record) -> 1.
/// @returns {Real}
function actor_get_move_mult(_a) {
    var _m = global.__actor.hook_stat_get(_a, "move_mult");
    return (is_numeric(_m) && _m >= 0) ? _m : 1;
}

/// @function actor_set_invuln(actor, seconds)
/// @description Step 16: damage immunity for at least `seconds` (never shortens a longer one). Counts down in the
///              actor's detailed tick (game time: stops while paused). Step 19 checks actor_is_invuln before damage.
function actor_set_invuln(_a, _s) {
    if (_a == undefined) return;
    _a.invuln_t = max(_a.invuln_t, _s);
}

/// @function actor_is_invuln(actor)
/// @returns {Bool}
function actor_is_invuln(_a) {
    return (_a != undefined) && _a.invuln_t > 0;
}

// =====================================================================================
// Lifecycle
// =====================================================================================

/// @function actor_create(def_id, map_id, px, py, [opts])
/// @description Pops a pooled Actor and re-initialises every field and component from the def. opts (optional):
///              {aid (preassigned id: saves, Step 44/45 agents), facing, look {layers, tints}, no_nudge, transient}.
///              On the current map a spawn inside a solid / off the map is clamped and nudged to the nearest free
///              tile within actors.spawn_nudge_tiles, else refused (logged). Requests the def's art_group.
///              Emits actor_spawned {aid, kind, def_id, map_id}.
/// @returns {Struct|Undefined} The actor, or undefined if refused
function actor_create(_def_id, _map_id, _px, _py, _opts = undefined) {
    var _A = global.__actor;
    var _D = _A.defs[$ _def_id];
    if (_D == undefined) { log_once("actor.def." + string(_def_id), LogLevel.WARN, "actor", "actor_create: unknown def '" + string(_def_id) + "'"); return undefined; }
    if (!actor__finite(_px) || !actor__finite(_py)) { log_warn("actor", "actor_create " + _def_id + ": non-finite position refused"); return undefined; }
    var _o = is_struct(_opts) ? _opts : {};
    // position checks on the current (active) map
    if (_map_id == _A.cur_map && _A.cur_M != undefined && !(_o[$ "no_nudge"] ?? false)) {
        var _M = _A.cur_M;
        _px = clamp(_px, _D.radius, _M.w * TILE - _D.radius);
        _py = clamp(_py, _D.radius, _M.h * TILE - _D.radius);
        if (!nav_circle_free(_M, _px, _py, _D.radius)) {
            var _spot = actor__nudge(_M, _px, _py, _D.radius, _A.cfg.nudge_tiles);
            if (_spot == undefined) {
                log_warn("actor", "actor_create " + _def_id + ": no free tile within " + string(_A.cfg.nudge_tiles) + " tiles of ("
                    + string(floor(_px)) + "," + string(floor(_py)) + ") - refused");
                return undefined;
            }
            _px = _spot[0];
            _py = _spot[1];
        }
    }
    var _a = util_pool_acquire(_A.pool);
    var _aid = _o[$ "aid"];
    if (is_numeric(_aid) && _aid > 0) {
        if (ds_map_exists(_A.by_id, _aid)) {
            log_error("actor", "actor_create: id " + string(_aid) + " already in use - refused");
            util_pool_release(_A.pool, _a);
            return undefined;
        }
        util_idgen_import(global.idgen, { next_id: _aid + 1 });     // never moves backwards; ids never reused
    } else _aid = util_idgen_next(global.idgen);
    actor__reinit(_a, _D, _aid, _map_id, _px, _py, _o);
    _A.created_total += 1;
    // registries
    ds_map_set(_A.by_id, _aid, _a);
    var _kl = _A.kinds[_a.kind];
    _a.ix_kind = array_length(_kl);
    array_push(_kl, _a);
    var _R = actor__mapreg(_map_id);
    _a.ix_map = array_length(_R.list);
    array_push(_R.list, _a);
    actor__chunk_add(_R, _a);
    actor__tier_init(_a);
    if (!_D.group_core) asset_group_request(_D.art_group);
    var _p = evt_scratch();
    _p.aid = _aid;
    _p.kind = actor_kind_name(_a.kind);
    _p.def_id = _D.id;
    _p.map_id = _map_id;
    evt_emit("actor_spawned", _p);
    return _a;
}

/// Re-initialises every field and component of a pooled actor from a def.
function actor__reinit(_a, _D, _aid, _map_id, _px, _py, _o) {
    var _A = global.__actor;
    _a.aid = _aid; _a.kind = _o[$ "kind"] ?? _D.kind; _a.def_id = _D.id; _a.def = _D; _a.map_id = _map_id;
    _a.pos_x = _px; _a.pos_y = _py; _a.vel_x = 0; _a.vel_y = 0; _a.kb_x = 0; _a.kb_y = 0; _a.sep_x = 0; _a.sep_y = 0;
    _a.facing = _o[$ "facing"] ?? ActorFacing.DOWN; _a.aim_angle = 270;
    _a.radius = _D.radius; _a.hit_radius = _D.hit_radius;
    _a.state = ActorState.IDLE; _a.state_time = 0; _a.tier = ActorTier.FAR; _a.alive = true; _a.flags = 0;
    _a.transient = _o[$ "transient"] ?? _D.transient; _a.pending = false;
    _a.chunk_key = -1; _a.cell_key = -1; _a.in_hash = false;
    _a.ix_map = -1; _a.ix_kind = -1; _a.ix_chunk = -1; _a.ix_cell = -1;
    _a.last_tick = _A.frame; _a.starved = false; _a.abstract_calls = 0; _a.abstract_frame = _A.frame;
    _a.spawn_x = _px; _a.spawn_y = _py;
    _a.move_speed = _D.move_speed; _a.pushable = _D.pushable; _a.faction = _D.faction; _a.faction_override = "";
    _a.on_frame_event = undefined; _a.inventory = undefined; _a.invuln_t = 0; _a.face_ctl = false;
    _a.hitstop = 0; _a.clip_ovr = -1; _a.anim_rate = 1; _a.brawl = false;      // pooled: nothing carries over
    _a.blocker = false;
    _a.pins = 0; _a.max_tier = ActorTier.ACTIVE;
    // stats: Step 18 record (scr_stats hook); the plain struct only when no stats system is installed
    if (_A.hook_stat_init != undefined) _A.hook_stat_init(_a, _D);
    else {
        if (_a.stats == undefined) _a.stats = { hp: 0, hp_max: 0, mana: 0, mana_max: 0, stamina: 0, stamina_max: 0 };
        var _s = _a.stats;
        _s.hp = _D.hp; _s.hp_max = _D.hp; _s.mana = _D.mana; _s.mana_max = _D.mana; _s.stamina = _D.stamina; _s.stamina_max = _D.stamina;
    }
    // ai
    if (_D.brain == "none") { if (_a.ai != undefined) _a.ai.brain = undefined; }
    else {
        if (_a.ai == undefined) _a.ai = { brain: undefined, mode: 0, tx: 0, ty: 0, wait: 0, stall: 0 };
        var _ai = _a.ai;
        _ai.brain = _A.brains[$ _D.brain]; _ai.mode = 0; _ai.tx = _px; _ai.ty = _py; _ai.wait = 0; _ai.stall = 0;
    }
    // animation
    actor__anim_reinit(_a, _D, _o[$ "look"]);
    if (_A.hook_combat_init != undefined) _A.hook_combat_init(_a, _D);     // Step 19: combat component reset
}

/// Builds the look (layered) or sheet player for a (re)initialised actor.
function actor__anim_reinit(_a, _D, _look) {
    if (_a.anim == undefined) {
        _a.anim = { layered: false, look: undefined, P: undefined, S: undefined, layers: [], tints: {}, cur: -1, cur_ix: -1, flip: false, ovr: false, dressed: false,
                    // draw cache (actor__draw_one): anim_draw_parts output + its key
                    dc: array_create(ANIM_PART_STRIDE * 8, 0), dc_n: 0, dc_gen: -1, dc_rev: -1, dc_ci: -1, dc_di: -1, dc_fr: -1 };
    }
    var _N = _a.anim;
    _N.dc_gen = -1;                                     // new look: the cached parts are stale
    _N.layered = _D.layered;
    _N.dressed = false;                                 // Step 33: layers / tints stay the base look, gear goes on top
    _N.cur = -1;
    _N.cur_ix = -1;
    _N.ovr = false;
    _N.flip = false;
    if (_D.layered) {
        var _layers, _tints;
        if (is_struct(_look) && is_array(_look[$ "layers"])) {
            _layers = _look.layers;
            _tints = is_struct(_look[$ "tints"]) ? _look.tints : {};
        } else if (_D.random_look) {
            var _L = actor__random_look(_D);
            _layers = _L.layers;
            _tints = _L.tints;
        } else {
            _layers = _D.layers;
            _tints = _D.tints;
        }
        _N.layers = array_create(array_length(_layers), "");
        array_copy(_N.layers, 0, _layers, 0, array_length(_layers));
        _N.tints = util_struct_copy(_tints);
        _N.look = anim_look_create(_D.rig, _N.layers, _N.tints);
        if (_N.P == undefined) {
            _N.P = anim_player_create(_N.look);
            _N.P.on_event = method(_a, actor__on_rig_event);       // once per pooled struct, never per frame
        } else _N.P.look = _N.look;
        _N.P.rate = 1;
        anim_player_play(_N.P, _D.clip[ActorState.IDLE], true);
        anim_player_set_dir(_N.P, _D.dirs[_a.facing]);
        if (array_length(_D.equipment) > 0) gear_visual_apply(_a, gear_visual_loadout(_D.equipment));
    } else {
        _N.look = undefined;
        _N.layers = [];
        _N.tints = {};
        if (_N.S == undefined) {
            _N.S = new AnimPlayer();
            _N.S.on_event = method(_a, actor__on_sheet_event);
        }
        _N.S.rate = 1;
        _N.S.play(_D.sheet[ActorState.IDLE * 4 + _a.facing], undefined, true);
        _N.flip = _D.sheet_flip[ActorState.IDLE * 4 + _a.facing];
    }
}

/// Random look for defs with art.random_look (dummy_humanoid): skin, hair colour + style, robe preset. `sim` stream.
function actor__random_look(_D) {
    var _ap = global.__actor.appearance;
    var _r = global.rng.sim;
    var _layers = [];
    var _has_hair = false;
    for (var _i = 0; _i < array_length(_D.layers); _i++) {
        var _l = _D.layers[_i];
        if (string_copy(_l, 1, 5) == "hair_") { _has_hair = true; continue; }
        array_push(_layers, _l);
    }
    if (_has_hair && array_length(_ap.styles) > 0) array_push(_layers, rng_pick(_r, _ap.styles));
    var _robe = rng_pick(_r, _ap.robes);
    return { layers: _layers, tints: { skin: rng_pick(_r, _ap.skins), hair: rng_pick(_r, _ap.hair), dye_a: _robe[0], dye_b: _robe[1] } };
}

/// Rig frame events -> the actor's optional handler (not the bus; owners re-emit what others need).
function actor__on_rig_event(_name, _frame, _ev) {
    if (on_frame_event != undefined) on_frame_event(self, _name, _frame);
}

function actor__on_sheet_event(_ev, _frame) {
    if (on_frame_event != undefined) on_frame_event(self, is_struct(_ev) ? (_ev[$ "name"] ?? "event") : string(_ev), _frame);
}

/// Nearest free spot (tile centre) within max_tiles rings of (px, py), or undefined.
function actor__nudge(_M, _px, _py, _r, _max_tiles) {
    var _tx = floor(_px / TILE), _ty = floor(_py / TILE);
    for (var _ring = 0; _ring <= _max_tiles; _ring++) {
        var _best = undefined, _bd = infinity;
        for (var _dy = -_ring; _dy <= _ring; _dy++) {
            for (var _dx = -_ring; _dx <= _ring; _dx++) {
                if (max(abs(_dx), abs(_dy)) != _ring) continue;
                var _cx = (_tx + _dx) * TILE + TILE * 0.5, _cy = (_ty + _dy) * TILE + TILE * 0.5;
                if (_cx < _r || _cy < _r || _cx > _M.w * TILE - _r || _cy > _M.h * TILE - _r) continue;
                if (!nav_circle_free(_M, _cx, _cy, _r)) continue;
                var _d = sqr(_cx - _px) + sqr(_cy - _py);
                if (_d < _bd) { _bd = _d; _best = [_cx, _cy]; }
            }
        }
        if (_best != undefined) return _best;
    }
    return undefined;
}

/// @function actor_destroy(actor_or_id)
/// @description Deferred to the end of the frame (safe while iterating): the actor resolves to undefined at once,
///              leaves the registries and hash at the flush, releases its art group and returns to the pool.
function actor_destroy(_x) {
    var _a = is_struct(_x) ? _x : actor_get(_x);
    if (_a == undefined || _a.pending) return;
    _a.pending = true;
    array_push(global.__actor.destroy_q, _a);
}

/// @function actor_kill(actor_or_id)
/// @description alive = false, emits actor_died {aid, kind, def_id, map_id, pos_x, pos_y}, plays the death clip and
///              destroys after it (immediately if the def has none).
function actor_kill(_x) {
    var _a = is_struct(_x) ? _x : actor_get(_x);
    if (_a == undefined || !_a.alive) return;
    _a.alive = false;
    _a.vel_x = 0;
    _a.vel_y = 0;
    var _p = evt_scratch();
    _p.aid = _a.aid;
    _p.kind = actor_kind_name(_a.kind);
    _p.def_id = _a.def_id;
    _p.map_id = _a.map_id;
    _p.pos_x = _a.pos_x;
    _p.pos_y = _a.pos_y;
    _p[$ "abstract"] = false;                       // Step 45: true for deaths off screen (scr_sim_fight)
    evt_emit("actor_died", _p);
    if (_a.def.clip[ActorState.DEAD] < 0) { actor_destroy(_a); return; }
    actor__set_state(_a, ActorState.DEAD);
}

/// @function actor_flush_destroyed()
/// @description Runs the deferred destroys (end of actor_update; loads and tests call it directly).
function actor_flush_destroyed() {
    var _A = global.__actor;
    var _q = _A.destroy_q;
    var _n = array_length(_q);
    if (_n == 0) return;
    for (var _i = 0; _i < _n; _i++) actor__destroy_now(_q[_i]);
    array_resize(_q, 0);
}

/// Immediate destroy (registries, hash, components, art group, pool). Never call while iterating a registry list.
function actor__destroy_now(_a) {
    var _A = global.__actor;
    if (!(_a[$ "__pool_live"] ?? false)) return;
    actor__hash_remove(_a);
    var _R = _A.maps[$ _a.map_id];
    if (_R != undefined) {
        actor__chunk_remove(_R, _a);
        actor__swap_remove(_R.list, _a.ix_map, 0);
    }
    actor__swap_remove(_A.kinds[_a.kind], _a.ix_kind, 1);
    ds_map_delete(_A.by_id, _a.aid);
    if (!_a.def.group_core) asset_group_release(_a.def.art_group);
    // components: drop references to shared data; structs are kept for reuse
    if (_a.anim != undefined) { _a.anim.look = undefined; if (_a.anim.P != undefined) _a.anim.P.look = undefined; }
    if (_a.ai != undefined) _a.ai.brain = undefined;
    _a.on_frame_event = undefined;
    _a.inventory = undefined;
    _a.def = undefined;
    _a.pending = false;
    _a.alive = false;
    _a.ix_map = -1; _a.ix_kind = -1;
    _A.destroyed_total += 1;
    util_pool_release(_A.pool, _a);
}

/// Swap-remove at index ix from a list whose elements keep their index in field `which` (0 ix_map, 1 ix_kind,
/// 2 ix_chunk, 3 ix_cell).
function actor__swap_remove(_list, _ix, _which) {
    var _n = array_length(_list);
    if (_ix < 0 || _ix >= _n) return;
    var _last = _list[_n - 1];
    _list[@ _ix] = _last;
    switch (_which) {
        case 0: _last.ix_map = _ix; break;
        case 1: _last.ix_kind = _ix; break;
        case 2: _last.ix_chunk = _ix; break;
        case 3: _last.ix_cell = _ix; break;
    }
    array_resize(_list, _n - 1);
}

/// Destroys every actor now (load, shutdown, tests). No events.
function actor__destroy_all_now() {
    var _A = global.__actor;
    actor_flush_destroyed();
    for (var _k = 0; _k < ActorKind.COUNT; _k++) {
        var _l = _A.kinds[_k];
        for (var _i = array_length(_l) - 1; _i >= 0; _i--) actor__destroy_now(_l[_i]);
    }
}

/// Destroys every actor of one map now (selftests).
function actor__destroy_map_now(_map_id) {
    var _R = global.__actor.maps[$ _map_id];
    if (_R == undefined) return;
    actor_flush_destroyed();
    for (var _i = array_length(_R.list) - 1; _i >= 0; _i--) actor__destroy_now(_R.list[_i]);
}

/// True for a real number that is neither NaN nor infinite.
function actor__finite(_v) {
    return is_numeric(_v) && !is_nan(_v) && !is_infinity(_v);
}

// =====================================================================================
// Lookups
// =====================================================================================

/// @function actor_get(aid)
/// @returns {Struct|Undefined} The live actor, or undefined (unknown, destroyed or destroy pending)
function actor_get(_aid) {
    if (!is_numeric(_aid)) return undefined;
    var _a = ds_map_find_value(global.__actor.by_id, _aid);
    if (_a == undefined || _a.pending) return undefined;
    return _a;
}

/// @function actor_exists(aid)
/// @returns {Bool}
function actor_exists(_aid) { return actor_get(_aid) != undefined; }

/// @function actor_count()
/// @returns {Real} Registered actors (all maps, including destroy-pending ones until the flush)
function actor_count() { return ds_map_size(global.__actor.by_id); }

/// @function actor_list_kind(kind)
/// @returns {Array} The kind registry (shared: read only, never modify; may contain destroy-pending actors)
function actor_list_kind(_k) { return global.__actor.kinds[_k]; }

/// @function actor_list_map(map_id)
/// @returns {Array} The map registry list (shared, read only), empty array if none
function actor_list_map(_map_id) {
    var _R = global.__actor.maps[$ _map_id];
    return (_R == undefined) ? [] : _R.list;
}

/// @function actor_list_chunk(map_id, cx, cy)
/// @returns {Array|Undefined} Actors whose position is in chunk (cx, cy) (512 px) of a map (shared, read only)
function actor_list_chunk(_map_id, _cx, _cy) {
    var _R = global.__actor.maps[$ _map_id];
    if (_R == undefined) return undefined;
    return ds_map_find_value(_R.chunks, actor__key(_cx, _cy));
}

/// @function actor_player()
/// @returns {Struct|Undefined} The first live player-kind actor (Step 16 owns the hero)
function actor_player() {
    var _l = global.__actor.kinds[ActorKind.PLAYER];
    for (var _i = 0; _i < array_length(_l); _i++) if (!_l[_i].pending) return _l[_i];
    return undefined;
}

// =====================================================================================
// Map / chunk registries
// =====================================================================================

function actor__key(_cx, _cy) {
    return (_cy + ACTOR_KEY_OFF) * 65536 + (_cx + ACTOR_KEY_OFF);
}

/// The registry record of a map (created on first use; freed at shutdown).
function actor__mapreg(_map_id) {
    var _A = global.__actor;
    var _R = _A.maps[$ _map_id];
    if (_R == undefined) {
        // agents / passing: Step 45 Sim buckets by chunk (people and creatures with or without a body)
        _R = { id: _map_id, list: [], chunks: ds_map_create(), cells: ds_map_create(), agents: ds_map_create(), passing: ds_map_create() };
        dev_count_create(DevRes.DS);
        dev_count_create(DevRes.DS);
        dev_count_create(DevRes.DS);
        dev_count_create(DevRes.DS);
        _A.maps[$ _map_id] = _R;
        array_push(_A.map_ids, _map_id);
    }
    return _R;
}

function actor__mapreg_free(_R) {
    if (_R == undefined) return;
    if (ds_exists(_R.chunks, ds_type_map)) { ds_map_destroy(_R.chunks); dev_count_destroy(DevRes.DS); }
    if (ds_exists(_R.cells, ds_type_map)) { ds_map_destroy(_R.cells); dev_count_destroy(DevRes.DS); }
    if (ds_exists(_R.agents, ds_type_map)) { ds_map_destroy(_R.agents); dev_count_destroy(DevRes.DS); }
    if (ds_exists(_R.passing, ds_type_map)) { ds_map_destroy(_R.passing); dev_count_destroy(DevRes.DS); }
}

/// Bucket list from a key map (pooled arrays: an emptied bucket returns to the pool).
function actor__bucket_add(_map, _key, _a, _which) {
    var _arr = ds_map_find_value(_map, _key);
    if (_arr == undefined) {
        var _P = global.__actor.list_pool;
        _arr = (array_length(_P) > 0) ? array_pop(_P) : [];
        ds_map_set(_map, _key, _arr);
    }
    if (_which == 2) _a.ix_chunk = array_length(_arr); else _a.ix_cell = array_length(_arr);
    array_push(_arr, _a);
}

function actor__bucket_remove(_map, _key, _a, _which) {
    var _arr = ds_map_find_value(_map, _key);
    if (_arr == undefined) return;
    var _ix = (_which == 2) ? _a.ix_chunk : _a.ix_cell;
    if (_ix < 0 || _ix >= array_length(_arr) || _arr[_ix] != _a) {
        // hash drift guard: index stale -> linear search (logged once; selftests pin the invariant)
        log_once("actor.drift", LogLevel.WARN, "actor", "registry index drift (actor " + string(_a.aid) + ") - repaired");
        _ix = array_get_index(_arr, _a);
        if (_ix < 0) return;
    }
    actor__swap_remove(_arr, _ix, _which);
    if (_which == 2) _a.ix_chunk = -1; else _a.ix_cell = -1;
    if (array_length(_arr) == 0) {
        ds_map_delete(_map, _key);
        array_push(global.__actor.list_pool, _arr);
    }
}

function actor__chunk_add(_R, _a) {
    _a.chunk_key = actor__key(floor(_a.pos_x / CHUNK_PX), floor(_a.pos_y / CHUNK_PX));
    actor__bucket_add(_R.chunks, _a.chunk_key, _a, 2);
}

function actor__chunk_remove(_R, _a) {
    if (_a.chunk_key < 0) return;
    actor__bucket_remove(_R.chunks, _a.chunk_key, _a, 2);
    _a.chunk_key = -1;
}

/// @function actor_set_pos(actor, px, py)
/// @description Moves an actor (teleport or movement result): non-finite values are refused (assert), positions on
///              the current map are clamped to its bounds; chunk and hash buckets change only on a crossing.
/// @returns {Bool} false when the position was refused
function actor_set_pos(_a, _px, _py) {
    if (!actor__finite(_px) || !actor__finite(_py)) {
        assert_fail("actor " + string(_a.aid) + ": non-finite position (" + string(_px) + "," + string(_py) + ")");
        return false;
    }
    var _A = global.__actor;
    if (_a.map_id == _A.cur_map && _A.cur_M != undefined) {
        _px = clamp(_px, 0, _A.cur_M.w * TILE - 0.001);
        _py = clamp(_py, 0, _A.cur_M.h * TILE - 0.001);
    }
    _a.pos_x = _px;
    _a.pos_y = _py;
    var _ck = (floor(_py / CHUNK_PX) + ACTOR_KEY_OFF) * 65536 + (floor(_px / CHUNK_PX) + ACTOR_KEY_OFF);  // actor__key inlined
    if (_ck != _a.chunk_key) {
        var _R = _A.maps[$ _a.map_id];
        actor__bucket_remove(_R.chunks, _a.chunk_key, _a, 2);
        _a.chunk_key = _ck;
        actor__bucket_add(_R.chunks, _ck, _a, 2);
    }
    if (_a.in_hash) {
        var _cs = _A.cfg.cell;
        var _hk = (floor(_py / _cs) + ACTOR_KEY_OFF) * 65536 + (floor(_px / _cs) + ACTOR_KEY_OFF);
        if (_hk != _a.cell_key) {
            var _R2 = _A.maps[$ _a.map_id];
            actor__bucket_remove(_R2.cells, _a.cell_key, _a, 3);
            _a.cell_key = _hk;
            actor__bucket_add(_R2.cells, _hk, _a, 3);
        }
    }
    return true;
}

/// @function actor_set_map(actor, map_id, px, py)
/// @description Moves an actor to another map: leaves the old map's list, chunk bucket and hash, joins the new ones.
///              On a non-current map it is not ticked.
function actor_set_map(_a, _map_id, _px, _py) {
    if (_a.pending) return;
    var _A = global.__actor;
    actor__hash_remove(_a);
    var _R = _A.maps[$ _a.map_id];
    if (_R != undefined) {
        actor__chunk_remove(_R, _a);
        actor__swap_remove(_R.list, _a.ix_map, 0);
    }
    _a.map_id = _map_id;
    _a.pos_x = _px;
    _a.pos_y = _py;
    var _R2 = actor__mapreg(_map_id);
    _a.ix_map = array_length(_R2.list);
    array_push(_R2.list, _a);
    actor__chunk_add(_R2, _a);
    _a.tier = ActorTier.FAR;
    actor__tier_init(_a);
}

/// @function actor_current_map_id()
/// @returns {String} Id of the map actors are ticked on ("" = none): the world's current map, else "@" + the active
///          demo map's name (MAP_DEMO)
function actor_current_map_id() {
    return global.__actor.cur_map;
}

/// Refreshes the current map id + struct (once per frame; caches the "@name" string).
function actor__refresh_current() {
    var _A = global.__actor;
    var _M = map_active();
    var _id = "";
    if (world_maps_active()) _id = world_maps_current_id();
    else if (_M != undefined) {
        if (_M.name != _A.cur_map_name) { _A.cur_map_name = _M.name; _A.cur_demo_id = "@" + _M.name; }   // built on change only
        _id = _A.cur_demo_id;
    }
    if (_id != _A.cur_map) { _A.cur_map = _id; _A.near_cursor = 0; _A.far_cursor = 0; }
    _A.cur_M = (_id == "") ? undefined : _M;
}
