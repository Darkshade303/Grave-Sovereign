// scr_actor_update (IDE folder Actors) — Step 15: the actor manager's frame (tiers, budget-sliced ticks, deferred
// destroys), the think hook / brains (temporary `dummy_wander`), the state machine, movement (desired velocity +
// knockback through nav_move, soft separation, facing hysteresis), animation, drawing (shadows pass + y-sorted
// ENTITIES submissions) and the `actors` save module. Docs: docs/systems/actors.md.

// =====================================================================================
// Frame
// =====================================================================================

/// @function actor_update(tick, show)
/// @description obj_game Step, after sim_update (Step 45: it sets the tiers) and before the camera.
///              tick = the simulation runs (WORLD_DEMO, MAP_DEMO, PLAYING); show = actors are drawn (those + PAUSED).
///              Order: Active ticks (never skipped) -> Far cursor (abstract ticks, each actor once per second) ->
///              Near ticks (~10 Hz, phased by id) from a cursor under the Near budget (clock checked every 8
///              actors; the rest resumes next frame) -> deferred destroys.
function actor_update(_tick, _show) {
    var _A = global.__actor;
    if (_A == undefined) return;
    _A.frame += 1;
    _A.queries_last = _A.queries_frame;
    _A.queries_frame = 0;
    if (_A.query_n > 0) { _A.query_us_avg = _A.query_us / _A.query_n; }
    if (_A.query_n >= 600) { _A.query_us = 0; _A.query_n = 0; }
    _A.live = _show;
    if (!_tick) { actor_flush_destroyed(); return; }
    dev_prof_begin("actors");
    var _t0 = get_timer();
    actor__refresh_current();
    actor__refresh_ref();
    var _C = _A.cfg;
    _A.in_solid_frame = 0;
    _A.ticked_active = 0;
    _A.ticked_near = 0;
    _A.us_active = 0;
    _A.us_near = 0;
    var _R = _A.maps[$ _A.cur_map];
    _A.cur_R = _R;
    if (_R != undefined) {
        var _list = _R.list;
        var _n = array_length(_list);       // actors created during the frame wait for the next one
        var _tiers = _A.tiers;
        _tiers[0] = 0; _tiers[1] = 0; _tiers[2] = 0;
        // 1) Active: every frame, never skipped
        dev_prof_begin("sim.active");
        var _ta = get_timer();
        for (var _i = 0; _i < _n; _i++) {
            var _a = _list[_i];
            if (_a.pending) continue;
            _tiers[_a.tier] += 1;
            if (_a.tier == ActorTier.ACTIVE) {
                _a.tick_detailed(1);
                _a.last_tick = _A.frame;
                _A.ticked_active += 1;
            }
        }
        _A.us_active = get_timer() - _ta;
        dev_prof_end("sim.active");
        // 2) Far cursor: ceil(n / 60) actors per frame -> each actor once per second
        if (_n > 0) {
            var _k = ceil(_n / 60);
            var _c = _A.far_cursor mod _n;
            for (var _j = 0; _j < _k; _j++) {
                var _f = _list[_c];
                _c = (_c + 1) mod _n;
                if (_f.pending || _f.tier != ActorTier.FAR) continue;
                _f.tick_abstract((_A.frame - _f.abstract_frame) * DT);
                _f.abstract_frame = _A.frame;
            }
            _A.far_cursor = _c;
        }
        // 3) Near: due every near_period frames, budget-sliced from the cursor
        if (_n > 0) {
            dev_prof_begin("sim.near");
            var _tn = get_timer();
            var _budget_us = sim_near_budget_us();
            var _per = sim_near_period(), _starve = _C.starve_frames, _every = _C.check_every, _maxs = max(_C.max_steps, sim_near_period());
            var _c2 = _A.near_cursor mod _n;
            var _visited = 0;
            while (_visited < _n) {
                var _b = _list[_c2];
                _c2 = (_c2 + 1) mod _n;
                _visited += 1;
                if (!_b.pending && _b.tier == ActorTier.NEAR) {
                    var _late = _A.frame - _b.last_tick;
                    if (_late >= _per) {
                        if (_late > _starve) { if (!_b.starved) { _b.starved = true; _A.starve += 1; } }
                        _b.tick_detailed(min(_late, _maxs));
                        _b.last_tick = _A.frame;
                        _b.starved = false;
                        _A.ticked_near += 1;
                    }
                }
                if ((_visited mod _every) == 0 && get_timer() - _tn > _budget_us) break;
            }
            _A.near_cursor = _c2;
            _A.us_near = get_timer() - _tn;
            dev_prof_end("sim.near");
        }
    }
    _A.in_solid = _A.in_solid_frame;
    actor_flush_destroyed();
    _A.upd_us = get_timer() - _t0;
    if (_A.prof) {
        _A.pf_frames += 1;
        if (_A.pf_frames >= 60) {
            for (var _p = 0; _p < 5; _p++) { _A.pf_avg[_p] = _A.pf[_p] / 60; _A.pf[_p] = 0; }
            _A.dc_builds_last = _A.dc_builds / 60;
            _A.dc_builds = 0;
            _A.pf_frames = 0;
        }
    }
    dev_prof_end("actors");
}

/// Reference point of the tiers: the player on this map, else the camera centre.
function actor__refresh_ref() {
    var _A = global.__actor;
    var _pl = actor_player();
    if (_pl != undefined && _pl.map_id == _A.cur_map) { _A.ref_x = _pl.pos_x; _A.ref_y = _pl.pos_y; }
    else { _A.ref_x = cam_center_x(); _A.ref_y = cam_center_y(); }
}

/// Inside the view plus actors.view_margin.
function actor__on_screen(_a) {
    var _m = global.__actor.cfg.view_margin;
    var _x = cam_view_x(), _y = cam_view_y();
    return _a.pos_x >= _x - _m && _a.pos_x <= _x + VIEW_W + _m && _a.pos_y >= _y - _m && _a.pos_y <= _y + VIEW_H + _m;
}

/// `actor prof on`: tick_detailed with a timer around each phase (pf: 0 think + state, 1 separation (inside
/// actor__move), 2 collision move + facing, 3 animation). Same behaviour, slower.
function actor__tick_prof(_a, _steps) {
    var _A = global.__actor;
    var _t = get_timer();
    if (_a.alive) actor__think(_a, _steps);
    actor__state_machine(_a, _steps);
    var _t2 = get_timer();
    _A.pf[0] += _t2 - _t;
    if (_a.pending) return;
    actor__move(_a, _steps, _a.tier == ActorTier.ACTIVE);
    var _t3 = get_timer();
    _A.pf[2] += _t3 - _t2;              // includes separation; the overlay subtracts pf[1]
    actor__anim_update(_a, _steps);
    _A.pf[3] += get_timer() - _t3;
}

/// @function actor_tier_counts()
/// @returns {Array} [active, near, far] on the current map at the last update (shared, read only)
function actor_tier_counts() {
    if (!variable_global_exists("__actor") || global.__actor == undefined) return [0, 0, 0];
    return global.__actor.tiers;
}

// =====================================================================================
// Brains (think hook). TODO(step-21): real AI.
// =====================================================================================

/// @function actor_brain_register(name, fn)
/// @description fn(actor, steps) sets the desired velocity (vel_x / vel_y) and may change state. Registered once.
function actor_brain_register(_name, _fn) {
    actor__brains()[$ _name] = _fn;       // Step 19: works before actor_init (the table is shared with global.__actor)
}

function actor__think(_a, _steps) {
    var _ai = _a.ai;
    if (_ai == undefined || _ai.brain == undefined) return;
    _ai.brain(_a, _steps);
}

/// Temporary brain: pick a target within 96 px of the spawn point (`ai` stream), walk there, pause 1-3 s. A walk
/// that makes no progress for 1 s (wall) picks a new target.
function actor__brain_dummy_wander(_a, _steps) {
    var _ai = _a.ai;
    var _dt = _steps * DT;
    var _r = global.rng.ai;
    if (_ai.mode == 0) {                         // waiting
        _a.vel_x = 0;
        _a.vel_y = 0;
        _ai.wait -= _dt;
        if (_ai.wait <= 0) {
            var _ang = rng_range(_r, 0, 360), _dist = rng_range(_r, 16, 96);
            _ai.tx = _a.spawn_x + lengthdir_x(_dist, _ang);
            _ai.ty = _a.spawn_y + lengthdir_y(_dist, _ang);
            _ai.mode = 1;
            _ai.stall = 0;
        }
        return;
    }
    var _dx = _ai.tx - _a.pos_x, _dy = _ai.ty - _a.pos_y;
    var _d = sqrt(_dx * _dx + _dy * _dy);
    if (_d < 3 || _ai.stall > 1) {
        _ai.mode = 0;
        _ai.wait = rng_range(_r, 1, 3);
        _a.vel_x = 0;
        _a.vel_y = 0;
        return;
    }
    var _sp = _a.move_speed;
    _a.vel_x = _dx / _d * _sp;
    _a.vel_y = _dy / _d * _sp;
}

// =====================================================================================
// State machine
// =====================================================================================

function actor__set_state(_a, _s) {
    if (_a.state == _s) return;
    _a.state = _s;
    _a.state_time = 0;
}

/// @function actor_set_state(actor, state)
/// @description Starts a timed state (HURT, CAST) or forces one; DEAD only through actor_kill.
function actor_set_state(_a, _s) {
    if (_s == ActorState.DEAD || !_a.alive) return;
    actor__set_state(_a, _s);
}

function actor__state_machine(_a, _steps) {
    var _s = _a.state;
    if (_s == ActorState.DODGE || _s == ActorState.ATTACK) return;   // Step 16 / 19: the controller / combat ends these
    if (_s == ActorState.DEAD) {
        if (_a.kind == ActorKind.PLAYER) return;  // Step 19: the dead hero stays on its last frame (revive / Step 29)
        var _N = _a.anim;
        var _done = _N.layered ? _N.P.finished : _N.S.finished;
        if (_done || _a.state_time > global.__actor.cfg.death_timeout_s) actor_destroy(_a);
        return;
    }
    if (_s == ActorState.HURT || _s == ActorState.CAST) {
        // timed states end with their clip (once) or after 1 s
        var _N2 = _a.anim;
        var _fin = _N2.layered ? _N2.P.finished : _N2.S.finished;
        if (!_fin && _a.state_time < 1) return;
    }
    var _moving = (abs(_a.vel_x) + abs(_a.vel_y)) > 1;
    actor__set_state(_a, _moving ? ActorState.WALK : ActorState.IDLE);
}

// =====================================================================================
// Movement
// =====================================================================================

/// @function actor_add_impulse(actor, ix, iy)
/// @description Knockback impulse in px/s; decays at actors.knockback_decay per second (Step 19 converts px).
function actor_add_impulse(_a, _ix, _iy) {
    _a.kb_x += _ix;
    _a.kb_y += _iy;
}

/// Desired velocity + knockback through nav_move (circle vs tiles, sliding), soft separation (Active only: one hash
/// query, push <= actors.push_speed px/s from overlapping pushable bodies), facing with hysteresis.
function actor__move(_a, _steps, _separate) {
    var _A = global.__actor;
    var _M = _A.cur_M;
    if (_M == undefined) return;
    var _dt = _steps * DT;
    var _mx = (_a.vel_x + _a.kb_x) * _dt;
    var _my = (_a.vel_y + _a.kb_y) * _dt;
    if (_separate && _a.pushable) {
        // soft separation: the push velocity is recomputed every 3rd frame per actor (phased by id, one hash query)
        // and applied every frame in between
        if (((_A.frame + _a.aid) mod 3) == 0) {
            // one scan of the hash cells around the body (inlined radius query: no filter / sort calls per
            // candidate; bucket order is deterministic, so the sum is too). Only hash members (Active / Near).
            var _ts = _A.prof ? get_timer() : 0;
            _a.sep_x = 0;
            _a.sep_y = 0;
            var _R = (_a.map_id == _A.cur_map) ? _A.cur_R : _A.maps[$ _a.map_id];
            if (_R != undefined) {
                var _cs = _A.cfg.cell;
                var _ax = _a.pos_x, _ay = _a.pos_y, _ar = _a.radius;
                var _reach = _ar + _A.max_radius;
                var _cx0 = floor((_ax - _reach) / _cs), _cx1 = floor((_ax + _reach) / _cs);
                var _cy0 = floor((_ay - _reach) / _cs), _cy1 = floor((_ay + _reach) / _cs);
                var _cells = _R.cells;
                var _px = 0, _py = 0;
                for (var _cy = _cy0; _cy <= _cy1; _cy++) {
                    for (var _cx = _cx0; _cx <= _cx1; _cx++) {
                        var _arr = ds_map_find_value(_cells, (_cy + ACTOR_KEY_OFF) * 65536 + (_cx + ACTOR_KEY_OFF));
                        if (_arr == undefined) continue;
                        var _m = array_length(_arr);
                        for (var _i = 0; _i < _m; _i++) {
                            var _o = _arr[_i];
                            if (_o == _a || _o.pending || !_o.alive || !_o.pushable) continue;
                            var _dx = _ax - _o.pos_x, _dy = _ay - _o.pos_y;
                            var _rr = _ar + _o.radius;
                            var _d2 = _dx * _dx + _dy * _dy;
                            if (_d2 >= _rr * _rr) continue;
                            var _d = sqrt(_d2);
                            if (_d < 0.01) { _dx = ((_a.aid & 1) == 0) ? 1 : -1; _dy = 0; _d = 1; }     // exact overlap: split by id
                            var _ov = _rr - _d;
                            _px += _dx / _d * _ov;
                            _py += _dy / _d * _ov;
                        }
                    }
                }
                var _pl = sqrt(_px * _px + _py * _py);
                if (_pl > 0.0001) {
                    var _ps = min(_A.cfg.push_speed, _pl * 10);      // px/s, <= actors.push_speed
                    _a.sep_x = _px / _pl * _ps;
                    _a.sep_y = _py / _pl * _ps;
                }
            }
            if (_A.prof) _A.pf[1] += get_timer() - _ts;
        }
        _mx += _a.sep_x * _dt;
        _my += _a.sep_y * _dt;
    } else {
        _a.sep_x = 0;
        _a.sep_y = 0;
    }
    if (_mx != 0 || _my != 0) {
        var _res = actor__move_body(_a, _M, _mx, _my);
        if (_res.pushed) _A.in_solid_frame += 1;
        // stall detection for the brain (progress < 25 % of the intended move)
        if (_a.ai != undefined) {
            var _want = sqrt(sqr(_a.vel_x * _dt) + sqr(_a.vel_y * _dt));
            if (_want > 0.01 && _res.moved < _want * 0.25) _a.ai.stall += _dt; else _a.ai.stall = 0;
        }
    }
    if (_a.kind == ActorKind.PLAYER) actor__block(_a, _M);
    if (_a.kb_x != 0 || _a.kb_y != 0) {
        var _k = max(0, 1 - _A.cfg.kb_decay * _dt);
        _a.kb_x *= _k;
        _a.kb_y *= _k;
        if (abs(_a.kb_x) + abs(_a.kb_y) < 0.5) { _a.kb_x = 0; _a.kb_y = 0; }
    }
    if (!_a.face_ctl) actor__face(_a, _a.vel_x, _a.vel_y);     // Step 16: the player controller faces the aim itself
}

/// Step 44: the hero cannot walk through `blocker` actors (townspeople). They stay put; the hero is moved back to the
/// edge of the body (through nav_move, so never into a wall), which also lets it slide around them.
function actor__block(_a, _M) {
    static _q = [];
    var _n = actor_query_radius(_a.map_id, _a.pos_x, _a.pos_y, _a.radius + global.__actor.max_radius, _q, 1 << ActorKind.NPC, _a.aid);
    for (var _i = 0; _i < _n; _i++) {
        var _o = _q[_i];
        if (!_o.blocker) continue;
        var _dx = _a.pos_x - _o.pos_x, _dy = _a.pos_y - _o.pos_y;
        var _rr = _a.radius + _o.radius;
        var _d = sqrt(_dx * _dx + _dy * _dy);
        if (_d >= _rr) continue;
        if (_d < 0.01) { _dx = 0; _dy = 1; _d = 1; }
        actor__move_body(_a, _M, _dx / _d * (_rr - _d), _dy / _d * (_rr - _d));
    }
}

/// @function actor__move_body(actor, map, mx, my)
/// @description One collision move (Step 13 nav_move with the actor's radius), position + buckets updated.
/// @returns {Struct} nav_move's shared result
function actor__move_body(_a, _M, _mx, _my) {
    var _res = nav_move(_M, _a.pos_x, _a.pos_y, _mx, _my, _a.radius);
    if (!actor_set_pos(_a, _res.x, _res.y)) {           // non-finite result: refused (asserted) -> velocity reset
        _a.vel_x = 0; _a.vel_y = 0; _a.kb_x = 0; _a.kb_y = 0; _a.sep_x = 0; _a.sep_y = 0;
    }
    return _res;
}

/// Facing from a velocity with hysteresis: the other axis must win by actors.facing_bias (1.25) to switch, so
/// diagonals keep the current facing instead of flickering. Below 1 px/s the facing is kept.
function actor__face(_a, _vx, _vy) {
    var _ax = abs(_vx), _ay = abs(_vy);
    if (_ax < 1 && _ay < 1) return;
    var _k = global.__actor.cfg.facing_bias;
    var _f = _a.facing;
    var _horiz = (_f == ActorFacing.LEFT || _f == ActorFacing.RIGHT);
    if (_horiz) { if (_ay > _ax * _k) _horiz = false; }
    else if (_ax > _ay * _k) _horiz = true;
    if (_horiz && _ax < 1) _horiz = false;
    if (!_horiz && _ay < 1) _horiz = true;
    _a.facing = _horiz ? ((_vx >= 0) ? ActorFacing.RIGHT : ActorFacing.LEFT) : ((_vy >= 0) ? ActorFacing.DOWN : ActorFacing.UP);
    _a.aim_angle = point_direction(0, 0, _vx, _vy);
}

// =====================================================================================
// Animation
// =====================================================================================

/// @function actor_turn(actor, facing)
/// @description Sets the facing and refreshes the drawn frame at once (works while the world is paused).
function actor_turn(_a, _facing) {
    _a.facing = _facing;
    actor__anim_update(_a, 0);
}

/// state -> clip (def table with the fallback chain resolved at load), direction from facing, then advance.
function actor__anim_update(_a, _steps) {
    var _N = _a.anim;
    var _D = _a.def;
    if (_N.layered) {
        var _ci = (_a.clip_ovr >= 0) ? _a.clip_ovr : _D.clip[_a.state];      // Step 19: combat swing clips
        if (_ci < 0) _ci = _D.clip[ActorState.IDLE];
        var _P = _N.P;
        if (_P.clip != _ci) anim_player_play(_P, _ci, true);
        _P.dir = _D.dirs[_a.facing];
        anim_player_advance(_P, _steps * _a.anim_rate);
    } else {
        if (_N.ovr && _a.state != ActorState.DEAD) { _N.S.advance(_steps); return; }     // Step 20: `creature clip`
        var _ix = _a.state * 4 + _a.facing;
        var _h = _D.sheet[_ix];
        if (_h < 0) { _ix = ActorState.IDLE * 4 + _a.facing; _h = _D.sheet[_ix]; }
        if (_ix != _N.cur_ix) {
            _N.cur_ix = _ix;
            _N.S.play(_h, (_a.state == ActorState.DEAD) ? true : undefined, false);
            _N.flip = _D.sheet_flip[_ix];
        }
        _N.S.rate = _a.anim_rate;                 // Step 21: attack windups
        _N.S.advance(_steps);
    }
}

// =====================================================================================
// Drawing
// =====================================================================================

/// Registers the passes, the rq drawer and builds the blob-shadow sprite (16x6 ellipse, scaled per def).
function actor__render_init(_A) {
    _A.drawer = rq_drawer_register("actor", actor__draw_one);
    render_register(RenderPass.SHADOWS, ACTOR_OWNER, actor__draw_shadows, 50);
    render_register(RenderPass.ENTITIES, ACTOR_OWNER, actor__submit, 50);
    var _w = 16, _h = 6;
    var _buf = buffer_create(_w * _h * 4, buffer_fixed, 1);
    for (var _y = 0; _y < _h; _y++) {
        for (var _x = 0; _x < _w; _x++) {
            var _nx = (_x + 0.5 - _w * 0.5) / (_w * 0.5), _ny = (_y + 0.5 - _h * 0.5) / (_h * 0.5);
            var _in = (_nx * _nx + _ny * _ny) <= 1;
            buffer_write(_buf, buffer_u8, 20);
            buffer_write(_buf, buffer_u8, 16);
            buffer_write(_buf, buffer_u8, 24);
            buffer_write(_buf, buffer_u8, _in ? 255 : 0);
        }
    }
    var _surf = surface_create(_w, _h);
    if (surface_exists(_surf)) {
        buffer_set_surface(_buf, _surf, 0);
        _A.shadow_spr = sprite_create_from_surface(_surf, 0, 0, _w, _h, false, false, _w div 2, _h div 2);
        surface_free(_surf);
        if (_A.shadow_spr != -1) dev_count_create(DevRes.SPRITE, _w * _h * 4);
    }
    buffer_delete(_buf);
    if (_A.shadow_spr == -1) log_warn("actor", "blob shadow sprite could not be created - shadows off");
}

/// True if the actor's art can draw (core group, or its group is loaded). Pending art draws nothing.
function actor__art_ready(_a) {
    var _D = _a.def;
    return _D.group_core || asset_group_ready(_D.art_group);
}

/// SHADOWS pass (runs before ENTITIES): collects the visible actors of the current map into the scratch list
/// (view + actors.view_margin, Active / Near only) and draws their blob shadows.
function actor__draw_shadows() {
    var _A = global.__actor;
    if (_A == undefined) return;
    _A.vis_n = 0;
    if (!_A.live) return;
    var _t0 = get_timer();
    var _R = _A.maps[$ _A.cur_map];
    if (_R == undefined) return;
    var _m = _A.cfg.view_margin;
    var _x0 = cam_view_x() - _m, _y0 = cam_view_y() - _m, _x1 = cam_view_x() + VIEW_W + _m, _y1 = cam_view_y() + VIEW_H + _m;
    var _list = _R.list;
    var _n = array_length(_list);
    var _vis = _A.vis;
    var _k = 0;
    var _spr = _A.shadow_spr, _al = _A.cfg.shadow_alpha;
    for (var _i = 0; _i < _n; _i++) {
        var _a = _list[_i];
        if (_a.pending || _a.tier == ActorTier.FAR) continue;
        var _px = _a.pos_x, _py = _a.pos_y;
        if (_px < _x0 || _px > _x1 || _py < _y0 || _py > _y1) continue;
        if (!actor__art_ready(_a)) continue;
        if (_k >= array_length(_vis)) array_resize(_vis, _k * 2);
        _vis[_k] = _a;
        _k += 1;
        var _sw = _a.def.shadow;
        if (_sw > 0 && _spr != -1) draw_sprite_ext(_spr, 0, floor(_px), floor(_py), _sw / 16, _sw / 16, 0, c_white, _al);
    }
    _A.vis_n = _k;
    _A.draw_us = get_timer() - _t0;
}

/// ENTITIES pass: submits the visible actors (y-sorted by feet; the queue draws them through actor__draw_one).
function actor__submit() {
    var _A = global.__actor;
    if (_A == undefined || !_A.live) return;
    var _t0 = get_timer();
    var _q = render_rq();
    var _vis = _A.vis;
    var _n = _A.vis_n;
    var _dr = _A.drawer;
    for (var _i = 0; _i < _n; _i++) {
        var _a = _vis[_i];
        rq_submit(_q, _a.pos_y, _a.aid, _dr, _a);
    }
    _A.draw_us += get_timer() - _t0;
}

/// rq drawer: one actor at floor(pos). Draw state untouched (colour + alpha passed per call).
/// Layered actors replay a per-actor cache of resolved layer parts (anim_draw_parts), rebuilt only when the clip,
/// direction, frame, look revision or asset_draw_gen() changes (~10 times a second while walking): one
/// draw_sprite_part_ext per layer instead of the ordering + lookups of anim_draw. Missing / pending frames -> anim_draw.
function actor__draw_one(_a) {
    var _N = _a.anim;
    var _x = floor(_a.pos_x), _y = floor(_a.pos_y);
    if (!_N.layered) {
        var _D = _a.def;
        if (_D != undefined && _D[$ "draw_scale"] != undefined) _N.S.draw(_x, _y, _N.flip, _D.draw_col, 1, _D.draw_scale);
        else _N.S.draw(_x, _y, _N.flip);
        return;
    }
    var _A = global.__actor;
    var _t0 = _A.prof ? get_timer() : 0;
    var _P = _N.P;
    var _L = _P.look;
    var _gen = asset_draw_gen();
    if (_N.dc_gen != _gen || _N.dc_rev != _L.rev || _N.dc_ci != _P.clip || _N.dc_di != _P.dir || _N.dc_fr != _P.frame) {
        _N.dc_n = anim_draw_parts(_L, _P.clip, _P.dir, _P.frame, _N.dc);
        _N.dc_gen = _gen;
        _N.dc_rev = _L.rev;                 // read after the call: a reload recompiles the look (rev moves) inside
        _N.dc_ci = _P.clip;
        _N.dc_di = _P.dir;
        _N.dc_fr = _P.frame;
        _A.dc_builds += 1;
    }
    var _n = _N.dc_n;
    if (_n < 0) {
        anim_player_draw(_P, _x, _y);
    } else {
        var _d = _N.dc;
        for (var _i = 0; _i < _n; _i++) {
            var _o = _i * ANIM_PART_STRIDE;
            draw_sprite_part_ext(_d[_o], 0, _d[_o + 1], _d[_o + 2], _d[_o + 3], _d[_o + 4],
                _x + _d[_o + 5], _y + _d[_o + 6], _d[_o + 7], 1, _d[_o + 8], 1);
        }
    }
    if (_A.prof) _A.pf[4] += get_timer() - _t0;
}

// =====================================================================================
// Save module `actors` (v2, after maps). v1 -> v2 (Step 18): hp / mana left the actor records for the `stats`
// module; the migration hands v1 vitals to scr_stats (stats_legacy_vitals), applied in the stats fix-up.
// =====================================================================================

function actor__save_init() {
    save_register("actors", 2, actor__save_module, actor__load_module, actor__migrate_module, 130, ["maps"]);
    save_register_fixup("actors", actor__fixup_module);
}

/// @function actor__export(map_filter)
/// @description Saveable records (ids, never references), ordered by id. map_filter = "" for every map. Skips
///              transient, dead and destroy-pending actors.
/// @returns {Array}
function actor__export(_map_filter) {
    var _A = global.__actor;
    var _out = [];
    for (var _k = 0; _k < ActorKind.COUNT; _k++) {
        var _l = _A.kinds[_k];
        for (var _i = 0; _i < array_length(_l); _i++) {
            var _a = _l[_i];
            if (_a.pending || _a.transient || !_a.alive) continue;
            if (_map_filter != "" && _a.map_id != _map_filter) continue;
            var _rec = {
                aid: _a.aid, kind: actor_kind_name(_a.kind), def: _a.def_id, map: _a.map_id, x: _a.pos_x, y: _a.pos_y,
                facing: actor_facing_name(_a.facing),
                state: actor_state_name(_a.state), flags: _a.flags, fo: _a.faction_override
            };
            // look only for layered actors (no JSON null: json_parse would not give back undefined)
            if (_a.anim != undefined && _a.anim.layered) _rec.look = { layers: util_deep_copy(_a.anim.layers), tints: util_struct_copy(_a.anim.tints) };
            array_push(_out, _rec);
        }
    }
    array_sort(_out, function(_p, _q) { return _p.aid - _q.aid; });
    return _out;
}

/// @function actor__import(records)
/// @description Recreates actors from saved records (defs + preassigned ids). Unknown def -> skipped, logged,
///              counted. Returns the number created.
function actor__import(_recs) {
    var _A = global.__actor;
    var _made = 0;
    _A.load_skipped = 0;
    if (!is_array(_recs)) return 0;
    for (var _i = 0; _i < array_length(_recs); _i++) {
        var _r = _recs[_i];
        if (!is_struct(_r)) { _A.load_skipped += 1; continue; }
        var _def = string(_r[$ "def"] ?? "");
        if (actor_def(_def) == undefined) {
            _A.load_skipped += 1;
            log_warn("actor", "load: actor " + string(_r[$ "aid"]) + " has unknown def '" + _def + "' - skipped");
            continue;
        }
        var _fc = 0;
        var _fn = _r[$ "facing"] ?? "down";
        for (var _f = 0; _f < 4; _f++) if (actor_facing_name(_f) == _fn) _fc = _f;
        var _a = actor_create(_def, string(_r[$ "map"] ?? ""), real(_r[$ "x"] ?? 0), real(_r[$ "y"] ?? 0),
            { aid: _r[$ "aid"], facing: _fc, look: _r[$ "look"], no_nudge: true });
        if (_a == undefined) { _A.load_skipped += 1; continue; }
        if (is_numeric(_r[$ "flags"])) _a.flags = _r.flags;
        var _st = actor_state_from_name(string(_r[$ "state"] ?? "idle"));
        if (_st != ActorState.DEAD && _st != ActorState.DODGE && _st != ActorState.ATTACK) _a.state = _st;   // a roll / swing is not resumed
        actor_set_faction_override(_a, _r[$ "fo"] ?? "");
        _made += 1;
    }
    if (_A.load_skipped > 0) log_warn("actor", "load: " + string(_A.load_skipped) + " actor(s) skipped");
    return _made;
}

function actor__save_module() {
    return { format: 2, actors: actor__export("") };
}

/// load_fn: keeps the records for the fix-up (runs after maps / every module). undefined = new game (save_new_game
/// calls load_fn without a fix-up): every actor is destroyed now.
function actor__load_module(_d, _bufs) {
    var _A = global.__actor;
    if (_d == undefined) { actor__destroy_all_now(); _A.pending_load = undefined; stats_legacy_vitals([]); return; }
    _A.pending_load = (is_struct(_d) && is_array(_d[$ "actors"])) ? _d.actors : [];
    // Step 18: vitals of a v1 save (moved out of the records by the migration), applied by the stats fix-up
    stats_legacy_vitals((is_struct(_d) && is_array(_d[$ "legacy_vitals"])) ? _d.legacy_vitals : []);
}

/// v1 -> v2 (Step 18): every record's hp / mana move to d.legacy_vitals [{aid, hp, mana}] (the stats module owns
/// vitals from v2). Pure: works on the decoded struct only.
function actor__migrate_module(_d, _from, _bufs) {
    if (!is_struct(_d)) return _d;
    if (_from < 2) {
        var _leg = [];
        var _recs = _d[$ "actors"];
        if (is_array(_recs)) {
            for (var _i = 0; _i < array_length(_recs); _i++) {
                var _r = _recs[_i];
                if (!is_struct(_r)) continue;
                if (is_numeric(_r[$ "hp"]) || is_numeric(_r[$ "mana"])) {
                    array_push(_leg, { aid: _r[$ "aid"] ?? 0, hp: _r[$ "hp"] ?? -1, mana: _r[$ "mana"] ?? -1 });
                }
                if (variable_struct_exists(_r, "hp")) variable_struct_remove(_r, "hp");
                if (variable_struct_exists(_r, "mana")) variable_struct_remove(_r, "mana");
            }
        }
        _d.legacy_vitals = _leg;
        _d.format = 2;
    }
    return _d;
}

/// Post-load fix-up: destroys the current actors, recreates the saved ones (ids restored; the id generator never
/// moves backwards), registries and hash are rebuilt by creation; tiers are evaluated against the current map.
function actor__fixup_module() {
    var _A = global.__actor;
    actor__destroy_all_now();
    actor__refresh_current();
    var _recs = _A.pending_load;
    _A.pending_load = undefined;
    var _n = actor__import(_recs);
    log_info("actor", "load: " + string(_n) + " actors restored, " + string(_A.load_skipped) + " skipped");
}
