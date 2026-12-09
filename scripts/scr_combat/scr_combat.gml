// scr_combat (IDE folder Combat) — Step 19: the combat core. Data (attacks.json, statuses.json, projectiles.json,
// vfx.json, the `combat` block of actor defs), the per-actor combat component (statuses, poise, stagger, swing, kill
// credit), the ONE damage pipeline (snapshot -> resolve -> apply -> events), death (corpse record, loot hook, kill XP,
// `actor_killed`), the god mode, the hero's post-hit i-frames and the save module `combat`.
// Statuses: scr_combat_status. Detection / swings / hero combo / knockback / poise / hit-stop / projectiles / aim
// assist / dummy brains: scr_combat_hit. Damage numbers / effects / DPS / debug drawing: scr_combat_fx.
// Docs: docs/systems/combat.md (design, formula, events, budgets).

#macro COMBAT_OWNER        "combat"
#macro COMBAT_TYPES        7            // physical, fire, frost, shock, poison, necrotic, holy
#macro COMBAT_ST_MAX       16           // status instances per actor (fixed arrays)
#macro COMBAT_HIT_MAX      16           // targets remembered per swing (no double hits)
#macro COMBAT_CON_MAX      4            // kill-credit contributors per victim

enum CombatCredit { NONE, PLAYER, MINION, NPC, ENVIRONMENT }
enum CombatShape { ARC, RECT, CIRCLE, PROJECTILE }

// =====================================================================================
// Init / shutdown
// =====================================================================================

/// @function combat_register_brains()
/// @description Before actor_init: the dummy brains (`combat_striker`, `combat_shooter`) so the defs compile.
function combat_register_brains() {
    actor_brain_register("combat_striker", combat__brain_striker);
    actor_brain_register("combat_shooter", combat__brain_shooter);
}

/// @function combat_init(cfg)
/// @description Boot, after actor_init, stats_init and save_init (module `combat`, after `stats`). cfg = balance
///              `combat`. Loads attacks / statuses / projectiles / vfx, installs the actor combat hook, the render
///              passes and the pools. The HUD providers are installed by combat_ui_init (after hud_init).
function combat_init(_cfg) {
    var _c = is_struct(_cfg) ? _cfg : {};
    var _hs = data_get(_c, "hitstop", {}), _po = data_get(_c, "poise", {}), _xs = data_get(_c, "xp_share", {});
    var _nu = data_get(_c, "numbers", {}), _sh = data_get(_c, "shake", {}), _no = data_get(_c, "noise", {});
    var _aa = data_get(_c, "aim_assist", {}), _he = data_get(_c, "hero", {});
    global.__combat = {
        cfg: {
            variance: data_get(_c, "variance", 0.1), mit_k: max(1, data_get(_c, "mitigation_k", 100)),
            mit_min: data_get(_c, "mitigation_min_x", -50), hero_iframes: data_get(_c, "hero_iframes_s", 0.35),
            sr_cap: data_get(_c, "status_resist_cap", 0.8), dr_window: data_get(_c, "stun_dr_window_s", 8),
            dr_factor: data_get(_c, "stun_dr_factor", 0.5), corpse_cap: max(1, data_get(_c, "corpse_cap", 200)),
            restore_s: data_get(_c, "training_restore_s", 5), proj_cap: max(1, data_get(_c, "projectiles_cap", 256)),
            fx_cap: max(1, data_get(_c, "effects_cap", 256)), part_cap: max(1, data_get(_c, "particles_cap", 1500)), budget_ms: data_get(_c, "budget_ms", 1.0),
            shape_s: data_get(_c, "debug_shape_s", 0.5),
            hs_normal: data_get(_hs, "normal", 3), hs_heavy: data_get(_hs, "heavy", 5), hs_slam: data_get(_hs, "slam", 6),
            poise_hero: data_get(_po, "hero", 30), poise_def: data_get(_po, "default", 20), stagger_s: data_get(_po, "stagger_s", 0.4),
            poise_regen: data_get(_po, "regen", 10), poise_delay: data_get(_po, "regen_delay_s", 2), windup_mult: max(1, data_get(_po, "windup_mult", 2)),
            xp_player: data_get(_xs, "player", 1.0), xp_minion: data_get(_xs, "minion", 0.5),
            num_cap: clamp(data_get(_nu, "cap", 64), 1, 256), num_rise: data_get(_nu, "rise_px", 24), num_life: max(0.05, data_get(_nu, "life_s", 0.7)),
            num_fade: data_get(_nu, "fade_s", 0.25), num_merge: data_get(_nu, "merge_s", 1.0),
            shake_scale: data_get(_sh, "scale", 1.0), shake_max: data_get(_sh, "max", 0.6),
            noise_hit: data_get(_no, "hit", 160), noise_impact: data_get(_no, "impact", 120), noise_death: data_get(_no, "death", 240),
            aa_strength: clamp(data_get(_aa, "strength", 1.0), 0, 1), aa_cone: data_get(_aa, "cone_deg", 20), aa_bias: data_get(_aa, "bias_deg", 15),
            aa_reach: data_get(_aa, "reach_mult", 1.5),
            weapon_base: data_get(_he, "weapon_base", 5), weapon_per_level: data_get(_he, "per_level", 0.16),
            combo: data_get(_he, "combo", ["hero_staff_1", "hero_staff_2", "hero_staff_3"]), buffer_s: data_get(_he, "buffer_s", 0.2),
            chain_reset_s: data_get(_he, "chain_reset_s", 0.5), hero_move_mult: data_get(_he, "move_mult", 0.35)
        },
        type_names: ["physical", "fire", "frost", "shock", "poison", "necrotic", "holy"],
        type_ix: {}, type_col: array_create(COMBAT_TYPES, c_white), col_heal: c_lime, col_immune: c_gray,
        resist_ix: array_create(COMBAT_TYPES, -1), dmg_ix: array_create(COMBAT_TYPES, -1), ix_armor: -1, ix_crit: -1, ix_crit_mult: -1, ix_phys: -1, ix_spell: -1,
        ix_sr: -1, ix_kbr: -1, ix_atk_speed: -1, stats_gen: -1,
        attacks: {}, statuses: {}, st_ids: [], st_list: [], projs: {}, vfx: {}, vfx_status: {}, cdefs: {}, max_hit_r: 8,
        god: false, debug: false, dps_on: false, hero_dead: false,
        // reused scratch (no allocation per hit)
        S: combat__snap_new(), S_dot: combat__snap_new(), R: { amount: 0, hp: 0, absorbed: 0, crit: false, immune: false, ignored: false, killed: false, raw: 0, mit: 1 },
        q_out: array_create(64, undefined),
        dmg_p: { target_id: 0, attacker_id: 0, owner_id: 0, amount: 0, absorbed: 0, type: "", crit: false, immune: false, killed: false, dot: false, source_id: "", pos_x: 0, pos_y: 0 },
        kill_p: { victim_id: 0, def_id: "", level: 1, pos_x: 0, pos_y: 0, map_id: "", credit: { kind: "none", actor_id: -1, owner_id: -1, source_id: "" },
                  contributors: [], contributor_n: 0, spell_id: "" },
        sta_p: { actor_id: 0, status: "", stacks: 0, duration: 0, source_id: 0 },
        ste_p: { actor_id: 0, status: "", reason: "" },
        noise_p: { pos_x: 0, pos_y: 0, radius: 0, source_id: 0 },
        // corpses (temporary registry, FIFO ring; TODO(step-24))
        c_n: 0, c_head: 0,
        // stats
        hits: 0, dots: 0, kills: 0, queries: 0, upd_us: 0, upd_avg: 0, upd_max: 0, st_applied: 0, xp_awarded: 0,
        save_pending: undefined
    };
    var _C = global.__combat;
    for (var _k = 0; _k < COMBAT_CON_MAX; _k++) array_push(_C.kill_p.contributors, { actor_id: -1, kind: "none", owner_id: -1, damage: 0, share: 0 });
    for (var _t = 0; _t < COMBAT_TYPES; _t++) _C.type_ix[$ _C.type_names[_t]] = _t;
    var _cols = data_get(_c, "colours", {});
    for (var _t2 = 0; _t2 < COMBAT_TYPES; _t2++) _C.type_col[_t2] = asset_tint_colour(data_get(_cols, _C.type_names[_t2], "#ffffff"));
    _C.col_heal = asset_tint_colour(data_get(_cols, "heal", "#55ee77"));
    _C.col_immune = asset_tint_colour(data_get(_cols, "immune", "#9a9a9a"));
    combat__corpse_alloc(_C);
    _C.corpse_groups = {};
    data_register_type("attacks", "data/attacks.json", combat__validate_attack);
    data_register_type("statuses", "data/statuses.json", combat__validate_status);
    data_register_type("projectiles", "data/projectiles.json", combat__validate_projectile);
    data_register_type("vfx", "data/vfx.json", combat__validate_vfx);
    combat__build();
    actor_set_combat_hook(combat__hook_init, combat__hook_tick);
    combat_hit_init(_C);
    combat_fx_init(_C);
    save_register("combat", 1, combat__save_module, combat__load_module, combat__migrate_module, 137, ["stats"]);
    save_register_fixup("combat", combat__fixup_module);
    save_set_combat_provider(combat_in_combat);
    log_info("combat", "init: " + string(variable_struct_names_count(_C.attacks)) + " attacks, " + string(array_length(_C.st_list))
        + " statuses, " + string(variable_struct_names_count(_C.projs)) + " projectiles, " + string(variable_struct_names_count(_C.vfx)) + " vfx");
}

/// @function combat_ui_init()
/// @description After hud_init: the HUD buff row (hero statuses) and target frame (last-hit actor + its statuses).
function combat_ui_init() {
    hud_provider_set("buffs", combat__prov_buffs);
    hud_provider_set("target", combat__prov_target);
}

/// @function combat_shutdown()
function combat_shutdown() {
    if (!variable_global_exists("__combat") || global.__combat == undefined) return;
    actor_set_combat_hook(undefined, undefined);
    combat_fx_shutdown();
    combat_hit_shutdown();
    evt_off_owner(COMBAT_OWNER);
    evt_off_owner("combat_dev");
    global.__combat = undefined;
}

// =====================================================================================
// Data: validation (data_register_type) and compile
// =====================================================================================

function combat__type_ok(_t) { return is_string(_t) && array_get_index(["physical", "fire", "frost", "shock", "poison", "necrotic", "holy"], _t) >= 0; }

function combat__validate_attack(_row, _errs) {
    if (!combat__type_ok(_row[$ "type"])) array_push(_errs, data_err("type", "must be physical|fire|frost|shock|poison|necrotic|holy"));
    var _b = _row[$ "base"];
    if (!is_numeric(_b) || _b < 0) array_push(_errs, data_err("base", "number >= 0 required"));
    var _sc = _row[$ "scale"] ?? "none";
    if (_sc != "physical" && _sc != "spell" && _sc != "none") array_push(_errs, data_err("scale", "physical|spell|none"));
    var _sh = _row[$ "shape"];
    if (!is_struct(_sh)) array_push(_errs, data_err("shape", "missing object {kind, ...}"));
    else {
        var _k = _sh[$ "kind"] ?? "";
        if (_k != "arc" && _k != "rect" && _k != "circle" && _k != "projectile") array_push(_errs, data_err("shape.kind", "arc|rect|circle|projectile"));
        if (_k == "projectile" && !is_string(_row[$ "projectile"])) array_push(_errs, data_err("projectile", "projectile shape needs a projectile id"));
    }
    var _mt = _row[$ "max_targets"] ?? 1;
    if (!is_numeric(_mt) || _mt < 1 || _mt > COMBAT_HIT_MAX) array_push(_errs, data_err("max_targets", "1.." + string(COMBAT_HIT_MAX)));
    var _hs = _row[$ "hitstop"] ?? "normal";
    if (_hs != "none" && _hs != "normal" && _hs != "heavy" && _hs != "slam") array_push(_errs, data_err("hitstop", "none|normal|heavy|slam"));
    var _ff = _row[$ "friendly_fire"] ?? "hostile";
    if (_ff != "hostile" && _ff != "all") array_push(_errs, data_err("friendly_fire", "hostile|all"));
    var _soh = _row[$ "status_on_hit"] ?? [];
    if (!is_array(_soh)) array_push(_errs, data_err("status_on_hit", "array of {id, chance, duration, stacks}"));
    return _errs;
}

function combat__validate_status(_row, _errs) {
    if (!is_string(_row[$ "name_key"])) array_push(_errs, data_err("name_key", "missing string"));
    if (!is_string(_row[$ "icon"])) array_push(_errs, data_err("icon", "missing 12x12 icon key"));
    var _d = _row[$ "duration"];
    if (!is_numeric(_d) || _d <= 0) array_push(_errs, data_err("duration", "number > 0 required"));
    var _m = _row[$ "max_stacks"] ?? 1;
    if (!is_numeric(_m) || _m < 1 || _m > 99) array_push(_errs, data_err("max_stacks", "1..99"));
    var _s = _row[$ "stacking"] ?? "refresh";
    if (_s != "refresh" && _s != "extend" && _s != "stack" && _s != "independent") array_push(_errs, data_err("stacking", "refresh|extend|stack|independent"));
    var _tk = _row[$ "tick"];
    if (_tk != undefined) {
        if (!is_struct(_tk) || ((_tk[$ "kind"] ?? "") != "damage" && (_tk[$ "kind"] ?? "") != "heal")) array_push(_errs, data_err("tick.kind", "damage|heal"));
        else if (_tk.kind == "damage" && !combat__type_ok(_tk[$ "type"])) array_push(_errs, data_err("tick.type", "damage type required"));
        if (!is_numeric(_row[$ "tick_s"]) || _row.tick_s <= 0) array_push(_errs, data_err("tick_s", "a ticking status needs tick_s > 0"));
    }
    return _errs;
}

function combat__validate_projectile(_row, _errs) {
    var _f = ["speed", "radius", "lifetime"];
    for (var _i = 0; _i < 3; _i++) if (!is_numeric(_row[$ _f[_i]]) || _row[$ _f[_i]] <= 0) array_push(_errs, data_err(_f[_i], "number > 0 required"));
    if (!is_string(_row[$ "sprite"])) array_push(_errs, data_err("sprite", "animation key required"));
    return _errs;
}

function combat__validate_vfx(_row, _errs) {
    if (!is_string(_row[$ "anim"])) array_push(_errs, data_err("anim", "animation key required"));
    return _errs;
}

/// Compiles every loaded row (cross-checks status / projectile / vfx ids) and the `combat` block of actor defs.
function combat__build() {
    var _C = global.__combat;
    _C.attacks = {}; _C.statuses = {}; _C.st_ids = []; _C.st_list = []; _C.projs = {}; _C.vfx = {}; _C.vfx_status = {}; _C.cdefs = {};
    // vfx first (attacks / projectiles name them)
    var _ids = data_ids("vfx");
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _r = data_row("vfx", _ids[_i]);
        var _V = { id: _r.id, anim: array_create(4, -1), dirs: string_pos("{dir}", _r.anim) > 0, col: asset_tint_colour(_r[$ "tint"] ?? "#ffffff"),
                   scale: _r[$ "scale"] ?? 1, ox: _r[$ "offset_x"] ?? 0, oy: _r[$ "offset_y"] ?? 0, ahead: _r[$ "ahead"] ?? 0, fps_rate: 1 };
        for (var _f = 0; _f < 4; _f++) _V.anim[_f] = asset_anim(_V.dirs ? string_replace_all(_r.anim, "{dir}", actor_facing_name(_f)) : _r.anim);
        var _fps = _r[$ "fps"];
        if (is_numeric(_fps) && _fps > 0 && asset_anim_fps(_V.anim[0]) > 0) _V.fps_rate = _fps / asset_anim_fps(_V.anim[0]);
        combat__vfx_compile(_V, _r);
        _C.vfx[$ _V.id] = _V;
        if (_V.status != "") _C.vfx_status[$ _V.status] = _V;
    }
    _ids = data_ids("projectiles");
    for (var _j = 0; _j < array_length(_ids); _j++) {
        var _p = data_row("projectiles", _ids[_j]);
        _C.projs[$ _p.id] = { id: _p.id, speed: _p.speed, radius: _p.radius, life: _p.lifetime, pierce: max(0, _p[$ "pierce"] ?? 0),
                              homing: max(0, _p[$ "homing"] ?? 0), anim: asset_anim(_p.sprite), impact: combat__vfx_ref(_p[$ "impact_vfx"] ?? "", "projectiles", _p.id),
                              trail: combat__vfx_ref(_p[$ "trail"] ?? "", "projectiles", _p.id), rotate: _p[$ "rotate"] ?? false };
    }
    // statuses (ids sorted: stable indices for saves / tests)
    _ids = data_ids("statuses");
    array_sort(_ids, true);
    for (var _s = 0; _s < array_length(_ids); _s++) {
        var _sr = data_row("statuses", _ids[_s]);
        var _tk = _sr[$ "tick"];
        var _st = _sr[$ "stacking"] ?? "refresh";
        var _S = {
            id: _sr.id, ix: _s, name_key: _sr.name_key, icon_key: _sr.icon, icon: asset_frame(_sr.icon), debuff: _sr[$ "debuff"] ?? true,
            dur: _sr.duration, max: max(1, _sr[$ "max_stacks"] ?? 1),
            mode: (_st == "extend") ? 1 : ((_st == "stack") ? 2 : ((_st == "independent") ? 3 : 0)),
            tick_s: _sr[$ "tick_s"] ?? 0, tick_kind: 0, tick_type: 0, tick_amt: 0, tick_per: false,
            mods: [], ctl: 0, immune_tags: _sr[$ "immunity_tags"] ?? [], dr: _sr[$ "diminishing"] ?? false,
            taken: _sr[$ "dmg_taken"] ?? 0, dealt: _sr[$ "dmg_dealt"] ?? 0, absorb: _sr[$ "absorb"] ?? 0, decay: _sr[$ "decay_s"] ?? 0,
            charm: _sr[$ "charm"] ?? false, break_hit: _sr[$ "break_hit"] ?? 0,
            src: "status:" + _sr.id, tint: asset_tint_colour(_sr[$ "tint"] ?? "#ffffff")
        };
        if (is_struct(_tk)) {
            _S.tick_kind = (_tk.kind == "heal") ? 2 : 1;
            _S.tick_type = _C.type_ix[$ _tk[$ "type"] ?? "physical"] ?? 0;
            _S.tick_amt = _tk[$ "amount"] ?? 0;
            _S.tick_per = _tk[$ "per_stack"] ?? false;
        } else _S.tick_s = 0;
        var _ml = _sr[$ "stat_mods"] ?? [];
        for (var _m = 0; _m < array_length(_ml); _m++) {
            var _md = _ml[_m];
            if (!is_struct(_md) || stats_index(_md[$ "stat"] ?? "") < 0) { log_error("combat", "data/statuses.json :: " + _sr.id + " :: stat_mods :: unknown stat '" + string(_md[$ "stat"]) + "'"); continue; }
            array_push(_S.mods, { stat: _md.stat, op: _md[$ "op"] ?? "add", value: _md[$ "value"] ?? 0, per_stack: _md[$ "per_stack"] ?? false });
        }
        var _cl = _sr[$ "control"] ?? [];
        for (var _c2 = 0; _c2 < array_length(_cl); _c2++) {
            switch (_cl[_c2]) {
                case "root": _S.ctl |= ACTOR_F_ROOTED; break;
                case "stun": _S.ctl |= ACTOR_F_STUNNED; break;
                case "fear": _S.ctl |= ACTOR_F_FEARED; break;
                default: log_error("combat", "data/statuses.json :: " + _sr.id + " :: control :: unknown flag '" + string(_cl[_c2]) + "' (root|stun|fear)");
            }
        }
        _C.statuses[$ _S.id] = _S;
        array_push(_C.st_ids, _S.id);
        array_push(_C.st_list, _S);
    }
    // attacks
    _ids = data_ids("attacks");
    for (var _a = 0; _a < array_length(_ids); _a++) {
        var _ar = data_row("attacks", _ids[_a]);
        var _sh = _ar.shape;
        var _kn = _sh.kind;
        var _A = {
            id: _ar.id, type: _C.type_ix[$ _ar.type] ?? 0, base: _ar.base, mult: _ar[$ "mult"] ?? 1,
            hero_weapon: (_ar[$ "base_from"] ?? "") == "hero_weapon", scale: (_ar[$ "scale"] ?? "none"),
            shape: (_kn == "arc") ? CombatShape.ARC : ((_kn == "rect") ? CombatShape.RECT : ((_kn == "circle") ? CombatShape.CIRCLE : CombatShape.PROJECTILE)),
            range: _sh[$ "range"] ?? 24, angle: _sh[$ "angle"] ?? 90, width: _sh[$ "width"] ?? 12, radius: _sh[$ "radius"] ?? 16, offset: _sh[$ "offset"] ?? 0,
            clip: _ar[$ "clip"] ?? "", window_s: _ar[$ "window_s"] ?? 0.15, telegraph: _ar[$ "telegraph_s"] ?? 0, cooldown: _ar[$ "cooldown_s"] ?? 0,
            max_targets: clamp(_ar[$ "max_targets"] ?? 1, 1, COMBAT_HIT_MAX), kb: _ar[$ "knockback"] ?? 0, poise: _ar[$ "poise_damage"] ?? 0,
            hs: combat__hitstop_frames(_ar[$ "hitstop"] ?? "normal"), crit: _ar[$ "crit"] ?? true, ff: ((_ar[$ "friendly_fire"] ?? "hostile") == "all"),
            vfx: combat__vfx_ref(_ar[$ "vfx"] ?? "", "attacks", _ar.id), impact: combat__vfx_ref(_ar[$ "impact_vfx"] ?? "", "attacks", _ar.id),
            shake: _ar[$ "shake"] ?? 0, proj: undefined, soh: [],
            ai_weight: _ar[$ "ai_weight"] ?? 1, ai_min_range: _ar[$ "ai_min_range"] ?? 0, hp_below: _ar[$ "hp_below"] ?? 1     // Step 21
        };
        if (_A.shape == CombatShape.PROJECTILE) {
            _A.proj = _C.projs[$ _ar[$ "projectile"] ?? ""];
            if (_A.proj == undefined) { log_error("combat", "data/attacks.json :: " + _ar.id + " :: projectile :: unknown projectile '" + string(_ar[$ "projectile"]) + "'"); continue; }
        }
        var _soh = _ar[$ "status_on_hit"] ?? [];
        for (var _o = 0; _o < array_length(_soh); _o++) {
            var _e = _soh[_o];
            var _sd = is_struct(_e) ? _C.statuses[$ _e[$ "id"] ?? ""] : undefined;
            if (_sd == undefined) { log_error("combat", "data/attacks.json :: " + _ar.id + " :: status_on_hit :: unknown status"); continue; }
            array_push(_A.soh, { sd: _sd, chance: _e[$ "chance"] ?? 1, dur: _e[$ "duration"] ?? -1, stacks: _e[$ "stacks"] ?? 1 });
        }
        _C.attacks[$ _A.id] = _A;
    }
    // actor defs: the `combat` block (armor / resists / immunities / tags / poise / training / ichor / attack)
    var _dids = actor_def_ids();
    _C.max_hit_r = 8;
    for (var _d = 0; _d < array_length(_dids); _d++) {
        var _D = actor_def(_dids[_d]);
        var _cb = is_struct(_D.combat_row) ? _D.combat_row : {};          // Step 20: also creature defs
        var _I = { armor: _cb[$ "armor"] ?? 0, resist: array_create(COMBAT_TYPES, 0), immune: array_create(COMBAT_TYPES, false),
                   tags: _cb[$ "tags"] ?? [], poise: _cb[$ "poise"] ?? ((_D.kind == ActorKind.PLAYER) ? _C.cfg.poise_hero : _C.cfg.poise_def),
                   super_armor: _cb[$ "super_armor"] ?? false, training: _cb[$ "training"] ?? false,
                   ichor: combat__vfx_ref("puff_" + string(_cb[$ "ichor"] ?? "ichor"), "actor_defs", _D.id),
                   attack: _cb[$ "attack"] ?? "", aggro: _cb[$ "aggro_px"] ?? 48 };
        var _rs = _cb[$ "resists"];
        if (is_struct(_rs)) for (var _t = 0; _t < COMBAT_TYPES; _t++) _I.resist[_t] = _rs[$ _C.type_names[_t]] ?? 0;
        var _im = _cb[$ "immune"] ?? [];
        for (var _u = 0; _u < array_length(_im); _u++) { var _ti = _C.type_ix[$ _im[_u]]; if (_ti != undefined) _I.immune[_ti] = true; }
        if (_I.attack != "" && _C.attacks[$ _I.attack] == undefined) log_error("combat", "data/actor_defs.json :: " + _D.id + " :: combat.attack :: unknown attack '" + _I.attack + "'");
        _C.cdefs[$ _D.id] = _I;
        _C.max_hit_r = max(_C.max_hit_r, _D.hit_radius);
    }
    combat__stats_indices();
}

function combat__vfx_ref(_id, _file, _row) {
    if (_id == "") return undefined;
    var _V = global.__combat.vfx[$ _id];
    if (_V == undefined) log_warn("combat", "data/" + _file + ".json :: " + _row + " :: vfx :: unknown vfx '" + _id + "' (data/vfx.json)");
    return _V;
}

function combat__hitstop_frames(_name) {
    var _c = global.__combat.cfg;
    switch (_name) { case "none": return 0; case "heavy": return _c.hs_heavy; case "slam": return _c.hs_slam; }
    return _c.hs_normal;
}

/// Caches the stats indices the pipeline reads (re-read when the stats registry is rebuilt).
function combat__stats_indices() {
    var _C = global.__combat;
    _C.ix_armor = stats_index("armor"); _C.ix_crit = stats_index("crit_chance"); _C.ix_crit_mult = stats_index("crit_mult");
    _C.ix_phys = stats_index("phys_dmg_mult"); _C.ix_spell = stats_index("spell_dmg_mult"); _C.ix_sr = stats_index("status_resist");
    _C.ix_kbr = stats_index("knockback_resist"); _C.ix_atk_speed = stats_index("attack_speed_mult");
    for (var _t = 0; _t < COMBAT_TYPES; _t++) {
        _C.resist_ix[_t] = stats_index("resist_" + _C.type_names[_t]);
        _C.dmg_ix[_t] = (_t == 0) ? -1 : stats_index("dmg_" + _C.type_names[_t] + "_mult");     // physical uses phys_dmg_mult
    }
    _C.stats_gen = stats_registry().gen;
}

/// @function combat_attack(id)
/// @returns {Struct|Undefined} Compiled attack (read only)
function combat_attack(_id) { return global.__combat.attacks[$ _id]; }

/// @function combat_status_def(id)
/// @returns {Struct|Undefined} Compiled status (read only)
function combat_status_def(_id) { return global.__combat.statuses[$ _id]; }

/// @function combat_type_index(name)
/// @returns {Real} 0..6, -1 unknown
function combat_type_index(_n) { return global.__combat.type_ix[$ _n] ?? -1; }

/// @function combat_type_name(ix)
/// @returns {String}
function combat_type_name(_t) { return (_t >= 0 && _t < COMBAT_TYPES) ? global.__combat.type_names[_t] : "?"; }

/// @function combat_cdef(def_id)
/// @returns {Struct} The compiled `combat` block of an actor def (defaults when the def has none)
function combat_cdef(_id) {
    var _I = global.__combat.cdefs[$ _id];
    if (_I == undefined) {
        _I = { armor: 0, resist: array_create(COMBAT_TYPES, 0), immune: array_create(COMBAT_TYPES, false), tags: [], poise: global.__combat.cfg.poise_def,
               super_armor: false, training: false, ichor: undefined, attack: "", aggro: 48 };
        global.__combat.cdefs[$ _id] = _I;
    }
    return _I;
}

// =====================================================================================
// Combat component (actor.cb): created once per pooled Actor, reset on every (re)initialisation
// =====================================================================================

function combat__cb_new() {
    return {
        I: undefined,
        // status instances (parallel fixed arrays, COMBAT_ST_MAX)
        n: 0, sd: array_create(COMBAT_ST_MAX, undefined), rem: array_create(COMBAT_ST_MAX, 0), stk: array_create(COMBAT_ST_MAX, 0),
        dur: array_create(COMBAT_ST_MAX, 1), acc: array_create(COMBAT_ST_MAX, 0), src: array_create(COMBAT_ST_MAX, -1),
        ck: array_create(COMBAT_ST_MAX, 0), ow: array_create(COMBAT_ST_MAX, -1), pool: array_create(COMBAT_ST_MAX, 0),
        ctl: 0, taken: 0, dealt: 0,
        // poise / stagger / stun diminishing
        poise: 20, poise_max: 20, poise_t: 99, stagger_t: 0, dr_n: 0, dr_t: 99,
        // swing in progress
        sw: undefined, sw_range: -1, sw_fired: false, sw_t: 0, sw_ang: 0, sw_face: 0, sw_hit_t: 0, sw_end_t: 0, sw_timed: false,
        sw_hit: array_create(COMBAT_HIT_MAX, -1), sw_hn: 0,
        // kill credit
        last_kind: CombatCredit.NONE, last_aid: -1, last_owner: -1, last_src: "",
        con_aid: array_create(COMBAT_CON_MAX, -1), con_kind: array_create(COMBAT_CON_MAX, 0), con_owner: array_create(COMBAT_CON_MAX, -1),
        con_dmg: array_create(COMBAT_CON_MAX, 0), con_n: 0, dmg_total: 0,
        // misc
        idle_t: 0, owner_id: -1, ai_cd: 0, base_ovr: -1, dot_t: -1, dot_amt: 0, dot_type: 0, in_combat_t: 99
    };
}

/// Actor hook init (actor__reinit): fresh combat state for the def.
function combat__hook_init(_a, _D) {
    var _C = global.__combat;
    if (_a.cb == undefined) _a.cb = combat__cb_new();
    var _B = _a.cb;
    _B.I = combat_cdef(_D.id);
    _B.n = 0;
    for (var _i = 0; _i < COMBAT_ST_MAX; _i++) _B.sd[_i] = undefined;
    _B.ctl = 0; _B.taken = 0; _B.dealt = 0;
    _B.poise_max = _B.I.poise; _B.poise = _B.poise_max; _B.poise_t = 99; _B.stagger_t = 0; _B.dr_n = 0; _B.dr_t = 99;
    _B.sw = undefined; _B.sw_fired = false; _B.sw_t = 0; _B.sw_hn = 0; _B.sw_timed = false;
    _B.last_kind = CombatCredit.NONE; _B.last_aid = -1; _B.last_owner = -1; _B.last_src = "";
    _B.con_n = 0; _B.dmg_total = 0;
    _B.idle_t = 0; _B.owner_id = -1; _B.ai_cd = 0; _B.base_ovr = -1; _B.dot_t = -1; _B.dot_amt = 0; _B.in_combat_t = 99;
    if (_D.kind == ActorKind.PLAYER) _C.hero_dead = false;
}

/// Actor hook tick (Actor.tick_detailed, before the brain): poise regen, stagger, statuses, training restore, swing
/// timing, DoT number windows. No allocation.
function combat__hook_tick(_a, _steps) {
    var _B = _a.cb;
    if (_B == undefined) return;
    var _C = global.__combat;
    var _dt = _steps * DT;
    _B.in_combat_t += _dt;
    // DoT number window (merge per actor per second)
    if (_B.dot_t >= 0) {
        _B.dot_t += _dt;
        if (_B.dot_t >= _C.cfg.num_merge) {
            if (_B.dot_amt > 0) combat_fx_number(_a, _B.dot_amt, _B.dot_type, false, 0);
            _B.dot_t = -1;
            _B.dot_amt = 0;
        }
    }
    if (!_a.alive) return;
    // poise regen after the delay; stagger timer
    _B.poise_t += _dt;
    if (_B.poise_t >= _C.cfg.poise_delay && _B.poise < _B.poise_max) _B.poise = min(_B.poise_max, _B.poise + _C.cfg.poise_regen * _dt);
    if (_B.stagger_t > 0) {
        _B.stagger_t -= _dt;
        if (_B.stagger_t <= 0.000001) {
            _B.stagger_t = 0;
            _B.poise = _B.poise_max;
            if (_a.state == ActorState.HURT) actor_set_state(_a, ActorState.IDLE);
        }
    }
    _B.dr_t += _dt;
    // statuses (ticks, expiry, decay)
    if (_B.n > 0) combat_status_tick(_a, _B, _dt);
    if (!_a.alive) return;
    // control flags owned by combat: statuses + stagger
    var _f = _B.ctl | ((_B.stagger_t > 0) ? ACTOR_F_STUNNED : 0);
    _a.flags = (_a.flags & ~(ACTOR_F_ROOTED | ACTOR_F_STUNNED | ACTOR_F_FEARED)) | _f;
    // training dummy: back to full after combat.training_restore_s without damage
    if (_B.I.training) {
        _B.idle_t += _dt;
        if (_B.idle_t >= _C.cfg.restore_s && actor_get_hp(_a) < actor_get_hp_max(_a)) stats_heal_full(_a);
    }
    // swing timing (animation hit event or timed window; end of the clip / recovery)
    if (_B.sw != undefined) combat_swing_tick(_a, _B, _dt);
}

// =====================================================================================
// Snapshot (attacker stats captured at fire time) and the pure formula
// =====================================================================================

function combat__snap_new() {
    return { att: -1, kind: CombatCredit.NONE, owner: -1, src: "", type: 0, base: 0, scale: 1, crit_ch: 0, crit_mult: 1.5, crit_ok: false,
             dealt: 0, kb: 0, poise: 0, hs: 0, soh: [], fac: "", ff: false, ox: 0, oy: 0, ang: 0, shake: 0, impact: undefined,
             dot: false, map: "", hero: false, floor_frac: 0 };
}

/// @function combat_credit_kind_of(actor)
/// @returns {Real} CombatCredit of a damage dealer (player / minion / npc for every other actor kind; none = undefined)
function combat_credit_kind_of(_a) {
    if (_a == undefined) return CombatCredit.NONE;
    if (_a.kind == ActorKind.PLAYER) return CombatCredit.PLAYER;
    if (_a.kind == ActorKind.MINION) return CombatCredit.MINION;
    return CombatCredit.NPC;
}

/// @function combat_credit_name(kind)
/// @returns {String}
function combat_credit_name(_k) {
    static _n = ["none", "player", "minion", "npc", "environment"];
    return (_k >= 0 && _k < 5) ? _n[_k] : "none";
}

/// @function combat_credit_from_name(name)
/// @returns {Real}
function combat_credit_from_name(_s) {
    for (var _k = 0; _k < 5; _k++) if (combat_credit_name(_k) == _s) return _k;
    return CombatCredit.NONE;
}

/// @function combat_hero_base(hero)
/// @description Damage base of a primary hit. Unarmed: weapon_base x (1 + per_level x (level - 1)) (Step 19). With a
///              main-hand weapon (Step 33): unarmed / weapon speed + the middle of the weapon's resolved damage, so a
///              fast weapon hits softer and every weapon beats bare hands.
/// @returns {Real}
function combat_hero_base(_a) {
    var _c = global.__combat.cfg;
    var _b = _c.weapon_base * (1 + _c.weapon_per_level * (stats_level(_a) - 1));
    var _w = equip_weapon_for(_a);
    if (_w != undefined) _b = _b / _w.speed + (_w.damage_min + _w.damage_max) * 0.5;
    return _b;
}

/// @function combat_snapshot(S, attacker, attack, [base_override], [type_override])
/// @description Fills a snapshot from the attacker (undefined = environment) and an attack: credit, damage base x mult
///              (hero primary: combat_hero_base and the weapon's damage type), scale stat, crit chance / multiplier,
///              the attacker's weakness, knockback / poise / hit-stop / statuses / faction. Taken at the hit-frame
///              (melee) or at launch (projectiles): later stat changes do not alter a shot in flight.
/// @returns {Struct}
function combat_snapshot(_S, _att, _A, _base = -1, _type = -1) {
    var _C = global.__combat;
    if (_C.stats_gen != stats_registry().gen) combat__stats_indices();
    _S.att = (_att != undefined) ? _att.aid : -1;
    _S.kind = (_att != undefined) ? combat_credit_kind_of(_att) : CombatCredit.ENVIRONMENT;
    _S.owner = (_att != undefined && _att.cb != undefined) ? _att.cb.owner_id : -1;
    if (_S.kind == CombatCredit.MINION && _S.owner < 0) _S.owner = actor_player_aid();
    _S.src = _A.id;
    _S.type = (_type >= 0) ? _type : _A.type;
    var _b = (_base >= 0) ? _base : _A.base;
    var _scale_kind = _A.scale;
    if (_A.hero_weapon && _att != undefined) {
        if (_base < 0) _b = combat_hero_base(_att);
        var _w = equip_weapon_for(_att);
        if (_w != undefined) {
            if (_type < 0) _S.type = max(0, combat_type_index(_w.damage_type));
            if (_S.type != 0) _scale_kind = "spell";
        }
    }
    _S.base = _b * _A.mult;
    _S.scale = 1;
    if (_att != undefined) {
        if (_scale_kind == "physical" && _C.ix_phys >= 0) _S.scale = stats_val(_att, _C.ix_phys);
        else if (_scale_kind == "spell" && _C.ix_spell >= 0) _S.scale = stats_val(_att, _C.ix_spell);
    }
    _S.crit_ok = _A.crit;
    _S.crit_ch = (_att != undefined && _C.ix_crit >= 0) ? stats_val(_att, _C.ix_crit) : 0;
    _S.crit_mult = (_att != undefined && _C.ix_crit_mult >= 0) ? stats_val(_att, _C.ix_crit_mult) : 1.5;
    _S.dealt = (_att != undefined && _att.cb != undefined) ? _att.cb.dealt : 0;
    _S.kb = _A.kb; _S.poise = _A.poise; _S.hs = _A.hs; _S.soh = _A.soh; _S.ff = _A.ff && _S.kind != CombatCredit.MINION; _S.shake = _A.shake; _S.impact = _A.impact;
    _S.fac = (_att != undefined) ? actor_faction_of(_att) : "";
    _S.ox = (_att != undefined) ? _att.pos_x : 0;
    _S.oy = (_att != undefined) ? _att.pos_y : 0;
    _S.ang = (_att != undefined) ? _att.aim_angle : 0;
    _S.map = (_att != undefined) ? _att.map_id : "";
    _S.hero = (_att != undefined && _att.kind == ActorKind.PLAYER);
    _S.dot = false;
    return _S;
}

/// @function combat_status_chance(base, status_resist)
/// @description Chance of a status on hit: base x (1 - status_resist), the resist capped at combat.status_resist_cap
///              (80 %). Pure.
/// @returns {Real}
function combat_status_chance(_base, _sr) {
    return _base * (1 - min(global.__combat.cfg.sr_cap, max(0, _sr)));
}

/// @function combat_mitigation(x)
/// @description 100 / (100 + x) with x clamped to >= mitigation_min_x (-50: at most x2). Pure.
/// @returns {Real}
function combat_mitigation(_x) {
    var _c = global.__combat.cfg;
    var _xx = max(_x, _c.mit_min);
    return _c.mit_k / (_c.mit_k + _xx);
}

/// @function combat_formula(base, scale_mult, variance, crit, vulnerability, weakness, x)
/// @description The resolution formula, computed in reals and rounded once (half up), min 1:
///              max(1, round_half_up(base x scale x variance x crit x (1 + vuln) x (1 - weak) x mitigation(x))). Pure.
/// @returns {Real}
function combat_formula(_base, _scale, _var, _crit, _vuln, _weak, _x) {
    var _raw = _base * _scale * _var * _crit * (1 + _vuln) * (1 - _weak) * combat_mitigation(_x);
    return max(1, floor(_raw + 0.5));
}

/// @function combat_resolve(S, target, R)
/// @description Pure resolution (no state change except the `combat` stream draws): immunity, variance + crit per
///              target (two draws always, in that order; none for DoT), vulnerability / weakness, armor or resist.
///              Writes R.amount (0 = immune), R.crit, R.immune, R.raw, R.mit.
/// @returns {Struct} R
function combat_resolve(_S, _t, _R) {
    var _C = global.__combat;
    var _I = (_t.cb != undefined) ? _t.cb.I : combat_cdef(_t.def_id);
    var _var = 1, _cm = 1;
    _R.crit = false;
    if (!_S.dot) {
        var _r = global.rng.combat;
        _var = 1 + rng_range(_r, -_C.cfg.variance, _C.cfg.variance);
        var _roll = rng_real01(_r);
        if (_S.crit_ok && _roll < _S.crit_ch) { _R.crit = true; _cm = _S.crit_mult; }
    }
    _R.immune = _I.immune[_S.type];
    if (_R.immune) { _R.amount = 0; _R.raw = 0; _R.mit = 0; return _R; }
    var _vuln = (_t.cb != undefined) ? max(-0.9, _t.cb.taken) : 0;
    var _weak = clamp(-_S.dealt, 0, 0.9);
    var _x = ((_S.type == 0) ? ((_C.ix_armor >= 0) ? stats_val(_t, _C.ix_armor) : 0) + _I.armor
                             : ((_C.resist_ix[_S.type] >= 0) ? stats_val(_t, _C.resist_ix[_S.type]) : 0) + _I.resist[_S.type]);
    _R.mit = combat_mitigation(_x);
    _R.raw = _S.base * _S.scale * _var * _cm * (1 + _vuln) * (1 - _weak) * _R.mit;
    if (_S.hero && !_S.dot && _C.dmg_ix[_S.type] >= 0) {           // Step 33: the hero's "+x% fire damage" stats
        var _att = actor_get(_S.att);
        if (_att != undefined) _R.raw *= stats_val(_att, _C.dmg_ix[_S.type]);
    }
    _R.amount = max(1, floor(_R.raw + 0.5));
    return _R;
}

// =====================================================================================
// Application (the only path that removes hp through combat)
// =====================================================================================

/// @function combat_deal(S, target)
/// @description Resolves and applies one hit (S.dot = a status tick): skips destroyed / dead targets, targets with
///              i-frames (hits only: nothing at all happens), the hero in god mode; shields absorb after mitigation,
///              the rest goes through stats_damage (a training dummy stays >= 1 hp); kill credit; the hero gets
///              combat.hero_iframes_s after a hit that hurt; statuses on hit (chance x (1 - status_resist, cap 80 %)),
///              knockback, poise, hit-stop, shake, numbers, VFX, noise; `actor_damaged`; death at hp <= 0.
/// @returns {Struct} R (shared; read at once): amount, hp (removed), absorbed, crit, immune, ignored, killed
function combat_deal(_S, _t) {
    var _C = global.__combat;
    var _R = _C.R;
    _R.amount = 0; _R.hp = 0; _R.absorbed = 0; _R.crit = false; _R.immune = false; _R.killed = false; _R.ignored = true;
    if (_t == undefined || _t.pending || !_t.alive || _t.cb == undefined) return _R;
    if (!_S.dot && actor_is_invuln(_t)) return _R;                       // i-frames: the hit is ignored entirely
    if (_C.god && _t.kind == ActorKind.PLAYER) return _R;
    _R.ignored = false;
    var _B = _t.cb;
    combat_resolve(_S, _t, _R);
    var _amt = _R.amount;
    // shields absorb after mitigation; the remainder hits hp
    if (_amt > 0 && _B.n > 0) _amt = combat_status_absorb(_t, _B, _amt, _R);
    if (_amt > 0) {
        if (_B.I.training || (_t.kind == ActorKind.PLAYER && cut_hero_unkillable())) _amt = min(_amt, max(0, actor_get_hp(_t) - 1));     // never dies (Step 37: scene)
        if (_t.kind == ActorKind.NPC && ai_npc_spared(_t, _S.att)) _amt = min(_amt, max(0, actor_get_hp(_t) - 1));     // Step 47: downed, not dead
        if (_t.kind == ActorKind.NPC) _amt = npc_death_blow(_t, _amt);     // Step 48: essential people
        if (_S.floor_frac > 0) _amt = combat_nonlethal_amount(actor_get_hp(_t), actor_get_hp_max(_t), _amt, _S.floor_frac);   // Step 40: non-lethal
        _R.hp = stats_damage(_t, _amt);
    }
    _B.idle_t = 0;
    _B.in_combat_t = 0;
    var _hero_t = (_t.kind == ActorKind.PLAYER);
    if (_S.kind == CombatCredit.PLAYER) { var _ha = actor_get(_S.att); if (_ha != undefined && _ha.cb != undefined) _ha.cb.in_combat_t = 0; }
    // kill credit (last dealer + contributors with damage shares)
    if (_R.amount > 0 && _S.kind != CombatCredit.NONE) combat__credit_add(_B, _S, _R.hp + _R.absorbed);
    if (!_S.dot) {
        _C.hits += 1;
        if (_hero_t && _R.hp > 0) actor_set_invuln(_t, _C.cfg.hero_iframes);
        if (!_R.immune) {
            // statuses on hit
            var _n = array_length(_S.soh);
            if (_n > 0) {
                var _sr = (_C.ix_sr >= 0) ? stats_val(_t, _C.ix_sr) : 0;
                for (var _i = 0; _i < _n; _i++) {
                    var _e = _S.soh[_i];
                    if (rng_real01(global.rng.combat) < combat_status_chance(_e.chance, _sr))
                        combat_status_apply(_t, _e.sd.id, _e.dur, _e.stacks, _S.att, _S.kind, _S.owner);
                }
            }
            combat_hit_feel(_S, _t, _R);            // knockback, poise, hit-stop, shake (scr_combat_hit)
        }
        if (_S.impact != undefined) combat_fx_spawn(_S.impact, _t.pos_x, _t.pos_y, _S.ang, _t.map_id);
        if (!_R.immune && _B.I.ichor != undefined) combat_fx_spawn(_B.I.ichor, _t.pos_x, _t.pos_y, _S.ang, _t.map_id);
        combat_noise(_t.pos_x, _t.pos_y, _C.cfg.noise_hit, _S.att);
        combat_fx_number(_t, _R.immune ? 0 : _R.amount, _S.type, _R.crit, _R.immune ? 1 : 0);
        if (_S.kind == CombatCredit.PLAYER && _t.map_id == actor_current_map_id()) hud_target_set(_t.aid);   // target frame = last-hit actor
    } else {
        _C.dots += 1;
        if (_B.dot_t < 0) { combat_fx_number(_t, _R.amount, _S.type, false, 0); _B.dot_t = 0; _B.dot_amt = 0; _B.dot_type = _S.type; }
        else _B.dot_amt += _R.amount;
    }
    if ((_S.kind == CombatCredit.PLAYER || _S.kind == CombatCredit.MINION) && _t.map_id == actor_current_map_id()) combat_fx_dps_add(_R.hp + _R.absorbed, _R.crit, _S.dot);
    var _dead = combat__dead_check(_t);
    _R.killed = _dead;
    var _p = _C.dmg_p;
    _p.target_id = _t.aid; _p.attacker_id = _S.att; _p.owner_id = _S.owner; _p.amount = _R.hp; _p.absorbed = _R.absorbed;
    _p.type = _C.type_names[_S.type]; _p.crit = _R.crit; _p.immune = _R.immune; _p.killed = _dead; _p.dot = _S.dot;
    _p.source_id = _S.src; _p.pos_x = _t.pos_x; _p.pos_y = _t.pos_y;
    evt_emit("actor_damaged", _p);
    if (_dead) combat__die(_t);
    return _R;
}

/// @function combat_nonlethal_amount(hp, hp_max, amount, floor_frac)
/// @description Step 40: how much of a hit lands when the target may not fall below floor_frac of its maximum. Pure.
/// @returns {Real}
function combat_nonlethal_amount(_hp, _max, _amt, _floor) {
    return max(0, min(_amt, _hp - ceil(_max * _floor)));
}

function combat__dead_check(_t) {
    return _t.alive && !_t.cb.I.training && actor_get_hp(_t) <= 0;
}

/// @function combat_heal(target, amount)
/// @description Healing through the stats record (regen ticks): green number, no events beyond the number.
/// @returns {Real} hp restored
function combat_heal(_t, _amt) {
    if (_t == undefined || !_t.alive || _amt <= 0) return 0;
    var _h = stats_heal(_t, _amt);
    if (_h > 0) combat_fx_number(_t, _h, -1, false, 2);
    return _h;
}

/// Records a damage dealer on the victim: last dealer + up to COMBAT_CON_MAX contributors (smallest replaced).
function combat__credit_add(_B, _S, _amt) {
    _B.last_kind = _S.kind; _B.last_aid = _S.att; _B.last_owner = _S.owner; _B.last_src = _S.src;
    _B.dmg_total += _amt;
    var _key = _S.att;
    for (var _i = 0; _i < _B.con_n; _i++) {
        if (_B.con_aid[_i] == _key && _B.con_kind[_i] == _S.kind) { _B.con_dmg[_i] += _amt; return; }
    }
    if (_B.con_n < COMBAT_CON_MAX) {
        var _j = _B.con_n;
        _B.con_aid[_j] = _key; _B.con_kind[_j] = _S.kind; _B.con_owner[_j] = _S.owner; _B.con_dmg[_j] = _amt;
        _B.con_n += 1;
        return;
    }
    var _m = 0;
    for (var _k = 1; _k < COMBAT_CON_MAX; _k++) if (_B.con_dmg[_k] < _B.con_dmg[_m]) _m = _k;
    if (_amt > _B.con_dmg[_m]) { _B.con_aid[_m] = _key; _B.con_kind[_m] = _S.kind; _B.con_owner[_m] = _S.owner; _B.con_dmg[_m] = _amt; }
}

/// @function combat_xp_recipient(credit_kind, actor_id, owner_id, hero_aid)
/// @description Pure kill-XP rule: the hero's own kill -> [hero, xp_share.player (1.0)]; a minion kill whose owner is
///              the hero -> [hero, xp_share.minion (0.5)]; NPC / environment / none -> [-1, 0].
/// @returns {Array} [recipient aid or -1, share]
function combat_xp_recipient(_kind, _aid, _owner, _hero) {
    var _c = global.__combat.cfg;
    if (_hero < 0) return [-1, 0];
    if (_kind == CombatCredit.PLAYER && _aid == _hero) return [_hero, _c.xp_player];
    if (_kind == CombatCredit.MINION && _owner == _hero) return [_hero, _c.xp_minion];
    return [-1, 0];
}

/// Death: actor_kill (actor_died, death clip; the hero stays on its last frame) -> corpse record -> loot hook -> kill
/// XP -> actor_killed {victim_id, def_id, level, pos_x, pos_y, map_id, credit {kind, actor_id, owner_id, source_id},
/// contributors [{actor_id, kind, owner_id, damage, share}] (contributor_n valid)}.
function combat__die(_t) {
    var _C = global.__combat;
    var _B = _t.cb;
    var _lv = stats_level(_t);
    var _px = _t.pos_x, _py = _t.pos_y;
    // cancel swings / statuses' control
    combat_swing_cancel(_t);
    actor_kill(_t);
    _C.kills += 1;
    if (_t.kind == ActorKind.PLAYER) _C.hero_dead = true;
    else if (_C[$ "no_corpse"] != true) combat__corpse_add(_t, _lv);     // Step 47: the parity arena leaves none
    combat__loot_hook(_t);
    combat__award_xp(_t, _B, _lv);
    combat_fx_spawn_named("death_puff", _px, _py, 0, _t.map_id);
    combat_noise(_px, _py, _C.cfg.noise_death, _t.aid);
    // statuses end with the actor (no events: status_ended is for living actors)
    combat_status_clear(_t, false);
    var _p = _C.kill_p;
    _p.victim_id = _t.aid; _p.def_id = _t.def_id; _p.level = _lv; _p.pos_x = _px; _p.pos_y = _py; _p.map_id = _t.map_id;
    var _cr = _p.credit;
    _cr.kind = combat_credit_name(_B.last_kind); _cr.actor_id = _B.last_aid; _cr.owner_id = _B.last_owner; _cr.source_id = _B.last_src;
    _p.contributor_n = _B.con_n;
    var _tot = max(0.0001, _B.dmg_total);
    for (var _i = 0; _i < COMBAT_CON_MAX; _i++) {
        var _c = _p.contributors[_i];
        if (_i < _B.con_n) { _c.actor_id = _B.con_aid[_i]; _c.kind = combat_credit_name(_B.con_kind[_i]); _c.owner_id = _B.con_owner[_i]; _c.damage = _B.con_dmg[_i]; _c.share = _B.con_dmg[_i] / _tot; }
        else { _c.actor_id = -1; _c.kind = "none"; _c.owner_id = -1; _c.damage = 0; _c.share = 0; }
    }
    _p.spell_id = spell_exists(_B.last_src) ? _B.last_src : "";     // Step 22
    _p[$ "abstract"] = false;                                      // Step 45
    evt_emit("actor_killed", _p);
}

/// Loot hook (Step 32): the one roll of a kill; the corpse record added just before holds corpse-delivery loot.
function combat__loot_hook(_t) {
    var _C = global.__combat;
    var _uid = _C.c_next_uid - 1;
    var _i = combat_corpse_index(_uid);
    loot_on_death(_t, (_i >= 0 && _C.c_victim[_i] == _t.aid) ? _uid : -1);
}

/// Kill XP to the killer (replaces the Step 18 temporary listener): kinds of balance progression.kill_xp_kinds that
/// are hostile to the hero; hero kill 100 %, minion kill 50 % to its owner (tunable); never on the selftest map.
function combat__award_xp(_t, _B, _lv) {
    if (_t.map_id == ACTOR_SELFTEST_MAP || !stats_kill_xp_kind(_t.kind)) return;
    var _hero = actor_player_hero();
    if (_hero == undefined || !_hero.alive) return;
    var _rc = combat_xp_recipient(_B.last_kind, _B.last_aid, _B.last_owner, _hero.aid);
    if (_rc[0] < 0 || _rc[1] <= 0) return;
    if (_t.kind != ActorKind.ANIMAL && actor_relation(_hero, _t) != ActorRel.HOSTILE) return;      // hunting pays too
    // Step 25 B: the kill's XP is one pool. The hero and the summons that fought share it (legion_kill_xp); the hero
    // never gets less than a third. The old xp_share.minion factor no longer applies.
    var _mult = ((_t.def != undefined) ? _t.def.xp_mult : 1) * ((_t.kind == ActorKind.ANIMAL) ? data_bal("progression.animal_xp_mult", 0.2) : 1);
    var _pool = max(1, floor(stats_kill_xp(_lv, stats_level(_hero), _mult) + 0.5));
    var _xp = story_greymoor_xp(legion_kill_xp(_hero, _pool, _B));          // Step 42 knob
    stats_add_xp(_hero, _xp, "kill:" + _t.def_id);
    global.__combat.xp_awarded += _xp;
}

/// @function combat_noise(x, y, radius, source_id)
/// @description Emits `noise_made` {pos_x, pos_y, radius, source_id} (Step 21 hearing).
function combat_noise(_x, _y, _r, _src) {
    if (_r <= 0) return;
    var _p = global.__combat.noise_p;
    _p.pos_x = _x; _p.pos_y = _y; _p.radius = _r; _p.source_id = _src;
    evt_emit("noise_made", _p);
}

// =====================================================================================
// God mode, revive, combat flag
// =====================================================================================

/// @function combat_set_god(on)
function combat_set_god(_on) { global.__combat.god = _on; }

/// @function combat_god()
/// @returns {Bool}
function combat_god() { return global.__combat.god; }

/// @function combat_hero_dead()
/// @returns {Bool}
function combat_hero_dead() { return global.__combat.hero_dead; }

/// @function combat_revive()
/// @description Console `revive` (TODO(step-29): the death / respawn flow): the dead hero lives again at full vitals.
/// @returns {Bool}
function combat_revive() {
    var _h = actor_player_hero();
    if (_h == undefined || _h.alive) return false;
    _h.alive = true;
    actor__set_state(_h, ActorState.IDLE);
    _h.clip_ovr = -1;
    stats_heal_full(_h);
    actor_set_invuln(_h, 1);
    global.__combat.hero_dead = false;
    return true;
}

/// @function combat_kill(actor)
/// @description Step 29 (console `die`): kills an actor through the normal death path (hp to 0, corpse / loot / XP hooks,
///              `actor_died`, `actor_killed`) as if it had taken lethal damage with no credited killer.
/// @returns {Bool} True if it died
function combat_kill(_t) {
    if (_t == undefined || !_t.alive || _t.cb == undefined) return false;
    stats_damage(_t, actor_get_hp(_t) + 1);
    combat__die(_t);
    return true;
}

/// @function combat_in_combat()
/// @description save_in_combat provider: the hero dealt or took damage within the last 5 s.
/// @returns {Bool}
function combat_in_combat() {
    var _h = actor_player_hero();
    return (_h != undefined && _h.cb != undefined && _h.cb.in_combat_t < 5);
}

// =====================================================================================
// Corpses (temporary registry: FIFO ring, cap combat.corpse_cap; draws the last death frame; TODO(step-24))
// =====================================================================================

function combat__corpse_alloc(_C) {
    var _n = _C.cfg.corpse_cap;
    _C.c_def = array_create(_n, ""); _C.c_lv = array_create(_n, 1); _C.c_x = array_create(_n, 0); _C.c_y = array_create(_n, 0);
    _C.c_map = array_create(_n, ""); _C.c_time = array_create(_n, 0); _C.c_kind = array_create(_n, 0); _C.c_aid = array_create(_n, -1);
    _C.c_victim = array_create(_n, -1); _C.c_look = array_create(_n, undefined); _C.c_layers = array_create(_n, undefined);
    _C.c_tints = array_create(_n, undefined); _C.c_face = array_create(_n, 0);
    _C.c_ci = array_create(_n, -1); _C.c_di = array_create(_n, 0); _C.c_fr = array_create(_n, 0);
    _C.c_uid = array_create(_n, -1); _C.c_next_uid = 1; _C.rem_p = { reason: "" }; _C.rem_p[$ "id"] = -1;
    _C.c_n = 0; _C.c_head = 0;
    corpse__alloc(_C, _n);
}

function combat__corpse_add(_t, _lv) {
    if (_t.map_id == ACTOR_SELFTEST_MAP || _t.kind == ActorKind.MINION) return;          // no records for selftests / minions
    var _C = global.__combat;
    var _B = _t.cb;
    var _N = _t.anim;
    var _layers = undefined, _tints = undefined;
    if (_N != undefined && _N.layered && _N.look != undefined) { _layers = util_deep_copy(_N.look.ids); _tints = util_struct_copy(_N.look.tints); }   // as drawn, gear included
    corpse__make_room(_t.map_id, _t.pos_x, _t.pos_y);
    var _uid = _C.c_next_uid;
    combat__corpse_put(_t.def_id, _lv, _t.pos_x, _t.pos_y, _t.map_id, clock_total(), _B.last_kind, _B.last_aid, _t.aid, _layers, _tints, _t.facing);
    evt_emit("corpse_created", { corpse_id: _uid });
}

/// @function combat_corpse_add_abstract(victim_id, def_id, level, px, py, map_id, credit_kind, killer_id)
/// @description Step 45: the corpse of a creature that died without a body (an off-screen fight).
function combat_corpse_add_abstract(_victim, _def, _lv, _px, _py, _map, _kind, _killer) {
    var _C = global.__combat;
    corpse__make_room(_map, _px, _py);
    var _uid = _C.c_next_uid;
    combat__corpse_put(_def, _lv, _px, _py, _map, clock_total(), _kind, _killer, _victim, undefined, undefined, ActorFacing.DOWN);
    evt_emit("corpse_created", { corpse_id: _uid });
}

/// Stores one record (oldest dropped when full). Builds the corpse's look once (layered defs).
function combat__corpse_put(_def, _lv, _x, _y, _map, _time, _kind, _aid, _victim, _layers, _tints, _face) {
    var _C = global.__combat;
    var _cap = _C.cfg.corpse_cap;
    var _i = (_C.c_head + _C.c_n) mod _cap;
    if (_C.c_n >= _cap) { _i = _C.c_head; _C.c_head = (_C.c_head + 1) mod _cap; } else _C.c_n += 1;
    _C.c_def[_i] = _def; _C.c_lv[_i] = _lv; _C.c_x[_i] = _x; _C.c_y[_i] = _y; _C.c_map[_i] = _map; _C.c_time[_i] = _time;
    _C.c_kind[_i] = _kind; _C.c_aid[_i] = _aid; _C.c_victim[_i] = _victim; _C.c_face[_i] = _face;
    _C.c_layers[_i] = _layers; _C.c_tints[_i] = _tints; _C.c_look[_i] = undefined;
    _C.c_uid[_i] = _C.c_next_uid; _C.c_next_uid += 1;
    corpse__fresh(_C, _i, _def, _kind);
    _C.c_ci[_i] = -1;
    _C.c_fr[_i] = 0;
    var _D = actor_def(_def);
    if (_D != undefined && !_D.layered && _D.corpse >= 0) {                            // Step 20: creature corpse sprite
        _C.c_fr[_i] = _D.corpse;
        // one reference per art group for the session, so corpses (also loaded ones) never lose their pages
        if (!variable_struct_exists(_C.corpse_groups, _D.art_group)) _C.corpse_groups[$ _D.art_group] = asset_group_request(_D.art_group);
    }
    if (_D != undefined && _D.layered && is_array(_layers) && _D.clip[ActorState.DEAD] >= 0) {
        _C.c_look[_i] = anim_look_create(_D.rig, _layers, is_struct(_tints) ? _tints : {});
        _C.c_ci[_i] = _D.clip[ActorState.DEAD];
        _C.c_di[_i] = _D.dirs[clamp(_face, 0, 3)];
        _C.c_fr[_i] = max(0, anim_clip_frames(_D.rig, _C.c_ci[_i]) - 1);
    }
}

/// @function combat_corpse_index(uid)
/// @returns {Real} Ring slot of a corpse record, -1 if gone. TODO(step-24): the corpse system replaces the ring.
function combat_corpse_index(_uid) {
    var _C = global.__combat;
    for (var _k = 0; _k < _C.c_n; _k++) {
        var _i = (_C.c_head + _k) mod _C.cfg.corpse_cap;
        if (_C.c_uid[_i] == _uid) return _i;
    }
    return -1;
}

/// @function combat_corpse_of(victim_id)
/// @returns {Real} The newest corpse id of this actor, -1 if there is none (loaded records have no victim)
function combat_corpse_of(_victim) {
    var _C = global.__combat;
    for (var _k = _C.c_n - 1; _k >= 0; _k--) {
        var _i = (_C.c_head + _k) mod _C.cfg.corpse_cap;
        if (_C.c_victim[_i] == _victim) return _C.c_uid[_i];
    }
    return -1;
}

/// @function combat_corpse_pos_x(uid)
/// @returns {Real}
function combat_corpse_pos_x(_uid) { var _i = combat_corpse_index(_uid); return (_i < 0) ? 0 : global.__combat.c_x[_i]; }
/// @function combat_corpse_pos_y(uid)
/// @returns {Real}
function combat_corpse_pos_y(_uid) { var _i = combat_corpse_index(_uid); return (_i < 0) ? 0 : global.__combat.c_y[_i]; }
/// @function combat_corpse_level(uid)
/// @returns {Real}
function combat_corpse_level(_uid) { var _i = combat_corpse_index(_uid); return (_i < 0) ? 1 : global.__combat.c_lv[_i]; }

/// @function combat_corpse_find(map_id, from_x, from_y, range, near_x, near_y)
/// @description The corpse within `range` of (from) that is nearest to (near), e.g. the cursor.
/// @returns {Real} corpse id or -1
function combat_corpse_find(_map, _fx, _fy, _range, _nx, _ny) {
    var _C = global.__combat;
    var _best = -1, _bd = infinity;
    for (var _k = 0; _k < _C.c_n; _k++) {
        var _i = (_C.c_head + _k) mod _C.cfg.corpse_cap;
        if (_C.c_map[_i] != _map || point_distance(_fx, _fy, _C.c_x[_i], _C.c_y[_i]) > _range) continue;
        var _d = point_distance(_nx, _ny, _C.c_x[_i], _C.c_y[_i]);
        if (_d < _bd) { _bd = _d; _best = _C.c_uid[_i]; }
    }
    return _best;
}

/// @function combat_corpse_add_at(def_id, level, x, y, map_id)
/// @description A bare record (selftests, dev). @returns {Real} corpse id
function combat_corpse_add_at(_def, _lv, _x, _y, _map) {
    corpse__make_room(_map, _x, _y);
    var _uid = global.__combat.c_next_uid;
    combat__corpse_put(_def, _lv, _x, _y, _map, clock_total(), CombatCredit.NONE, -1, -1, undefined, undefined, 0);
    return _uid;
}

/// @function combat_corpse_remove(uid, reason)
/// @description Removes one record (order kept) and emits `corpse_removed` {id, reason}.
/// @returns {Bool}
function combat_corpse_remove(_uid, _reason) {
    var _C = global.__combat;
    var _i = combat_corpse_index(_uid);
    if (_i < 0) return false;
    var _cap = _C.cfg.corpse_cap;
    var _k = (_i - _C.c_head + _cap) mod _cap;
    var _arr = [_C.c_def, _C.c_lv, _C.c_x, _C.c_y, _C.c_map, _C.c_time, _C.c_kind, _C.c_aid, _C.c_victim, _C.c_look,
                _C.c_layers, _C.c_tints, _C.c_face, _C.c_ci, _C.c_di, _C.c_fr, _C.c_uid,
                _C.c_decay, _C.c_flags, _C.c_size, _C.c_rarity, _C.c_last, _C.c_tier, _C.c_fade, _C.c_npc];
    for (var _m = _k; _m < _C.c_n - 1; _m++) {
        var _to = (_C.c_head + _m) mod _cap, _from = (_C.c_head + _m + 1) mod _cap;
        for (var _f = 0; _f < array_length(_arr); _f++) { var _a = _arr[_f]; array_set(_a, _to, _a[_from]); }
    }
    _C.c_n -= 1;
    var _p = _C.rem_p;
    _p[$ "id"] = _uid;
    _p.reason = _reason;
    evt_emit("corpse_removed", _p);
    return true;
}

/// @function combat_corpse_count()
/// @returns {Real}
function combat_corpse_count() { return global.__combat.c_n; }

/// @function combat_corpse_clear()
function combat_corpse_clear() { global.__combat.c_n = 0; global.__combat.c_head = 0; }

// =====================================================================================
// Save module `combat` (v1, order 137, after `stats`): active statuses per actor id + the temporary corpse records.
// Transient (not saved): projectiles, effects, numbers, swings, poise, hit-stop, god mode.
// =====================================================================================

function combat__save_module() {
    var _C = global.__combat;
    var _st = [];
    for (var _k = 0; _k < ActorKind.COUNT; _k++) {
        var _l = actor_list_kind(_k);
        for (var _i = 0; _i < array_length(_l); _i++) {
            var _a = _l[_i];
            if (_a.pending || _a.transient || !_a.alive || _a.cb == undefined) continue;
            var _B = _a.cb;
            for (var _j = 0; _j < _B.n; _j++) {
                array_push(_st, { aid: _a.aid, s: _B.sd[_j].id, rem: _B.rem[_j], stk: _B.stk[_j], dur: _B.dur[_j], acc: _B.acc[_j],
                                  src: _B.src[_j], ck: combat_credit_name(_B.ck[_j]), ow: _B.ow[_j], pool: _B.pool[_j] });
            }
        }
    }
    array_sort(_st, function(_p, _q) { return _p.aid - _q.aid; });
    var _co = [];            // Step 24: corpses are saved by the `corpses` module
    return { format: 1, statuses: _st, corpses: _co };
}

function combat__load_module(_d, _bufs) {
    global.__combat.save_pending = is_struct(_d) ? _d : undefined;
}

function combat__migrate_module(_d, _from, _bufs) {
    return _d;
}

/// Restores saved status records (only those of `only_aid` when >= 0: selftests). Returns the number restored.
function combat__statuses_import(_st, _only) {
    var _C = global.__combat;
    var _ns = 0;
    if (!is_array(_st)) return 0;
    for (var _i = 0; _i < array_length(_st); _i++) {
        var _r = _st[_i];
        if (!is_struct(_r)) continue;
        var _aid = _r[$ "aid"] ?? -1;
        if (_only >= 0 && _aid != _only) continue;
        var _a = actor_get(_aid);
        var _sd = _C.statuses[$ string(_r[$ "s"] ?? "")];
        if (_a == undefined || _sd == undefined) continue;
        if (combat_status_restore(_a, _sd, real(_r[$ "rem"] ?? 0), real(_r[$ "stk"] ?? 1), real(_r[$ "dur"] ?? _sd.dur), real(_r[$ "acc"] ?? 0),
            real(_r[$ "src"] ?? -1), combat_credit_from_name(string(_r[$ "ck"] ?? "none")), real(_r[$ "ow"] ?? -1), real(_r[$ "pool"] ?? 0))) _ns += 1;
    }
    return _ns;
}

/// Fix-up (after the actors and stats fix-ups): statuses re-applied by actor id (stat modifiers are replaced by
/// source, so the stats module's copies stay consistent), corpses rebuilt. New game / old save: nothing.
function combat__fixup_module() {
    var _C = global.__combat;
    var _d = _C.save_pending;
    _C.save_pending = undefined;
    combat_corpse_clear();
    combat_fx_clear();
    combat_hit_clear();
    _C.hero_dead = false;
    if (!is_struct(_d)) return;
    var _nc = 0;
    var _ns = combat__statuses_import(_d[$ "statuses"] ?? [], -1);
    var _co = _d[$ "corpses"] ?? [];
    for (var _c = 0; _c < array_length(_co); _c++) {
        var _q = _co[_c];
        if (!is_struct(_q)) continue;
        var _lk = _q[$ "look"];
        combat__corpse_put(string(_q[$ "def"] ?? ""), real(_q[$ "lv"] ?? 1), real(_q[$ "x"] ?? 0), real(_q[$ "y"] ?? 0), string(_q[$ "map"] ?? ""),
            real(_q[$ "t"] ?? 0), combat_credit_from_name(string(_q[$ "ck"] ?? "none")), real(_q[$ "ca"] ?? -1), -1,
            is_struct(_lk) ? _lk[$ "layers"] : undefined, is_struct(_lk) ? _lk[$ "tints"] : undefined, real(_q[$ "face"] ?? 0));
        _nc += 1;
    }
    log_info("combat", "load: " + string(_ns) + " statuses, " + string(_nc) + " corpses");
}
