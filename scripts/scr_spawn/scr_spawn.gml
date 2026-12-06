// scr_spawn (IDE folder AI) — Step 21 part B: spawn zones from world_meta, filling and respawn, temporary culling to
// records, zone counters, the loot placeholder (purse) and the `spawn` save module. Docs: docs/systems/spawning.md.

#macro SPAWN_OWNER   "spawn"
#macro SPAWN_SLICE   32          // zones / members / records looked at per frame

/// @function spawn_init(cfg)
/// @description After ai_init and the stats / combat save modules. cfg = balance `spawn`.
function spawn_init(_c) {
    var _bal = data_get(data_load_json("data/balance.json"), "monsters", {});
    global.__spawn = {
        cfg: {
            cap_max: data_get(_c, "cap_max", 24), activate_px: data_get(_c, "activate_px", 2000),
            interval_s: data_get(_c, "interval_s", 0.25), tries: data_get(_c, "tries", 8), retry_s: data_get(_c, "retry_s", 1),
            min_player_px: data_get(_c, "min_player_px", 300), cam_margin_px: data_get(_c, "cam_margin_px", 64),
            cull_px: data_get(_c, "cull_px", 1600), materialise_px: data_get(_c, "materialise_px", 1400),
            materialise_per_frame: data_get(_c, "materialise_per_frame", 4), respawn_s: data_get(_c, "respawn_s", 120),
            respawn_jitter: data_get(_c, "respawn_jitter", 0.25), respawn_gap_s: data_get(_c, "respawn_gap_s", 5),
            elite_chance: data_get(_c, "elite_chance", 0.05), art_wait_s: data_get(_c, "art_wait_s", 3),
            pack_min: data_get(_c, "pack_min", 2), pack_max: data_get(_c, "pack_max", 3),
            gold_per_level: data_get(_c, "gold_per_level", 0.1),
            elite_xp: data_get(data_get(_bal, "elite", {}), "xp", 3)
        },
        ready: false, zones: [], zone_ix: {}, safe: [], species: [],
        now: 0, active: [], scan_i: 0, cull_i: 0, rec_i: 0, next_pid: 1,
        members: [], member_by: {}, records: [], packs: {},
        gold: 0, items: {},
        attempts: 0, rejected: {}, spawned: 0, culled_total: 0, us: 0,
        ev_kill: { zone_id: "", def_id: "" }, pending: undefined, debug: false
    };
    evt_on("actor_killed", SPAWN_OWNER, spawn__on_killed);
    save_register("spawn", 1, spawn__save, spawn__load, undefined, 139, ["actors", "stats", "combat"]);
    save_register_fixup("spawn", spawn__fixup);
}

/// @function spawn_shutdown()
function spawn_shutdown() {
    if (!variable_global_exists("__spawn") || global.__spawn == undefined) return;
    evt_off_owner(SPAWN_OWNER);
    global.__spawn = undefined;
}

// =====================================================================================
// Zone data
// =====================================================================================

/// @function spawn_capacity(r_tiles, density, cap_max)
/// @returns {Real} Monsters a zone holds (density per 1000 tiles). Pure.
function spawn_capacity(_r, _density, _max) {
    return clamp(round(pi * _r * _r * _density / 1000), 1, _max);
}

/// Species rows that may spawn (monsters.json with spawn_hints).
function spawn__species_build(_S) {
    _S.species = [];
    var _ids = data_ids("monsters");
    array_sort(_ids, true);
    for (var _i = 0; _i < array_length(_ids); _i++) {
        var _r = data_row("monsters", _ids[_i]);
        var _h = _r[$ "spawn_hints"];
        if (!is_array(_h) || actor_def(_r.id) == undefined) continue;
        array_push(_S.species, { id: _r.id, hints: _h, w: _r[$ "spawn_weight"] ?? 1, lo: _r.level_min, hi: _r.level_max,
            pack: array_get_index(_r[$ "tags"] ?? [], "pack") >= 0 });
    }
}

/// @function spawn_candidates(species, families, lo, hi)
/// @returns {Array} Species entries matching a family hint and overlapping the level band. Pure.
function spawn_candidates(_species, _families, _lo, _hi) {
    var _out = [];
    for (var _i = 0; _i < array_length(_species); _i++) {
        var _s = _species[_i];
        if (_s.hi < _lo || _s.lo > _hi) continue;
        for (var _j = 0; _j < array_length(_families); _j++) {
            if (array_get_index(_s.hints, _families[_j]) >= 0) { array_push(_out, _s); break; }
        }
    }
    return _out;
}

/// @function spawn_zone_create(id, x, y, r, lo, hi, capacity, candidates, start_x, start_y)
/// @description Runtime zone (tiles in, px out). The level anchor is the edge point nearest the world start.
/// @returns {Struct}
function spawn_zone_create(_id, _tx, _ty, _tr, _lo, _hi, _cap, _cand, _sx, _sy) {
    var _x = _tx * TILE + 8, _y = _ty * TILE + 8, _r = _tr * TILE;
    var _ang = point_direction(_x, _y, _sx * TILE + 8, _sy * TILE + 8);
    return {
        id: _id, x: _x, y: _y, r: _r, lo: _lo, hi: _hi, cap: _cap, cand: _cand,
        ax: _x + lengthdir_x(_r, _ang), ay: _y + lengthdir_y(_r, _ang),
        living: 0, timers: [], next_fire: 0, next_try: 0, group: 0,
        kills: 0, by: {}, last_kill: -1, active: false,
        pack_left: 0, pack_def: "", pack_id: 0, pack_x: 0, pack_y: 0,
        art: "", art_t: 0
    };
}

/// Built on the first update with a world.
function spawn__build(_S) {
    var _M = world_meta();
    if (_M == undefined) return false;
    spawn__species_build(_S);
    var _st = data_get(_M, "start", { x: 0, y: 0 });
    var _zl = data_get(_M, "spawn_zones", []);
    _S.zones = [];
    _S.zone_ix = {};
    for (var _i = 0; _i < array_length(_zl); _i++) {
        var _z = _zl[_i];
        var _Z = spawn_zone_create(_z.id, _z.x, _z.y, _z.r, _z.levels[0], _z.levels[1], spawn_capacity(_z.r, _z.density, _S.cfg.cap_max),
            spawn_candidates(_S.species, _z.families, _z.levels[0], _z.levels[1]), _st.x, _st.y);
        _S.zone_ix[$ _Z.id] = array_length(_S.zones);
        array_push(_S.zones, _Z);
    }
    var _sl = data_get(_M, "settlements", []);
    _S.safe = [];
    for (var _k = 0; _k < array_length(_sl); _k++)
        array_push(_S.safe, { x: _sl[_k].x * TILE + 8, y: _sl[_k].y * TILE + 8, r: _sl[_k].radius * TILE });
    _S.ready = true;
    log_info("spawn", string(array_length(_S.zones)) + " zones, " + string(array_length(_S.species)) + " species, " + string(array_length(_S.safe)) + " safe zones");
    return true;
}

function spawn__zone(_id) {
    var _S = global.__spawn;
    var _i = _S.zone_ix[$ _id];
    return (_i == undefined) ? undefined : _S.zones[_i];
}

// =====================================================================================
// Pure rules (selftests)
// =====================================================================================

/// @function spawn_point_rules(px, py, hero_x, hero_y, cam_x, cam_y, safe, min_player, margin)
/// @returns {String} "" if a new monster may appear there, else "near" | "view" | "safe"
function spawn_point_rules(_px, _py, _hx, _hy, _cx, _cy, _safe, _min, _margin) {
    if (point_distance(_px, _py, _hx, _hy) < _min) return "near";
    if (_px >= _cx - _margin && _px <= _cx + VIEW_W + _margin && _py >= _cy - _margin && _py <= _cy + VIEW_H + _margin) return "view";
    for (var _i = 0; _i < array_length(_safe); _i++) {
        var _s = _safe[_i];
        if (point_distance(_px, _py, _s.x, _s.y) < _s.r) return "safe";
    }
    return "";
}

/// @function spawn_level(zone, px, py, rng)
/// @returns {Real} Level by distance from the zone's entry anchor, +-1, inside the band
function spawn_level(_Z, _px, _py, _r) {
    var _t = clamp(point_distance(_px, _py, _Z.ax, _Z.ay) / max(1, 2 * _Z.r), 0, 1);
    return clamp(round(lerp(_Z.lo, _Z.hi, _t)) + rng_int(_r, -1, 1), _Z.lo, _Z.hi);
}

/// @function spawn_zone_deficit(zone)
/// @returns {Real} Free slots that may be filled now (living and waiting respawns count as taken)
function spawn_zone_deficit(_Z) {
    var _n = _Z.cap - _Z.living;
    for (var _i = 0; _i < array_length(_Z.timers); _i++) _n -= _Z.timers[_i].n;
    return max(0, _n);
}

/// @function spawn_zone_death(zone, pack_id, now, rng, cfg)
/// @description A member is gone: one slot waits respawn_s +- jitter. Members of a pack share one timer.
function spawn_zone_death(_Z, _pid, _now, _r, _cfg) {
    _Z.living = max(0, _Z.living - 1);
    var _at = _now + _cfg.respawn_s * rng_range(_r, 1 - _cfg.respawn_jitter, 1 + _cfg.respawn_jitter);
    if (_pid > 0) {
        for (var _i = 0; _i < array_length(_Z.timers); _i++) {
            var _t = _Z.timers[_i];
            if (_t.pid != _pid) continue;
            _t.n += 1;
            _t.at = max(_t.at, _at);
            return;
        }
    }
    array_push(_Z.timers, { at: _at, pid: _pid, n: 1 });
}

/// @function spawn_zone_fire(zone, now, cfg)
/// @description Releases at most one due timer, never within respawn_gap_s of the previous one.
function spawn_zone_fire(_Z, _now, _cfg) {
    if (_now < _Z.next_fire) return;
    for (var _i = 0; _i < array_length(_Z.timers); _i++) {
        if (_Z.timers[_i].at > _now) continue;
        _Z.group = _Z.timers[_i].n;
        array_delete(_Z.timers, _i, 1);
        _Z.next_fire = _now + _cfg.respawn_gap_s;
        return;
    }
}

// =====================================================================================
// Actors <-> members
// =====================================================================================

/// Level, HP growth (elite art already carries its x2).
function spawn__apply_level(_a, _lv) {
    stats_set_level_flat(_a, _lv);
    var _D = _a.def;
    var _f = actor_creature_stat(1, _D.growth_hp, _lv, _D.level);
    if (_f != 1) stats_mod_add(_a, "hp_max", "mul", _f, "spawn:level");
    stats_heal_full(_a);
}

function spawn__member_add(_a, _zone, _pid, _hx, _hy, _elite) {
    var _S = global.__spawn;
    _a.spawn_x = _hx;
    _a.spawn_y = _hy;
    var _m = { aid: _a.aid, zone: _zone, pid: _pid, hx: _hx, hy: _hy, elite: _elite, gone: false };
    array_push(_S.members, _m);
    _S.member_by[$ string(_a.aid)] = _m;
    if (_pid > 0) {
        var _k = string(_pid);
        var _P = _S.packs[$ _k];
        if (_P == undefined) _S.packs[$ _k] = ai_pack_create([_a]);
        else ai_pack_join(_P, _a);
    }
}

function spawn__member_remove(_i) {
    var _S = global.__spawn;
    var _m = _S.members[_i];
    variable_struct_remove(_S.member_by, string(_m.aid));
    _S.members[_i] = _S.members[array_length(_S.members) - 1];
    array_pop(_S.members);
}

// =====================================================================================
// Update
// =====================================================================================

/// @function spawn_update(tick)
/// @description obj_game Step after actor_update. tick = the game simulates (PLAYING, not held).
function spawn_update(_tick) {
    var _S = global.__spawn;
    if (_S == undefined || !_tick || !world_loaded() || !world_maps_active() || world_maps_current_id() != WMAPS_OVERWORLD) return;
    var _h = actor_player_hero();
    if (_h == undefined || _h.map_id != WMAPS_OVERWORLD) return;
    if (!_S.ready && !spawn__build(_S)) return;
    var _t0 = get_timer();
    _S.now += DT;
    var _C = _S.cfg;
    var _nz = array_length(_S.zones);
    // activation scan
    repeat (min(SPAWN_SLICE, _nz)) {
        var _Z = _S.zones[_S.scan_i];
        _S.scan_i = (_S.scan_i + 1) mod _nz;
        var _near = array_length(_Z.cand) > 0 && point_distance(_h.pos_x, _h.pos_y, _Z.x, _Z.y) - _Z.r <= _C.activate_px;
        if (_near && !_Z.active) { _Z.active = true; array_push(_S.active, _Z); }
        else if (!_near && _Z.active) {
            _Z.active = false;
            spawn__art_drop(_Z);
            var _ix = array_get_index(_S.active, _Z);
            if (_ix >= 0) array_delete(_S.active, _ix, 1);
        }
    }
    // fill
    for (var _i = 0; _i < array_length(_S.active); _i++) {
        var _A = _S.active[_i];
        if (_S.now < _A.next_try) continue;
        _A.next_try = _S.now + _C.interval_s;
        spawn_zone_fire(_A, _S.now, _C);
        if (spawn_zone_deficit(_A) > 0) spawn__try(_S, _A, _h);
    }
    spawn__cull(_S, _h);
    spawn__materialise(_S, _h);
    _S.us = get_timer() - _t0;
}

function spawn__reject(_S, _why) {
    _S.rejected[$ _why] = (_S.rejected[$ _why] ?? 0) + 1;
}

/// "" if the ground at (px, py) takes a body of radius r. Unloaded chunks pass when `blind` (record spawns).
function spawn__ground(_M, _px, _py, _r, _blind) {
    var _tx = floor(_px / TILE), _ty = floor(_py / TILE);
    if (_tx < 0 || _ty < 0 || _tx >= _M.w || _ty >= _M.h) return "off";
    if (!map_chunk_resident(_M, _tx div CHUNK_TILES, _ty div CHUNK_TILES)) return _blind ? "" : "unloaded";
    if ((map_get_flags(_M, _tx, _ty) & MAP_F_WATER) != 0) return "water";
    if (bld_at(_tx, _ty) >= 0) return "structure";
    if (!nav_circle_free(_M, _px, _py, _r)) return "solid";
    return "";
}

function spawn__art_drop(_Z) {
    if (_Z.art != "") asset_group_release(_Z.art);
    _Z.art = "";
    _Z.art_t = 0;
}

/// One spawn attempt for a zone with a free slot.
function spawn__try(_S, _Z, _h) {
    var _C = _S.cfg;
    var _r = global.rng.sim;
    _S.attempts += 1;
    // species (a running pack keeps its own)
    if (_Z.pack_left <= 0 || _Z.pack_def == "") {
        var _total = 0, _pick = undefined;
        for (var _i = 0; _i < array_length(_Z.cand); _i++) {
            var _c = _Z.cand[_i];
            _total += _c.w;
            if (rng_real01(_r) * _total < _c.w) _pick = _c;
        }
        if (_pick == undefined) return;
        _Z.pack_def = _pick.id;
        _Z.pack_id = 0;
        _Z.pack_left = 1;
        if (_pick.pack) {
            var _n = (_Z.group > 1) ? _Z.group : rng_int(_r, _C.pack_min, _C.pack_max);
            _Z.pack_left = min(_n, spawn_zone_deficit(_Z));
            if (_Z.pack_left > 1) { _Z.pack_id = _S.next_pid; _S.next_pid += 1; }
        }
        _Z.group = 0;
    }
    var _D = actor_def(_Z.pack_def);
    if (_D == undefined) { _Z.pack_left = 0; return; }
    // art before the monster
    if (!_D.group_core) {
        if (_Z.art != _D.art_group) { spawn__art_drop(_Z); asset_group_request(_D.art_group); _Z.art = _D.art_group; _Z.art_t = _S.now; }
        if (!asset_group_ready(_D.art_group)) {
            if (_S.now - _Z.art_t > _C.art_wait_s) {
                log_once("spawn.art." + _D.art_group, LogLevel.WARN, "spawn", "art group '" + _D.art_group + "' not ready - spawn given up");
                spawn__art_drop(_Z);
                _Z.next_try = _S.now + 30;
            } else _Z.next_try = _S.now + _C.retry_s;
            return;
        }
    }
    var _M = world_maps_map();
    var _follow = (_Z.pack_id > 0 && _Z.pack_x != 0);
    for (var _t = 0; _t < _C.tries; _t++) {
        var _ang = rng_range(_r, 0, 360);
        var _dist = _follow ? rng_range(_r, 16, 48) : sqrt(rng_real01(_r)) * _Z.r;
        var _px = (_follow ? _Z.pack_x : _Z.x) + lengthdir_x(_dist, _ang);
        var _py = (_follow ? _Z.pack_y : _Z.y) + lengthdir_y(_dist, _ang);
        var _why = spawn_point_rules(_px, _py, _h.pos_x, _h.pos_y, cam_view_x(), cam_view_y(), _S.safe, _C.min_player_px, _C.cam_margin_px);
        var _far = point_distance(_px, _py, _h.pos_x, _h.pos_y) > _C.cull_px;
        if (_why == "") _why = spawn__ground(_M, _px, _py, _D.radius, _far);
        if (_why == "" && !_far && actor_query_nearest(WMAPS_OVERWORLD, _px, _py, _D.radius * 2) != undefined) _why = "actor";
        if (_why != "") { spawn__reject(_S, _why); continue; }
        var _lv = spawn_level(_Z, _px, _py, _r);
        var _sp = data_row("monsters", _Z.pack_def);
        _lv = clamp(_lv, _sp.level_min, _sp.level_max);
        var _def = _Z.pack_def;
        var _elite = rng_chance(_r, _C.elite_chance) && actor_def("elite_" + _def) != undefined;
        if (_elite) { _def = "elite_" + _def; _lv = min(100, _lv + 1); }
        if (_far) {
            // never a struct that would be culled at once
            array_push(_S.records, { aid: util_idgen_next(global.idgen), def: _def, x: _px, y: _py, hx: _px, hy: _py, lv: _lv, hpf: 1,
                zone: _Z.id, pid: _Z.pack_id, elite: _elite, fails: 0 });
        } else {
            var _a = actor_create(_def, WMAPS_OVERWORLD, _px, _py);
            if (_a == undefined) { spawn__reject(_S, "create"); continue; }
            spawn__apply_level(_a, _lv);
            spawn__member_add(_a, _Z.id, _Z.pack_id, _a.pos_x, _a.pos_y, _elite);
        }
        _Z.living += 1;
        _S.spawned += 1;
        _Z.pack_left -= 1;
        _Z.pack_x = (_Z.pack_left > 0) ? _px : 0;
        _Z.pack_y = (_Z.pack_left > 0) ? _py : 0;
        if (_Z.pack_left <= 0) { _Z.pack_def = ""; spawn__art_drop(_Z); }
        return;
    }
    _Z.next_try = _S.now + _C.retry_s;
    _Z.pack_x = 0;
}

/// @function spawn_cull(actor, member)
/// @description Turns a live member into a record (same id) and releases the actor.
function spawn_cull(_a, _m) {
    var _S = global.__spawn;
    array_push(_S.records, { aid: _a.aid, def: _a.def_id, x: _a.pos_x, y: _a.pos_y, hx: _m.hx, hy: _m.hy, lv: stats_level(_a),
        hpf: actor_get_hp(_a) / max(1, actor_get_hp_max(_a)), zone: _m.zone, pid: _m.pid, elite: _m.elite, fails: 0 });
    _S.culled_total += 1;
    actor_destroy(_a);
}

/// @function spawn_restore(record, map_id, [nudge])
/// @returns {Struct|Undefined} The actor again, with the record's id, level and HP fraction
function spawn_restore(_rec, _map, _nudge = true) {
    var _a = actor_create(_rec.def, _map, _rec.x, _rec.y, { aid: _rec.aid, no_nudge: !_nudge });
    if (_a == undefined) return undefined;
    spawn__apply_level(_a, _rec.lv);
    actor_set_hp(_a, max(1, actor_get_hp_max(_a) * _rec.hpf));
    spawn__member_add(_a, _rec.zone, _rec.pid, _rec.hx, _rec.hy, _rec.elite);
    return _a;
}

function spawn__cull(_S, _h) {
    var _count = min(SPAWN_SLICE, array_length(_S.members));
    repeat (_count) {
        var _n = array_length(_S.members);
        if (_n == 0) return;
        _S.cull_i = _S.cull_i mod _n;
        var _m = _S.members[_S.cull_i];
        var _a = actor_get(_m.aid);
        if (_a == undefined || !_a.alive) {                 // removed without a combat kill (console, scripts)
            var _Z = spawn__zone(_m.zone);
            if (_Z != undefined) spawn_zone_death(_Z, _m.pid, _S.now, global.rng.sim, _S.cfg);
            spawn__member_remove(_S.cull_i);
            continue;
        }
        if (point_distance(_a.pos_x, _a.pos_y, _h.pos_x, _h.pos_y) > _S.cfg.cull_px) {
            var _ai = ai_component(_a);
            var _busy = (_ai != undefined && ai_is_engaged(_ai)) || (_a.cb != undefined && _a.cb.in_combat_t < 5);
            if (!_busy) {
                spawn_cull(_a, _m);
                spawn__member_remove(_S.cull_i);
                continue;
            }
        }
        _S.cull_i += 1;
    }
}

function spawn__materialise(_S, _h) {
    var _made = 0;
    repeat (min(SPAWN_SLICE * 2, array_length(_S.records))) {
        var _n = array_length(_S.records);
        if (_n == 0 || _made >= _S.cfg.materialise_per_frame) return;
        _S.rec_i = _S.rec_i mod _n;
        var _rec = _S.records[_S.rec_i];
        var _M = world_maps_map();
        if (point_distance(_rec.x, _rec.y, _h.pos_x, _h.pos_y) < _S.cfg.materialise_px
            && map_chunk_resident(_M, floor(_rec.x / TILE) div CHUNK_TILES, floor(_rec.y / TILE) div CHUNK_TILES)) {
            var _a = (actor_def(_rec.def) != undefined) ? spawn_restore(_rec, WMAPS_OVERWORLD) : undefined;
            if (_a != undefined) _made += 1;
            else _rec.fails += 1;
            if (_a != undefined || _rec.fails >= 3) {
                if (_a == undefined) { var _Z = spawn__zone(_rec.zone); if (_Z != undefined) _Z.living = max(0, _Z.living - 1); }
                _S.records[_S.rec_i] = _S.records[_n - 1];
                array_pop(_S.records);
                continue;
            }
        }
        _S.rec_i += 1;
    }
}

// =====================================================================================
// Kills: counters, respawn, loot
// =====================================================================================

function spawn__on_killed(_p) {
    var _S = global.__spawn;
    if (_p.map_id == ACTOR_SELFTEST_MAP) return;
    var _m = _S.member_by[$ string(_p.victim_id)];
    if (_m != undefined) {
        var _Z = spawn__zone(_m.zone);
        if (_Z != undefined) {
            spawn_zone_death(_Z, _m.pid, _S.now, global.rng.sim, _S.cfg);
            _Z.kills += 1;
            _Z.by[$ _p.def_id] = (_Z.by[$ _p.def_id] ?? 0) + 1;
            _Z.last_kill = _S.now;
            var _e = _S.ev_kill;
            _e.zone_id = _Z.id; _e.def_id = _p.def_id;
            evt_emit("zone_kill", _e);
        }
        var _ix = array_get_index(_S.members, _m);
        if (_ix >= 0) spawn__member_remove(_ix);
    }
    spawn__loot(_p);
}

/// Loot placeholder (TODO(step-32) loot tables): crowns by level plus one item, hero kills (own or minion) only.
function spawn__loot(_p) {
    var _S = global.__spawn;
    var _D = actor_def(_p.def_id);
    var _hero = actor_player_aid();
    if (_D == undefined || _D.creature == "" || _D.kind != ActorKind.MONSTER) return;
    var _cr = _p.credit;
    if (!((_cr.kind == "player" && _cr.actor_id == _hero) || (_cr.kind == "minion" && _cr.owner_id == _hero))) return;
    var _row = data_row("monsters", _D.creature);
    var _drops = (_row != undefined) ? _row[$ "drops"] : undefined;
    if (_drops == undefined) return;
    var _g = _drops[$ "gold"] ?? [0, 0];
    var _gold = floor(rng_int(global.rng.loot, _g[0], _g[1]) * (1 + _S.cfg.gold_per_level * _p.level) + 0.5);
    if (_gold > 0) {
        _S.gold += _gold;
        hud_feed(T("hud.loot_gold", [_gold]));
    }
    var _item = _drops[$ "item"];
    if (is_string(_item)) {
        _S.items[$ _item] = (_S.items[$ _item] ?? 0) + 1;
        hud_feed(item_def_name(_item));
    }
}

/// @function spawn_purse()
/// @returns {Struct} {gold, items} (read only). TODO(step-32), TODO(step-35): import into inventory / economy.
function spawn_purse() {
    return { gold: global.__spawn.gold, items: global.__spawn.items };
}

/// @function spawn_purse_gold_add(amount)
/// @description Step 29: crowns into / out of the purse (negative = take; never below 0). TODO(step-35): the currency
///              API of the economy replaces these two functions.
/// @returns {Real} The purse after the change
function spawn_purse_gold_add(_n) {
    var _S = global.__spawn;
    _S.gold = max(0, _S.gold + floor(_n));
    return _S.gold;
}

/// @function spawn_fast_forward(seconds)
/// @description Step 29 (rest at a shrine): respawn timers run on simulated seconds, so a rest of N game minutes moves
///              them on by the same amount of play time (a due timer fires on the next frames, one per respawn_gap_s).
function spawn_fast_forward(_secs) {
    var _S = global.__spawn;
    if (_S != undefined && _secs > 0) _S.now += _secs;
}

// =====================================================================================
// Save module
// =====================================================================================

function spawn__save() {
    var _S = global.__spawn;
    if (_S.pending != undefined) return _S.pending;
    var _zones = [];
    for (var _i = 0; _i < array_length(_S.zones); _i++) {
        var _Z = _S.zones[_i];
        if (_Z.kills == 0 && array_length(_Z.timers) == 0 && _Z.living == 0) continue;
        var _t = [];
        for (var _j = 0; _j < array_length(_Z.timers); _j++)
            array_push(_t, { left: max(0, _Z.timers[_j].at - _S.now), pid: _Z.timers[_j].pid, n: _Z.timers[_j].n });
        array_push(_zones, { id: _Z.id, kills: _Z.kills, by: util_struct_copy(_Z.by), last_ago: (_Z.last_kill < 0) ? -1 : _S.now - _Z.last_kill, timers: _t });
    }
    var _mem = [];
    for (var _k = 0; _k < array_length(_S.members); _k++) {
        var _m = _S.members[_k];
        array_push(_mem, { aid: _m.aid, zone: _m.zone, pid: _m.pid, hx: _m.hx, hy: _m.hy, elite: _m.elite });
    }
    return { format: 1, zones: _zones, members: _mem, records: util_deep_copy(_S.records), next_pid: _S.next_pid,
             gold: _S.gold, items: util_struct_copy(_S.items) };
}

/// Clears the runtime state; undefined = new game. The data is applied by the fix-up (after the actors exist).
function spawn__load(_d, _bufs) {
    var _S = global.__spawn;
    for (var _i = 0; _i < array_length(_S.active); _i++) spawn__art_drop(_S.active[_i]);
    _S.ready = false; _S.zones = []; _S.zone_ix = {}; _S.active = []; _S.scan_i = 0; _S.cull_i = 0; _S.rec_i = 0;
    _S.members = []; _S.member_by = {}; _S.records = []; _S.packs = {}; _S.next_pid = 1; _S.now = 0;
    _S.gold = 0; _S.items = {};
    _S.pending = is_struct(_d) ? _d : undefined;
}

function spawn__fixup() {
    var _S = global.__spawn;
    var _d = _S.pending;
    _S.pending = undefined;
    if (_d == undefined) return;
    _S.gold = _d[$ "gold"] ?? 0;
    _S.items = util_struct_copy(_d[$ "items"] ?? {});
    _S.next_pid = _d[$ "next_pid"] ?? 1;
    if (!spawn__build(_S)) { log_warn("spawn", "load: no world - zone state dropped"); return; }
    var _zones = _d[$ "zones"] ?? [];
    for (var _i = 0; _i < array_length(_zones); _i++) {
        var _r = _zones[_i];
        var _Z = spawn__zone(_r.id);
        if (_Z == undefined) continue;
        _Z.kills = _r.kills;
        _Z.by = util_struct_copy(_r.by);
        _Z.last_kill = (_r.last_ago < 0) ? -1 : -_r.last_ago;
        for (var _j = 0; _j < array_length(_r.timers); _j++)
            array_push(_Z.timers, { at: _r.timers[_j].left, pid: _r.timers[_j].pid, n: _r.timers[_j].n });
    }
    var _mem = _d[$ "members"] ?? [];
    for (var _k = 0; _k < array_length(_mem); _k++) {
        var _m = _mem[_k];
        var _a = actor_get(_m.aid);
        var _Zm = spawn__zone(_m.zone);
        if (_a == undefined || _Zm == undefined) continue;
        spawn__member_add(_a, _m.zone, _m.pid, _m.hx, _m.hy, _m.elite);
        _Zm.living += 1;
    }
    var _recs = _d[$ "records"] ?? [];
    for (var _q = 0; _q < array_length(_recs); _q++) {
        var _rec = util_deep_copy(_recs[_q]);
        var _Zr = spawn__zone(_rec.zone);
        if (_Zr == undefined) continue;
        util_idgen_import(global.idgen, { next_id: _rec.aid + 1 });
        array_push(_S.records, _rec);
        _Zr.living += 1;
    }
}
