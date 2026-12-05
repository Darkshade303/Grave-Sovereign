// scr_combat_vfx (IDE folder Combat) — Step 23: the VFX layer. One sprite pool (balance combat.effects_cap, shared
// with the Step 19 hit effects) and one particle pool (combat.particles_cap), both preallocated, driven by vfx.json.
// Cosmetic only (stream `cosmetic`), never saved. Effects follow actors by id, never by reference. When full,
// cosmetic effects are dropped / recycled first; `priority` rows (telegraphs, status visuals) are never recycled
// by cosmetic ones. Docs: docs/systems/vfx.md.

enum VfxLayer { BELOW, ACTORS, ABOVE }

/// @function combat_vfx_init(C)
/// @description Called by combat_fx_init after the Step 19 effect arrays exist.
function combat_vfx_init(_C) {
    var _n = _C.cfg.fx_cap;
    _C.e_V = array_create(_n, undefined); _C.e_rot = array_create(_n, 0); _C.e_scale = array_create(_n, 1);
    _C.e_aid = array_create(_n, -1); _C.e_dx = array_create(_n, 0); _C.e_dy = array_create(_n, 0);
    _C.e_ttl = array_create(_n, -1); _C.e_tag = array_create(_n, -1); _C.e_max = array_create(_n, 1);
    _C.e_drops = 0;
    var _p = _C.cfg.part_cap;
    _C.q_x = array_create(_p, 0); _C.q_y = array_create(_p, 0); _C.q_vx = array_create(_p, 0); _C.q_vy = array_create(_p, 0);
    _C.q_g = array_create(_p, 0); _C.q_t = array_create(_p, 0); _C.q_life = array_create(_p, 1); _C.q_size = array_create(_p, 1);
    _C.q_ramp = array_create(_p, undefined); _C.q_n = 0; _C.q_drops = 0; _C.q_peak = 0;
    render_register(RenderPass.SHADOWS, COMBAT_OWNER, combat__draw_vfx_below, 50);
    render_register(RenderPass.ABOVE, COMBAT_OWNER, combat__draw_vfx_above, 50);
    evt_on("status_applied", COMBAT_OWNER, combat__vfx_on_status);
    evt_on("status_ended", COMBAT_OWNER, combat__vfx_on_status_end);
    evt_on("map_leaving", COMBAT_OWNER, combat__vfx_on_clear);
    evt_on("asset_reloaded", COMBAT_OWNER, combat__vfx_on_clear);
}

/// @function combat_vfx_row(id)
/// @returns {Struct|Undefined} Compiled vfx.json row
function combat_vfx_row(_id) { return global.__combat.vfx[$ _id]; }

/// Compiles the Step 23 fields of one vfx.json row onto the Step 19 record.
function combat__vfx_compile(_V, _r) {
    var _layer = _r[$ "layer"] ?? "actors";
    _V.kind = _r[$ "kind"] ?? "sprite";
    _V.lyr = (_layer == "below") ? VfxLayer.BELOW : ((_layer == "above") ? VfxLayer.ABOVE : VfxLayer.ACTORS);
    _V.add = (_r[$ "blend"] ?? "normal") == "add";
    _V.rotate = _r[$ "rotate_with_dir"] ?? false;
    _V.loop = _r[$ "loop"] ?? false;
    _V.priority = _r[$ "priority"] ?? false;
    _V.status = _r[$ "status"] ?? "";
    _V.end_id = _r[$ "end_vfx"] ?? "";
    _V.shake = 0;
    var _s = _r[$ "shake"];
    if (is_struct(_s)) _V.shake = sqrt(clamp((_s[$ "amp"] ?? 0) / max(1, data_bal("camera.shake_max_px", 6)), 0, 1));   // trauma for amp px
    _V.part = undefined;
    var _p = _r[$ "particles"];
    if (is_struct(_p)) {
        var _ramp = [];
        var _cols = _p[$ "ramp"] ?? ["#ffffff"];
        for (var _i = 0; _i < array_length(_cols); _i++) array_push(_ramp, asset_tint_colour(_cols[_i]));
        _V.part = { burst: _p[$ "burst"] ?? 8, life: max(0.05, _p[$ "life"] ?? 0.5), speed: _p[$ "speed"] ?? 30,
                    spread: _p[$ "spread"] ?? 4, size: max(1, _p[$ "size"] ?? 1), gravity: _p[$ "gravity"] ?? 0, ramp: _ramp };
    }
}

/// A free slot; when full, the next cosmetic one is recycled (counted as a drop). -1 = every slot is a priority one.
function combat__vfx_slot() {
    var _C = global.__combat;
    var _n = _C.cfg.fx_cap;
    var _start = _C.e_next;
    if (_C.e_n < _n) {
        for (var _k = 0; _k < _n; _k++) {
            var _j = (_start + _k) mod _n;
            if (!_C.e_live[_j]) { _C.e_next = (_j + 1) mod _n; _C.e_n += 1; return _j; }
        }
    }
    _C.e_drops += 1;
    for (var _m = 0; _m < _n; _m++) {
        var _i = (_start + _m) mod _n;
        if (_C.e_V[_i] != undefined && !_C.e_V[_i].priority) { _C.e_next = (_i + 1) mod _n; return _i; }
    }
    return -1;
}

/// @function combat_vfx_spawn(V, x, y, angle, [scale], [follow_aid], [ttl_s], [colour])
/// @description Spawns one compiled row (sprite and / or particles, shake) on the current map. follow_aid >= 0: x, y
///              are an offset from that actor. ttl_s > 0 limits the life (looping rows need it or a status).
///              No allocation. @returns {Real} slot or -1
function combat_vfx_spawn(_V, _x, _y, _ang, _scale = 1, _aid = -1, _ttl = -1, _col = -1) {
    if (_V == undefined) return -1;
    var _C = global.__combat;
    var _a = (_aid >= 0) ? actor_get(_aid) : undefined;
    if (_aid >= 0 && _a == undefined) return -1;
    var _wx = _x + ((_a != undefined) ? _a.pos_x : 0), _wy = _y + ((_a != undefined) ? _a.pos_y : 0);
    if (_V.part != undefined) combat_vfx_burst(_V, _wx + _V.ox, _wy + _V.oy, _V.part.burst);
    if (_V.shake > 0 && _C.cfg.shake_scale > 0) cam_shake(_V.shake * _C.cfg.shake_scale);
    if (_V.kind == "particles" || _V.kind == "beam") return -1;
    var _j = combat__vfx_slot();
    if (_j < 0) return -1;
    _C.e_live[_j] = true;
    _C.e_V[_j] = _V;
    _C.e_x[_j] = _wx + _V.ox;
    _C.e_y[_j] = _wy;
    _C.e_dx[_j] = _x + _V.ox; _C.e_dy[_j] = _y;
    _C.e_oy[_j] = _V.oy;
    _C.e_aid[_j] = _aid;
    _C.e_tag[_j] = -1;
    _C.e_rot[_j] = _V.rotate ? _ang : 0;
    _C.e_scale[_j] = _scale * _V.scale;
    _C.e_ttl[_j] = _ttl;
    _C.e_max[_j] = 1;
    _C.e_map[_j] = actor_current_map_id();
    _C.e_col[_j] = (_col >= 0) ? _col : _V.col;
    var _P = _C.e_P[_j];
    _P.play(_V.anim[_V.dirs ? combat_face_of(_ang) : 0], !_V.loop, true);
    _P.rate = _V.fps_rate;
    return _j;
}

/// @function combat_vfx_tag(slot, tag)
/// @description Marks an effect so combat_vfx_stop_tag can end it early (cast circles: tag = caster id).
function combat_vfx_tag(_j, _tag) { if (_j >= 0) global.__combat.e_tag[_j] = _tag; }

/// @function combat_vfx_stop_tag(tag)
function combat_vfx_stop_tag(_tag) {
    var _C = global.__combat;
    for (var _j = 0; _j < _C.cfg.fx_cap; _j++) if (_C.e_live[_j] && _C.e_tag[_j] == _tag) combat__vfx_free(_j);
}

function combat__vfx_free(_j) {
    var _C = global.__combat;
    if (!_C.e_live[_j]) return;
    _C.e_live[_j] = false;
    _C.e_V[_j] = undefined;
    _C.e_n -= 1;
}

/// @function combat_vfx_burst(V, x, y, count)
/// @description Particles of a row's `particles` block (cosmetic stream). Full pool: the rest is dropped (counted).
function combat_vfx_burst(_V, _x, _y, _count) {
    var _C = global.__combat;
    if (_V == undefined || _V.part == undefined) return;
    var _P = _V.part;
    var _r = global.rng.cosmetic;
    var _cap = _C.cfg.part_cap;
    for (var _k = 0; _k < _count; _k++) {
        if (_C.q_n >= _cap) { _C.q_drops += _count - _k; break; }
        var _i = _C.q_n;
        _C.q_n += 1;
        var _a = rng_range(_r, 0, 360), _s = _P.speed * rng_range(_r, 0.4, 1);
        var _d = rng_range(_r, 0, max(0.001, _P.spread));
        _C.q_x[_i] = _x + lengthdir_x(_d, _a); _C.q_y[_i] = _y + lengthdir_y(_d, _a);
        _C.q_vx[_i] = lengthdir_x(_s, _a); _C.q_vy[_i] = lengthdir_y(_s, _a);
        _C.q_g[_i] = _P.gravity; _C.q_t[_i] = 0; _C.q_life[_i] = _P.life * rng_range(_r, 0.7, 1.2);
        _C.q_size[_i] = _P.size; _C.q_ramp[_i] = _P.ramp;
    }
    _C.q_peak = max(_C.q_peak, _C.q_n);
}

/// A status visual is valid while its status is (checked in update and in draw: it vanishes the same frame).
function combat__vfx_status_ok(_j) {
    var _C = global.__combat;
    var _V = _C.e_V[_j];
    if (_V.status == "") return true;
    var _a = actor_get(_C.e_aid[_j]);
    return _a != undefined && _a.alive && combat_status_find(_a, _V.status) >= 0;
}

/// @function combat_vfx_update()
/// @description One simulation frame of every effect and particle (called by combat_update).
function combat_vfx_update() {
    var _C = global.__combat;
    if (_C.e_n > 0) {
        for (var _j = 0; _j < _C.cfg.fx_cap; _j++) {
            if (!_C.e_live[_j]) continue;
            var _P = _C.e_P[_j];
            _P.advance(_P.rate);
            var _aid = _C.e_aid[_j];
            if (_aid >= 0) {
                var _a = actor_get(_aid);
                if (_a == undefined) { combat__vfx_free(_j); continue; }
                _C.e_x[_j] = _a.pos_x + _C.e_dx[_j];
                _C.e_y[_j] = _a.pos_y + _C.e_dy[_j];
            }
            if (_C.e_ttl[_j] > 0) {
                _C.e_ttl[_j] -= DT;
                if (_C.e_ttl[_j] <= 0) { combat__vfx_free(_j); continue; }
            }
            if (_P.finished || !combat__vfx_status_ok(_j)) combat__vfx_free(_j);
        }
    }
    for (var _i = _C.q_n - 1; _i >= 0; _i--) {
        _C.q_t[_i] += DT;
        if (_C.q_t[_i] >= _C.q_life[_i]) {
            var _l = _C.q_n - 1;                      // swap-remove
            _C.q_x[_i] = _C.q_x[_l]; _C.q_y[_i] = _C.q_y[_l]; _C.q_vx[_i] = _C.q_vx[_l]; _C.q_vy[_i] = _C.q_vy[_l];
            _C.q_g[_i] = _C.q_g[_l]; _C.q_t[_i] = _C.q_t[_l]; _C.q_life[_i] = _C.q_life[_l]; _C.q_size[_i] = _C.q_size[_l];
            _C.q_ramp[_i] = _C.q_ramp[_l];
            _C.q_n = _l;
            continue;
        }
        _C.q_vy[_i] += _C.q_g[_i] * DT;
        _C.q_x[_i] += _C.q_vx[_i] * DT;
        _C.q_y[_i] += _C.q_vy[_i] * DT;
    }
}

/// Draws one live effect (the ENTITIES drawer and the two direct passes).
function combat__vfx_draw_one(_j) {
    var _C = global.__combat;
    var _V = _C.e_V[_j];
    if (_V == undefined || !combat__vfx_status_ok(_j)) return;
    var _al = 1;
    if (_V.status == "shield") {                          // the bubble drains as it absorbs
        var _a = actor_get(_C.e_aid[_j]);
        var _i = combat_status_find(_a, "shield");
        _C.e_max[_j] = max(_C.e_max[_j], _a.cb.pool[_i]);
        _al = 0.3 + 0.7 * clamp(_a.cb.pool[_i] / _C.e_max[_j], 0, 1);
    }
    if (_V.add) gpu_set_blendmode(bm_add);
    var _s = _C.e_scale[_j];
    asset_draw_ext(_C.e_P[_j].frame(), floor(_C.e_x[_j]), floor(_C.e_y[_j] + _C.e_oy[_j]), _C.e_rot[_j], _s, _s, _C.e_col[_j], _al);
    if (_V.add) gpu_set_blendmode(bm_normal);
}

function combat__vfx_draw_layer(_layer) {
    var _C = global.__combat;
    if (_C.e_n <= 0) return;
    var _cur = actor_current_map_id();
    for (var _j = 0; _j < _C.cfg.fx_cap; _j++) {
        if (_C.e_live[_j] && _C.e_V[_j].lyr == _layer && _C.e_map[_j] == _cur) combat__vfx_draw_one(_j);
    }
}

function combat__draw_vfx_below() {
    if (global.__combat != undefined) combat__vfx_draw_layer(VfxLayer.BELOW);
}

function combat__draw_vfx_above() {
    var _C = global.__combat;
    if (_C == undefined) return;
    combat__vfx_draw_layer(VfxLayer.ABOVE);
    var _spr = render_px_sprite();
    if (_C.q_n <= 0 || _spr < 0) return;
    for (var _i = 0; _i < _C.q_n; _i++) {
        var _ramp = _C.q_ramp[_i];
        var _col = _ramp[min(array_length(_ramp) - 1, floor(array_length(_ramp) * _C.q_t[_i] / _C.q_life[_i]))];
        draw_sprite_ext(_spr, 0, floor(_C.q_x[_i]), floor(_C.q_y[_i]), _C.q_size[_i], _C.q_size[_i], 0, _col, 1);
    }
}

function combat__vfx_on_status(_p) {
    var _C = global.__combat;
    var _V = _C.vfx_status[$ _p.status];
    if (_V == undefined) return;
    var _a = actor_get(_p.actor_id);
    if (_a == undefined || _a.map_id != actor_current_map_id()) return;
    for (var _j = 0; _j < _C.cfg.fx_cap; _j++) {
        if (_C.e_live[_j] && _C.e_V[_j] == _V && _C.e_aid[_j] == _p.actor_id) { _C.e_max[_j] = 1; return; }   // refreshed
    }
    combat_vfx_spawn(_V, 0, 0, 0, 1, _p.actor_id);
}

function combat__vfx_on_status_end(_p) {
    var _C = global.__combat;
    var _V = _C.vfx_status[$ _p.status];
    if (_V == undefined || _V.end_id == "" || _p.reason != "absorbed") return;
    var _a = actor_get(_p.actor_id);
    if (_a != undefined && _a.map_id == actor_current_map_id()) combat_vfx_spawn(_C.vfx[$ _V.end_id], _a.pos_x, _a.pos_y, 0);
}

function combat__vfx_on_clear(_p) {
    combat_fx_clear();
}

/// @function combat_vfx_particle_count()
/// @returns {Real}
function combat_vfx_particle_count() { return global.__combat.q_n; }

/// @function combat_vfx_stress(n, x, y)
/// @description Console `vfx stress`: n particles and up to the cap of cosmetic sprites around a point.
function combat_vfx_stress(_n, _x, _y) {
    var _C = global.__combat;
    combat_vfx_burst(_C.vfx[$ "explosion"], _x, _y, _n);
    var _r = global.rng.cosmetic;
    var _S = _C.vfx[$ "bone_shard_impact"];
    for (var _i = 0; _i < min(_n, _C.cfg.fx_cap); _i++) combat_vfx_spawn(_S, _x + rng_range(_r, -160, 160), _y + rng_range(_r, -90, 90), 0);
}
