/// scr_gear_effects (IDE folder Items) — Step 33 sets and uniques: one effect vocabulary (`stat`, `proc`) with a
/// handler registry. Stat effects join the equipment modifiers; procs listen on the bus, roll on the `combat` stream
/// and run on the next frame (never inside the event that caused them). Cooldowns are not saved.
/// Docs: docs/systems/gear.md.

#macro GEARFX_OWNER   "gearfx"
#macro GEARFX_QUEUE   16

/// @function gear_effects_init()
/// @description Boot, from item_init (needs the data registry and the event bus).
function gear_effects_init() {
    global.__gearfx = {
        handlers: {}, procs: [], cd: {},
        qn: 0, q_proc: array_create(GEARFX_QUEUE, undefined), q_tid: array_create(GEARFX_QUEUE, -1),
        q_x: array_create(GEARFX_QUEUE, 0), q_y: array_create(GEARFX_QUEUE, 0),
        out: array_create(64, undefined), fired: 0, emit_p: { item: "", effect: undefined }
    };
    data_register_type("gear_tiers", "data/gear_tiers.json");
    data_register_type("item_sets", "data/item_sets.json", gear__validate_set);
    gear_effect_register("stat", gear__fx_stat);
    gear_effect_register("proc", gear__fx_proc);
    evt_on("actor_damaged", GEARFX_OWNER, gear__on_damaged);
    evt_on("actor_killed", GEARFX_OWNER, gear__on_killed);
    evt_on("spell_cast_started", GEARFX_OWNER, gear__on_cast);
    evt_on("raise_succeeded", GEARFX_OWNER, gear__on_raise);
}

function gear__validate_set(_row, _errs) {
    data_check(_row, "pieces", "array", true, _errs);
    data_check(_row, "bonuses", "array", true, _errs);
}

/// @function gear_effect_register(type, fn)
/// @description fn(effect, source_key, item_id, scale_def, scale_ilvl, out) adds to out.stats or out.procs.
function gear_effect_register(_type, _fn) {
    global.__gearfx.handlers[$ _type] = _fn;
}

function gear__fx_stat(_e, _key, _item, _def, _ilvl, _out) {
    var _v = _e.value;
    if (_def != undefined) _v *= item_scale(_def, _ilvl, _e.stat);
    array_push(_out.stats, { stat: _e.stat, op: data_get(_e, "op", "add"), value: item_round_min(_e.stat, _v) });
}

function gear__fx_proc(_e, _key, _item, _def, _ilvl, _out) {
    array_push(_out.procs, { key: _key, item: _item, e: _e });
}

function gear__run(_list, _prefix, _item, _def, _ilvl, _out) {
    for (var _i = 0; _i < array_length(_list); _i++) {
        var _e = _list[_i];
        var _fn = global.__gearfx.handlers[$ _e.type];
        if (_fn == undefined) {
            log_once("gearfx." + _e.type, LogLevel.WARN, "gear", "no handler for effect type '" + _e.type + "' (" + _item + ")");
            continue;
        }
        _fn(_e, _prefix + ":" + string(_i), _item, _def, _ilvl, _out);
    }
}

/// @function gear_set_of(def_id)
/// @returns {Struct|Undefined} The set row that lists this item
function gear_set_of(_def_id) {
    var _ids = data_ids("item_sets");
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _row = data_row("item_sets", _ids[_i]);
        if (array_contains(_row.pieces, _def_id)) return _row;
    }
    return undefined;
}

/// @function gear_set_count(set_row, loadout)
/// @returns {Real} Different pieces of the set worn (broken ones do not count)
function gear_set_count(_row, _loadout) {
    var _seen = {};
    var _n = 0;
    for (var _ix = 0; _ix < array_length(_loadout); _ix++) {
        var _s = _loadout[_ix];
        if (_s == undefined || item_is_broken(_s) || !array_contains(_row.pieces, _s.def_id)) continue;
        if (variable_struct_exists(_seen, _s.def_id)) continue;
        _seen[$ _s.def_id] = true;
        _n += 1;
    }
    return _n;
}

/// @function gear_collect(loadout)
/// @description Every unique effect and active set bonus of a worn loadout.
/// @returns {Struct} {stats: [{stat, op, value}], procs: [{key, item, e}]}
function gear_collect(_loadout) {
    var _out = { stats: [], procs: [] };
    for (var _ix = 0; _ix < array_length(_loadout); _ix++) {
        var _s = _loadout[_ix];
        if (_s == undefined || item_is_broken(_s)) continue;
        var _def = item_def(_s.def_id);
        if (_def == undefined) continue;
        var _fx = _def[$ "effects"];
        if (is_array(_fx)) gear__run(_fx, _s.def_id, _s.def_id, _def, _s.ilvl, _out);
    }
    var _ids = data_ids("item_sets");
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _row = data_row("item_sets", _ids[_i]);
        var _n = gear_set_count(_row, _loadout);
        if (_n < 2) continue;
        for (var _b = 0; _b < array_length(_row.bonuses); _b++) {
            var _bonus = _row.bonuses[_b];
            if (_n < _bonus.count) continue;
            gear__run(_bonus.effects, _ids[_i] + ":" + string(_bonus.count), _ids[_i], undefined, 1, _out);
        }
    }
    return _out;
}

/// @function gear_procs_set(procs)
/// @description The procs that are live now (equip_recompute).
function gear_procs_set(_procs) {
    var _G = global.__gearfx;
    _G.procs = _procs;
    _G.qn = 0;
}

/// @function gear_proc_roll(effect, cooldown_left, stream)
/// @returns {Bool} True when the proc fires: off cooldown and the chance succeeds
function gear_proc_roll(_e, _left, _stream) {
    return _left <= 0 && rng_chance(_stream, _e.chance);
}

/// Queues every live proc of one trigger that fires.
function gear__trigger(_trigger, _tid, _x, _y) {
    var _G = global.__gearfx;
    for (var _i = 0; _i < array_length(_G.procs); _i++) {
        var _p = _G.procs[_i];
        if (_p.e.trigger != _trigger || _G.qn >= GEARFX_QUEUE) continue;
        if (!gear_proc_roll(_p.e, _G.cd[$ _p.key] ?? 0, global.rng.combat)) continue;
        _G.cd[$ _p.key] = data_get(_p.e, "icd_s", 0);
        _G.q_proc[_G.qn] = _p;
        _G.q_tid[_G.qn] = _tid;
        _G.q_x[_G.qn] = _x;
        _G.q_y[_G.qn] = _y;
        _G.qn += 1;
    }
}

function gear__on_damaged(_p) {
    if (array_length(global.__gearfx.procs) == 0 || _p.dot || _p.immune || _p.source_id == "gear_proc") return;
    var _h = actor_player_hero();
    if (_h == undefined) return;
    if (_p.attacker_id == _h.aid && _p.target_id != _h.aid) gear__trigger("on_hit", _p.target_id, _p.pos_x, _p.pos_y);
    else if (_p.target_id == _h.aid) gear__trigger("on_hurt", _p.attacker_id, _p.pos_x, _p.pos_y);
}

function gear__on_killed(_p) {
    if (array_length(global.__gearfx.procs) == 0) return;
    var _h = actor_player_hero();
    if (_h != undefined && _p.credit.actor_id == _h.aid) gear__trigger("on_kill", _p.victim_id, _p.pos_x, _p.pos_y);
}

function gear__on_cast(_p) {
    if (array_length(global.__gearfx.procs) == 0) return;
    var _h = actor_player_hero();
    if (_h != undefined && _p.actor_id == _h.aid) gear__trigger("on_cast", _h.aid, _h.pos_x, _h.pos_y);
}

function gear__on_raise(_p) {
    if (array_length(global.__gearfx.procs) == 0) return;
    var _h = actor_player_hero();
    if (_h != undefined && _p.caster == _h.aid) gear__trigger("on_raise", _h.aid, _p.pos_x, _p.pos_y);
}

/// Area burst of a damage_area proc: the hero's attack base x mult on hostiles around the point.
function gear__burst(_h, _e, _x, _y) {
    var _A = combat_attack("gear_proc");
    if (_A == undefined) return;
    var _base = combat_hero_base(_h) * _e.mult;
    var _type = max(0, combat_type_index(data_get(_e, "damage_type", "necrotic")));
    var _out = global.__gearfx.out;
    var _n = actor_query_radius(_h.map_id, _x, _y, _e.radius, _out, ACTOR_KIND_ALL, _h.aid, true, _h.aid, 1 << ActorRel.HOSTILE);
    var _S = global.__combat.S;
    for (var _i = 0; _i < min(_n, _A.max_targets); _i++) {
        combat_snapshot(_S, _h, _A, _base, _type);
        combat_deal(_S, _out[_i]);
    }
}

/// Runs one queued proc.
function gear__act(_h, _p, _tid, _x, _y) {
    var _e = _p.e;
    switch (_e.action) {
        case "apply_status":
            var _t = data_get(_e, "self", false) ? _h : actor_get(_tid);
            if (_t != undefined && _t.alive) combat_status_apply(_t, _e.status, data_get(_e, "duration", -1), 1, _h.aid, CombatCredit.PLAYER);
            break;
        case "restore_mana":
            stats_set_mana(_h, min(actor_get_mana_max(_h), actor_get_mana(_h) + actor_get_mana_max(_h) * _e.pct));
            break;
        case "heal":
            combat_heal(_h, round(actor_get_hp_max(_h) * _e.pct));
            break;
        case "grant_souls":
            soul_add(_e.amount);
            break;
        case "cast_spell":
            spell_cast(_h, _e.spell, { x: _x, y: _y, angle: _h.aim_angle, aid: _tid }, 1);      // costs and refusals apply
            break;
        case "damage_area":
            gear__burst(_h, _e, _x, _y);
            break;
    }
}

/// @function gear_update()
/// @description Per simulated frame (inv_update): runs queued procs and counts cooldowns down.
function gear_update() {
    var _G = global.__gearfx;
    for (var _i = 0; _i < array_length(_G.procs); _i++) {
        var _key = _G.procs[_i].key;
        var _left = _G.cd[$ _key] ?? 0;
        if (_left > 0) _G.cd[$ _key] = _left - DT;
    }
    if (_G.qn == 0) return;
    var _h = actor_player_hero();
    var _n = _G.qn;
    _G.qn = 0;
    if (_h == undefined || !_h.alive) return;
    for (var _k = 0; _k < _n; _k++) {
        var _p = _G.q_proc[_k];
        gear__act(_h, _p, _G.q_tid[_k], _G.q_x[_k], _G.q_y[_k]);
        _G.fired += 1;
        _G.emit_p.item = _p.item;
        _G.emit_p.effect = _p.e;
        evt_emit("proc_triggered", _G.emit_p);
    }
}

/// @function gear_effect_text(effect)
/// @returns {String} Player text of one effect (tooltips, console)
function gear_effect_text(_e) {
    if (_e.type == "stat") return item__stat_text({ stat: _e.stat, op: data_get(_e, "op", "add"), value: _e.value });
    var _args = {};
    var _key = _e.action;
    switch (_e.action) {
        case "apply_status":
            _args.status = T("status." + _e.status);
            if (data_get(_e, "self", false)) _key = "apply_status_self";
            break;
        case "restore_mana": case "heal": _args.n = round(_e.pct * 100); break;
        case "grant_souls": _args.n = _e.amount; break;
        case "cast_spell": _args.spell = T("spell." + _e.spell + ".name"); break;
        case "damage_area": _args.type = T("dmgtype." + _e.damage_type); break;
    }
    var _txt = T("gearfx.proc", { chance: round(_e.chance * 100), trigger: T("gearfx." + _e.trigger), action: T("gearfx." + _key, _args) });
    var _icd = data_get(_e, "icd_s", 0);
    return (_icd > 0) ? _txt + T("gearfx.icd", { n: _icd }) : _txt;
}

/// @function gear_describe(stack, def, out)
/// @description Tooltip lines for a unique's effects and the item's set.
function gear_describe(_s, _def, _out) {
    var _fx = _def[$ "effects"];
    if (is_array(_fx)) {
        for (var _i = 0; _i < array_length(_fx); _i++) {
            var _e = _fx[_i];
            if (_e.type == "stat") {
                _e = { type: "stat", stat: _e.stat, op: _e.op, value: item_round_min(_e.stat, _e.value * item_scale(_def, _s.ilvl, _e.stat)) };
            }
            item__line(_out, "affix", gear_effect_text(_e));
        }
    }
    var _set = gear_set_of(_s.def_id);
    if (_set == undefined) return;
    var _worn = (variable_global_exists("__inv") && global.__inv.S != undefined) ? gear_set_count(_set, global.__inv.S.equip) : 0;
    item__line(_out, "capacity", T("gearfx.set_header", { name: T("set." + _set[$ "id"]), n: _worn, max: array_length(_set.pieces) }));
    for (var _b = 0; _b < array_length(_set.bonuses); _b++) {
        var _bonus = _set.bonuses[_b];
        for (var _k = 0; _k < array_length(_bonus.effects); _k++) {
            var _on = _worn >= _bonus.count;
            item__line(_out, _on ? "affix" : "req", T(_on ? "gearfx.set_bonus_on" : "gearfx.set_bonus",
                { count: _bonus.count, text: gear_effect_text(_bonus.effects[_k]) }));
        }
    }
}
