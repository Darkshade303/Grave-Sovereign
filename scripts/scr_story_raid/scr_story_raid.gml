// scr_story_raid (IDE folder Story) — Step 41 part B: the bandit raid on Mournvale (prefix story_raid_).
// Fire is visual only (TODO(step-54): spread, damage): at most RAID_ROOFS emitters on village roofs, a fixed pool of
// smoke and embers, a fixed pool of fire arrows. What burns is derived from flags, so a load or a replay rebuilds it:
//   stage prologue_raid        roofs light one by one as the arrows land
//   stage escape / awakening   every roof burns
//   flag prologue.mournvale_burned  the buildings converge to their burnt variants (one per frame); smoke afterwards
// Also here: who fights whom, and the two ways out of the shackles. Budget: <= 0.4 ms/frame at full fire.

#macro RAID_OWNER      "raid"
#macro RAID_ROOFS      12
#macro RAID_PARTS      120
#macro RAID_ARROWS     20
#macro RAID_KEY        "raid_take_key"
#macro RAID_AXE        "raid_hack_chain"
#macro RAID_REACH      20          // px: close enough to swing
#macro RAID_PAUSE_S    0.9         // from one swing to the next
#macro RAID_RUSH       1.3         // bandits charge this much faster than they walk
#macro RAID_HIT_BANDIT 0.30        // share of a defender's health one bandit blow aims at (armour takes some off)
#macro RAID_HIT_GUARD  0.35        // share of a bandit's health one defender blow takes
#macro RAID_TURNED_HIT 0.06        // a surviving guard's blow on the hero, as a share of its health
#macro RAID_SURVIVORS  3           // defenders left standing when the raid is over
#macro RAID_HOLD_HP    0.85        // health the side that may not fall yet is kept at
#macro RAID_SHOUT_S    4           // seconds between shouts of the guards chasing the hero
// the village proper (tiles): leaving it on any side is where the wounded guard steps in
#macro RAID_VIL_X0     351
#macro RAID_VIL_X1     397
#macro RAID_VIL_Y0     1606
#macro RAID_VIL_Y1     1645
#macro RAID_FAR        5           // tiles past the village edge: the escape lessons are over

/// @function story_raid_init()
/// @description Boot, after light_init, render_init and actor_interact_init.
function story_raid_init() {
    var _R = {
        mode: 0,                                    // 0 off, 1 flames, 2 smoke
        lit: 0, roof_n: 0, roof_x: array_create(RAID_ROOFS, 0), roof_y: array_create(RAID_ROOFS, 0),
        lights: array_create(RAID_ROOFS, -1), emit_t: 0, emit_i: 0, t: 0, extra: 0,
        p_on: array_create(RAID_PARTS, false), p_kind: array_create(RAID_PARTS, 0), p_x: array_create(RAID_PARTS, 0),
        p_y: array_create(RAID_PARTS, 0), p_t: array_create(RAID_PARTS, 0), p_next: 0, p_live: 0,
        a_on: array_create(RAID_ARROWS, false), a_t: array_create(RAID_ARROWS, 0), a_x0: array_create(RAID_ARROWS, 0),
        a_y0: array_create(RAID_ARROWS, 0), a_x1: array_create(RAID_ARROWS, 0), a_y1: array_create(RAID_ARROWS, 0), a_live: 0,
        volley: 0, volley_t: 0, fight_a: [], fight_b: [], ready: {}, walk: {}, burn_i: 0,
        key_on: false, key_x: 0, key_y: 0,
        carry: false, carried: [],
        chasers: [], shout_t: 0, shout_n: 0,
        art: undefined
    };
    global.__raid = _R;
    evt_on("cutscene_retry", RAID_OWNER, function(_p) { story_raid__crowd_end(); });       // never wake up among them
    evt_on("load_finished", RAID_OWNER, function(_p) {          // a load removes the carried actors; drop their ids
        global.__raid.carried = [];
        story_raid__crowd_end();
    });
    actor_interact_handler_register(RAID_KEY, story_raid__take_key);
    actor_interact_handler_register(RAID_AXE, story_raid__hack_chain);
    render_register(RenderPass.ABOVE, RAID_OWNER, story_raid__draw, 20);     // over the roofs
}

/// @function story_raid_clear_scene()
/// @description What belongs to one scene: arrows, the fighting lists, the spots, the hero being overlooked.
function story_raid_clear_scene() {
    var _R = global.__raid;
    for (var _i = 0; _i < RAID_ARROWS; _i++) _R.a_on[_i] = false;
    _R.a_live = 0;
    _R.volley = 0;
    if (!_R.carry) {                                // a carried fight goes on into the next scene
        _R.fight_a = [];
        _R.fight_b = [];
        _R.ready = {};
        _R.walk = {};
    }
    _R.key_on = false;
    actor_interact_unregister_owner(RAID_OWNER);
    var _h = actor_player_hero();
    if (_h != undefined) actor_set_faction_override(_h, "");
}

/// @function story_raid_reset()
/// @description New game / load: no fire until the flags ask for it.
function story_raid_reset() {
    var _R = global.__raid;
    story_raid__crowd_end();
    story_raid_clear_scene();
    _R.mode = 0;
    _R.lit = 0;
    _R.roof_n = 0;
    _R.extra = 0;
    for (var _i = 0; _i < RAID_PARTS; _i++) _R.p_on[_i] = false;
    _R.p_live = 0;
    for (var _k = 0; _k < RAID_ROOFS; _k++) _R.lights[_k] = -1;
    light_remove_owner(RAID_OWNER);
}

// =====================================================================================
// The village
// =====================================================================================

/// @function story_raid_is_village(instance)
/// @returns {Bool} One of Mournvale's roofed buildings (design: tools/worldgen/scenes/build_mournvale.py)
function story_raid_is_village(_I) {
    static _defs = ["peasant_hut", "peasant_house", "butcher_shop", "bakery", "barn", "chapel"];
    return _I.x >= 345 && _I.x <= 402 && _I.y >= 1598 && _I.y <= 1650 && array_contains(_defs, _I.def_id);
}

function story_raid__on_overworld() { return world_maps_active() && world_maps_current_id() == "overworld"; }

/// Roof centres of the village, nearest to the gallows first (that is the order they catch fire).
function story_raid__roofs() {
    var _R = global.__raid;
    var _l = bld_list();
    var _found = [];
    for (var _i = 0; _i < array_length(_l); _i++) {
        var _I = _l[_i];
        if (!story_raid_is_village(_I)) continue;
        var _x = (_I.x + _I.w * 0.5) * TILE, _y = (_I.y + _I.h * 0.55) * TILE;
        array_push(_found, { x: _x, y: _y, d: point_distance(_x, _y, 368 * TILE, 1618 * TILE) });
    }
    array_sort(_found, function(_a, _b) { return sign(_a.d - _b.d); });
    _R.roof_n = min(RAID_ROOFS, array_length(_found));
    for (var _k = 0; _k < _R.roof_n; _k++) { _R.roof_x[_k] = _found[_k].x; _R.roof_y[_k] = _found[_k].y; }
}

/// @function story_raid_fire_mode(stage, active, burned)
/// @description Pure: what the village shows. 0 nothing, 1 flames, 2 smoke.
/// @returns {Real}
function story_raid_fire_mode(_stage, _active, _burned) {
    if (_active && (_stage == "prologue_raid" || _stage == "prologue_escape" || _stage == "prologue_awakening")) return 1;
    return _burned ? 2 : 0;
}

/// One building a frame moves to the state the flag asks for, so at most one stamp re-bakes per frame.
function story_raid__converge(_burned, _active) {
    if (!_burned && !_active) return;
    if (fire_migrated()) return;                                      // Step 54: the plots own the village now (builders rebuild it)
    var _R = global.__raid;
    var _l = bld_list();
    var _n = array_length(_l);
    if (_n == 0) return;
    var _want = _burned ? BLD_BURNT : BLD_INTACT;
    var _M = world_maps_map();
    var _budget = 48;
    while (_budget > 0) {
        _budget -= 1;
        _R.burn_i = (_R.burn_i + 1) mod _n;
        var _I = _l[_R.burn_i];
        if (!story_raid_is_village(_I) || _I.state == _want) continue;
        if (!map_chunk_resident(_M, floor(_I.x * TILE / CHUNK_PX), floor(_I.y * TILE / CHUNK_PX))
            || !map_chunk_resident(_M, floor((_I.x + _I.w) * TILE / CHUNK_PX), floor((_I.y + _I.h) * TILE / CHUNK_PX))) continue;
        bld_set_state(_I.uid, _want);
        return;
    }
}

/// @function story_raid_extra_fires(n)
/// @description Console `fire <n>`: n more emitters around the hero (up to the cap).
/// @returns {Real} Emitters burning now
function story_raid_extra_fires(_n) {
    var _R = global.__raid;
    var _h = actor_player_hero();
    if (_h == undefined) return 0;
    var _r = rng_get("cosmetic");
    _n = clamp(_n, 0, RAID_ROOFS);
    _R.extra = _n;
    _R.roof_n = _n;
    for (var _i = 0; _i < _n; _i++) {
        _R.roof_x[_i] = _h.pos_x + rng_int(_r, -160, 160);
        _R.roof_y[_i] = _h.pos_y + rng_int(_r, -90, 90);
    }
    _R.lit = _n;
    story_raid__lights(0);
    return _n;
}

// =====================================================================================
// Per Step
// =====================================================================================

function story_raid__lights(_n) {
    var _R = global.__raid;
    for (var _i = 0; _i < RAID_ROOFS; _i++) {
        var _on = _i < _n;
        if (_on && _R.lights[_i] < 0)
            _R.lights[_i] = light_add(RAID_OWNER, _R.roof_x[_i], _R.roof_y[_i], 56, make_colour_rgb(238, 149, 48), 1, 0.45);
        else if (!_on && _R.lights[_i] >= 0) { light_remove(_R.lights[_i]); _R.lights[_i] = -1; }
    }
}

function story_raid__part(_kind, _x, _y) {
    var _R = global.__raid;
    var _i = _R.p_next;
    _R.p_next = (_i + 1) mod RAID_PARTS;
    if (!_R.p_on[_i]) _R.p_live += 1;
    _R.p_on[_i] = true;
    _R.p_kind[_i] = _kind;
    _R.p_x[_i] = _x;
    _R.p_y[_i] = _y;
    _R.p_t[_i] = 0;
}

/// @function story_raid_update(tick)
/// @description From story_prologue_update, also after the prologue (the village keeps smoking). tick = sim runs.
function story_raid_update(_tick) {
    var _R = global.__raid;
    if (!story_raid__on_overworld()) {
        if (_R.mode != 0) { _R.mode = 0; story_raid__lights(0); }
        return;
    }
    var _active = story_prologue_active();
    var _burned = story_flag_get("prologue.mournvale_burned") == true && !fire_migrated();
    var _stage = string(story_flag_get("prologue.stage"));
    story_raid__converge(_burned, _active);
    var _mode = (_R.extra > 0) ? 1 : story_raid_fire_mode(_stage, _active, _burned);
    if (_mode != _R.mode) {
        _R.mode = _mode;
        story_raid__lights(0);
        if (_R.extra == 0) { _R.lit = 0; _R.roof_n = 0; }
    }
    if (_mode == 0) return;
    if (_R.roof_n == 0) story_raid__roofs();
    if (_R.extra == 0) {
        if (_mode == 2) _R.lit = min(6, _R.roof_n);
        else if (_stage != "prologue_raid") _R.lit = _R.roof_n;
    }
    story_raid__lights((_mode == 1) ? _R.lit : 0);
    if (!_tick) return;
    _R.t += DT;
    // smoke and embers
    _R.emit_t -= DT;
    if (_R.emit_t <= 0 && _R.lit > 0) {
        _R.emit_t = (_mode == 1) ? 0.06 : 0.3;
        _R.emit_i = (_R.emit_i + 1) mod _R.lit;
        var _r = rng_get("cosmetic");
        var _x = _R.roof_x[_R.emit_i] + rng_int(_r, -12, 12), _y = _R.roof_y[_R.emit_i] + rng_int(_r, -8, 4);
        if (_mode == 2 || rng_int(_r, 0, 2) > 0) story_raid__part(0, _x, _y - 10);
        else story_raid__part(1, _x, _y - 6);
    }
    for (var _i = 0; _i < RAID_PARTS; _i++) {
        if (!_R.p_on[_i]) continue;
        _R.p_t[_i] += DT;
        _R.p_y[_i] -= DT * ((_R.p_kind[_i] == 0) ? 12 : 26);
        _R.p_x[_i] += DT * 6;
        if (_R.p_t[_i] >= ((_R.p_kind[_i] == 0) ? 1.35 : 0.9)) { _R.p_on[_i] = false; _R.p_live -= 1; }
    }
    // fire arrows
    if (_R.volley > 0) {
        _R.volley_t -= DT;
        if (_R.volley_t <= 0) { _R.volley_t = 0.3; story_raid__shoot(); }
    }
    for (var _k = 0; _k < RAID_ARROWS; _k++) {
        if (!_R.a_on[_k]) continue;
        _R.a_t[_k] += DT;
        if (_R.a_t[_k] >= 0.9) {
            _R.a_on[_k] = false;
            _R.a_live -= 1;
            _R.lit = min(_R.roof_n, _R.lit + 1);
        }
    }
    // the fighting
    story_raid__crowd(_stage, _active);
    story_raid__shout();
    if (array_length(_R.fight_a) > 0) {
        story_raid__hold(_R.fight_a, _R.fight_b);
        story_raid__melee(_R.fight_a, _R.fight_b, 1, RAID_HIT_GUARD);
        story_raid__melee(_R.fight_b, _R.fight_a, RAID_RUSH, RAID_HIT_BANDIT);
    }
}

/// @function story_raid_all_lit()
/// @description A skipped volley: every roof is already burning.
function story_raid_all_lit() {
    var _R = global.__raid;
    if (_R.roof_n == 0) story_raid__roofs();
    _R.lit = _R.roof_n;
    _R.volley = 0;
}

/// @function story_raid_volley()
/// @description One flaming arrow for every roof, from the ridge.
function story_raid_volley() {
    var _R = global.__raid;
    if (_R.roof_n == 0) story_raid__roofs();
    _R.volley = _R.roof_n;
    _R.volley_t = 0;
}

function story_raid__shoot() {
    var _R = global.__raid;
    var _target = _R.roof_n - _R.volley;
    _R.volley -= 1;
    var _m = world_marker("overworld", "raid_ridge");
    for (var _i = 0; _i < RAID_ARROWS; _i++) {
        if (_R.a_on[_i]) continue;
        _R.a_on[_i] = true;
        _R.a_t[_i] = 0;
        _R.a_x0[_i] = (_m == undefined) ? _R.roof_x[_target] : _m.x * TILE + (_i mod 6) * 12 - 30;
        _R.a_y0[_i] = (_m == undefined) ? _R.roof_y[_target] - 200 : _m.y * TILE;
        _R.a_x1[_i] = _R.roof_x[_target];
        _R.a_y1[_i] = _R.roof_y[_target];
        _R.a_live += 1;
        return;
    }
}

/// @function story_raid_fight(aids_a, aids_b)
/// @description Both sides walk to the nearest living enemy and trade blows until the scene ends. The actors stay under
///              scene control (no monster brain), so none of them turns back, flees or paces.
function story_raid_fight(_a, _b) {
    var _R = global.__raid;
    _R.fight_a = _a;
    _R.fight_b = _b;
}

function story_raid__melee(_mine, _theirs, _rush, _hit) {
    var _R = global.__raid;
    for (var _i = 0; _i < array_length(_mine); _i++) {
        var _a = actor_get(_mine[_i]);
        if (_a == undefined || !_a.alive || _a.cb == undefined) continue;
        if (_a.state == ActorState.ATTACK) continue;
        var _best = undefined, _bd = infinity;
        for (var _k = 0; _k < array_length(_theirs); _k++) {
            var _t = actor_get(_theirs[_k]);
            if (_t == undefined || !_t.alive) continue;
            var _d = point_distance(_a.pos_x, _a.pos_y, _t.pos_x, _t.pos_y);
            if (_d < _bd) { _best = _t; _bd = _d; }
        }
        _a.vel_x = 0;
        _a.vel_y = 0;
        if (_best == undefined || _a.cb.stagger_t > 0) continue;
        var _ang = point_direction(_a.pos_x, _a.pos_y, _best.pos_x, _best.pos_y);
        _a.facing = combat_face_of(_ang);
        var _key = string(_a.aid);
        if (_bd > RAID_REACH) {
            // no headway since the last look: swing wide for a moment to get round whatever it is
            var _w = _R.walk[$ _key];
            if (_w == undefined) { _w = { px: _a.pos_x, py: _a.pos_y, t: _R.t, turn: 0 }; _R.walk[$ _key] = _w; }
            if (_R.t - _w.t >= 0.4) {
                _w.turn = (point_distance(_a.pos_x, _a.pos_y, _w.px, _w.py) < 5) ? ((_a.aid mod 2 == 0) ? 80 : -80) : 0;
                _w.px = _a.pos_x; _w.py = _a.pos_y; _w.t = _R.t;
            }
            _a.vel_x = lengthdir_x(_a.move_speed * _rush, _ang + _w.turn);
            _a.vel_y = lengthdir_y(_a.move_speed * _rush, _ang + _w.turn);
            continue;
        }
        if (_R.t < (_R.ready[$ _key] ?? 0) || array_length(_a.def.attacks) == 0) continue;
        _R.ready[$ _key] = _R.t + RAID_PAUSE_S + (_a.aid mod 5) * 0.15;
        _a.cb.base_ovr = max(1, ceil(actor_get_hp_max(_best) * _hit));
        combat_attack_start(_a, _a.def.attacks[0], _ang);
    }
}

/// The raid ends with RAID_SURVIVORS defenders: while more than that stand, no bandit can fall; from then on no
/// defender can, as long as a bandit is left.
function story_raid__hold(_def, _band) {
    var _d = story_raid__living(_def);
    if (_d == 0 || story_raid__living(_band) == 0) return;
    var _list = (_d > RAID_SURVIVORS) ? _band : _def;
    for (var _i = 0; _i < array_length(_list); _i++) {
        var _a = actor_get(_list[_i]);
        var _min = ceil(actor_get_hp_max(_a) * RAID_HOLD_HP);
        if (actor_get_hp(_a) < _min) actor_set_hp(_a, _min);
    }
}

/// The guards who turned shout in turn: first the alarm and a threat close together, then one now and then.
function story_raid__shout() {
    var _R = global.__raid;
    var _n = story_raid__living(_R.chasers);
    if (_n == 0) return;
    _R.shout_t -= DT;
    if (_R.shout_t > 0) return;
    var _aid = _R.chasers[_R.shout_n mod _n];
    var _row = dlg_bark_pick(_aid, [((_R.shout_n mod 2) == 0) ? "raid_alarm" : "raid_taunt"]);
    if (_row != undefined) dlg_bark_show(_aid, _row);
    _R.shout_t = (_R.shout_n == 0) ? 1.4 : RAID_SHOUT_S;
    _R.shout_n += 1;
}

/// Takes a scene actor over from the cutscene: it is not removed when the scene ends, it stays without a monster
/// brain, it is never saved, and it cannot hurt the hero.
function story_raid__op_carry(R, trk, c, st) {
    if (R.headless) return true;
    var _R = global.__raid;
    for (var _i = 0; _i < array_length(c.a.actors); _i++) {
        var _slot = c.a.actors[_i];
        var _a = cut_actor(R, _slot);
        if (_a == undefined) continue;
        R.cast[$ _slot].spawned = false;
        for (var _k = array_length(R.held) - 1; _k >= 0; _k--) if (R.held[_k].aid == _a.aid) array_delete(R.held, _k, 1);
        _a.brawl = true;
        array_push(_R.carried, _a.aid);
    }
    _R.carry = true;
    return true;
}

/// The carried fight lives through the raid and the escape until the hero reaches the cairn (op `raid_end`). Nobody new joins: the fallen stay fallen (and a load
/// leaves the village quiet, carried actors are not saved). If the bandits all die while the freed hero is still in
/// the village, the surviving defenders turn on it.
function story_raid__crowd(_stage, _active) {
    var _R = global.__raid;
    if (!_active || (_stage != "prologue_raid" && _stage != "prologue_escape" && _stage != "prologue_awakening")) {
        if (_R.carry) story_raid__crowd_end();
        return;
    }
    if (!_R.carry || _stage != "prologue_escape" || array_length(_R.fight_a) == 0) return;
    if (story_raid__living(_R.fight_b) > 0 || story_raid__hero_side() != "") return;
    if (story_raid__living(_R.fight_a) > 0) story_raid__turn(_R.fight_a);
}

/// Drops the dead from a fighter list. @returns {Real} Still standing
function story_raid__living(_list) {
    for (var _i = array_length(_list) - 1; _i >= 0; _i--) {
        var _a = actor_get(_list[_i]);
        if (_a == undefined || !_a.alive) array_delete(_list, _i, 1);
    }
    return array_length(_list);
}

/// The defenders get their own minds back, with the prisoner as the enemy.
function story_raid__turn(_list) {
    var _h = actor_player_hero();
    if (_h == undefined) return;
    for (var _i = 0; _i < array_length(_list); _i++) {
        var _a = actor_get(_list[_i]);
        if (_a == undefined || _a.ai == undefined || _a.cb == undefined) continue;
        _a.brawl = false;
        actor_set_faction_override(_a, "monsters");
        _a.ai.brain = ai_brain;
        var _m = ai_component(_a);                       // first: it resets the attack damage
        _m.fearless = true;
        _a.cb.base_ovr = max(1, floor(actor_get_hp_max(_h) * RAID_TURNED_HIT));
        ai_engage(_a, _h);
        array_push(global.__raid.chasers, _a.aid);
    }
    global.__raid.shout_t = 0;
    global.__raid.shout_n = 0;
    ui_toast(T("prologue.guards_turn"), "warn");
    array_resize(_list, 0);                              // the scripted fight is over
}

/// The hero is away (or a new game / load): the fighters go.
function story_raid__crowd_end() {
    var _R = global.__raid;
    for (var _i = 0; _i < array_length(_R.carried); _i++) {
        var _a = actor_get(_R.carried[_i]);
        if (_a != undefined && _a.alive) actor_destroy(_a);
    }
    _R.carried = [];
    _R.chasers = [];
    _R.fight_a = [];
    _R.fight_b = [];
    _R.ready = {};
    _R.walk = {};
    _R.carry = false;
}

/// @function story_raid_key_drop()
/// @description Haldane's key lands at the prisoner's side (drawn until the irons are off).
function story_raid_key_drop() {
    var _R = global.__raid;
    var _m = world_marker("overworld", "key_drop");
    if (_m == undefined) return;
    _R.key_on = true;
    _R.key_x = _m.x * TILE + TILE / 2;
    _R.key_y = _m.y * TILE + TILE / 2;
}

/// A small brass key on the boards, with a glint so the eye finds it.
function story_raid__draw_key() {
    var _R = global.__raid;
    var _x = floor(_R.key_x), _y = floor(_R.key_y);
    var _dark = make_colour_rgb(40, 26, 12), _brass = make_colour_rgb(232, 190, 82);
    render_rect(_x - 6, _y - 3, 7, 7, _dark, 1);
    render_rect(_x - 5, _y - 2, 5, 5, _brass, 1);
    render_rect(_x - 3, _y, 1, 1, _dark, 1);
    render_rect(_x, _y - 1, 8, 3, _dark, 1);
    render_rect(_x, _y, 7, 1, _brass, 1);
    render_rect(_x + 4, _y + 1, 3, 3, _dark, 1);
    render_rect(_x + 4, _y + 1, 1, 2, _brass, 1);
    render_rect(_x + 6, _y + 1, 1, 2, _brass, 1);
    if (frac(_R.t * 0.8) < 0.3) {
        render_rect(_x - 4, _y - 9, 1, 5, c_white, 1);
        render_rect(_x - 6, _y - 7, 5, 1, c_white, 1);
    }
}

/// @function story_raid_village_side(tile_x, tile_y)
/// @description Pure: which side of Mournvale a tile lies beyond.
/// @returns {String} "" inside, else "west" | "east" | "north" | "south"
function story_raid_village_side(_tx, _ty) {
    if (_tx < RAID_VIL_X0) return "west";
    if (_tx > RAID_VIL_X1) return "east";
    if (_ty < RAID_VIL_Y0) return "north";
    if (_ty > RAID_VIL_Y1) return "south";
    return "";
}

function story_raid__hero_side() {
    var _h = actor_player_hero();
    if (_h == undefined || !story_raid__on_overworld()) return "";
    return story_raid_village_side(floor(_h.pos_x / TILE), floor(_h.pos_y / TILE));
}

/// RAID_FAR tiles or more outside the village, on any side.
function story_raid__hero_far() {
    var _h = actor_player_hero();
    if (_h == undefined || !story_raid__on_overworld()) return false;
    var _tx = floor(_h.pos_x / TILE), _ty = floor(_h.pos_y / TILE);
    return _tx < RAID_VIL_X0 - RAID_FAR || _tx > RAID_VIL_X1 + RAID_FAR || _ty < RAID_VIL_Y0 - RAID_FAR || _ty > RAID_VIL_Y1 + RAID_FAR;
}

function story_raid__draw() {
    var _R = global.__raid;
    if (_R == undefined || (_R.mode == 0 && _R.p_live == 0 && _R.a_live == 0 && !_R.key_on) || !story_raid__on_overworld()) return;
    if (_R.key_on) story_raid__draw_key();
    if (_R.art == undefined) {
        _R.art = { small: asset_anim("fx/flame_small/play"), large: asset_anim("fx/flame_large/play"),
                   smoke: asset_anim("fx/smoke_puff/play"), ember: asset_anim("fx/ember/play"), arrow: asset_anim("fx/fire_arrow/fly") };
    }
    var _A = _R.art;
    if (_R.mode == 1) {
        for (var _i = 0; _i < _R.lit; _i++) {
            var _x = floor(_R.roof_x[_i]), _y = floor(_R.roof_y[_i]);
            var _t = _R.t + _i * 0.13;
            asset_draw(asset_anim_frame_at(_A.large, _t), _x, _y);
            asset_draw(asset_anim_frame_at(_A.small, _t + 0.2), _x - 14, _y + 5);
            asset_draw(asset_anim_frame_at(_A.small, _t + 0.35), _x + 13, _y + 2);
        }
    }
    for (var _k = 0; _k < RAID_PARTS; _k++) {
        if (!_R.p_on[_k]) continue;
        var _fr = asset_anim_frame_at((_R.p_kind[_k] == 0) ? _A.smoke : _A.ember, _R.p_t[_k]);
        if (_fr >= 0) asset_draw(_fr, floor(_R.p_x[_k]), floor(_R.p_y[_k]));
    }
    for (var _n = 0; _n < RAID_ARROWS; _n++) {
        if (!_R.a_on[_n]) continue;
        var _p = clamp(_R.a_t[_n] / 0.9, 0, 1);
        var _ax = lerp(_R.a_x0[_n], _R.a_x1[_n], _p);
        var _ay = lerp(_R.a_y0[_n], _R.a_y1[_n], _p) - sin(_p * pi) * 60;
        asset_draw(asset_anim_frame_at(_A.arrow, _R.t), floor(_ax), floor(_ay));
    }
}

// =====================================================================================
// Out of the shackles
// =====================================================================================

/// @function story_raid_free()
/// @description Both paths end here, once: shackles off, a dagger and two bandages, bandage on slot 5.
function story_raid_free() {
    actor_interact_unregister_owner(RAID_OWNER);
    global.__raid.key_on = false;
    story_flag_set("prologue.shackled", false);
    if (story_flag_get("prologue.looted") == true) return;
    story_flag_set("prologue.looted", true);
    cut__give_items("rusty_dagger", 1);
    cut__give_items("bandage", 2);
    spell_hotbar_set(4, "item:bandage");
    ui_toast(T("prologue.looted_guard"), "text");
}

/// @function story_raid_spots(on)
/// @description Haldane's dropped key and the axe in the stump.
function story_raid_spots(_on) {
    actor_interact_unregister_owner(RAID_OWNER);
    if (!_on) return;
    story_raid__spot("key_drop", RAID_KEY, "prologue.verb.take_key", 1);
    story_raid__spot("axe_stump", RAID_AXE, "prologue.verb.hack", 2);
}

function story_raid__spot(_marker, _handler, _label, _hold) {
    var _m = world_marker("overworld", _marker);
    if (_m == undefined) return;
    actor_interact_register(InteractKind.GENERIC, "overworld", _m.x * TILE + TILE / 2, _m.y * TILE + TILE / 2,
        [actor_interact_verb(_handler, _label, _handler, _hold)], { owner: RAID_OWNER, range_px: 26, priority: 3 });
}

function story_raid__take_key(_I, _V, _hero) {
    ui_toast(T("prologue.key_used"), "text");           // the key unlocks at once and is spent
    story_raid_free();
    return "";
}

function story_raid__hack_chain(_I, _V, _hero) {
    repeat (3) cut_op__audio("cut_sfx", "axe_on_chain");
    cam_shake(0.35);
    ui_toast(T("prologue.chain_cut"), "text");
    story_raid_free();
    return "";
}

// =====================================================================================
// Scene ops
//   raid_volley · raid_fight {a, b} · raid_carry {actors} · raid_end · raid_strike {actor, target} · key_drop · spawn_ahead {slot, def, tiles} · hero_hidden {on} · side {actors, faction} · free_spots {on} · free_hero
//   wound {actor, hp, frac, level, damage} · aggro {actors} · vitals {hp, mana}
//   toast {text} (the text may use {0} = names on the Grudge List) · prologue_complete
// =====================================================================================

/// @function story_raid_ops_register()
function story_raid_ops_register() {
    story_expr_register("village_left", 0, 0, function(_a) { return story_raid__hero_side() != ""; });
    story_expr_register("village_far", 0, 0, function(_a) { return story_raid__hero_far(); });
    cut_op_register("raid_strike", { extra: true, args: { actor: ["ref", true, ""], target: ["ref", true, ""] },
        start: story_raid__op_strike, skip: cut_op__nothing });
    cut_op_register("key_drop", { extra: true, args: {},
        start: function(R, trk, c, st) { if (!R.headless) story_raid_key_drop(); return true; },
        skip: function(R, trk, c, st) { if (!R.headless) story_raid_key_drop(); return true; } });
    cut_op_register("spawn_ahead", { extra: true, mutates: true,
        args: { slot: ["string", true, ""], def: ["string", true, ""], tiles: ["number", false, 3] },
        start: story_raid__op_ahead, skip: story_raid__op_ahead });
    cut_op_register("raid_volley", { extra: true, args: {},
        start: function(R, trk, c, st) { if (!R.headless) story_raid_volley(); return true; },
        skip: function(R, trk, c, st) { if (!R.headless) story_raid_all_lit(); return true; } });
    cut_op_register("raid_fight", { extra: true, args: { a: ["array", true, []], b: ["array", true, []] },
        start: story_raid__op_fight, skip: story_raid__op_fight });
    cut_op_register("raid_end", { extra: true, args: {},
        start: function(R, trk, c, st) { if (!R.headless) story_raid__crowd_end(); return true; },
        skip: function(R, trk, c, st) { if (!R.headless) story_raid__crowd_end(); return true; } });
    cut_op_register("raid_carry", { extra: true, args: { actors: ["array", true, []] },
        start: story_raid__op_carry, skip: story_raid__op_carry });
    cut_op_register("hero_hidden", { extra: true, args: { on: ["bool", true, true] },
        start: story_raid__op_hidden, skip: story_raid__op_hidden });
    cut_op_register("side", { extra: true, args: { actors: ["array", true, []], faction: ["string", true, ""] },
        start: story_raid__op_side, skip: story_raid__op_side });
    cut_op_register("free_spots", { extra: true, args: { on: ["bool", true, true] },
        start: function(R, trk, c, st) { if (!R.headless) story_raid_spots(c.a.on && story_flag_get("prologue.shackled") == true); return true; },
        skip: function(R, trk, c, st) { if (!R.headless) story_raid_spots(c.a.on && story_flag_get("prologue.shackled") == true); return true; } });
    cut_op_register("free_hero", { extra: true, mutates: true, args: {},
        start: function(R, trk, c, st) { if (!R.headless) story_raid_free(); return true; },
        skip: function(R, trk, c, st) { if (!R.headless) story_raid_free(); return true; } });
    cut_op_register("wound", { extra: true, args: { actor: ["ref", true, ""], hp: ["number", false, 0], frac: ["number", false, 0],
        level: ["number", false, 0], damage: ["number", false, 0] }, start: story_raid__op_wound, skip: cut_op__nothing });
    cut_op_register("aggro", { extra: true, args: { actors: ["array", true, []] }, start: story_raid__op_aggro, skip: cut_op__nothing });
    cut_op_register("vitals", { extra: true, args: { hp: ["number", false, 0], mana: ["number", false, 0] },
        start: story_raid__op_vitals, skip: story_raid__op_vitals });
    cut_op_register("toast", { extra: true, args: { text: ["string", true, ""] },
        start: function(R, trk, c, st) { if (!R.headless) ui_toast(T(c.a.text, [array_length(story_grudge_list())]), "text"); return true; },
        skip: cut_op__nothing });
    cut_op_register("prologue_complete", { extra: true, mutates: true, args: {},
        start: function(R, trk, c, st) { if (!R.headless) story_prologue__complete(); return true; },
        skip: function(R, trk, c, st) { if (!R.headless) story_prologue__complete(); return true; } });
}

/// A visible swing at a scene actor (the fall itself is scripted by the ops after it).
function story_raid__op_strike(R, trk, c, st) {
    if (R.headless) return true;
    var _a = cut_actor(R, c.a.actor);
    var _t = cut_actor(R, c.a.target);
    if (_a == undefined || _t == undefined || array_length(_a.def.attacks) == 0) return true;
    combat_attack_start(_a, _a.def.attacks[0], point_direction(_a.pos_x, _a.pos_y, _t.pos_x, _t.pos_y));
    cam_shake(0.4);
    return true;
}

/// Puts a new actor behind the hero: `tiles` back toward the village, from the side the hero is leaving by.
function story_raid__op_ahead(R, trk, c, st) {
    var _h = cut_actor(R, "$hero");
    if (_h == undefined) return true;
    var _side = R.headless ? "west" : story_raid__hero_side();
    var _dx = (_side == "east") ? 1 : ((_side == "north" || _side == "south") ? 0 : -1);
    var _dy = (_side == "north") ? -1 : ((_side == "south") ? 1 : 0);
    var _px = _h.pos_x - _dx * c.a.tiles * TILE, _py = _h.pos_y - _dy * c.a.tiles * TILE;      // from the village side
    var _face = actor_facing_name(cut__facing_to(_dx, _dy));
    if (cut__spawn(R, c.a.slot, c.a.def, _px, _py, _face, false, true) == undefined)
        cut__missing(R, c, "actor def '" + c.a.def + "'");
    return true;
}

/// Actor ids of the named slots that exist.
function story_raid__aids(R, _slots) {
    var _out = [];
    for (var _i = 0; _i < array_length(_slots); _i++) {
        var _a = cut_actor(R, _slots[_i]);
        if (_a != undefined) array_push(_out, _a.aid);
    }
    return _out;
}

function story_raid__op_fight(R, trk, c, st) {
    if (!R.headless) story_raid_fight(story_raid__aids(R, c.a.a), story_raid__aids(R, c.a.b));
    return true;
}

/// Puts cast actors on another side (bystanders the raiders leave alone).
function story_raid__op_side(R, trk, c, st) {
    if (R.headless) return true;
    for (var _i = 0; _i < array_length(c.a.actors); _i++) {
        var _a = cut_actor(R, c.a.actors[_i]);
        if (_a != undefined) actor_set_faction_override(_a, c.a.faction);
    }
    return true;
}

/// The raiders overlook a shackled prisoner (and the scene's bystanders) until this is turned off.
function story_raid__op_hidden(R, trk, c, st) {
    if (R.headless) return true;
    var _h = actor_player_hero();
    if (_h != undefined) actor_set_faction_override(_h, c.a.on ? "wildlife" : "");
    return true;
}

function story_raid__op_wound(R, trk, c, st) {
    if (R.headless) return true;
    var _a = cut_actor(R, c.a.actor);
    var _h = actor_player_hero();
    if (_a == undefined || _h == undefined) return true;
    ai_component(_a);                                   // the brain's memory resets the attack damage: make it first
    if (c.a.level > 0) stats_set_level_flat(_a, c.a.level);
    if (c.a.hp > 0) actor_set_hp(_a, c.a.hp);
    else if (c.a.frac > 0) actor_set_hp(_a, ceil(actor_get_hp_max(_a) * c.a.frac));
    if (c.a.damage > 0 && _a.cb != undefined) _a.cb.base_ovr = max(1, floor(actor_get_hp_max(_h) * c.a.damage));
    return true;
}

function story_raid__op_aggro(R, trk, c, st) {
    if (R.headless) return true;
    var _h = actor_player_hero();
    if (_h == undefined) return true;
    for (var _i = 0; _i < array_length(c.a.actors); _i++) {
        var _a = cut_actor(R, c.a.actors[_i]);
        if (_a != undefined) ai_engage(_a, _h);
    }
    return true;
}

/// hp / mana as shares of the maximum (0 = leave it).
function story_raid__op_vitals(R, trk, c, st) {
    if (R.headless) return true;
    var _h = actor_player_hero();
    if (_h == undefined) return true;
    if (c.a.hp > 0) actor_set_hp(_h, max(1, ceil(actor_get_hp_max(_h) * c.a.hp)));
    if (c.a.mana > 0) actor_set_mana(_h, actor_get_mana_max(_h) * c.a.mana);
    return true;
}
