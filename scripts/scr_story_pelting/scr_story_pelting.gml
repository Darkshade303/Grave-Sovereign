// scr_story_pelting (IDE folder Story) — Step 40: the crowd throws things (prefix story_pelt_). Step 41 reuses it.
// Throwers are actors; each throws when the hero is in range AND has walked prologue.pelt_travel_px since that
// thrower's last throw, so standing still adds no hits. The release is the attack_melee hit frame. Projectiles and
// splats are fixed pools (prologue.pelt_cap), no per-frame allocation. Damage goes through combat_deal with a floor
// (non-lethal). Jeers are barks with the `pelting` trigger, at least prologue.jeer_gap_s apart.
// Events: pelt_hit {thrower, damage}. Budget: <= 0.15 ms/frame with 12 throwers and 24 live pelts.

#macro PELT_OWNER      "pelting"
#macro PELT_HIT_PX     14         // the hero this close to the landing spot is hit
#macro PELT_SPEED      150        // px/s along the ground
#macro PELT_ARC_PX     18         // height of the throw at its middle
#macro PELT_RELEASE_S  0.143      // attack_melee: hit frame 2 at 14 fps
#macro PELT_SWING_S    0.286      // 4 frames at 14 fps
#macro PELT_ROCK       2          // kind: 0 cabbage, 1 turnip, 2 rock

/// @function story_pelt_init()
/// @description Boot, after combat_init and render_init.
function story_pelt_init() {
    var _cap = max(1, floor(data_bal("prologue.pelt_cap", 24)));
    var _P = {
        cap: _cap, throwers: [], travel: 0, last_x: 0, last_y: 0, have_last: false, jeer_t: 0,
        live: array_create(_cap, false), t: array_create(_cap, 0), dur: array_create(_cap, 1),
        x0: array_create(_cap, 0), y0: array_create(_cap, 0), x1: array_create(_cap, 0), y1: array_create(_cap, 0),
        kind: array_create(_cap, 0), from: array_create(_cap, -1), force: array_create(_cap, false),
        fx_on: array_create(_cap, false), fx_t: array_create(_cap, 0), fx_x: array_create(_cap, 0), fx_y: array_create(_cap, 0),
        fx_kind: array_create(_cap, 0), fx_next: 0,
        live_n: 0, fx_n: 0, map_id: "", frames: undefined, anims: [-1, -1],
        snap: combat__snap_new(), hits: 0, thrown: 0,
        gauntlet: false, gap_t: 0, named: {},           // Step 41: Mournvale's damage numbers and named throwers
        drawer: -1
    };
    _P.snap.dot = true;                 // fixed damage: no variance or crit draws, no i-frames
    _P.drawer = rq_drawer_register("story_pelt", story_pelt__draw);
    global.__pelt = _P;
    render_register(RenderPass.ENTITIES, PELT_OWNER, story_pelt__submit, 21);
}

/// @function story_pelt_clear()
/// @description Drops throwers, projectiles and splats.
function story_pelt_clear() {
    var _P = global.__pelt;
    for (var _t = 0; _t < array_length(_P.throwers); _t++) {
        var _a = actor_get(_P.throwers[_t].aid);
        if (_a != undefined) _a.clip_ovr = -1;
    }
    _P.throwers = [];
    for (var _i = 0; _i < _P.cap; _i++) { _P.live[_i] = false; _P.fx_on[_i] = false; }
    _P.live_n = 0;
    _P.fx_n = 0;
    _P.have_last = false;
    _P.jeer_t = 0;
    _P.gauntlet = false;
    _P.gap_t = 0;
    _P.named = {};
}

/// @function story_pelt_gauntlet(on)
/// @description Step 41: vegetables and rocks hurt differently and at most one lands per prologue.pelt_hit_gap_s.
function story_pelt_gauntlet(_on) { global.__pelt.gauntlet = _on; }

/// @function story_pelt_named(aid, grudge_id)
/// @description Damage from this thrower is counted on that Grudge List entry.
function story_pelt_named(_aid, _entry) {
    global.__pelt.gauntlet = true;
    global.__pelt.named[$ string(_aid)] = _entry;
}

/// @function story_pelt_fraction(gauntlet, kind)
/// @returns {Real} Share of maximum health one hit takes
function story_pelt_fraction(_gauntlet, _kind) {
    if (!_gauntlet) return data_bal("prologue.pelt_damage", 0.015);
    return (_kind == PELT_ROCK) ? data_bal("prologue.pelt_rock_damage", 0.03) : data_bal("prologue.pelt_veg_damage", 0.02);
}

/// @function story_pelt_add(aid)
function story_pelt_add(_aid) {
    var _P = global.__pelt;
    for (var _i = 0; _i < array_length(_P.throwers); _i++) if (_P.throwers[_i].aid == _aid) return;
    array_push(_P.throwers, { aid: _aid, at: _P.travel, cd: 0, swing: -1, released: false });
}

/// @function story_pelt_live()
/// @returns {Real} Projectiles in the air
function story_pelt_live() { return global.__pelt.live_n; }

/// @function story_pelt_should_throw(in_range, travelled_px, need_px, cooldown_s)
/// @description Pure trigger rule: position and movement, never time alone.
/// @returns {Bool}
function story_pelt_should_throw(_in_range, _travelled, _need, _cd) {
    return _in_range && _travelled >= _need && _cd <= 0;
}

/// @function story_pelt_throw(thrower_aid, hero, [force], [kind])
/// @description Puts one thing in the air from the thrower to where the hero is. force = it always hits (dev).
/// @returns {Bool} False when the pool is full
function story_pelt_throw(_aid, _hero, _force = false, _kind = -1) {
    var _P = global.__pelt;
    var _slot = -1;
    for (var _i = 0; _i < _P.cap; _i++) if (!_P.live[_i]) { _slot = _i; break; }
    if (_slot < 0) return false;
    var _a = actor_get(_aid);
    var _r = rng_get("cosmetic");
    var _sx, _sy;
    if (_a != undefined) { _sx = _a.pos_x; _sy = _a.pos_y - 12; }
    else { var _ang = rng_int(_r, 0, 359); _sx = _hero.pos_x + lengthdir_x(64, _ang); _sy = _hero.pos_y + lengthdir_y(48, _ang) - 12; }
    _P.x0[_slot] = _sx;
    _P.y0[_slot] = _sy;
    _P.x1[_slot] = _hero.pos_x + rng_int(_r, -5, 5);
    _P.y1[_slot] = _hero.pos_y - 8 + rng_int(_r, -4, 4);
    _P.dur[_slot] = clamp(point_distance(_sx, _sy, _P.x1[_slot], _P.y1[_slot]) / PELT_SPEED, 0.2, 0.8);
    _P.t[_slot] = 0;
    _P.kind[_slot] = (_kind < 0) ? rng_int(_r, 0, 2) : _kind;
    _P.from[_slot] = _aid;
    _P.force[_slot] = _force;
    _P.live[_slot] = true;
    _P.live_n += 1;
    _P.thrown += 1;
    _P.map_id = _hero.map_id;
    return true;
}

/// @function story_pelt_hit(thrower_aid, hero, [kind])
/// @description One hit: ceil(fraction x max hp), never below pelt_floor of max hp.
/// @returns {Real} hp removed
function story_pelt_hit(_aid, _hero, _kind = 0) {
    var _P = global.__pelt;
    var _S = _P.snap;
    _S.att = _aid;
    _S.base = ceil(actor_get_hp_max(_hero) * story_pelt_fraction(_P.gauntlet, _kind));
    _S.floor_frac = data_bal("prologue.pelt_floor", 0.25);
    _S.map = _hero.map_id;
    var _R = combat_deal(_S, _hero);
    var _done = _R.hp;
    actor_set_state(_hero, ActorState.HURT);
    _P.hits += 1;
    var _entry = _P.named[$ string(_aid)];
    if (_entry != undefined) story_grudge_damage(_entry, _done);
    var _p = evt_scratch();
    _p.thrower = _aid;
    _p.damage = _done;
    evt_emit("pelt_hit", _p);
    return _done;
}

/// @function story_pelt_jeer(aids)
/// @description One crowd member shouts (the gap rule applies). Returns true when a bubble went up.
/// @returns {Bool}
function story_pelt_jeer(_aids) {
    var _P = global.__pelt;
    var _n = array_length(_aids);
    if (_P.jeer_t > 0 || _n == 0) return false;
    var _aid = _aids[rng_int(rng_get("cosmetic"), 0, _n - 1)];
    var _row = dlg_bark_pick(_aid, ["pelting"]);
    if (_row == undefined) return false;
    dlg_bark_show(_aid, _row);
    _P.jeer_t = data_bal("prologue.jeer_gap_s", 2.5);
    return true;
}

function story_pelt__splat(_x, _y, _kind) {
    var _P = global.__pelt;
    var _i = _P.fx_next;
    _P.fx_next = (_i + 1) mod _P.cap;
    if (!_P.fx_on[_i]) _P.fx_n += 1;
    _P.fx_on[_i] = true;
    _P.fx_t[_i] = 0;
    _P.fx_x[_i] = _x;
    _P.fx_y[_i] = _y;
    _P.fx_kind[_i] = (_kind == 2) ? 1 : 0;       // rock = dust, vegetables = splat
}

/// @function story_pelt_update(tick)
/// @description obj_game Step (story_prologue_update). tick = gameplay runs.
function story_pelt_update(_tick) {
    var _P = global.__pelt;
    if (!_tick) return;
    _P.jeer_t = max(0, _P.jeer_t - DT);
    _P.gap_t = max(0, _P.gap_t - DT);
    var _n = array_length(_P.throwers);
    if (_n == 0 && _P.live_n == 0 && _P.fx_n == 0) { _P.have_last = false; return; }
    var _h = actor_player_hero();
    if (_h == undefined) return;
    if (_P.have_last) _P.travel += min(8, point_distance(_h.pos_x, _h.pos_y, _P.last_x, _P.last_y));   // a teleport is not walking
    _P.last_x = _h.pos_x;
    _P.last_y = _h.pos_y;
    _P.have_last = true;
    var _range = data_bal("prologue.pelt_range_tiles", 6) * TILE;
    var _need = data_bal("prologue.pelt_travel_px", 56);
    for (var _i = _n - 1; _i >= 0; _i--) {
        var _T = _P.throwers[_i];
        var _a = actor_get(_T.aid);
        if (_a == undefined || !_a.alive) { array_delete(_P.throwers, _i, 1); continue; }
        if (_T.swing >= 0) {
            _T.swing += DT;
            if (!_T.released && _T.swing >= PELT_RELEASE_S) { _T.released = true; story_pelt_throw(_T.aid, _h); }
            if (_T.swing >= PELT_SWING_S) { _T.swing = -1; _a.clip_ovr = -1; }
            continue;
        }
        _T.cd = max(0, _T.cd - DT);
        if (_a.map_id != _h.map_id) continue;
        var _in = point_distance(_a.pos_x, _a.pos_y, _h.pos_x, _h.pos_y) <= _range;
        if (!story_pelt_should_throw(_in, _P.travel - _T.at, _need, _T.cd)) continue;
        _T.at = _P.travel;
        _T.cd = data_bal("prologue.pelt_cooldown_s", 1.2);
        _T.swing = 0;
        _T.released = false;
        _a.facing = cut__facing_to(_h.pos_x - _a.pos_x, _h.pos_y - _a.pos_y);
        var _clip = anim_clip(_a.def.rig, "attack_melee");
        if (_clip >= 0) _a.clip_ovr = _clip;
        if (_P.jeer_t <= 0) {
            var _row = dlg_bark_pick(_T.aid, ["pelting"]);
            if (_row != undefined) { dlg_bark_show(_T.aid, _row); _P.jeer_t = data_bal("prologue.jeer_gap_s", 2.5); }
        }
    }
    for (var _k = 0; _k < _P.cap; _k++) {
        if (_P.live[_k]) {
            _P.t[_k] += DT;
            if (_P.t[_k] >= _P.dur[_k]) {
                _P.live[_k] = false;
                _P.live_n -= 1;
                var _held = _P.gauntlet && _P.gap_t > 0 && !_P.force[_k];       // Step 41: one hit per gap
                if (!_held && _h.alive && _h.map_id == _P.map_id && (_P.force[_k] || point_distance(_h.pos_x, _h.pos_y - 8, _P.x1[_k], _P.y1[_k]) <= PELT_HIT_PX)) {
                    story_pelt_hit(_P.from[_k], _h, _P.kind[_k]);
                    if (_P.gauntlet) _P.gap_t = data_bal("prologue.pelt_hit_gap_s", 0.6);
                    story_pelt__splat(_h.pos_x, _h.pos_y - 10, _P.kind[_k]);
                } else story_pelt__splat(_P.x1[_k], _P.y1[_k] + 6, _P.kind[_k]);
            }
        }
        if (_P.fx_on[_k]) {
            _P.fx_t[_k] += DT;
            if (_P.fx_t[_k] >= 0.34) { _P.fx_on[_k] = false; _P.fx_n -= 1; }
        }
    }
}

/// Art handles, looked up on first use.
function story_pelt__art() {
    var _P = global.__pelt;
    _P.frames = [asset_frame("fx/pelt/cabbage"), asset_frame("fx/pelt/turnip"), asset_frame("fx/pelt/rock")];
    _P.anims = [asset_anim("fx/pelt_splat/play"), asset_anim("fx/pelt_dust/play")];
}

/// Render queue: entries 0..cap-1 are projectiles, cap.. are splats.
function story_pelt__submit() {
    var _P = global.__pelt;
    if (_P == undefined || (_P.live_n <= 0 && _P.fx_n <= 0) || _P.map_id != actor_current_map_id()) return;
    if (_P.frames == undefined) story_pelt__art();
    var _q = render_rq();
    for (var _i = 0; _i < _P.cap; _i++) {
        if (_P.live[_i]) rq_submit(_q, max(_P.y0[_i], _P.y1[_i]) + 12, 0, _P.drawer, _i);
        if (_P.fx_on[_i]) rq_submit(_q, _P.fx_y[_i] + 12, 0, _P.drawer, _P.cap + _i);
    }
}

function story_pelt__draw(_ix) {
    var _P = global.__pelt;
    if (_ix >= _P.cap) {
        var _f = _ix - _P.cap;
        var _fr = asset_anim_frame_at(_P.anims[_P.fx_kind[_f]], _P.fx_t[_f]);
        if (_fr >= 0) asset_draw(_fr, floor(_P.fx_x[_f]), floor(_P.fx_y[_f]));
        return;
    }
    var _k = clamp(_P.t[_ix] / _P.dur[_ix], 0, 1);
    var _x = lerp(_P.x0[_ix], _P.x1[_ix], _k);
    var _y = lerp(_P.y0[_ix], _P.y1[_ix], _k) - sin(_k * pi) * PELT_ARC_PX;
    asset_draw(_P.frames[_P.kind[_ix]], floor(_x), floor(_y));
}
