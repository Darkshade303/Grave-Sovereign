// scr_ai_arena (IDE folder Debug) — Step 47 part B2: the parity arena (`npc arena`) and the `npcfight.*` selftests.
// One encounter is fought twice: on a private map with the real brains, combat and spells at a fixed DT (no drawing),
// and through the Step 45 resolver the way a trip off screen is. A whole detailed encounter runs inside one call, so
// the private actors never meet the game's own update. Docs: docs/systems/npc_ai.md.

#macro AIARENA_CAP_S 120         // a detailed encounter that lasts longer counts as lost

/// @function ai_arena_init()
function ai_arena_init() {
    global.__aiarena = { job: undefined, tol: data_bal("parity.tolerance", 0.15), slice: data_bal("parity.slice_ms", 10) };
    con_register("npc arena", "npc arena <class|all> [n] [level] [species]: compare fights on and off screen", ai_arena__cmd,
        [{ name: "cls", type: "string" }, { name: "n", type: "int", optional: true, def: 200 },
         { name: "level", type: "int", optional: true, def: 10 }, { name: "species", type: "string", optional: true, def: "wolf" }]);
}

/// The monster level whose strength is closest to a comfortable target for this power, and the pack size.
function ai_arena__foe(_species, _power) {
    var _D = actor_def(_species);
    var _goal = _power * global.__aitrip.target;
    var _best = 1, _danger = 1, _off = infinity;
    for (var _lv = 1; _lv <= 100; _lv++) {
        var _d = sqrt(max(1, actor_creature_stat(_D.hp, _D.growth_hp, _lv, _D.level)) * max(1, actor_creature_stat(_D.damage, _D.growth_dmg, _lv, _D.level)));
        if (abs(_d - _goal) < _off) { _off = abs(_d - _goal); _best = _lv; _danger = _d; }
    }
    return { id: _species, level: _best, danger: _danger, want: clamp(floor(1 + 3 * _power / max(1, _danger)), 1, global.__aitrip.max_kills) };
}

/// Crowns of one loot struct.
function ai_arena__value(_loot) {
    var _v = _loot.gold + _loot.goods;
    for (var _i = 0; _i < array_length(_loot.gear); _i++) _v += _loot.gear[_i];
    return _v;
}

/// @function ai_arena_abstract(class_id, level, foe, seed)
/// @returns {Struct} {win, downed, loss, loot} of one trip fight through sim_fight_group
function ai_arena_abstract(_cls, _level, _F, _seed) {
    var _G = global.__aitrip;
    var _foes = array_create(_F.want, undefined);
    for (var _f = 0; _f < _F.want; _f++) _foes[_f] = { aid: -1 - _f, pw: _F.danger * _G.encounter / _F.want };
    var _res = sim_fight_group([{ aid: -1000, pw: ai_npc_power(_cls, _level, 2) }], _foes, _seed, false);
    ai_trip__clear_pack(_res, [{ aid: -1000, pw: 1 }], _foes);
    var _out = { win: _res.winner == 0, downed: false, loss: 0, loot: 0, kills: 0, retreated: false };
    var _loot = { gold: 0, gear: [], goods: 0 };
    var _kills = 0;
    for (var _d = 0; _d < array_length(_res.casualties); _d++) {
        if (_res.casualties[_d].side == 0) { _out.downed = true; continue; }
        ai_trip__loot(_F.id, _F.level, rng_hash(_seed, 100 + _kills, SIM_SALT), _loot);
        _kills += 1;
    }
    _out.kills = _kills;
    for (var _h = 0; _h < array_length(_res.hp_loss); _h++) if (_res.hp_loss[_h].id == -1000) _out.loss = _res.hp_loss[_h].loss;
    if (npc_party_role(_cls) == "healer") _out.loss *= _G.healer;
    if (_out.downed) _out.loss = 0.95;
    _out.retreated = !_out.downed && _out.loss > 1 - _G.retreat;       // a trip would turn back
    _out.loot = ai_arena__value(_loot);
    return _out;
}

/// One frame of one arena actor (the parts of tick_detailed a fight needs; no animation, no walls).
function ai_arena__tick(_a) {
    if (!_a.alive || _a.pending) return;
    if (_a.hitstop > 0) { _a.hitstop -= 1; return; }
    var _A = global.__actor;
    _a.state_time += DT;
    if (_a.invuln_t > 0) _a.invuln_t = max(0, _a.invuln_t - DT);
    if (_A.hook_stat_tick != undefined) _A.hook_stat_tick(_a, 1);
    if (_A.hook_combat_tick != undefined) _A.hook_combat_tick(_a, 1);
    if (!_a.alive || _a.pending) return;
    if (_a.ai.brain != undefined && _a.ai.brain != npc__brain_idle) _a.ai.brain(_a, 1);
    actor__state_machine(_a, 1);
    actor_set_pos(_a, clamp(_a.pos_x + _a.vel_x * DT, 32, 736), clamp(_a.pos_y + _a.vel_y * DT, 32, 736));
}

function ai_arena__spawn(_def, _x, _y) {
    var _a = actor_create(_def, ACTOR_SELFTEST_MAP, _x, _y, { no_nudge: true, transient: true });
    if (_a == undefined) throw "arena: cannot create " + _def;
    actor__set_tier(_a, ActorTier.ACTIVE);
    return _a;
}

/// @function ai_arena_detailed(class_id, level, foe, seed)
/// @description The foes come one after another, as a hunt does. Game state touched by combat is put back.
/// @returns {Struct} {win, downed, loss, loot, kills, frames}
function ai_arena_detailed(_cls, _level, _F, _seed) {
    var _G = global.__ai;
    var _C = global.__combat;
    var _was = { map: _G.test_map, hero: _G.test_hero, on: _G.on, vm: _G.vision_mult, god: _C.god, shake: _C.cfg.shake_scale,
        rc: rng_state_get(global.rng.combat), ra: rng_state_get(global.rng.ai) };
    _G.test_map = selftest__nav_map(48, 48, selftest__nav_cells(48, 48, 0));
    _G.test_hero = -1; _G.on = true; _G.vision_mult = 1;
    _C.god = false; _C.cfg.shake_scale = 0; _C.no_corpse = true;
    rng_state_set(global.rng.combat, rng_state_get(rng_stream_create("arena_combat", _seed)));
    rng_state_set(global.rng.ai, rng_state_get(rng_stream_create("arena_ai", _seed)));
    var _out = { win: false, downed: false, loss: 0, loot: 0, kills: 0, frames: 0, retreated: false };
    try {
        var _n = ai_arena__spawn(NPC_DEF, 384, 384);
        stats_set_npc(_n, _level, npc_attributes({ cls: _cls, level: _level }));
        ai_npc_equip(_n, _cls, _level, 2, global.__aitrip.retreat);
        var _kit = _n.ai.kit;
        var _loot = { gold: 0, gear: [], goods: 0 };
        var _foe = undefined;
        var _wait = 0;
        var _cap = AIARENA_CAP_S * 60;
        while (_out.frames < _cap) {
            if (_foe == undefined) {
                if (_wait <= 0) {
                    var _ang = rng_hash01(_seed, 500 + _out.kills, SIM_SALT) * 360;
                    _foe = ai_arena__spawn(_F.id, clamp(_n.pos_x + lengthdir_x(90, _ang), 40, 728), clamp(_n.pos_y + lengthdir_y(90, _ang), 40, 728));
                    spawn_apply_level(_foe, _F.level);
                    var _fm = ai_component(_foe);
                    _fm.fearless = true; _fm.leash = 100000; _fm.think_acc = 0;
                    ai_engage(_foe, _n);
                } else _wait -= 1;
            }
            if (_foe != undefined && _n.ai.brain != ai_npc_brain) {
                ai_npc_engage(_n, _foe);
                ai_component(_n).think_acc = 0;
            }
            _G.frame += 1;
            _G.rays = 0;
            ai_arena__tick(_n);
            if (_foe != undefined) ai_arena__tick(_foe);
            combat_projectiles_update(ACTOR_SELFTEST_MAP, _G.test_map, true);
            spell_tick_all(DT, ACTOR_SELFTEST_MAP);
            _out.frames += 1;
            if (_foe != undefined && !_foe.alive) {
                ai_trip__loot(_F.id, _F.level, rng_hash(_seed, 100 + _out.kills, SIM_SALT), _loot);
                _out.kills += 1;
                _foe = undefined;
                _wait = 30;
                if (_out.kills >= _F.want) { _out.win = true; break; }
            }
            if (!_n.alive || _kit.retreated || ai_npc_downed(_n)) break;
        }
        _out.downed = !_n.alive || ai_npc_downed(_n);
        _out.retreated = _kit.retreated && !_out.downed;
        _out.loss = 1 - actor_get_hp(_n) / max(1, actor_get_hp_max(_n));
        _out.loot = ai_arena__value(_loot);
    } finally {
        combat_projectiles_update(ACTOR_SELFTEST_MAP, undefined, true);
        actor__destroy_map_now(ACTOR_SELFTEST_MAP);
        map_destroy(_G.test_map);
        _G.test_map = _was.map; _G.test_hero = _was.hero; _G.on = _was.on; _G.vision_mult = _was.vm;
        _C.god = _was.god; _C.cfg.shake_scale = _was.shake; _C.no_corpse = false;
        rng_state_set(global.rng.combat, _was.rc);
        rng_state_set(global.rng.ai, _was.ra);
    }
    return _out;
}

// =====================================================================================
// Console run (a few encounters per frame)
// =====================================================================================

function ai_arena__sums() { return { win: 0, downed: 0, loss: 0, loot: 0, frames: 0, kills: 0, retreat: 0 }; }

function ai_arena__add(_S, _r) {
    _S.win += _r.win ? 1 : 0;
    _S.downed += _r.downed ? 1 : 0;
    _S.loss += _r.loss;
    _S.loot += _r.loot;
    _S.frames += _r[$ "frames"] ?? 0;
    _S.kills += _r.kills;
    _S.retreat += _r.retreated ? 1 : 0;
}

function ai_arena__cmd(_a) {
    var _R = global.__aiarena;
    if (_R.job != undefined) { con_warn("an arena run is already going"); return; }
    if (actor_def(_a.species) == undefined) { con_error("no species '" + _a.species + "'"); return; }
    var _list = [];
    var _cls = global.__npc.classes;
    for (var _i = 0; _i < array_length(_cls); _i++) {
        if (_cls[_i].mode == "adventurer" && (_a.cls == "all" || _a.cls == _cls[_i].id)) array_push(_list, _cls[_i].id);
    }
    if (array_length(_list) == 0) { con_error("'" + _a.cls + "' is not an adventurer class (tradespeople do not hunt)"); return; }
    _R.job = { list: _list, ci: 0, i: 0, n: max(1, _a.n), level: clamp(_a.level, 1, 100), species: _a.species,
        on: ai_arena__sums(), off: ai_arena__sums(), passed: 0, rows: [] };
    con_ok("arena: " + string(array_length(_list)) + " class(es) x " + string(_R.job.n) + " encounters with " + _a.species + "; results follow");
}

/// @function ai_arena_update()
/// @description obj_game Step: nothing unless `npc arena` runs; then up to parity.slice_ms of encounters.
function ai_arena_update() {
    var _R = global.__aiarena;
    var _J = _R.job;
    if (_J == undefined) return;
    var _t0 = get_timer();
    while (_J.ci < array_length(_J.list) && get_timer() - _t0 < _R.slice * 1000) {
        var _cls = _J.list[_J.ci];
        var _F = ai_arena__foe(_J.species, ai_npc_power(_cls, _J.level, 2));
        var _seed = rng_hash(4747 + _J.ci, _J.i, SIM_SALT);
        try {
            ai_arena__add(_J.off, ai_arena_abstract(_cls, _J.level, _F, _seed));
            ai_arena__add(_J.on, ai_arena_detailed(_cls, _J.level, _F, _seed));
        } catch (_e) {
            log_error("arena", string(_e));
            con_error("arena stopped: see the log");
            _R.job = undefined;
            return;
        }
        _J.i += 1;
        if (_J.i < _J.n) continue;
        ai_arena__report(_J, _cls, _F);
        _J.ci += 1;
        _J.i = 0;
        _J.on = ai_arena__sums();
        _J.off = ai_arena__sums();
    }
    if (_J.ci >= array_length(_J.list)) {
        ai_arena__say("summary  (on screen / off screen)");
        for (var _s = 0; _s < array_length(_J.rows); _s++) ai_arena__say(_J.rows[_s]);
        ai_arena__say("arena done: " + string(_J.passed) + " of " + string(array_length(_J.list)) + " classes within " + string(round(_R.tol * 100)) + " %");
        _R.job = undefined;
    }
}

function ai_arena__say(_text) {
    con_print(_text);
    log_info("arena", _text);
}

/// Win and downed rates are compared in points, loot as a share of the off-screen value.
function ai_arena__report(_J, _cls, _F) {
    var _n = _J.n;
    var _tol = global.__aiarena.tol;
    var _w1 = _J.on.win / _n, _w0 = _J.off.win / _n;
    var _d1 = _J.on.downed / _n, _d0 = _J.off.downed / _n;
    var _l1 = _J.on.loot / _n, _l0 = _J.off.loot / _n;
    var _ok = abs(_w1 - _w0) <= _tol && abs(_d1 - _d0) <= _tol && abs(_l1 - _l0) <= _tol * max(1, _l0);
    if (_ok) _J.passed += 1;
    var _pct = function(_v) { return string(round(_v * 100)) + "%"; };
    array_push(_J.rows, string_copy(_cls + "        ", 1, 8) + (_ok ? "OK  " : "OFF ") + "win " + _pct(_w1) + "/" + _pct(_w0) + "  down " + _pct(_d1) + "/" + _pct(_d0)
        + "  hp lost " + _pct(_J.on.loss / _n) + "/" + _pct(_J.off.loss / _n) + "  loot " + string(round(_l1)) + "/" + string(round(_l0))
        + "  back " + _pct(_J.on.retreat / _n) + "/" + _pct(_J.off.retreat / _n));
    ai_arena__say(_cls + " vs " + string(_F.want) + " x " + _F.id + " level " + string(_F.level) + (_ok ? "  OK" : "  OFF"));
    ai_arena__say("  on screen:  win " + _pct(_w1) + ", downed " + _pct(_d1) + ", hp lost " + _pct(_J.on.loss / _n)
        + ", loot " + string(round(_l1)) + ", " + string(round(_J.on.frames / _n / 60)) + " s"
        + ", kills " + string(round(_J.on.kills / _n * 10) / 10) + ", turned back " + _pct(_J.on.retreat / _n));
    ai_arena__say("  off screen: win " + _pct(_w0) + ", downed " + _pct(_d0) + ", hp lost " + _pct(_J.off.loss / _n) + ", loot " + string(round(_l0))
        + ", kills " + string(round(_J.off.kills / _n * 10) / 10) + ", would turn back " + _pct(_J.off.retreat / _n));
}

// =====================================================================================
// Selftests
// =====================================================================================

/// @function selftest_register_npcfight()
function selftest_register_npcfight() {
    selftest_register("npcfight.abilities", ai_arena_test__abilities);
    selftest_register("npcfight.spared", ai_arena_test__spared);
    selftest_register("npcfight.possess", ai_arena_test__possess);
    selftest_register("npcfight.loot", ai_arena_test__loot);
    selftest_register("npcfight.parity_smoke", ai_arena_test__parity);
}

/// A person with fighting numbers on the selftest map.
function ai_arena_test__person(_cls, _x, _y) {
    var _a = selftest__cb_actor(NPC_DEF, _x, _y);
    stats_set_npc(_a, 10, npc_attributes({ cls: _cls, level: 10 }));
    ai_npc_equip(_a, _cls, 10, 2, 0.35);
    return _a;
}

function ai_arena_test__abilities() {
    assert_true(spell_def("npc_mend") != undefined && !array_contains(spell_ids(), "npc_mend"), "castable, not a hero spell");
    assert_true(!spell_learn("npc_mend"), "the hero cannot learn it");
    var _st = selftest__cb_begin();
    try {
        var _c = ai_arena_test__person("cleric", 200, 200);
        var _k = ai_arena_test__person("knight", 230, 200);
        actor_set_hp(_k, actor_get_hp_max(_k) * 0.3);
        var _before = actor_get_hp(_k);
        var _mana = actor_get_mana(_c);
        assert_eq(spell_cast(_c, "npc_mend", { x: 230, y: 200, angle: 0, aid: _k.aid }), "", "a person casts without a book");
        assert_true(actor_get_hp(_k) > _before, "the ally is healed");
        assert_true(actor_get_mana(_c) < _mana, "mana was spent");
    } finally {
        selftest__cb_end(_st);
    }
    return true;
}

function ai_arena_test__spared() {
    var _st = selftest__cb_begin();
    try {
        var _n = ai_arena_test__person("knight", 200, 200);
        var _w = selftest__cb_actor("wolf", 220, 200);
        var _S = combat_snapshot(global.__combat.S, _w, combat_attack("dev_dmg"), 100000);
        combat_deal(_S, _n);
        assert_true(_n.alive, "a monster never kills an adventurer");
        assert_true(ai_npc_downed(_n), "downed instead");
        assert_true(!ai__valid_target(_w, _n), "and left alone");
    } finally {
        selftest__cb_end(_st);
    }
    return true;
}

function ai_arena_test__possess() {
    assert_true(tree_system_registered("possess"), "the tree node is live");
    var _st = selftest__cb_begin();
    try {
        var _m = selftest__cb_actor("st_cb_minion", 200, 200);
        var _w = selftest__cb_actor("wolf", 220, 200);
        var _s = selftest__cb_actor("skeleton", 240, 200);
        assert_true(spell_possessable(_w) && !spell_possessable(_s), "the living only");
        assert_true(!combat_status_apply(_s, "charmed", 5), "undead are immune to the status too");
        assert_true(combat_status_apply(_w, "charmed", 5, 1, _m.aid), "applied");
        assert_eq(actor_faction_of(_w), "player", "takes the caster's side");
        assert_eq(actor_relation(_w, _m), ActorRel.FRIENDLY, "friendly to the caster");
        selftest__cb_tick(_w, 6 * 60);
        assert_eq(actor_faction_of(_w), "monsters", "it ends");
        combat_status_apply(_w, "charmed", 5, 1, _m.aid);
        var _S = selftest__cb_env(actor_get_hp_max(_w) * 0.3, 0);
        combat_deal(_S, _w);
        assert_true(_w.alive && combat_status_find(_w, "charmed") < 0, "a heavy blow breaks it");
        assert_eq(actor_faction_of(_w), "monsters", "side restored");
    } finally {
        selftest__cb_end(_st);
    }
    return true;
}

function ai_arena_test__loot() {
    var _st = selftest__cb_begin();
    var _by = global.__npc.by_id;
    var _kills = global.__aitrip.kills;
    var _p = npc_goal_test__person("knight", "fighter", 20);
    _p.npc_id = -9101;
    _by[$ "-9101"] = _p;
    try {
        var _w = selftest__cb_actor("wolf", 220, 200);
        _w.cb.last_kind = CombatCredit.NPC;
        _w.cb.last_aid = -9101;
        assert_true(ai_npc_take_loot(_w), "the person's kill");
        assert_true(_p.goal.loot > 0 && _p.goal.seen == 1, "carried home and counted for the trip");
        _w.cb.con_n = 1;
        _w.cb.con_kind[0] = CombatCredit.PLAYER;
        assert_true(!ai_npc_take_loot(_w), "left for the player who helped");
    } finally {
        variable_struct_remove(_by, "-9101");
        global.__aitrip.kills = _kills;
        selftest__cb_end(_st);
    }
    return true;
}

function ai_arena_test__parity() {
    var _F = ai_arena__foe("wolf", ai_npc_power("knight", 10, 2));
    _F.want = 1;
    var _a = ai_arena_detailed("knight", 10, _F, 11);
    var _b = ai_arena_detailed("knight", 10, _F, 11);
    assert_true(_a.frames < AIARENA_CAP_S * 60, "the fight ends");
    assert_true(_a.kills == 1 || _a.loss > 0.5, "somebody got hurt badly or died");
    assert_true(_a.kills == _b.kills && _a.frames == _b.frames, "the same seed gives the same fight");
    var _o = ai_arena_abstract("knight", 10, _F, 11);
    assert_true(_o.loss > 0, "the resolver answers for the same encounter");
    return true;
}
