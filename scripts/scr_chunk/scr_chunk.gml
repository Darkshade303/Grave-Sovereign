// scr_chunk (IDE folder World) — budgeted chunk renderer for the active Map: one 512×512 surface per baked chunk
// (terrain bases + blob-47 overlays + the props' ground part), an LRU surface cache, resumable bakes time-sliced
// against `chunk.bake_ms` and `chunk.bakes_per_frame`, surface-loss recovery, flat-colour fallbacks (never a hole),
// a per-frame animated pass (water, lava, foam, ripples: drawn UNDER the chunk surface, which is transparent there)
// and per-chunk canopy lists drawn in the ABOVE pass. Owner: Step 08. Docs: docs/systems/tilemap.md.
//
// Staleness is polled, not pushed: a baked chunk re-bakes when the map's render stamp of that chunk changed (edits,
// incl. border tiles of neighbours), the art epoch changed (season, `reload art`) or a neighbour chunk's residency
// differs from what the bake assumed (Step 11 streaming). Old art stays on screen until its replacement is complete.
// Bake queue = the interest area (visible chunks + 1 ring), ordered: visible without art, visible stale, ring;
// then by distance to the camera centre. Dependency rule: may call map_, util_, log_, dev_, render_, cam_, asset_.

#macro CHUNK_PX          512                 // chunk side in px (32 tiles × 16)
#macro CHUNK_SURF_BYTES  1048576             // 512 × 512 × 4
#macro CHUNK_RING        1                   // chunks pre-baked around the visible set
#macro CHUNK_PROP_PAD_X  3                   // tiles: neighbouring anchors whose sprites (≤ 48 px wide) overhang
#macro CHUNK_PROP_PAD_Y  4                   // tiles below the chunk whose sprites (≤ 64 px tall) reach up into it
#macro CHUNK_ABOVE_PAD   80                  // px below/beside the view whose canopies can still show
#macro CHUNK_SENT        -100000             // scratch sentinel: neighbour outside the map / not resident
#macro CHUNK_UNITS       38                  // fixed bake units: 0 setup, 1..32 terrain rows, 33..36 prop rows (9 each), 37 vbuffer plan;
                                             // then one unit per animated bucket frame (vertex buffer build)
#macro CHUNK_VB_BYTES    20                  // bytes per vertex: position 2×f32, colour u32, texcoord 2×f32
#macro CHUNK_OWNER       "chunks"

/// @function chunk_init(bakes_per_frame, bake_ms, cache_surfaces)
/// @description Settings + render pass callbacks (they draw nothing while no map is active). Called by map_init.
function chunk_init(_bpf, _bake_ms, _cap) {
    global.__chunk = {
        bpf: max(1, floor(_bpf)), bake_ms: max(0.1, _bake_ms), cap: max(2, floor(_cap)),
        R: undefined, debug: false, anim_t: 0, lists_free: [],
        depth_api: true, debug_lines: [],
        vfmt: -1
    };
    // vertex format of the animated-pass buffers (position, colour, texcoord: the default shader's layout)
    vertex_format_begin();
    vertex_format_add_position();
    vertex_format_add_colour();
    vertex_format_add_texcoord();
    global.__chunk.vfmt = vertex_format_end();
    dev_count_create(DevRes.VBUFFER, 0);
    render_register(RenderPass.GROUND, CHUNK_OWNER, chunk__pass_ground);
    render_register(RenderPass.ABOVE, CHUNK_OWNER, chunk__pass_above);
    render_register(RenderPass.WORLD_UI, CHUNK_OWNER, chunk__pass_debug);
    render_register(RenderPass.GUI, CHUNK_OWNER, chunk__pass_debug_gui);
    dev_overlay_add_section("map", chunk__overlay_lines);
}

/// @function chunk_shutdown()
function chunk_shutdown() {
    if (!variable_global_exists("__chunk") || global.__chunk == undefined) return;
    chunk_attach(undefined);
    render_unregister_owner(CHUNK_OWNER);
    var _C = global.__chunk;
    for (var _i = 0; _i < array_length(_C.lists_free); _i++) chunk__lists_clear_vb(_C.lists_free[_i]);
    if (_C.vfmt != -1) { vertex_format_delete(_C.vfmt); _C.vfmt = -1; dev_count_destroy(DevRes.VBUFFER, 0); }
}

/// @function chunk_attach(map)
/// @description Replaces the active renderer (frees every surface of the old one). Called by map_set_active.
function chunk_attach(_M) {
    var _C = global.__chunk;
    if (_C.R != undefined) { chunk_renderer_destroy(_C.R); _C.R = undefined; }
    if (_M != undefined) _C.R = chunk_renderer_create(_M, _C.cap, _C.bpf, _C.bake_ms);
}

/// @function chunk_renderer()
/// @returns {Struct|Undefined} The active map's renderer
function chunk_renderer() {
    return global.__chunk.R;
}

/// @function chunk_debug_set(on)
/// @description `chunks debug`: chunk borders coloured by state + one label per visible chunk.
function chunk_debug_set(_on) {
    global.__chunk.debug = _on;
}

/// @function chunk_debug_get()
/// @returns {Bool}
function chunk_debug_get() {
    return global.__chunk.debug;
}

/// @function chunk_update()
/// @description Every Step: the shared animation clock (everything animates in phase).
function chunk_update() {
    var _C = global.__chunk;
    _C.anim_t += DT;
    map_defs_tick(_C.anim_t);
}

/// Per-chunk draw lists (reused between bakes through a free list).
function chunk__lists_new() {
    var _L = array_pop(global.__chunk.lists_free);
    if (_L != undefined) { chunk__lists_clear_vb(_L); _L.t_n = 0; _L.p_n = 0; _L.ab_n = 0; _L.cells = 0; return _L; }
    return { t_a: [], t_x: [], t_y: [], t_c: [], t_s: [], t_n: 0, rows: array_create(33, 0),
             p_a: [], p_x: [], p_y: [], p_c: [], p_n: 0,
             ab_h: [], ab_x: [], ab_y: [], ab_n: 0, cells: 0,
             // animated-pass vertex buffers: buckets (layer, class, page) -> one frozen buffer per frame
             bk_count: 0, bk_s: [], bk_c: [], bk_spr: [], bk_n: [], bk_ops: [], bk_order: [],
             vb: [], vb_tex: [], vb_bytes: [], uq_b: [], uq_f: [], uq_n: 0, vb_ok: false, vb_epoch: -1 };
}

/// Frees a list's vertex buffers (bake restart, pool return, registry rebuild); the list falls back to per-tile draws.
function chunk__lists_clear_vb(_L) {
    var _n = _L.bk_count * MAP_AFRAMES;
    for (var _i = 0; _i < _n; _i++) {
        var _v = _L.vb[_i];
        if (_v != -1) {
            vertex_delete_buffer(_v);
            dev_count_destroy(DevRes.VBUFFER, _L.vb_bytes[_i]);
            _L.vb[_i] = -1;
        }
    }
    _L.bk_count = 0;
    _L.uq_n = 0;
    _L.vb_ok = false;
}

function chunk__lists_free(_L) {
    if (_L == undefined) return;
    chunk__lists_clear_vb(_L);
    array_push(global.__chunk.lists_free, _L);
}

/// @function chunk_renderer_create(map, cap, bakes_per_frame, bake_ms)
/// @description A renderer bound to one map (the active one, `map stress` and selftests make their own).
/// @returns {Struct}
function chunk_renderer_create(_M, _cap, _bpf, _bake_ms) {
    var _n = _M.n;
    return {
        M: _M, n: _n, cap: max(1, floor(_cap)), bpf: max(1, floor(_bpf)), bake_us: max(100, _bake_ms * 1000),
        s_surf: array_create(_n, -1), s_baked: array_create(_n, false), s_stamp: array_create(_n, -1),
        s_epoch: array_create(_n, -1), s_nmask: array_create(_n, 0), s_used: array_create(_n, 0),
        s_lists: array_create(_n, undefined),
        surf_list: [], surf_count: 0, res_seen: -1,
        vx0: 0, vy0: 0, vx1: VIEW_W, vy1: VIEW_H, vcx0: 0, vcy0: 0, vcx1: 0, vcy1: 0, icx0: 0, icy0: 0, icx1: 0, icy1: 0,
        frame: 0, pumped_frame: -1,
        job: { active: false, ci: -1, surf: -1, unit: 0, units: CHUNK_UNITS, stamp: 0, epoch: 0, nmask: 0, us: 0, rebake: false, L: chunk__lists_new(), rolls: -1 },
        sc_t: array_create(34 * 34, 0), sc_p: array_create(34 * 34, 0),
        nb_p: array_create(8, 0), nb_t: array_create(8, 0), hl_p: array_create(8, 0), hl_t: array_create(8, 0),
        st_a: array_create(16, 0), hist: array_create(256, 0),
        sg: array_create(MAP_SEASON_GRID * MAP_SEASON_GRID, 0),      // Step 12: season block per 8-tile cell (chunk + 1-cell ring)
        bakes_frame: 0, bakes_max: 0, bakes_total: 0, rebakes_total: 0, last_bake_ms: 0, max_bake_ms: 0,
        sum_bake_ms: 0, pump_us: 0, anim_drawn: 0, anim_us: 0, flat_drawn: 0, lost_total: 0, evictions: 0,
        degraded: false, alive: true
    };
}

/// @function chunk_renderer_destroy(R)
/// @description Frees every surface (cache + bake in progress) and returns the lists. Safe twice.
function chunk_renderer_destroy(_R) {
    if (_R == undefined || !_R.alive) return;
    chunk__job_abort(_R, true);
    for (var _i = array_length(_R.surf_list) - 1; _i >= 0; _i--) chunk__evict(_R, _R.surf_list[_i], false);
    for (var _ci = 0; _ci < _R.n; _ci++) if (_R.s_lists[_ci] != undefined) { chunk__lists_free(_R.s_lists[_ci]); _R.s_lists[_ci] = undefined; }
    chunk__lists_free(_R.job.L);
    _R.job.L = undefined;
    _R.alive = false;
}

// =====================================================================================
// View / interest area
// =====================================================================================

/// @function chunk_set_view(R, x, y, w, h)
/// @description World-px rectangle being drawn; derives the visible chunk range and the interest area (+ ring).
function chunk_set_view(_R, _x, _y, _w, _h) {
    var _M = _R.M;
    _R.vx0 = _x; _R.vy0 = _y; _R.vx1 = _x + _w; _R.vy1 = _y + _h;
    _R.vcx0 = clamp(floor(_x / CHUNK_PX), 0, _M.cw - 1);
    _R.vcy0 = clamp(floor(_y / CHUNK_PX), 0, _M.ch - 1);
    _R.vcx1 = clamp(floor((_x + _w - 1) / CHUNK_PX), 0, _M.cw - 1);
    _R.vcy1 = clamp(floor((_y + _h - 1) / CHUNK_PX), 0, _M.ch - 1);
    _R.icx0 = max(0, _R.vcx0 - CHUNK_RING);
    _R.icy0 = max(0, _R.vcy0 - CHUNK_RING);
    _R.icx1 = min(_M.cw - 1, _R.vcx1 + CHUNK_RING);
    _R.icy1 = min(_M.ch - 1, _R.vcy1 + CHUNK_RING);
}

function chunk__visible(_R, _ci) {
    var _cx = _ci mod _R.M.cw;
    var _cy = _ci div _R.M.cw;
    return _cx >= _R.vcx0 && _cx <= _R.vcx1 && _cy >= _R.vcy0 && _cy <= _R.vcy1;
}

function chunk__interest(_R, _ci) {
    var _cx = _ci mod _R.M.cw;
    var _cy = _ci div _R.M.cw;
    return _cx >= _R.icx0 && _cx <= _R.icx1 && _cy >= _R.icy0 && _cy <= _R.icy1;
}

/// Bits of the 8 neighbour chunks that are resident (bit = (dy+1)*3 + (dx+1), centre bit unused).
function chunk__nmask(_M, _ci) {
    var _cx = _ci mod _M.cw;
    var _cy = _ci div _M.cw;
    var _m = 0;
    for (var _dy = -1; _dy <= 1; _dy++) {
        for (var _dx = -1; _dx <= 1; _dx++) {
            if (_dx == 0 && _dy == 0) continue;
            var _x = _cx + _dx;
            var _y = _cy + _dy;
            if (_x >= 0 && _y >= 0 && _x < _M.cw && _y < _M.ch && _M.c_buf[_y * _M.cw + _x] != -1) _m |= 1 << ((_dy + 1) * 3 + _dx + 1);
        }
    }
    return _m;
}

/// True if a resident chunk has no current art (never baked, lost, edited, older art epoch).
function chunk__needs(_R, _ci) {
    var _M = _R.M;
    if (_M.c_buf[_ci] == -1) return false;
    if (_R.s_surf[_ci] == -1 || !_R.s_baked[_ci]) return true;
    return _R.s_stamp[_ci] != _M.c_rstamp[_ci] || _R.s_epoch[_ci] != global.__mapdefs.epoch;
}

/// Next chunk to bake (or -1): visible without art, visible stale, ring; nearest to the view centre first.
function chunk__pick(_R) {
    var _M = _R.M;
    var _ccx = (_R.vx0 + _R.vx1) * 0.5;
    var _ccy = (_R.vy0 + _R.vy1) * 0.5;
    var _best = -1;
    var _best_s = infinity;
    for (var _cy = _R.icy0; _cy <= _R.icy1; _cy++) {
        for (var _cx = _R.icx0; _cx <= _R.icx1; _cx++) {
            var _ci = _cy * _M.cw + _cx;
            if (!chunk__needs(_R, _ci)) continue;
            var _vis = (_cx >= _R.vcx0 && _cx <= _R.vcx1 && _cy >= _R.vcy0 && _cy <= _R.vcy1);
            var _has = (_R.s_surf[_ci] != -1 && _R.s_baked[_ci]);
            var _dx = (_cx + 0.5) * CHUNK_PX - _ccx;
            var _dy = (_cy + 0.5) * CHUNK_PX - _ccy;
            var _s = ((_vis ? 0 : 2) + (_has ? 1 : 0)) * 1000000000000 + _dx * _dx + _dy * _dy;
            if (_s < _best_s) { _best_s = _s; _best = _ci; }
        }
    }
    return _best;
}

// =====================================================================================
// Surfaces: validation (loss), eviction, creation
// =====================================================================================

/// Drops every surface that no longer exists (GPU loss, `chunks free`) before anything new is created, so a re-used
/// surface id is never mistaken for a chunk's own.
function chunk__validate(_R) {
    var _L = _R.surf_list;
    for (var _i = array_length(_L) - 1; _i >= 0; _i--) {
        var _ci = _L[_i];
        if (surface_exists(_R.s_surf[_ci])) continue;
        _R.s_surf[_ci] = -1;
        _R.s_baked[_ci] = false;
        _L[_i] = _L[array_length(_L) - 1];
        array_pop(_L);
        _R.surf_count -= 1;
        _R.lost_total += 1;
        dev_count_destroy(DevRes.SURFACE, CHUNK_SURF_BYTES);
    }
    var _J = _R.job;
    if (_J.active && !surface_exists(_J.surf)) {
        _J.surf = -1;
        _R.surf_count -= 1;
        _R.lost_total += 1;
        dev_count_destroy(DevRes.SURFACE, CHUNK_SURF_BYTES);
        chunk__job_abort(_R, false);
    }
}

/// Frees a chunk's surface (LRU eviction / shutdown); its lists go back to the pool.
function chunk__evict(_R, _ci, _count_evict) {
    var _s = _R.s_surf[_ci];
    if (_s != -1) {
        if (surface_exists(_s)) surface_free(_s);
        dev_count_destroy(DevRes.SURFACE, CHUNK_SURF_BYTES);
        _R.surf_count -= 1;
    }
    _R.s_surf[_ci] = -1;
    _R.s_baked[_ci] = false;
    var _idx = array_get_index(_R.surf_list, _ci);
    if (_idx >= 0) {
        _R.surf_list[_idx] = _R.surf_list[array_length(_R.surf_list) - 1];
        array_pop(_R.surf_list);
    }
    if (_R.s_lists[_ci] != undefined) { chunk__lists_free(_R.s_lists[_ci]); _R.s_lists[_ci] = undefined; }
    if (_count_evict) _R.evictions += 1;
}

/// @function chunk_release(R, cx, cy)
/// @description Step 11 streaming: the chunk left the map's resident set — its surface and op lists are freed now
///              (an in-progress bake of it is aborted) instead of waiting for LRU eviction. Safe for any chunk.
function chunk_release(_R, _cx, _cy) {
    if (_R == undefined || !_R.alive) return;
    var _M = _R.M;
    if (_cx < 0 || _cy < 0 || _cx >= _M.cw || _cy >= _M.ch) return;
    var _ci = _cy * _M.cw + _cx;
    if (_R.job.active && _R.job.ci == _ci) chunk__job_abort(_R, true);
    if (_R.s_surf[_ci] != -1 || _R.s_lists[_ci] != undefined) chunk__evict(_R, _ci, false);
}

/// Least recently drawn chunk that may be evicted for a bake of `_for_ci` (never a visible chunk; for a pre-bake of
/// a ring chunk only chunks outside the interest area). -1 if none.
function chunk__victim(_R, _for_ci) {
    var _for_vis = chunk__visible(_R, _for_ci);
    var _best = -1;
    var _best_u = infinity;
    var _L = _R.surf_list;
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _ci = _L[_i];
        if (_ci == _for_ci || chunk__visible(_R, _ci)) continue;
        if (!_for_vis && chunk__interest(_R, _ci)) continue;
        if (_R.s_used[_ci] < _best_u) { _best_u = _R.s_used[_ci]; _best = _ci; }
    }
    return _best;
}

/// 512×512 surface without a depth buffer (counted against the cap; 1 MiB).
function chunk__surface_new() {
    var _C = global.__chunk;
    var _prev = false;
    if (_C.depth_api) {
        try {
            _prev = surface_get_depth_disable();
            surface_depth_disable(true);
        } catch (_ex) {
            _C.depth_api = false;
            log_warn("map", "surface_depth_disable unavailable - chunk surfaces keep a depth buffer");
        }
    }
    var _s = surface_create(CHUNK_PX, CHUNK_PX);
    if (_C.depth_api) surface_depth_disable(_prev);
    if (!surface_exists(_s)) return -1;
    dev_count_create(DevRes.SURFACE, CHUNK_SURF_BYTES);
    return _s;
}

// =====================================================================================
// Bake job (resumable, one at a time)
// =====================================================================================

/// Starts baking chunk ci into a new surface (the old surface, if any, stays on screen until the job completes).
/// Returns false if no surface can be had (cache full of visible chunks -> degraded, logged once).
function chunk__job_start(_R, _ci) {
    while (_R.surf_count + 1 > _R.cap) {
        var _v = chunk__victim(_R, _ci);
        if (_v == -1) {
            if (chunk__visible(_R, _ci)) {
                _R.degraded = true;
                log_once("chunk_cache_full", LogLevel.WARN, "map", "chunk surface cache full (" + string(_R.cap)
                    + ") with visible chunks only - unbaked chunks draw flat colours (raise chunk.cache_surfaces)");
            }
            return false;
        }
        chunk__evict(_R, _v, true);
    }
    var _s = chunk__surface_new();
    if (_s == -1) {
        log_once("chunk_surface_fail", LogLevel.WARN, "map", "surface_create failed for a chunk - drawing flat colours");
        _R.degraded = true;
        return false;
    }
    _R.surf_count += 1;
    var _J = _R.job;
    _J.active = true;
    _J.ci = _ci;
    _J.surf = _s;
    _J.unit = 0;
    _J.us = 0;
    _J.stamp = _R.M.c_rstamp[_ci];
    _J.epoch = global.__mapdefs.epoch;
    _J.nmask = chunk__nmask(_R.M, _ci);
    _J.rebake = (_R.s_surf[_ci] != -1);
    if (_J.L == undefined) _J.L = chunk__lists_new();
    chunk__lists_clear_vb(_J.L);
    _J.L.t_n = 0; _J.L.p_n = 0; _J.L.ab_n = 0; _J.L.cells = 0;
    _J.units = CHUNK_UNITS;
    return true;
}

/// Abandons the job; frees its surface unless it was already lost.
function chunk__job_abort(_R, _free) {
    var _J = _R.job;
    if (!_J.active) return;
    if (_J.surf != -1) {
        if (surface_exists(_J.surf)) surface_free(_J.surf);
        dev_count_destroy(DevRes.SURFACE, CHUNK_SURF_BYTES);
        _R.surf_count -= 1;
    }
    _J.surf = -1;
    _J.active = false;
    _J.ci = -1;
}

/// Runs bake units until the job completes or the budget (µs since t0) is used; always at least one unit.
/// @returns {Bool} True if the job completed
function chunk__job_run(_R, _t0, _budget_us) {
    var _J = _R.job;
    if (_J.active && _R.M.c_buf[_J.ci] == -1) {          // unloaded mid-bake (Step 11): its roll cache is gone too
        chunk__job_abort(_R, true);
        return false;
    }
    var _start = get_timer();
    var _target = false;
    var _ran = 0;
    while (_J.active && _J.unit < _J.units) {
        if (_ran > 0 && get_timer() - _t0 >= _budget_us) break;
        if (_J.unit >= 1 && !_target) {
            if (!surface_exists(_J.surf)) break;
            surface_set_target(_J.surf);
            gpu_push_state();
            gpu_set_blendmode_ext_sepalpha(bm_src_alpha, bm_inv_src_alpha, bm_one, bm_inv_src_alpha);
            _target = true;
        }
        if (_J.unit == 0) chunk__unit_setup(_R);
        else if (_J.unit <= 32) chunk__unit_row(_R, _J.unit - 1);
        else if (_J.unit <= 36) chunk__unit_props(_R, _J.unit - 33);
        else if (_J.unit == 37) chunk__unit_vplan(_R);
        else chunk__unit_vbuild(_R, _J.unit - CHUNK_UNITS);
        _J.unit += 1;
        _ran += 1;
    }
    if (_target) {
        gpu_pop_state();
        surface_reset_target();
    }
    _J.us += get_timer() - _start;
    if (_J.active && _J.unit >= _J.units) {
        chunk__job_finish(_R);
        return true;
    }
    return false;
}

/// Unit 0: clear the surface, fill the 34×34 priority/terrain scratch (chunk + 1-tile ring), roll cache.
function chunk__unit_setup(_R) {
    var _J = _R.job;
    var _M = _R.M;
    var _D = global.__mapdefs;
    var _ci = _J.ci;
    if (surface_exists(_J.surf)) {
        surface_set_target(_J.surf);
        draw_clear_alpha(c_black, 0);
        surface_reset_target();
    }
    var _cx = _ci mod _M.cw;
    var _cy = _ci div _M.cw;
    var _b = _M.c_buf[_ci];
    var _st = _R.sc_t;
    var _sp = _R.sc_p;
    var _tp = _D.t_prio;
    // interior
    for (var _o = 0; _o < 1024; _o++) {
        var _t = buffer_peek(_b, MAP_OFF_TERRAIN + _o, buffer_u8);
        var _k = ((_o >> 5) + 1) * 34 + (_o & 31) + 1;
        _st[_k] = _t;
        _sp[_k] = _tp[_t];
    }
    // ring: neighbours across chunk borders are read from the map; outside the map / not resident = sentinel
    var _x0 = _cx * CHUNK_TILES - 1;
    var _y0 = _cy * CHUNK_TILES - 1;
    for (var _j = 0; _j < 34; _j++) {
        var _step = (_j == 0 || _j == 33) ? 1 : 33;
        for (var _i = 0; _i < 34; _i += _step) {
            var _x = _x0 + _i;
            var _y = _y0 + _j;
            var _kk = _j * 34 + _i;
            var _v = -1;
            if (_x >= 0 && _y >= 0 && _x < _M.pw && _y < _M.ph) {
                var _nb = _M.c_buf[(_y >> 5) * _M.cw + (_x >> 5)];
                if (_nb != -1) _v = buffer_peek(_nb, MAP_OFF_TERRAIN + (((_y & 31) << 5) | (_x & 31)), buffer_u8);
            }
            _st[_kk] = _v;
            _sp[_kk] = (_v == -1) ? CHUNK_SENT : _tp[_v];
        }
    }
    _J.rolls = map__rolls(_M, _ci);
    map_season_fill(_M, _cx, _cy, _R.sg);               // Step 12: per-cell season blocks (region seasons)
}

/// Units 1..32: one row of terrain cells (base, foam, ascending-priority overlays). Layers up to the cell's last
/// animated layer become animated-pass ops; the rest is drawn into the surface.
function chunk__unit_row(_R, _r) {
    var _J = _R.job;
    var _L = _J.L;
    var _D = global.__mapdefs;
    var _st = _R.sc_t;
    var _sp = _R.sc_p;
    var _nbp = _R.nb_p;
    var _nbt = _R.nb_t;
    var _hlp = _R.hl_p;
    var _hlt = _R.hl_t;
    var _sa = _R.st_a;
    var _m2t = _D.m2t;
    var _tanim = _D.t_anim;
    var _made = _D.as_made;
    var _stat = _D.as_status;
    var _fspr = _D.f_spr;
    var _rolls = _J.rolls;
    var _foam_t = _D.foam_t;
    _L.rows[_r] = _L.t_n;
    var _dy = _r * TILE;
    for (var _tx = 0; _tx < CHUNK_TILES; _tx++) {
        var _i = (_r + 1) * 34 + _tx + 1;
        var _t = _st[_i];
        var _p = _sp[_i];
        // neighbours N, NE, E, SE, S, SW, W, NW (bit k = 1 << k); sentinel -> the cell's own terrain
        _nbp[0] = _sp[_i - 34]; _nbt[0] = _st[_i - 34];
        _nbp[1] = _sp[_i - 33]; _nbt[1] = _st[_i - 33];
        _nbp[2] = _sp[_i + 1];  _nbt[2] = _st[_i + 1];
        _nbp[3] = _sp[_i + 35]; _nbt[3] = _st[_i + 35];
        _nbp[4] = _sp[_i + 34]; _nbt[4] = _st[_i + 34];
        _nbp[5] = _sp[_i + 33]; _nbt[5] = _st[_i + 33];
        _nbp[6] = _sp[_i - 1];  _nbt[6] = _st[_i - 1];
        _nbp[7] = _sp[_i - 35]; _nbt[7] = _st[_i - 35];
        var _mx = _p;
        for (var _k = 0; _k < 8; _k++) {
            if (_nbp[_k] == CHUNK_SENT) { _nbp[_k] = _p; _nbt[_k] = _t; }
            else if (_nbp[_k] > _mx) _mx = _nbp[_k];
        }
        // layer stack
        var _roll = (_rolls != -1) ? buffer_peek(_rolls, ((_r << 5) | _tx) << 1, buffer_u16) : 0;
        _sa[0] = _D.t_base0[_t] + _D.t_lut[_D.t_lutrow[_t] + _roll];
        var _sn = 1;
        var _alast = _tanim[_t] ? 0 : -1;
        if (_t == _foam_t) {
            var _fm = 0;
            for (var _f = 0; _f < 8; _f++) if (_nbt[_f] != -1 && _D.foam_nb[_nbt[_f]]) _fm |= (1 << _f);
            var _ft = _m2t[_fm];
            if (_ft != 0) { _sa[_sn] = _D.as_foam0 + _ft; _alast = _sn; _sn += 1; }
        }
        if (_mx > _p) {
            // distinct higher priorities, ascending (insertion into a sorted list of ≤ 8)
            var _hn = 0;
            for (var _k2 = 0; _k2 < 8; _k2++) {
                var _q = _nbp[_k2];
                if (_q <= _p) continue;
                var _pos = 0;
                while (_pos < _hn && _hlp[_pos] < _q) _pos += 1;
                if (_pos < _hn && _hlp[_pos] == _q) continue;
                for (var _m = _hn; _m > _pos; _m--) { _hlp[_m] = _hlp[_m - 1]; _hlt[_m] = _hlt[_m - 1]; }
                _hlp[_pos] = _q;
                _hlt[_pos] = _nbt[_k2];
                _hn += 1;
            }
            for (var _h = 0; _h < _hn; _h++) {
                var _hp = _hlp[_h];
                var _mask = 0;
                if (MAP_OVERLAY_GE) {
                    for (var _b = 0; _b < 8; _b++) if (_nbp[_b] >= _hp) _mask |= (1 << _b);
                } else {
                    for (var _b2 = 0; _b2 < 8; _b2++) if (_nbp[_b2] == _hp) _mask |= (1 << _b2);
                }
                var _tile = _m2t[_mask];
                if (_tile == 0) continue;
                var _e0 = _D.t_edge0[_hlt[_h]];
                if (_e0 == -2) continue;                      // Step 09 structure floors: no overlays (hard edges)
                _sa[_sn] = (_e0 == -1) ? _D.as_ph : (_e0 + _tile);
                if (_tanim[_hlt[_h]]) _alast = _sn;
                _sn += 1;
            }
        }
        // emit: ops for layers 0.._alast (animated pass, under the surface), surface draws for the rest
        var _dx = _tx * TILE;
        var _so = _R.sg[((_r >> 3) + 1) * MAP_SEASON_GRID + (_tx >> 3) + 1] * _D.as_n1;   // Step 12: season block of the cell
        for (var _s = 0; _s < _sn; _s++) {
            var _a = _sa[_s] + _so;
            if (!_made[_a]) map__defs_make(_D, _a);
            var _stt = _stat[_a];
            if (_stt == 1 || _stt == MAP_AS_EMPTY) continue;
            if (_s <= _alast) {
                var _n = _L.t_n;
                _L.t_a[_n] = _a; _L.t_x[_n] = _dx; _L.t_y[_n] = _dy; _L.t_c[_n] = _D.as_fc[_a]; _L.t_s[_n] = _s;
                _L.t_n = _n + 1;
            } else {
                var _fi = _a * MAP_AFRAMES;
                if (_fspr[_fi] != -1) draw_sprite_part(_fspr[_fi], 0, _D.f_x[_fi], _D.f_y[_fi], _D.f_w[_fi], _D.f_ht[_fi],
                    _dx - _D.f_ox[_fi], _dy - _D.f_oy[_fi]);
            }
        }
        if (_alast >= 0) _L.cells += 1;
    }
    _L.rows[_r + 1] = _L.t_n;
}

/// Units 33..36: props of 9 anchor rows each (rows y0 .. y0+35, columns x0-3 .. x0+34), drawn in (y, x) order so
/// overhanging sprites layer identically in both chunks; canopies and above-layer cells go to the above list.
function chunk__unit_props(_R, _u) {
    var _J = _R.job;
    var _L = _J.L;
    var _M = _R.M;
    var _D = global.__mapdefs;
    var _ci = _J.ci;
    var _cx = _ci mod _M.cw;
    var _cy = _ci div _M.cw;
    var _x0 = _cx * CHUNK_TILES;
    var _y0 = _cy * CHUNK_TILES;
    var _ox = _x0 * TILE;
    var _oy = _y0 * TILE;
    var _ay0 = _y0 + _u * 9;
    var _ay1 = min(_ay0 + 8, _y0 + CHUNK_TILES - 1 + CHUNK_PROP_PAD_Y);
    for (var _ay = _ay0; _ay <= _ay1; _ay++) {
        if (_ay >= _M.ph) break;
        var _inrow = (_ay < _y0 + CHUNK_TILES);
        var _ccy = _ay >> 5;
        for (var _seg = -1; _seg <= 1; _seg++) {
            var _sx0 = (_seg < 0) ? (_x0 - CHUNK_PROP_PAD_X) : ((_seg == 0) ? _x0 : (_x0 + CHUNK_TILES));
            var _sx1 = (_seg < 0) ? (_x0 - 1) : ((_seg == 0) ? (_x0 + CHUNK_TILES - 1) : (_x0 + CHUNK_TILES - 1 + CHUNK_PROP_PAD_X));
            if (_sx1 < 0 || _sx0 >= _M.pw) continue;
            _sx0 = max(0, _sx0);
            _sx1 = min(_M.pw - 1, _sx1);
            var _cci = _ccy * _M.cw + (_sx0 >> 5);
            var _b = _M.c_buf[_cci];
            if (_b == -1) continue;
            var _objs = _M.c_objs[_cci] > 0;
            var _own = (_seg == 0 && _inrow);
            if (!_objs && !_own) continue;
            for (var _ax = _sx0; _ax <= _sx1; _ax++) {
                var _off = ((_ay & 31) << 5) | (_ax & 31);
                var _sblk = _R.sg[((_ay - _y0 + MAP_SEASON_CELL) >> 3) * MAP_SEASON_GRID + ((_ax - _x0 + MAP_SEASON_CELL) >> 3)];   // Step 12
                if (_own) {
                    var _ab = buffer_peek(_b, MAP_OFF_ABOVE + (_off << 1), buffer_u16);
                    if (_ab != 0) {
                        var _hab = (_ab <= _D.p_count) ? _D.p_h_above_s[_ab * MAP_SEASONS + _sblk] : -1;
                        if (_hab != -1) {
                            var _na = _L.ab_n;
                            _L.ab_h[_na] = _hab; _L.ab_x[_na] = _ax * TILE + 8 + _D.p_adx[_ab]; _L.ab_y[_na] = (_ay + 1) * TILE + _D.p_ady[_ab];
                            _L.ab_n = _na + 1;
                        }
                    }
                }
                if (!_objs) continue;
                var _p = buffer_peek(_b, MAP_OFF_OBJECT + (_off << 1), buffer_u16);
                if (_p == 0) continue;
                var _known = (_p <= _D.p_count);
                var _a = (_known ? (_D.as_prop0 + _p) : _D.as_ph) + _sblk * _D.as_n1;
                if (!_D.as_made[_a]) map__defs_make(_D, _a);
                var _fw = _known ? _D.p_fw[_p] : 1;
                var _bx = _ax * TILE + _fw * 8;             // base point (world px)
                var _by = (_ay + 1) * TILE;
                if (_known && _D.p_anim[_p]) {
                    if (_own) {
                        var _np = _L.p_n;
                        _L.p_a[_np] = _a; _L.p_x[_np] = _bx - _ox; _L.p_y[_np] = _by - _oy; _L.p_c[_np] = _D.as_fc[_a];
                        _L.p_n = _np + 1;
                    }
                } else {
                    var _fi = _a * MAP_AFRAMES;
                    var _spr = _D.f_spr[_fi];
                    if (_spr != -1 && _D.as_status[_a] != 1) {
                        var _dx = _bx - _ox - _D.f_ox[_fi];
                        var _dy = _by - _oy - _D.f_oy[_fi];
                        if (_dx < CHUNK_PX && _dy < CHUNK_PX && _dx + _D.f_w[_fi] > 0 && _dy + _D.f_ht[_fi] > 0)
                            draw_sprite_part(_spr, 0, _D.f_x[_fi], _D.f_y[_fi], _D.f_w[_fi], _D.f_ht[_fi], _dx, _dy);
                    }
                }
                if (_own && _known && _D.p_above[_p] && _D.p_h_above_s[_p * MAP_SEASONS + _sblk] != -1) {
                    var _nb2 = _L.ab_n;
                    _L.ab_h[_nb2] = _D.p_h_above_s[_p * MAP_SEASONS + _sblk]; _L.ab_x[_nb2] = _bx + _D.p_adx[_p]; _L.ab_y[_nb2] = _by + _D.p_ady[_p];
                    _L.ab_n = _nb2 + 1;
                }
            }
        }
    }
}

/// Unit 37: groups the animated ops into buckets (layer index, animation class, atlas page of frame 0) and queues one
/// build unit per bucket frame. Cells never overlap, so drawing buckets in ascending layer order keeps each cell's
/// layer order. No animated ops -> nothing to build (the draw path skips the list).
function chunk__unit_vplan(_R) {
    var _J = _R.job;
    var _L = _J.L;
    var _D = global.__mapdefs;
    chunk__lists_clear_vb(_L);
    if (_L.t_n == 0 || global.__chunk.vfmt == -1) return;
    var _nb = 0;
    var _fspr = _D.f_spr;
    for (var _i = 0; _i < _L.t_n; _i++) {
        var _a = _L.t_a[_i];
        var _c = _L.t_c[_i];
        var _s = _L.t_s[_i];
        var _spr = _fspr[_a * MAP_AFRAMES];
        if (_spr == -1) continue;                                  // pending frame: not drawn (same as the per-tile path)
        var _b = -1;
        for (var _k = 0; _k < _nb; _k++) {
            if (_L.bk_s[_k] == _s && _L.bk_c[_k] == _c && _L.bk_spr[_k] == _spr) { _b = _k; break; }
        }
        if (_b == -1) {
            _b = _nb;
            _L.bk_s[_b] = _s; _L.bk_c[_b] = _c; _L.bk_spr[_b] = _spr; _L.bk_n[_b] = 0;
            if (array_length(_L.bk_ops) <= _b) array_push(_L.bk_ops, []);
            for (var _f = 0; _f < MAP_AFRAMES; _f++) { _L.vb[_b * MAP_AFRAMES + _f] = -1; _L.vb_tex[_b * MAP_AFRAMES + _f] = -1; _L.vb_bytes[_b * MAP_AFRAMES + _f] = 0; }
            _nb += 1;
        }
        var _ops = _L.bk_ops[_b];
        _ops[_L.bk_n[_b]] = _i;
        _L.bk_n[_b] += 1;
    }
    _L.bk_count = _nb;
    // draw order: ascending layer index (insertion sort; a handful of buckets)
    for (var _o = 0; _o < _nb; _o++) {
        var _p = _o;
        while (_p > 0 && _L.bk_s[_L.bk_order[_p - 1]] > _L.bk_s[_o]) { _L.bk_order[_p] = _L.bk_order[_p - 1]; _p -= 1; }
        _L.bk_order[_p] = _o;
    }
    // build queue: every frame of animated classes, frame 0 of static ones
    var _q = 0;
    for (var _b2 = 0; _b2 < _nb; _b2++) {
        var _c2 = _L.bk_c[_b2];
        var _fr = (_c2 == 0) ? 1 : clamp(_D.fc_frames[_c2], 1, MAP_AFRAMES);
        for (var _f2 = 0; _f2 < _fr; _f2++) { _L.uq_b[_q] = _b2; _L.uq_f[_q] = _f2; _q += 1; }
    }
    _L.uq_n = _q;
    _L.vb_ok = (_nb > 0);
    _L.vb_epoch = _J.epoch;
    _J.units = CHUNK_UNITS + _q;
}

/// Units 38+: one frozen vertex buffer (world coordinates) for frame f of bucket b. Any frame on another page, a
/// trimmed page sprite or a missing frame -> the whole list falls back to per-tile draws (correct, just slower).
function chunk__unit_vbuild(_R, _q) {
    var _J = _R.job;
    var _L = _J.L;
    if (!_L.vb_ok || _q >= _L.uq_n) return;
    var _D = global.__mapdefs;
    var _b = _L.uq_b[_q];
    var _f = _L.uq_f[_q];
    var _ops = _L.bk_ops[_b];
    var _n = _L.bk_n[_b];
    if (_n <= 0) return;
    var _spr = _D.f_spr[_L.t_a[_ops[0]] * MAP_AFRAMES + _f];
    if (_spr == -1 || !sprite_exists(_spr)) { chunk__lists_clear_vb(_L); return; }
    var _uv = sprite_get_uvs(_spr, 0);
    var _pw = sprite_get_width(_spr);
    var _ph = sprite_get_height(_spr);
    if (_pw <= 0 || _ph <= 0 || _uv[4] != 0 || _uv[5] != 0 || _uv[6] != 1 || _uv[7] != 1) { chunk__lists_clear_vb(_L); return; }
    var _u0 = _uv[0];
    var _v0 = _uv[1];
    var _du = (_uv[2] - _uv[0]) / _pw;
    var _dv = (_uv[3] - _uv[1]) / _ph;
    var _M = _R.M;
    var _X0 = (_J.ci mod _M.cw) * CHUNK_PX;
    var _Y0 = (_J.ci div _M.cw) * CHUNK_PX;
    var _fspr = _D.f_spr;
    var _fx = _D.f_x, _fy = _D.f_y, _fw = _D.f_w, _fh = _D.f_ht, _fox = _D.f_ox, _foy = _D.f_oy;
    var _ta = _L.t_a, _tx = _L.t_x, _ty = _L.t_y;
    var _vb = vertex_create_buffer();
    vertex_begin(_vb, global.__chunk.vfmt);
    for (var _j = 0; _j < _n; _j++) {
        var _i = _ops[_j];
        var _k = _ta[_i] * MAP_AFRAMES + _f;
        if (_fspr[_k] != _spr) {                                   // frame on another page: give up on buffers
            vertex_end(_vb);
            vertex_delete_buffer(_vb);
            chunk__lists_clear_vb(_L);
            return;
        }
        var _x0 = _X0 + _tx[_i] - _fox[_k];
        var _y0 = _Y0 + _ty[_i] - _foy[_k];
        var _x1 = _x0 + _fw[_k];
        var _y1 = _y0 + _fh[_k];
        var _ua = _u0 + _fx[_k] * _du;
        var _va = _v0 + _fy[_k] * _dv;
        var _ub = _ua + _fw[_k] * _du;
        var _vb2 = _va + _fh[_k] * _dv;
        vertex_position(_vb, _x0, _y0); vertex_colour(_vb, c_white, 1); vertex_texcoord(_vb, _ua, _va);
        vertex_position(_vb, _x1, _y0); vertex_colour(_vb, c_white, 1); vertex_texcoord(_vb, _ub, _va);
        vertex_position(_vb, _x0, _y1); vertex_colour(_vb, c_white, 1); vertex_texcoord(_vb, _ua, _vb2);
        vertex_position(_vb, _x1, _y0); vertex_colour(_vb, c_white, 1); vertex_texcoord(_vb, _ub, _va);
        vertex_position(_vb, _x1, _y1); vertex_colour(_vb, c_white, 1); vertex_texcoord(_vb, _ub, _vb2);
        vertex_position(_vb, _x0, _y1); vertex_colour(_vb, c_white, 1); vertex_texcoord(_vb, _ua, _vb2);
    }
    vertex_end(_vb);
    vertex_freeze(_vb);
    var _slot = _b * MAP_AFRAMES + _f;
    var _bytes = _n * 6 * CHUNK_VB_BYTES;
    _L.vb[_slot] = _vb;
    _L.vb_tex[_slot] = _spr;
    _L.vb_bytes[_slot] = _bytes;
    dev_count_create(DevRes.VBUFFER, _bytes);
}

/// Swaps the finished surface and lists in (the old ones are released), records stats.
function chunk__job_finish(_R) {
    var _J = _R.job;
    var _ci = _J.ci;
    if (!surface_exists(_J.surf)) { chunk__job_abort(_R, false); return; }
    var _old = _R.s_surf[_ci];
    if (_old != -1) {
        if (surface_exists(_old)) surface_free(_old);
        dev_count_destroy(DevRes.SURFACE, CHUNK_SURF_BYTES);
        _R.surf_count -= 1;
    } else {
        array_push(_R.surf_list, _ci);
    }
    _R.s_surf[_ci] = _J.surf;
    _R.s_baked[_ci] = true;
    _R.s_stamp[_ci] = _J.stamp;
    _R.s_epoch[_ci] = _J.epoch;
    _R.s_nmask[_ci] = _J.nmask;
    _R.s_used[_ci] = _R.frame;
    var _prev = _R.s_lists[_ci];
    _R.s_lists[_ci] = _J.L;
    _J.L = (_prev != undefined) ? _prev : chunk__lists_new();
    _R.bakes_total += 1;
    if (_J.rebake) _R.rebakes_total += 1;
    _R.last_bake_ms = _J.us / 1000;
    _R.max_bake_ms = max(_R.max_bake_ms, _R.last_bake_ms);
    _R.sum_bake_ms += _R.last_bake_ms;
    _J.surf = -1;
    _J.active = false;
    _J.ci = -1;
}

// =====================================================================================
// Per-frame pump (Draw event, GROUND pass) and synchronous bakes
// =====================================================================================

/// @function chunk_pump(R, [budget_ms], [max_bakes])
/// @description One frame of baking: drop lost surfaces, apply art changes, re-check neighbour residency, then bake
///              in priority order until `max_bakes` completed or the budget is used (a slice always runs, so a
///              tiny budget still makes progress). The GROUND pass calls it once per frame; tests call it per simulated frame.
/// @returns {Real} Bakes completed this call
function chunk_pump(_R, _budget_ms = -1, _max_bakes = -1) {
    if (!_R.alive) return 0;
    var _t0 = get_timer();
    chunk__validate(_R);
    var _rf = map_defs_refresh();
    if (_rf == 2) {
        // registry rebuilt (`reload art`): aset ids may have moved -> drop every op list, re-derive the grids
        for (var _ci = 0; _ci < _R.n; _ci++) {
            var _Ls = _R.s_lists[_ci];
            if (_Ls != undefined) { chunk__lists_clear_vb(_Ls); _Ls.t_n = 0; _Ls.p_n = 0; _Ls.ab_n = 0; for (var _q = 0; _q <= 32; _q++) _Ls.rows[_q] = 0; }
        }
        chunk__job_abort(_R, true);
        map_rederive_all(_R.M);
    }
    var _M = _R.M;
    if (_M.res_epoch != _R.res_seen) {
        _R.res_seen = _M.res_epoch;
        var _SL = _R.surf_list;
        for (var _i = 0; _i < array_length(_SL); _i++) {
            var _c = _SL[_i];
            if (chunk__nmask(_M, _c) != _R.s_nmask[_c]) _R.s_stamp[_c] = -1;    // neighbour arrived / left: re-queue
        }
    }
    var _budget = ((_budget_ms < 0) ? _R.bake_us : _budget_ms * 1000);
    var _maxb = (_max_bakes < 0) ? _R.bpf : _max_bakes;
    var _done = 0;
    while (true) {
        if (!_R.job.active) {
            if (_done >= _maxb) break;
            if (_done > 0 && get_timer() - _t0 >= _budget) break;
            var _pick = chunk__pick(_R);
            if (_pick == -1) break;
            if (!chunk__job_start(_R, _pick)) break;
        }
        var _bt = _R.bakes_total;
        chunk__job_run(_R, _t0, _budget);
        if (_R.bakes_total > _bt) _done += 1;
        else if (_R.job.active) break;                                   // budget used mid-bake: resume next frame
        if (get_timer() - _t0 >= _budget) break;
    }
    _R.bakes_frame = _done;
    _R.bakes_max = max(_R.bakes_max, _done);
    _R.pump_us = get_timer() - _t0;
    return _done;
}

/// @function chunk_bake_now(R, cx, cy)
/// @description Synchronous full bake of one chunk (stress test, tools). Ignores budgets.
/// @returns {Real} Milliseconds, or -1 if it could not bake
function chunk_bake_now(_R, _cx, _cy) {
    var _M = _R.M;
    if (_cx < 0 || _cy < 0 || _cx >= _M.cw || _cy >= _M.ch) return -1;
    var _ci = _cy * _M.cw + _cx;
    if (_M.c_buf[_ci] == -1) return -1;
    chunk__job_abort(_R, true);
    map_defs_refresh();
    if (!chunk__job_start(_R, _ci)) return -1;
    chunk__job_run(_R, get_timer(), infinity);
    return _R.last_bake_ms;
}

/// @function chunk_free_all_surfaces(R)
/// @description `chunks free`: frees every surface behind the renderer's back, exactly like a GPU loss; the next
///              frames detect it and re-bake (visible first) under the normal budget.
/// @returns {Real} Surfaces freed
function chunk_free_all_surfaces(_R) {
    var _n = 0;
    for (var _i = 0; _i < array_length(_R.surf_list); _i++) {
        var _s = _R.s_surf[_R.surf_list[_i]];
        if (surface_exists(_s)) { surface_free(_s); _n += 1; }
    }
    if (_R.job.active && surface_exists(_R.job.surf)) { surface_free(_R.job.surf); _n += 1; }
    chunk__validate(_R);
    return _n;
}

/// @function chunk_mark_all_stale(R)
/// @description Every baked chunk re-bakes progressively (nearest first); old art stays until replaced.
function chunk_mark_all_stale(_R) {
    for (var _ci = 0; _ci < _R.n; _ci++) _R.s_stamp[_ci] = -1;
}

// =====================================================================================
// Drawing (render passes)
// =====================================================================================

/// Flat average colour of a chunk's terrain (cached per render stamp + art epoch).
function chunk__flat_colour(_R, _ci) {
    var _M = _R.M;
    var _D = global.__mapdefs;
    var _key = _M.c_rstamp[_ci] * 4096 + _D.epoch;
    if (_M.c_flat_stamp[_ci] == _key) return _M.c_flat[_ci];
    map__defs_avg_colours(_D);
    var _b = _M.c_buf[_ci];
    var _col = c_black;
    if (_b != -1) {
        var _hist = _R.hist;
        for (var _z = 0; _z < 256; _z++) _hist[_z] = 0;
        for (var _o = 0; _o < 1024; _o++) _hist[buffer_peek(_b, MAP_OFF_TERRAIN + _o, buffer_u8)] += 1;
        var _r = 0, _g = 0, _bl = 0;
        for (var _t = 0; _t < 256; _t++) {
            var _c = _hist[_t];
            if (_c == 0) continue;
            var _tc = _D.t_avg[_t];
            _r += colour_get_red(_tc) * _c;
            _g += colour_get_green(_tc) * _c;
            _bl += colour_get_blue(_tc) * _c;
        }
        _col = make_colour_rgb(_r div 1024, _g div 1024, _bl div 1024);
    }
    _M.c_flat[_ci] = _col;
    _M.c_flat_stamp[_ci] = _key;
    return _col;
}

/// Animated ops of one baked chunk, rows/columns outside the view skipped. Returns tiles drawn.
function chunk__draw_anim(_R, _L, _X, _Y) {
    var _D = global.__mapdefs;
    var _ph = _D.fc_phase;
    var _fspr = _D.f_spr;
    var _fx = _D.f_x;
    var _fy = _D.f_y;
    var _fw = _D.f_w;
    var _fh = _D.f_ht;
    var _fox = _D.f_ox;
    var _foy = _D.f_oy;
    var _n = 0;
    if (_L.vb_ok && _L.vb_epoch == _D.epoch) {
        // one submit per bucket (whole chunk; the GPU clips), buffers only while their art epoch is current
        // (an older epoch's page sprite index may already belong to a new sprite) (layer order), frame = the bucket's class phase
        for (var _o = 0; _o < _L.bk_count; _o++) {
            var _b = _L.bk_order[_o];
            var _slot = _b * MAP_AFRAMES + _ph[_L.bk_c[_b]];
            var _v = _L.vb[_slot];
            if (_v == -1) continue;
            var _tspr = _L.vb_tex[_slot];
            if (!sprite_exists(_tspr)) continue;
            vertex_submit(_v, pr_trianglelist, sprite_get_texture(_tspr, 0));
            _n += _L.bk_n[_b];
        }
    } else if (_L.t_n > 0) {
        var _r0 = clamp(floor((_R.vy0 - _Y) / TILE), 0, 31);
        var _r1 = clamp(floor((_R.vy1 - 1 - _Y) / TILE), 0, 31);
        var _i0 = _L.rows[_r0];
        var _i1 = _L.rows[_r1 + 1];
        var _xl = _R.vx0 - _X - TILE;
        var _xr = _R.vx1 - _X;
        var _ta = _L.t_a;
        var _tx = _L.t_x;
        var _ty = _L.t_y;
        var _tc = _L.t_c;
        for (var _i = _i0; _i < _i1; _i++) {
            var _ox = _tx[_i];
            if (_ox <= _xl || _ox >= _xr) continue;
            var _k = _ta[_i] * MAP_AFRAMES + _ph[_tc[_i]];
            var _spr = _fspr[_k];
            if (_spr == -1) continue;
            draw_sprite_part(_spr, 0, _fx[_k], _fy[_k], _fw[_k], _fh[_k], _X + _ox - _fox[_k], _Y + _ty[_i] - _foy[_k]);
            _n += 1;
        }
    }
    for (var _j = 0; _j < _L.p_n; _j++) {
        var _k2 = _L.p_a[_j] * MAP_AFRAMES + _ph[_L.p_c[_j]];
        var _spr2 = _fspr[_k2];
        if (_spr2 == -1) continue;
        draw_sprite_part(_spr2, 0, _fx[_k2], _fy[_k2], _fw[_k2], _fh[_k2], _X + _L.p_x[_j] - _fox[_k2], _Y + _L.p_y[_j] - _foy[_k2]);
        _n += 1;
    }
    return _n;
}

/// @function chunk_draw_ground(R)
/// @description GROUND pass for one renderer: per visible chunk, the animated cells, then the baked surface on top
///              (transparent where the animated cells are); unbaked / lost / degraded -> flat average colour.
function chunk_draw_ground(_R) {
    var _M = _R.M;
    var _anim = 0;
    var _flat = 0;
    var _t_anim = 0;
    for (var _cy = _R.vcy0; _cy <= _R.vcy1; _cy++) {
        for (var _cx = _R.vcx0; _cx <= _R.vcx1; _cx++) {
            var _ci = _cy * _M.cw + _cx;
            var _X = _cx * CHUNK_PX;
            var _Y = _cy * CHUNK_PX;
            if (_M.c_buf[_ci] == -1) { render_rect(_X, _Y, CHUNK_PX, CHUNK_PX, c_black, 1); _flat += 1; continue; }
            var _s = _R.s_surf[_ci];
            if (_s != -1 && _R.s_baked[_ci] && surface_exists(_s)) {
                var _L = _R.s_lists[_ci];
                if (_L != undefined) {
                    var _ta = get_timer();
                    _anim += chunk__draw_anim(_R, _L, _X, _Y);
                    _t_anim += get_timer() - _ta;
                }
                draw_surface(_s, _X, _Y);
                _R.s_used[_ci] = _R.frame;
            } else {
                render_rect(_X, _Y, CHUNK_PX, CHUNK_PX, chunk__flat_colour(_R, _ci), 1);
                _flat += 1;
            }
        }
    }
    _R.anim_drawn = _anim;
    _R.anim_us = _t_anim;
    _R.flat_drawn = _flat;
}

/// @function chunk_draw_above(R)
/// @description ABOVE pass: canopies / above-layer frames of the chunks around the view (Step 12: handles pinned to the cell's season at bake time).
function chunk_draw_above(_R) {
    var _M = _R.M;
    var _cx0 = clamp(floor((_R.vx0 - 64) / CHUNK_PX), 0, _M.cw - 1);
    var _cx1 = clamp(floor((_R.vx1 + 64) / CHUNK_PX), 0, _M.cw - 1);
    var _cy0 = clamp(floor(_R.vy0 / CHUNK_PX), 0, _M.ch - 1);
    var _cy1 = clamp(floor((_R.vy1 + CHUNK_ABOVE_PAD) / CHUNK_PX), 0, _M.ch - 1);
    var _xl = _R.vx0 - 64;
    var _xr = _R.vx1 + 64;
    var _yt = _R.vy0;
    var _yb = _R.vy1 + CHUNK_ABOVE_PAD;
    for (var _cy = _cy0; _cy <= _cy1; _cy++) {
        for (var _cx = _cx0; _cx <= _cx1; _cx++) {
            var _L = _R.s_lists[_cy * _M.cw + _cx];
            if (_L == undefined || _L.ab_n == 0) continue;
            for (var _e = 0; _e < _L.ab_n; _e++) {
                var _x = _L.ab_x[_e];
                var _y = _L.ab_y[_e];
                if (_x < _xl || _x > _xr || _y < _yt || _y > _yb) continue;
                asset_draw(_L.ab_h[_e], _x, _y);
            }
        }
    }
}

/// GROUND pass callback: view from the camera, one budgeted pump, then the chunks.
function chunk__pass_ground() {
    var _R = global.__chunk.R;
    if (_R == undefined) return;
    _R.frame += 1;
    chunk_set_view(_R, cam_view_x(), cam_view_y(), VIEW_W, VIEW_H);
    dev_prof_begin("map bake");
    chunk_pump(_R);
    dev_prof_end("map bake");
    dev_prof_begin("map ground");
    chunk_draw_ground(_R);
    dev_prof_end("map ground");
}

/// ABOVE pass callback.
function chunk__pass_above() {
    var _R = global.__chunk.R;
    if (_R == undefined) return;
    dev_prof_begin("map above");
    chunk_draw_above(_R);
    dev_prof_end("map above");
}

/// WORLD_UI pass (`chunks debug`): chunk borders coloured by state — green baked, yellow stale (re-bake queued),
/// red no art (flat), cyan bake in progress.
function chunk__pass_debug() {
    var _C = global.__chunk;
    var _R = _C.R;
    if (_R == undefined || !_C.debug) return;
    var _M = _R.M;
    for (var _cy = _R.icy0; _cy <= _R.icy1; _cy++) {
        for (var _cx = _R.icx0; _cx <= _R.icx1; _cx++) {
            var _ci = _cy * _M.cw + _cx;
            var _col = c_red;
            if (_R.job.active && _R.job.ci == _ci) _col = c_aqua;
            else if (_R.s_surf[_ci] != -1 && _R.s_baked[_ci]) _col = chunk__needs(_R, _ci) ? c_yellow : c_lime;
            render_rect_outline(_cx * CHUNK_PX, _cy * CHUNK_PX, CHUNK_PX, CHUNK_PX, _col, 1);
            render_rect_outline(_cx * CHUNK_PX + 1, _cy * CHUNK_PX + 1, CHUNK_PX - 2, CHUNK_PX - 2, _col, 0.5);
        }
    }
}

/// GUI pass (`chunks debug`): one label per visible chunk (rebuilt by the overlay timer, not per frame).
function chunk__pass_debug_gui() {
    var _C = global.__chunk;
    var _R = _C.R;
    if (_R == undefined || !_C.debug) return;
    var _M = _R.M;
    var _font = draw_get_font();
    var _col = draw_get_colour();
    var _al = draw_get_alpha();
    draw_set_font(-1);
    draw_set_colour(c_white);
    draw_set_alpha(1);
    if (_R.frame mod 15 == 0 || array_length(_C.debug_lines) == 0) {
        _C.debug_lines = [];
        for (var _cy = _R.vcy0; _cy <= _R.vcy1; _cy++) {
            for (var _cx = _R.vcx0; _cx <= _R.vcx1; _cx++) {
                var _ci = _cy * _M.cw + _cx;
                var _L = _R.s_lists[_ci];
                array_push(_C.debug_lines, [_cx, _cy, "chunk " + string(_cx) + "," + string(_cy) + " v" + string(_M.c_ver[_ci])
                    + " stamp " + string(_M.c_rstamp[_ci]) + "/" + string(_R.s_stamp[_ci])
                    + (_L != undefined ? " anim " + string(_L.cells) + " above " + string(_L.ab_n) : " no lists")]);
            }
        }
    }
    for (var _i = 0; _i < array_length(_C.debug_lines); _i++) {
        var _e = _C.debug_lines[_i];
        var _gx = render_world_to_gui_x(max(_e[0] * CHUNK_PX, cam_view_x()) + 4);
        var _gy = render_world_to_gui_y(max(_e[1] * CHUNK_PX, cam_view_y()) + 4);
        draw_text(_gx, _gy, _e[2]);
    }
    draw_set_font(_font);
    draw_set_colour(_col);
    draw_set_alpha(_al);
}

/// Overlay section (4 Hz, F3): map + chunk cache + bake + animated pass numbers.
function chunk__overlay_lines(_L, _Cc) {
    if (!variable_global_exists("__chunk") || global.__chunk == undefined) return;
    var _R = global.__chunk.R;
    if (_R == undefined) return;
    var _M = _R.M;
    array_push(_L, "map: " + _M.name + " " + string(_M.w) + "x" + string(_M.h) + " (" + string(_M.cw) + "x" + string(_M.ch)
        + " chunks) | data " + string_format(map_bytes(_M) / 1048576, 1, 2) + " MiB | journal " + string(map_journal_count())
        + " | epoch " + string(map_defs_epoch()) + " " + asset_get_variant("season"));
    array_push(_Cc, c_white);
    array_push(_L, "chunks: baked " + string(array_length(_R.surf_list)) + "/" + string(_R.cap) + " (" + string_format(_R.surf_count * CHUNK_SURF_BYTES / 1048576, 1, 0)
        + " MiB) | bakes " + string(_R.bakes_frame) + "/f max " + string(_R.bakes_max) + " | last " + string_format(_R.last_bake_ms, 1, 2)
        + " ms max " + string_format(_R.max_bake_ms, 1, 2) + (_R.job.active ? " | job " + string(_R.job.ci) + " u" + string(_R.job.unit) : ""));
    array_push(_Cc, _R.degraded ? c_red : c_white);
    array_push(_L, "chunks: anim " + string(_R.anim_drawn) + " tiles " + string_format(_R.anim_us / 1000, 1, 3) + " ms | flat " + string(_R.flat_drawn)
        + " | lost " + string(_R.lost_total) + " | evicted " + string(_R.evictions) + " | rebakes " + string(_R.rebakes_total));
    array_push(_Cc, (_R.anim_us > 600) ? c_orange : c_white);
}
