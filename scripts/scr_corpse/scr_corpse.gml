// scr_corpse (IDE folder Magic) — Step 24: the corpse model. Extends the Step 19 ring in global.__combat (same
// creation point) with decay, quality, rarity, size and flags: 1 Hz decay in game time (season x weather), caps,
// stage sprites, interaction targets near the hero and the save module `corpses`. Docs: docs/systems/corpses_souls.md.

#macro CORPSE_OWNER       "corpse"
#macro CORPSE_F_RAISED    1
#macro CORPSE_F_HARVESTED 2
#macro CORPSE_F_KEEP      4
#macro CORPSE_F_HUMANOID  8
#macro CORPSE_F_UNLOCKED  16      // TODO(step-65): rituals let a boss be raised
#macro CORPSE_F_HEROKILL  32
#macro CORPSE_FAIL_SHIFT  6       // flags bits 6-7: failed raisings (0..3), saved with the flags

enum CorpseStage { FRESH, ROTTING, BONES, GONE }

/// @function corpse_init(cfg)
/// @description Boot, after combat_init, clock_init and save_init. cfg = balance `corpses`.
function corpse_init(_c) {
    if (!is_struct(_c)) _c = {};
    var _life = data_get(_c, "life_days", {});
    var _rate = data_get(_c, "rate", {});
    var _n = global.__combat.cfg.corpse_cap;
    global.__corpse = {
        cfg: {
            life: { tiny: data_get(_life, "tiny", 1), small: data_get(_life, "small", 2), medium: data_get(_life, "medium", 3),
                    large: data_get(_life, "large", 4.5), huge: data_get(_life, "huge", 6) },
            fresh: data_get(_c, "fresh_below", 0.25), rotting: data_get(_c, "rotting_below", 0.65),
            per_chunk: max(1, data_get(_c, "per_chunk", 8)), draw_max: data_get(_c, "draw_max", 64),
            fade: data_get(_c, "fade_from", 0.965), near_px: data_get(_c, "interact_px", 96),
            summer: data_get(_rate, "summer", 1.25), winter: data_get(_rate, "winter", 0.75),
            wet: data_get(_rate, "rain", 1.1), snow: data_get(_rate, "snow", 0.8)
        },
        saved: undefined, t_decay: 0, t_near: 0, ms: 0,
        iids: ds_map_create(),            // corpse id -> interactable iid
        frames: {},                       // def id -> [fresh, rotting, bones] frame handles
        ev: { stage: 0 }
    };
    global.__corpse.ev[$ "id"] = -1;
    dev_count_create(DevRes.DS);
    actor_interact_handler_register("corpse_raise", corpse__do_raise, corpse__q_raise);
    actor_interact_handler_register("corpse_harvest", corpse__do_harvest, corpse__q_harvest);
    actor_interact_handler_register("corpse_loot", corpse__do_loot);
    actor_interact_handler_register("corpse_inspect", corpse__do_inspect);
    save_register("corpses", 1, corpse__save, corpse__load, undefined, 141, ["combat", "stats"]);
    save_register_fixup("corpses", corpse__fixup);
}

/// @function corpse_shutdown()
function corpse_shutdown() {
    if (!variable_global_exists("__corpse") || global.__corpse == undefined) return;
    ds_map_destroy(global.__corpse.iids);
    dev_count_destroy(DevRes.DS);
    global.__corpse = undefined;
}

// =====================================================================================
// Pure rules (selftests)
// =====================================================================================

/// @function corpse_rate(season, weather_name)
/// @returns {Real} Decay speed factor (season 0 spring .. 3 winter). TODO(step-59): scavengers multiply this.
function corpse_rate(_season, _weather) {
    var _C = global.__corpse.cfg;
    var _r = (_season == 1) ? _C.summer : ((_season == 3) ? _C.winter : 1);
    if (_weather == "rain" || _weather == "storm") _r *= _C.wet;
    else if (_weather == "snow") _r *= _C.snow;
    return _r;
}

/// @function corpse_life_minutes(size_name)
/// @returns {Real} Game minutes from death to gone at rate 1
function corpse_life_minutes(_size) {
    var _l = global.__corpse.cfg.life[$ _size] ?? global.__corpse.cfg.life.small;
    return max(1, _l * 1440);
}

/// @function corpse_stage_of(decay)
/// @returns {Real} CorpseStage
function corpse_stage_of(_d) {
    var _C = global.__corpse.cfg;
    return (_d < _C.fresh) ? CorpseStage.FRESH : ((_d < _C.rotting) ? CorpseStage.ROTTING : ((_d < 1) ? CorpseStage.BONES : CorpseStage.GONE));
}

/// @function corpse_stage_name(stage)
/// @returns {String}
function corpse_stage_name(_s) {
    static _n = ["fresh", "rotting", "bones", "gone"];
    return _n[clamp(_s, 0, 3)];
}

/// @function corpse_cull_value(level, hero_kill)
/// @returns {Real} Lowest goes first
function corpse_cull_value(_lv, _hero) { return _lv * (_hero ? 2 : 1); }

// =====================================================================================
// Species data
// =====================================================================================

/// @function corpse_species_row(def_id)
/// @returns {Struct|Undefined} The monsters / animals row of a creature def (any variant)
function corpse_species_row(_def) {
    var _D = actor_def(_def);
    if (_D == undefined) return undefined;
    var _sp = _D[$ "creature"] ?? "";
    if (_sp == "") return undefined;
    return data_has("monsters", _sp) ? data_row("monsters", _sp) : (data_has("animals", _sp) ? data_row("animals", _sp) : undefined);
}

// =====================================================================================
// Records (arrays of the combat ring)
// =====================================================================================

/// Parallel arrays added to the Step 19 ring (combat__corpse_alloc calls this).
function corpse__alloc(_C, _n) {
    _C.c_decay = array_create(_n, 0); _C.c_flags = array_create(_n, 0); _C.c_size = array_create(_n, "small");
    _C.c_rarity = array_create(_n, "normal"); _C.c_last = array_create(_n, 0); _C.c_tier = array_create(_n, -1);
    _C.c_fade = array_create(_n, 1);
    _C.c_npc = array_create(_n, undefined);      // Step 48: {id, cls, level, name, town} of a dead townsperson
}

/// New record in slot i (called by combat__corpse_put).
function corpse__fresh(_C, _i, _def, _kind) {
    var _row = corpse_species_row(_def);
    var _tags = (_row != undefined) ? (_row[$ "tags"] ?? []) : [];
    var _D = actor_def(_def);
    _C.c_size[_i] = (_row != undefined) ? (_row[$ "size"] ?? "small") : "small";
    _C.c_rarity[_i] = (_D != undefined && (_D[$ "variant"] ?? "") == "elite_") ? "elite" : "normal";
    _C.c_decay[_i] = (array_get_index(_tags, "skeletal") >= 0 && variable_global_exists("__corpse")) ? global.__corpse.cfg.rotting : 0;
    var _f = 0;
    if (array_get_index(_tags, "humanoid") >= 0) _f |= CORPSE_F_HUMANOID;
    if (_kind == CombatCredit.PLAYER || _kind == CombatCredit.MINION) _f |= CORPSE_F_HEROKILL;
    _C.c_flags[_i] = _f;
    _C.c_last[_i] = clock_total();
    _C.c_tier[_i] = -1;
    _C.c_fade[_i] = 1;
    _C.c_npc[_i] = undefined;
}

/// Before a record is added: enforces the per-chunk and total caps (never reserved or `keep` records).
function corpse__make_room(_map, _x, _y) {
    if (!variable_global_exists("__corpse") || global.__corpse == undefined) return;
    var _C = global.__combat;
    var _cx = floor(_x / 512), _cy = floor(_y / 512);
    var _in_chunk = 0, _chunk_v = -1, _chunk_best = infinity, _all_v = -1, _all_best = infinity;
    for (var _k = 0; _k < _C.c_n; _k++) {                      // oldest first: strict < keeps the oldest on ties
        var _i = (_C.c_head + _k) mod _C.cfg.corpse_cap;
        var _here = (_C.c_map[_i] == _map && floor(_C.c_x[_i] / 512) == _cx && floor(_C.c_y[_i] / 512) == _cy);
        if (_here) _in_chunk += 1;
        if ((_C.c_flags[_i] & CORPSE_F_KEEP) != 0 || spell_corpse_reserved(_C.c_uid[_i])) continue;
        var _v = corpse_cull_value(_C.c_lv[_i], (_C.c_flags[_i] & CORPSE_F_HEROKILL) != 0);
        if (_v < _all_best) { _all_best = _v; _all_v = _C.c_uid[_i]; }
        if (_here && _v < _chunk_best) { _chunk_best = _v; _chunk_v = _C.c_uid[_i]; }
    }
    if (_in_chunk >= global.__corpse.cfg.per_chunk && _chunk_v >= 0) combat_corpse_remove(_chunk_v, "culled");
    else if (_C.c_n >= _C.cfg.corpse_cap && _all_v >= 0) combat_corpse_remove(_all_v, "culled");
}

/// @function corpse_set_npc(uid, npc_block)
/// @description Step 48: marks a corpse as a townsperson's (humanoid: not raisable until Step 55).
function corpse_set_npc(_uid, _block) {
    var _i = combat_corpse_index(_uid);
    if (_i < 0) return;
    global.__combat.c_npc[_i] = _block;
    global.__combat.c_flags[_i] |= CORPSE_F_HUMANOID;
}

/// @function corpse_npc_list()
/// @returns {Array} [{uid, npc, px, py}] of dead townspeople
function corpse_npc_list() {
    var _C = global.__combat;
    var _out = [];
    for (var _k = 0; _k < _C.c_n; _k++) {
        var _i = (_C.c_head + _k) mod _C.cfg.corpse_cap;
        if (_C.c_npc[_i] != undefined) array_push(_out, { uid: _C.c_uid[_i], npc: _C.c_npc[_i], px: _C.c_x[_i], py: _C.c_y[_i] });
    }
    return _out;
}

/// @function corpse_info(uid)
/// @description A fresh struct (dev, interaction, raising; not for per-frame use).
/// @returns {Struct|Undefined} {def, level, x, y, map, decay, stage, flags, rarity, size, tier}
function corpse_info(_uid) {
    var _i = combat_corpse_index(_uid);
    if (_i < 0) return undefined;
    var _C = global.__combat;
    return { def: _C.c_def[_i], level: _C.c_lv[_i], x: _C.c_x[_i], y: _C.c_y[_i], map: _C.c_map[_i], decay: _C.c_decay[_i],
             stage: corpse_stage_of(_C.c_decay[_i]), flags: _C.c_flags[_i], rarity: _C.c_rarity[_i], size: _C.c_size[_i], tier: _C.c_tier[_i] };
}

/// @function corpse_add_decay(uid, amount)
/// @description Adds decay (stage event; the record goes at 1).
function corpse_add_decay(_uid, _d) {
    var _i = combat_corpse_index(_uid);
    if (_i < 0) return;
    var _C = global.__combat;
    var _before = corpse_stage_of(_C.c_decay[_i]);
    _C.c_decay[_i] += _d;
    var _after = corpse_stage_of(_C.c_decay[_i]);
    _C.c_fade[_i] = clamp((1 - _C.c_decay[_i]) / max(0.001, 1 - global.__corpse.cfg.fade), 0, 1);
    if (_after == _before) return;
    if (_after == CorpseStage.GONE) { combat_corpse_remove(_uid, "decayed"); return; }
    var _p = global.__corpse.ev;
    _p[$ "id"] = _uid;
    _p.stage = _after;
    evt_emit("corpse_stage_changed", _p);
}

/// @function corpse_fail_add(uid)
/// @description Counts one failed raising on a corpse.
/// @returns {Real} Failures so far (0: no such corpse)
function corpse_fail_add(_uid) {
    var _i = combat_corpse_index(_uid);
    if (_i < 0) return 0;
    var _f = global.__combat.c_flags[_i];
    var _n = min(3, ((_f >> CORPSE_FAIL_SHIFT) & 3) + 1);
    global.__combat.c_flags[_i] = (_f & ~(3 << CORPSE_FAIL_SHIFT)) | (_n << CORPSE_FAIL_SHIFT);
    return _n;
}

/// @function corpse_set_flag(uid, flag)
function corpse_set_flag(_uid, _flag) {
    var _i = combat_corpse_index(_uid);
    if (_i >= 0) global.__combat.c_flags[_i] |= _flag;
}

/// @function corpse_set_tier(uid, tier)
/// @description Test override of the raise tier (console `corpse spawn ... tier=`).
function corpse_set_tier(_uid, _tier) {
    var _i = combat_corpse_index(_uid);
    if (_i >= 0) global.__combat.c_tier[_i] = _tier;
}

/// One 1 Hz decay pass over the corpses of the current map (other maps catch up from c_last when visited).
function corpse__decay_pass() {
    var _C = global.__combat;
    var _map = actor_current_map_id();
    var _now = clock_total();
    var _hero = actor_player_hero();
    var _mult = (_hero != undefined) ? actor_get_stat(_hero, "corpse_decay_mult") : 1;
    var _rate = corpse_rate(clock_season(), weather_state()) * _mult;
    for (var _k = _C.c_n - 1; _k >= 0; _k--) {               // backwards: removal shifts only later records
        var _i = (_C.c_head + _k) mod _C.cfg.corpse_cap;
        if (_C.c_map[_i] != _map) continue;
        var _min = _now - _C.c_last[_i];
        if (_min <= 0) continue;
        _C.c_last[_i] = _now;
        corpse_add_decay(_C.c_uid[_i], _min / corpse_life_minutes(_C.c_size[_i]) * _rate);
    }
}

/// Stage sprite of a creature corpse (cached per def); -1 for layered corpses.
function corpse__frame(_C, _i) {
    var _def = _C.c_def[_i];
    var _F = global.__corpse.frames[$ _def];
    if (_F == undefined) {
        var _D = actor_def(_def);
        _F = [-1, -1, -1];
        if (_D != undefined && (_D[$ "creature"] ?? "") != "")
            for (var _s = 0; _s < 3; _s++) _F[_s] = asset_frame("creature/" + (_D[$ "art_id"] ?? _def) + "/corpse_" + corpse_stage_name(_s));
        global.__corpse.frames[$ _def] = _F;
    }
    return _F[min(2, corpse_stage_of(_C.c_decay[_i]))];
}

// =====================================================================================
// Update: decay at 1 Hz, interaction targets at 4 Hz
// =====================================================================================

/// @function corpse_update(tick)
/// @description obj_game Step after combat_update.
function corpse_update(_tick) {
    var _G = global.__corpse;
    if (_G == undefined || !_tick) return;
    _G.t_decay += 1;
    if (_G.t_decay >= 60) {
        _G.t_decay = 0;
        var _t0 = get_timer();
        corpse__decay_pass();
        _G.ms = (get_timer() - _t0) / 1000;
    }
    _G.t_near += 1;
    if (_G.t_near >= 15) { _G.t_near = 0; corpse__sync_targets(); }
}

function corpse__sync_targets() {
    var _G = global.__corpse;
    var _C = global.__combat;
    var _h = actor_player_hero();
    // drop targets whose corpse is gone or far
    var _drop = [];
    var _key = ds_map_find_first(_G.iids);
    while (_key != undefined) {
        var _i = combat_corpse_index(_key);
        if (_i < 0 || _h == undefined || _C.c_map[_i] != _h.map_id
            || point_distance(_h.pos_x, _h.pos_y, _C.c_x[_i], _C.c_y[_i]) > _G.cfg.near_px) array_push(_drop, _key);
        _key = ds_map_find_next(_G.iids, _key);
    }
    for (var _d = 0; _d < array_length(_drop); _d++) {
        actor_interact_unregister(_G.iids[? _drop[_d]]);
        ds_map_delete(_G.iids, _drop[_d]);
    }
    if (_h == undefined) return;
    for (var _k = 0; _k < _C.c_n; _k++) {
        var _j = (_C.c_head + _k) mod _C.cfg.corpse_cap;
        var _uid = _C.c_uid[_j];
        if (_C.c_map[_j] != _h.map_id || ds_map_exists(_G.iids, _uid)
            || point_distance(_h.pos_x, _h.pos_y, _C.c_x[_j], _C.c_y[_j]) > _G.cfg.near_px) continue;
        var _verbs = [
            actor_interact_verb("raise", "corpse.verb.raise", "corpse_raise"),
            actor_interact_verb("harvest", "corpse.verb.harvest", "corpse_harvest"),
            actor_interact_verb("inspect", "corpse.verb.inspect", "corpse_inspect"),
            actor_interact_verb("loot", "corpse.verb.loot", "corpse_loot", 0.4)
        ];
        var _no = legion_species_check(_h, _uid);          // slimes etc: Raise is greyed out with the reason
        if (_no == "norise" || _no == "requires") _verbs[0].reason_key = "spell.msg." + _no;
        _G.iids[? _uid] = actor_interact_register(InteractKind.CORPSE, _h.map_id, _C.c_x[_j], _C.c_y[_j], _verbs, { owner: CORPSE_OWNER, data: _uid });
    }
}

function corpse__cast(_spell, _I, _a) {
    var _why = spell_cast(_a, _spell, { x: _I.pos_x, y: _I.pos_y, angle: point_direction(_a.pos_x, _a.pos_y, _I.pos_x, _I.pos_y), aid: _I.data });
    return (_why == "") ? "" : spell_reason_text(_why);
}

function corpse__do_raise(_I, _V, _a) { return corpse__cast("raise_dead", _I, _a); }
function corpse__do_harvest(_I, _V, _a) { return corpse__cast("soul_harvest", _I, _a); }
function corpse__do_loot(_I, _V, _a) { return loot_corpse_open(_I.data); }

function corpse__do_inspect(_I, _V, _a) {
    var _c = corpse_info(_I.data);
    if (_c == undefined) return "";
    var _D = actor_def(_c.def);
    var _who = global.__combat.c_npc[combat_corpse_index(_I.data)];
    var _raisable = (legion_species_check(_a, _I.data) == "");
    return T("corpse.msg.inspect", [(_who != undefined) ? _who.name : ((_D != undefined) ? T(_D.name_key) : _c.def), _c.level, T("corpse.stage." + corpse_stage_name(_c.stage)),
        T(_raisable ? "corpse.msg.raisable" : "corpse.msg.not_raisable")]);
}

function corpse__q_raise(_I, _V, _out) {
    var _i = combat_corpse_index(_I.data);
    if (_i < 0) return;
    if (!spell_knows("raise_dead")) _out.reason_key = "spell.msg.unknown";
    else if ((global.__combat.c_flags[_i] & CORPSE_F_HARVESTED) != 0) _out.reason_key = "spell.msg.harvested";
    else if (_out.reason_key == "") {                      // show the chance on the prompt
        var _h = actor_player_hero();
        if (_h == undefined) return;
        var _pct = legion_success_pct(_h, global.__combat.c_lv[_i], spell_level("raise_dead"));
        var _mana = ceil(spell_raise_mana(spell__pick_version(_h, "raise_dead", 0), global.__combat.c_lv[_i]));
        var _G = global.__corpse;
        var _key = _mana * 1000 + _pct;
        if (_G[$ "raise_key"] != _key) {                   // the text is built only when the numbers change
            _G.raise_key = _key;
            _G.raise_txt = T("corpse.verb.raise_pct", [_pct, _mana]);
        }
        _out.label_text = _G.raise_txt;
        _out.reason_arg = _key;                            // redraws the prompt when the numbers change
    }
}

function corpse__q_harvest(_I, _V, _out) {
    var _i = combat_corpse_index(_I.data);
    if (_i < 0) return;
    if (!spell_knows("soul_harvest")) _out.reason_key = "spell.msg.unknown";
    else if ((global.__combat.c_flags[_i] & CORPSE_F_HARVESTED) != 0) _out.reason_key = "spell.msg.harvested";
    else if (corpse_stage_of(global.__combat.c_decay[_i]) >= CorpseStage.BONES) _out.reason_key = "spell.msg.bones";
}

// =====================================================================================
// Save module `corpses` (v1). Records left the `combat` module; old saves still load theirs there.
// =====================================================================================

function corpse__save() {
    var _C = global.__combat;
    var _out = [];
    for (var _k = 0; _k < _C.c_n; _k++) {
        var _i = (_C.c_head + _k) mod _C.cfg.corpse_cap;
        var _r = { u: _C.c_uid[_i], def: _C.c_def[_i], lv: _C.c_lv[_i], x: _C.c_x[_i], y: _C.c_y[_i], map: _C.c_map[_i], t: _C.c_time[_i],
                   ck: combat_credit_name(_C.c_kind[_i]), ca: _C.c_aid[_i], face: _C.c_face[_i], decay: _C.c_decay[_i], flags: _C.c_flags[_i],
                   size: _C.c_size[_i], rarity: _C.c_rarity[_i], last: _C.c_last[_i], tier: _C.c_tier[_i] };
        if (is_array(_C.c_layers[_i])) _r.look = { layers: _C.c_layers[_i], tints: _C.c_tints[_i] };
        if (_C.c_npc[_i] != undefined) _r.npc = _C.c_npc[_i];
        array_push(_out, _r);
    }
    return { format: 1, next: _C.c_next_uid, list: _out };
}

function corpse__load(_d, _bufs) {
    global.__corpse.saved = is_struct(_d) ? _d : undefined;
}

/// Runs after the combat fix-up (which clears the ring).
function corpse__fixup() {
    var _G = global.__corpse;
    var _d = _G.saved;
    _G.saved = undefined;
    actor_interact_unregister_owner(CORPSE_OWNER);
    ds_map_clear(_G.iids);
    if (!is_struct(_d)) return;
    var _C = global.__combat;
    combat_corpse_clear();
    var _list = _d[$ "list"] ?? [];
    for (var _n = 0; _n < array_length(_list); _n++) {
        var _q = _list[_n];
        var _lk = _q[$ "look"];
        combat__corpse_put(_q.def, _q.lv, _q.x, _q.y, _q.map, _q.t, combat_credit_from_name(_q.ck), _q.ca, -1,
            is_struct(_lk) ? _lk[$ "layers"] : undefined, is_struct(_lk) ? _lk[$ "tints"] : undefined, _q.face);
        var _i = (_C.c_head + _C.c_n - 1) mod _C.cfg.corpse_cap;
        _C.c_uid[_i] = _q.u; _C.c_decay[_i] = _q.decay; _C.c_flags[_i] = _q.flags; _C.c_size[_i] = _q.size;
        _C.c_rarity[_i] = _q.rarity; _C.c_last[_i] = _q.last; _C.c_tier[_i] = _q.tier;
        _C.c_npc[_i] = _q[$ "npc"];
    }
    _C.c_next_uid = max(_C.c_next_uid, _d[$ "next"] ?? 1);
}
