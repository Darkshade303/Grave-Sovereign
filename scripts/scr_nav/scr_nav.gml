// scr_nav (IDE folder Nav) — Step 13 navigation core: configuration, the request pool and public request API
// (nav_submit / poll / cancel / release, callbacks), the per-frame budgeted scheduler that serves A* contexts, flow
// field builds and coarse route searches by priority (round-robin inside a priority), statistics, the dynamic
// obstacle overlay (owner tokens + reference counts, fed by door / structure events) and the event wiring.
// Search: scr_nav_search · cache + path pool: scr_nav_cache · flow fields: scr_nav_field · long / cross-map routes:
// scr_nav_route · collision + stuck: scr_nav_move · console + debug drawing: scr_nav_dev · tests: scr_nav_selftests.
// Docs: docs/systems/navigation.md (design, budgets, cache / invalidation rules, API).
//
// Units: requests use integer TILES of their map; results are PIXEL waypoints (tile centres). Edge costs are
// integers in "A* units": orthogonal step = cost(a) + cost(b) (cost byte = move_cost × 32, so plain ground = 64 per
// tile), diagonal = round((cost(a) + cost(b)) × 1.41421356) (table global.__nav.diag). tools/worldgen/navgraph.py uses
// the same units for the overworld chunk graph.
// Dependency rule: may call util_, log_, assert_, evt_, map_, bld_, world_, dev_, con_, data_.

#macro NAV_OWNER        "nav"
#macro NAV_WIN_MAX      192         // A* context window side (tiles); node arrays are NAV_WIN_MAX² (fixed stride)
#macro NAV_WIN_NODES    36864       // NAV_WIN_MAX²  (node index fits u16)
#macro NAV_NODE_BYTES   64          // per node: 4 array slots (stamp, g, parent, cached tile cost) × 16 B (memory estimate)
#macro NAV_CTX          4           // A* search contexts (the per-frame time budget, not the context count, limits throughput)
#macro NAV_HEAP_CAP     16384       // open-list entries per context (lazy deletion: an improved node is pushed again)
#macro NAV_REQ_CAP      256         // request slots (handle = slot | generation << 8)
#macro NAV_QUANTUM      64          // nodes per job turn before the next job of the same priority runs
#macro NAV_TIME_CHECK   7           // get_timer() is read every 8 nodes / pops (the VM expands ~50-100 nodes per ms)
#macro NAV_PRIOS        4           // 0 urgent … 3 background
#macro NAV_DIAG_K       1.41421356
#macro NAV_STATS_WIN    120         // frames in the rolling ms / nodes window
#macro NAV_KEY_ROW      65536       // overlay / journal-style tile key = y · 65536 + x
#macro NAV_LEG_PRI      1           // default priority of route legs

/// Request status (append only).
enum NavStatus { FREE, QUEUED, RUNNING, DONE, PARTIAL, FAILED, CANCELLED }

/// Scheduler job kinds.
enum NavJob { NONE, ASTAR, FIELD, COARSE }

/// @function nav_init(cfg)
/// @description Boot (obj_game Create, after world_init and bld_init): tunables (balance `nav.*`, passed in),
///              preallocated contexts / request pool / cache / fields / routes, event subscriptions, dev commands.
function nav_init(_cfg) {
    var _c = is_struct(_cfg) ? _cfg : {};
    var _win = clamp(floor(_c[$ "window"] ?? NAV_WIN_MAX), 32, NAV_WIN_MAX);
    var _N = {
        cfg: {
            nodes: max(16, floor(_c[$ "nodes_per_frame"] ?? 300)),
            ms: clamp(_c[$ "ms_per_frame"] ?? 0.9, 0.05, 16),
            ms_cap: clamp(_c[$ "ms_cap"] ?? 1.5, 0.1, 32),
            window: _win,
            margin: clamp(floor(_c[$ "window_margin"] ?? 16), 0, 64),
            max_nodes: max(64, floor(_c[$ "max_nodes"] ?? 8000)),
            eps: max(1, _c[$ "epsilon"] ?? 1),
            cache_size: clamp(floor(_c[$ "cache_size"] ?? 128), 0, 512),
            field_pool: clamp(floor(_c[$ "field_pool"] ?? 4), 1, 16),
            field_window: clamp(floor(_c[$ "field_window"] ?? 96), 16, NAV_WIN_MAX),
            field_expire_s: max(0.5, _c[$ "field_expire_s"] ?? 10),
            leg_tiles: clamp(floor(_c[$ "leg_tiles"] ?? 64), 16, 160),
            stuck_tiles: max(0.05, _c[$ "stuck_progress_tiles"] ?? 0.5),
            stuck_s: max(0.1, _c[$ "stuck_window_s"] ?? 1.0),
            stuck_fails: max(1, floor(_c[$ "stuck_fails"] ?? 3)),
            stale_s: max(1, _c[$ "stale_s"] ?? 30)
        },
        frame: 0,
        diag: array_create(512, 0),
        cmin: 32, cmin_builds: -1,
        // request pool (parallel arrays: no struct per request)
        r_status: array_create(NAV_REQ_CAP, NavStatus.FREE), r_gen: array_create(NAV_REQ_CAP, 0),
        r_M: array_create(NAV_REQ_CAP, undefined), r_sx: array_create(NAV_REQ_CAP, 0), r_sy: array_create(NAV_REQ_CAP, 0),
        r_gx: array_create(NAV_REQ_CAP, 0), r_gy: array_create(NAV_REQ_CAP, 0), r_pri: array_create(NAV_REQ_CAP, 2),
        r_cls: array_create(NAV_REQ_CAP, 0), r_rad: array_create(NAV_REQ_CAP, 7), r_dw: array_create(NAV_REQ_CAP, 0),
        r_maxn: array_create(NAV_REQ_CAP, 0), r_partial: array_create(NAV_REQ_CAP, true), r_near: array_create(NAV_REQ_CAP, false),
        r_eps: array_create(NAV_REQ_CAP, 1), r_raw: array_create(NAV_REQ_CAP, false), r_cache: array_create(NAV_REQ_CAP, true),
        r_dbg: array_create(NAV_REQ_CAP, false), r_cb: array_create(NAV_REQ_CAP, undefined), r_owner: array_create(NAV_REQ_CAP, ""),
        r_ctx: array_create(NAV_REQ_CAP, -1), r_path: array_create(NAV_REQ_CAP, -1), r_nodes: array_create(NAV_REQ_CAP, 0),
        r_us: array_create(NAV_REQ_CAP, 0), r_frame0: array_create(NAV_REQ_CAP, 0), r_fdone: array_create(NAV_REQ_CAP, 0),
        r_reason: array_create(NAV_REQ_CAP, ""), r_hit: array_create(NAV_REQ_CAP, 0), r_cost: array_create(NAV_REQ_CAP, 0),
        r_cbq: array_create(NAV_REQ_CAP, false), r_keep: array_create(NAV_REQ_CAP, false),
        free: array_create(NAV_REQ_CAP, 0), free_n: NAV_REQ_CAP,
        // priority queues (rings of slots)
        q: array_create(NAV_PRIOS, undefined), qh: array_create(NAV_PRIOS, 0), qn: array_create(NAV_PRIOS, 0),
        // callbacks due (handles)
        cbq: array_create(NAV_REQ_CAP, -1), cbq_n: 0,
        ctx: array_create(NAV_CTX, undefined),
        // scheduler scratch (no allocation per frame)
        jk: array_create(32, 0), jr: array_create(32, 0), jp: array_create(32, 0), jl: array_create(32, 0),
        rr: array_create(NAV_PRIOS, 0),
        // dynamic obstacle overlay (owner tokens, reference counts) for one map
        ov_M: undefined, ov_pin: false, ov_tiles: ds_map_create(), ov_tok: ds_map_create(), ov_cnt: [], ov_n: 0, ov_ver: 0,
        // size-class clearance cache (per chunk, one map at a time)
        clr_M: undefined, clr_b: [], clr_sig: [], clr_n: 0, clr_epoch: 0, clr_builds: 0, clr_ax: array_create(36 * 36, 0), clr_bx: array_create(36 * 36, 0),
        // map index table for cache keys
        map_ix: {}, map_ix_n: 0,
        danger_on: false,                 // TODO(step-59): per-tile danger layer (monster pressure); 0 everywhere until then
        // statistics
        st: {
            submitted: 0, done: 0, partial: 0, failed: 0, cancelled: 0, rejected: 0, released_stale: 0,
            nodes_total: 0, astar_us: 0, los_hits: 0, restarts: 0, clr_built: 0,
            cache_hits: 0, cache_trims: 0, cache_misses: 0, cache_stale: 0, cache_evict: 0, cache_inserts: 0,
            dyn_events: 0, tile_edits: 0, f_us_max_all: 0, f_us_over_cap: 0
        },
        f_us: array_create(NAV_STATS_WIN, 0), f_nodes: array_create(NAV_STATS_WIN, 0), f_i: 0,
        last_us: 0, last_nodes: 0, over_ema: 0, last_nodes_pending: false
    };
    global.__nav = _N;
    global.__nav_dx = [0, 1, 0, -1, 1, 1, -1, -1];   // neighbour order: N E S W, NE SE SW NW
    global.__nav_dy = [-1, 0, 1, 0, -1, 1, 1, -1];
    for (var _s = 0; _s < 512; _s++) _N.diag[_s] = floor(_s * NAV_DIAG_K + 0.5);
    for (var _i = 0; _i < NAV_REQ_CAP; _i++) _N.free[_i] = NAV_REQ_CAP - 1 - _i;
    for (var _p = 0; _p < NAV_PRIOS; _p++) _N.q[_p] = array_create(NAV_REQ_CAP, -1);
    dev_count_create(DevRes.DS);
    dev_count_create(DevRes.DS);
    for (var _k = 0; _k < NAV_CTX; _k++) _N.ctx[_k] = nav__ctx_create(_k);
    nav_cache_init(_N.cfg.cache_size);
    nav_field_init(_N.cfg.field_pool, _N.cfg.field_window);
    nav_route_init();
    evt_on("door_changed", NAV_OWNER, nav__on_door);
    evt_on("structure_placed", NAV_OWNER, nav__on_structure);
    evt_on("structure_removed", NAV_OWNER, nav__on_structure);
    evt_on("structure_ruined", NAV_OWNER, nav__on_structure);
    evt_on("map_tiles_changed", NAV_OWNER, nav__on_tiles);
    evt_on("load_finished", NAV_OWNER, nav__on_load);
    evt_on("map_leaving", NAV_OWNER, nav__on_map_leaving);
    evt_on("chunk_unloaded", NAV_OWNER, nav__on_chunk_unloaded);
    nav_dev_init();
    log_info("nav", "init: " + string(NAV_CTX) + " contexts " + string(_N.cfg.window) + "² (" + string(NAV_CTX * NAV_WIN_NODES * NAV_NODE_BYTES div 1024)
        + " KiB node data), " + string(_N.cfg.nodes) + " nodes / " + string(_N.cfg.ms) + " ms per frame, cache " + string(_N.cfg.cache_size)
        + ", fields " + string(_N.cfg.field_pool) + " × " + string(_N.cfg.field_window) + "²");
}

/// @function nav_shutdown()
/// @description Clean Up (before world_shutdown / map_shutdown): frees every buffer and ds_map nav owns.
function nav_shutdown() {
    if (!variable_global_exists("__nav") || global.__nav == undefined) return;
    var _N = global.__nav;
    nav_dev_shutdown();
    evt_off_owner(NAV_OWNER);
    for (var _k = 0; _k < NAV_CTX; _k++) nav__ctx_destroy(_N.ctx[_k]);
    nav__clr_reset(undefined);
    nav_route_shutdown();
    nav_field_shutdown();
    nav_cache_shutdown();
    if (ds_exists(_N.ov_tiles, ds_type_map)) { ds_map_destroy(_N.ov_tiles); dev_count_destroy(DevRes.DS); }
    if (ds_exists(_N.ov_tok, ds_type_map)) { ds_map_destroy(_N.ov_tok); dev_count_destroy(DevRes.DS); }
    global.__nav = undefined;
}

/// @function nav_ready()
/// @returns {Bool} True once nav_init ran (and nav_shutdown did not)
function nav_ready() {
    return variable_global_exists("__nav") && global.__nav != undefined;
}

// =====================================================================================
// Request API
// =====================================================================================

/// @function nav_submit(sx, sy, gx, gy, [opts])
/// @description Queues a path request from tile (sx, sy) to tile (gx, gy). opts (read once, never kept):
///              map (Map struct, default the active map), priority (0 urgent … 3 background, default 2),
///              size_class (0: radius ≤ 7 px, 1: ≤ 15, 2: ≤ 31; default from `radius`, else 0), radius (px, used by
///              smoothing; default the class maximum), danger_weight (≥ 0, default 0), max_nodes (default balance
///              nav.max_nodes), allow_partial (default true), callback (fn(handle, status) -> keep: Bool; fires once
///              from nav_update with DONE / PARTIAL / FAILED / CANCELLED; the request is released after it unless it
///              returns true), owner (string, for nav_cancel_owner), epsilon (≥ 1, heuristic weight), raw (no
///              smoothing: every tile centre), near (when the goal tile is blocked - a closed door, a prop - it is reached within 1 tile; a free goal is reached exactly),
///              cache (default true), debug (record explored nodes for `nav debug`), keep (the owner holds the
///              finished result on purpose, e.g. a route leg being walked: exempt from the nav.stale_s leak guard).
///              A cache hit completes the request at once (the callback still fires from nav_update).
/// @returns {Real} Handle, or -1 when the request pool is full (flooded queue) or there is no map
function nav_submit(_sx, _sy, _gx, _gy, _opts = undefined) {
    var _N = global.__nav;
    var _o = is_struct(_opts) ? _opts : {};
    var _M = _o[$ "map"] ?? map_active();
    if (_M == undefined || !_M.alive) return -1;
    if (_N.free_n <= 0) {
        _N.st.rejected += 1;
        log_once("nav_flood_" + string(_N.frame div 60), LogLevel.WARN, "nav", "request pool full (" + string(NAV_REQ_CAP) + ") - request refused (owner '" + string(_o[$ "owner"] ?? "") + "')");
        return -1;
    }
    _N.free_n -= 1;
    var _s = _N.free[_N.free_n];
    var _cls = _o[$ "size_class"];
    var _rad = _o[$ "radius"];
    if (_cls == undefined) _cls = (_rad == undefined) ? 0 : nav_size_class(_rad);
    _cls = clamp(floor(_cls), 0, 2);
    if (_rad == undefined) _rad = nav_class_radius(_cls);
    _N.r_status[_s] = NavStatus.QUEUED;
    _N.r_M[_s] = _M;
    _N.r_sx[_s] = floor(_sx); _N.r_sy[_s] = floor(_sy);
    _N.r_gx[_s] = floor(_gx); _N.r_gy[_s] = floor(_gy);
    _N.r_pri[_s] = clamp(floor(_o[$ "priority"] ?? 2), 0, NAV_PRIOS - 1);
    _N.r_cls[_s] = _cls;
    _N.r_rad[_s] = clamp(_rad, 1, 31);
    _N.r_dw[_s] = max(0, _o[$ "danger_weight"] ?? 0);
    _N.r_maxn[_s] = max(16, floor(_o[$ "max_nodes"] ?? _N.cfg.max_nodes));
    _N.r_partial[_s] = (_o[$ "allow_partial"] ?? true) == true;
    _N.r_near[_s] = (_o[$ "near"] ?? false) == true;
    _N.r_eps[_s] = max(1, _o[$ "epsilon"] ?? _N.cfg.eps);
    _N.r_raw[_s] = (_o[$ "raw"] ?? false) == true;
    _N.r_cache[_s] = (_o[$ "cache"] ?? true) == true;
    _N.r_dbg[_s] = (_o[$ "debug"] ?? false) == true;
    _N.r_cb[_s] = _o[$ "callback"];
    _N.r_keep[_s] = (_o[$ "keep"] ?? false) == true;
    _N.r_owner[_s] = string(_o[$ "owner"] ?? "");
    _N.r_ctx[_s] = -1;
    _N.r_path[_s] = -1;
    _N.r_nodes[_s] = 0;
    _N.r_us[_s] = 0;
    _N.r_frame0[_s] = _N.frame;
    _N.r_fdone[_s] = 0;
    _N.r_reason[_s] = "";
    _N.r_hit[_s] = 0;
    _N.r_cost[_s] = 0;
    _N.r_cbq[_s] = false;
    _N.st.submitted += 1;
    var _h = _s | (_N.r_gen[_s] << 8);
    // cache (exact key, then a cached path to the same goal passing within 2 tiles of the start)
    if (_N.r_cache[_s] && !_N.r_raw[_s] && !_N.r_dbg[_s]) {
        var _t0 = get_timer();
        var _hit = nav_cache_lookup(_s);
        _N.r_us[_s] += get_timer() - _t0;
        if (_hit > 0) return _h;
    }
    var _p = _N.r_pri[_s];
    var _qa = _N.q[_p];
    _qa[(_N.qh[_p] + _N.qn[_p]) mod NAV_REQ_CAP] = _s;
    _N.qn[_p] += 1;
    return _h;
}

/// @function nav_submit_px(px, py, gpx, gpy, [opts])
/// @description nav_submit with world pixel positions (converted to the tiles under them).
/// @returns {Real} Handle or -1
function nav_submit_px(_px, _py, _gpx, _gpy, _opts = undefined) {
    return nav_submit(floor(_px / TILE), floor(_py / TILE), floor(_gpx / TILE), floor(_gpy / TILE), _opts);
}

/// Slot of a live handle, or -1.
function nav__slot(_h) {
    if (!is_numeric(_h) || _h < 0) return -1;                 // handles are int64 (built with | and <<): not is_real
    var _N = global.__nav;
    var _s = _h & 255;
    if (_N.r_status[_s] == NavStatus.FREE || _N.r_gen[_s] != (_h >> 8)) return -1;
    return _s;
}

/// @function nav_status(handle)
/// @returns {Real} NavStatus (FREE for an unknown / released handle)
function nav_status(_h) {
    var _s = nav__slot(_h);
    return (_s < 0) ? NavStatus.FREE : global.__nav.r_status[_s];
}

/// @function nav_finished(handle)
/// @returns {Bool} True when the request ended (DONE, PARTIAL, FAILED or CANCELLED)
function nav_finished(_h) {
    var _st = nav_status(_h);
    return _st == NavStatus.DONE || _st == NavStatus.PARTIAL || _st == NavStatus.FAILED || _st == NavStatus.CANCELLED;
}

/// @function nav_status_name(status)
/// @returns {String} "free" | "queued" | "running" | "done" | "partial" | "failed" | "cancelled"
function nav_status_name(_st) {
    switch (_st) {
        case NavStatus.QUEUED: return "queued";
        case NavStatus.RUNNING: return "running";
        case NavStatus.DONE: return "done";
        case NavStatus.PARTIAL: return "partial";
        case NavStatus.FAILED: return "failed";
        case NavStatus.CANCELLED: return "cancelled";
    }
    return "free";
}

/// @function nav_result_count(handle)
/// @returns {Real} Waypoints of the result path (0 when none)
function nav_result_count(_h) {
    var _s = nav__slot(_h);
    if (_s < 0) return 0;
    var _pi = global.__nav.r_path[_s];
    return (_pi < 0) ? 0 : nav_path_n(_pi);
}

/// @function nav_result_points(handle)
/// @description The result's flat waypoint array [x0, y0, x1, y1, …] in world pixels (read-only, shared; valid until
///              nav_release; only the first nav_result_count × 2 entries are meaningful).
/// @returns {Array|Undefined}
function nav_result_points(_h) {
    var _s = nav__slot(_h);
    if (_s < 0) return undefined;
    var _pi = global.__nav.r_path[_s];
    return (_pi < 0) ? undefined : nav_path_pts(_pi);
}

/// @function nav_result_x(handle, i)
/// @returns {Real} Waypoint i x (px), or -1
function nav_result_x(_h, _i) {
    var _a = nav_result_points(_h);
    return (_a == undefined || _i < 0 || _i >= nav_result_count(_h)) ? -1 : _a[_i * 2];
}

/// @function nav_result_y(handle, i)
/// @returns {Real} Waypoint i y (px), or -1
function nav_result_y(_h, _i) {
    var _a = nav_result_points(_h);
    return (_a == undefined || _i < 0 || _i >= nav_result_count(_h)) ? -1 : _a[_i * 2 + 1];
}

/// @function nav_result_length(handle)
/// @returns {Real} Polyline length of the result in px (0 when none)
function nav_result_length(_h) {
    var _s = nav__slot(_h);
    if (_s < 0) return 0;
    var _pi = global.__nav.r_path[_s];
    return (_pi < 0) ? 0 : nav_path_len(_pi);
}

/// @function nav_result_cost(handle)
/// @returns {Real} A* cost (g) of the raw path end (integer A* units; 0 for cache hits / LOS shortcuts measured the same way)
function nav_result_cost(_h) {
    var _s = nav__slot(_h);
    return (_s < 0) ? 0 : global.__nav.r_cost[_s];
}

/// @function nav_result_info(handle)
/// @description Allocates (console / tests): {status, reason, nodes, ms, frames, cache (0 miss, 1 hit, 2 trimmed, 3 LOS), points, length, cost}
/// @returns {Struct|Undefined}
function nav_result_info(_h) {
    var _s = nav__slot(_h);
    if (_s < 0) return undefined;
    var _N = global.__nav;
    return {
        status: _N.r_status[_s], reason: _N.r_reason[_s], nodes: _N.r_nodes[_s], ms: _N.r_us[_s] / 1000,
        frames: ((_N.r_fdone[_s] > 0) ? _N.r_fdone[_s] : _N.frame) - _N.r_frame0[_s], cache: _N.r_hit[_s],
        points: nav_result_count(_h), length: nav_result_length(_h), cost: _N.r_cost[_s]
    };
}

/// @function nav_release(handle)
/// @description Frees the request slot and its path (handles become invalid). Safe on unknown handles. A running
///              request is cancelled first (its callback does not fire).
function nav_release(_h) {
    var _s = nav__slot(_h);
    if (_s < 0) return;
    var _N = global.__nav;
    if (_N.r_status[_s] == NavStatus.RUNNING) nav__ctx_release(_N.r_ctx[_s]);
    nav__req_free(_N, _s);
}

/// @function nav_cancel(handle)
/// @description Cancels a queued / running request (status CANCELLED; its callback fires once from the next nav_update).
/// @returns {Bool} True if it was queued or running
function nav_cancel(_h) {
    var _s = nav__slot(_h);
    if (_s < 0) return false;
    return nav__cancel_slot(global.__nav, _s, "cancelled");
}

/// @function nav_cancel_owner(owner)
/// @description Cancels every queued / running request of `owner` and releases its finished ones that have no
///              callback pending. Returns the number cancelled.
/// @returns {Real}
function nav_cancel_owner(_owner) {
    var _N = global.__nav;
    var _n = 0;
    for (var _s = 0; _s < NAV_REQ_CAP; _s++) {
        if (_N.r_status[_s] == NavStatus.FREE || _N.r_owner[_s] != _owner) continue;
        if (nav__cancel_slot(_N, _s, "cancelled (owner)")) _n += 1;
    }
    return _n;
}

function nav__cancel_slot(_N, _s, _why) {
    var _st = _N.r_status[_s];
    if (_st != NavStatus.QUEUED && _st != NavStatus.RUNNING) return false;
    if (_st == NavStatus.RUNNING) nav__ctx_release(_N.r_ctx[_s]);
    nav__req_finish(_N, _s, NavStatus.CANCELLED, _why);
    return true;
}

/// Request ended: status, counters, callback queued (fired from nav_update).
function nav__req_finish(_N, _s, _status, _why) {
    _N.r_status[_s] = _status;
    _N.r_reason[_s] = _why;
    _N.r_ctx[_s] = -1;
    _N.r_fdone[_s] = _N.frame;
    switch (_status) {
        case NavStatus.DONE: _N.st.done += 1; break;
        case NavStatus.PARTIAL: _N.st.partial += 1; break;
        case NavStatus.FAILED: _N.st.failed += 1; break;
        case NavStatus.CANCELLED: _N.st.cancelled += 1; break;
    }
    if (_N.r_cb[_s] != undefined && !_N.r_cbq[_s] && _N.cbq_n < NAV_REQ_CAP) {
        _N.r_cbq[_s] = true;
        _N.cbq[_N.cbq_n] = _s | (_N.r_gen[_s] << 8);
        _N.cbq_n += 1;
    }
}

/// Slot back to the free stack; generation moves on so old handles die.
function nav__req_free(_N, _s) {
    if (_N.r_path[_s] >= 0) { nav_path_free(_N.r_path[_s]); _N.r_path[_s] = -1; }
    _N.r_status[_s] = NavStatus.FREE;
    _N.r_gen[_s] = (_N.r_gen[_s] + 1) & 0xFFFFFF;
    _N.r_cb[_s] = undefined;
    _N.r_M[_s] = undefined;
    _N.r_cbq[_s] = false;
    _N.free[_N.free_n] = _s;
    _N.free_n += 1;
}

/// @function nav_size_class(radius_px)
/// @returns {Real} 0 (≤ 7 px), 1 (≤ 15 px), 2 (larger; radii above 31 px are treated as class 2)
function nav_size_class(_r) {
    return (_r <= 7) ? 0 : ((_r <= 15) ? 1 : 2);
}

/// @function nav_class_radius(class)
/// @returns {Real} The largest radius (px) of a size class: 7, 15, 31
function nav_class_radius(_cls) {
    return (_cls <= 0) ? 7 : ((_cls == 1) ? 15 : 31);
}

/// @function nav_free_slots()
/// @returns {Real} Free request slots (NAV_REQ_CAP when idle)
function nav_free_slots() {
    return global.__nav.free_n;
}

/// @function nav_queue_length()
/// @returns {Real} Requests waiting for a search context
function nav_queue_length() {
    var _N = global.__nav;
    var _n = 0;
    for (var _p = 0; _p < NAV_PRIOS; _p++) _n += _N.qn[_p];
    return _n;
}

/// @function nav_busy_contexts()
/// @returns {Real} Search contexts in use
function nav_busy_contexts() {
    var _N = global.__nav;
    var _n = 0;
    for (var _k = 0; _k < NAV_CTX; _k++) if (_N.ctx[_k].busy) _n += 1;
    return _n;
}

// =====================================================================================
// Per frame: budgeted scheduler
// =====================================================================================

/// @function nav_update()
/// @description obj_game Step (after world_update and bld_update, before evt_flush): routes and fields first, then
///              searches by priority within balance nav.nodes_per_frame and nav.ms_per_frame, then callbacks.
function nav_update() {
    if (!nav_ready()) return;
    var _N = global.__nav;
    dev_prof_begin("nav");
    var _t0 = get_timer();
    _N.frame += 1;
    nav__refresh(_N);
    nav_route_tick();
    nav_field_tick();
    var _used = nav__run(_N, nav__deadline(_N, _t0, _N.cfg.ms), _N.cfg.nodes);
    nav__fire_callbacks(_N);
    if ((_N.frame mod 60) == 0) nav__stale_sweep(_N);
    var _us = get_timer() - _t0;
    nav__note_overshoot(_N, _us, _N.cfg.ms);
    _N.last_us = _us;
    _N.last_nodes = _used;
    _N.f_us[_N.f_i] = _us;
    _N.f_nodes[_N.f_i] = _used;
    _N.f_i = (_N.f_i + 1) mod NAV_STATS_WIN;
    if (_us > _N.st.f_us_max_all) _N.st.f_us_max_all = _us;
    if (_us > _N.cfg.ms_cap * 1000) _N.st.f_us_over_cap += 1;
    dev_prof_end("nav");
}

/// @function nav_update_budget(ms, nodes)
/// @description Runs one scheduler frame with an explicit budget (selftests, stress drains). Same order as nav_update.
/// @returns {Real} Microseconds used
function nav_update_budget(_ms, _nodes) {
    var _N = global.__nav;
    var _t0 = get_timer();
    _N.frame += 1;
    nav__refresh(_N);
    nav_route_tick();
    nav_field_tick();
    nav__run(_N, nav__deadline(_N, _t0, _ms), _nodes);
    nav__fire_callbacks(_N);
    var _us = get_timer() - _t0;
    nav__note_overshoot(_N, _us, _ms);
    return _us;
}

/// Search deadline of a frame: the budget minus the recent average overshoot (the work after the last time check,
/// route / field ticks, callbacks), so the average frame stays at the budget. Never below half the budget.
function nav__deadline(_N, _t0, _ms) {
    return _t0 + _ms * 1000 - min(_N.over_ema, _ms * 500);
}

/// Rolling average (10 %) of how far frames ran past their budget (frames that did not use it count 0).
function nav__note_overshoot(_N, _us, _ms) {
    var _over = (_N.last_nodes_pending) ? max(0, _us - _ms * 1000) : 0;
    _N.over_ema = _N.over_ema * 0.9 + _over * 0.1;
}

/// Registry rebuild -> heuristic minimum cost; the overlay follows the active map.
function nav__refresh(_N) {
    var _b = map_defs_builds();
    if (_b != _N.cmin_builds) {
        _N.cmin_builds = _b;
        _N.cmin = map_defs_min_cost();
    }
    var _A = map_active();
    if (!_N.ov_pin && _A != _N.ov_M) nav__overlay_bind(_A, true);        // ov_pin: selftests bind a test map
}

/// Assign queued requests to free contexts, then serve jobs by priority until the node / time budget is used.
/// Returns the units used.
function nav__run(_N, _deadline, _nodes) {
    var _left = _nodes;
    for (var _round = 0; _round < 4 && _left > 0; _round++) {
        nav__assign(_N);
        var _jk = _N.jk, _jr = _N.jr, _jp = _N.jp, _jl = _N.jl;
        var _jn = 0;
        for (var _k = 0; _k < NAV_CTX; _k++) {
            var _C = _N.ctx[_k];
            if (!_C.busy) continue;
            _jk[_jn] = NavJob.ASTAR; _jr[_jn] = _k; _jp[_jn] = _N.r_pri[_C.req];
            _jn += 1;
        }
        _jn = nav_field_collect(_jk, _jr, _jp, _jn);
        _jn = nav_route_collect(_jk, _jr, _jp, _jn);
        if (_jn == 0) break;
        var _timeout = false;
        for (var _p = 0; _p < NAV_PRIOS && _left > 0 && !_timeout; _p++) {
            var _m = 0;
            for (var _j = 0; _j < _jn; _j++) if (_jp[_j] == _p) { _jl[_m] = _j; _m += 1; }
            if (_m == 0) continue;
            var _start = _N.rr[_p] mod _m;
            _N.rr[_p] += 1;
            var _active = true;
            while (_active && _left > 0) {
                _active = false;
                for (var _i = 0; _i < _m; _i++) {
                    var _jj = _jl[(_start + _i) mod _m];
                    if (_jk[_jj] == NavJob.NONE) continue;
                    if (get_timer() >= _deadline) { _timeout = true; break; }
                    var _q = min(NAV_QUANTUM, _left);
                    var _u = 0;
                    var _alive = false;
                    switch (_jk[_jj]) {
                        case NavJob.ASTAR:
                            var _Cx = _N.ctx[_jr[_jj]];
                            _u = nav__astar_step(_Cx, _q, _deadline);
                            _alive = _Cx.busy;
                            break;
                        case NavJob.FIELD:
                            _u = nav_field_step(_jr[_jj], _q, _deadline);
                            _alive = nav_field_building(_jr[_jj]);
                            break;
                        case NavJob.COARSE:
                            _u = nav_route_coarse_step(_jr[_jj], _q, _deadline);
                            _alive = nav_route_coarse_busy(_jr[_jj]);
                            break;
                    }
                    _left -= max(1, _u);
                    if (_alive) _active = true; else _jk[_jj] = NavJob.NONE;
                    if (_left <= 0) break;
                }
                if (_timeout) break;
            }
        }
        if (_timeout) break;
        if (nav_queue_length() == 0) break;
    }
    _N.last_nodes_pending = (_left <= 0 || get_timer() >= _deadline);    // the frame used its budget (overshoot counts)
    return _nodes - _left;
}

/// Queued requests -> free contexts, highest priority first, FIFO inside a priority. The last context is kept for
/// priorities 0-1 (player / urgent), so a flood of background requests never makes an urgent one wait for a slot.
function nav__assign(_N) {
    for (var _p = 0; _p < NAV_PRIOS; _p++) {
        var _kmax = (_p <= 1) ? NAV_CTX : NAV_CTX - 1;
        while (_N.qn[_p] > 0) {
            var _C = undefined;
            for (var _k = 0; _k < _kmax; _k++) if (!_N.ctx[_k].busy) { _C = _N.ctx[_k]; break; }
            if (_C == undefined) break;
            var _qa = _N.q[_p];
            var _s = _qa[_N.qh[_p]];
            _N.qh[_p] = (_N.qh[_p] + 1) mod NAV_REQ_CAP;
            _N.qn[_p] -= 1;
            if (_N.r_status[_s] != NavStatus.QUEUED) continue;       // cancelled / released while queued
            var _M = _N.r_M[_s];
            if (_M == undefined || !_M.alive) { nav__req_finish(_N, _s, NavStatus.FAILED, "map gone"); continue; }
            _N.r_status[_s] = NavStatus.RUNNING;
            _N.r_ctx[_s] = _C.index;
            nav__ctx_begin(_C, _s);
        }
    }
}

/// Fires due callbacks (each once). A callback returning true keeps the request (owner releases it later).
function nav__fire_callbacks(_N) {
    var _n = _N.cbq_n;
    if (_n == 0) return;
    _N.cbq_n = 0;
    for (var _i = 0; _i < _n; _i++) {
        var _h = _N.cbq[_i];
        var _s = nav__slot(_h);
        if (_s < 0) continue;
        var _cb = _N.r_cb[_s];
        if (_cb == undefined) continue;
        _N.r_cb[_s] = undefined;                       // once
        var _keep = false;
        try {
            _keep = _cb(_h, _N.r_status[_s]);
        } catch (_ex) {
            log_error("nav", "callback of request owner '" + _N.r_owner[_s] + "' threw: " + log_exception_text(_ex));
        }
        if (_keep != true && nav__slot(_h) >= 0) nav__req_free(_N, _s);
    }
}

/// Leak guard: finished requests nobody released for nav.stale_s seconds are released (WARN once per owner).
function nav__stale_sweep(_N) {
    var _lim = _N.cfg.stale_s * 60;
    for (var _s = 0; _s < NAV_REQ_CAP; _s++) {
        var _st = _N.r_status[_s];
        if (_st == NavStatus.FREE || _st == NavStatus.QUEUED || _st == NavStatus.RUNNING || _N.r_keep[_s] || _N.r_cbq[_s] && _N.r_cb[_s] != undefined) continue;
        if (_N.frame - _N.r_fdone[_s] < _lim) continue;
        log_once("nav_stale_" + _N.r_owner[_s], LogLevel.WARN, "nav", "request of owner '" + _N.r_owner[_s] + "' finished "
            + string(_N.cfg.stale_s) + " s ago and was never released - released now (call nav_release)");
        _N.st.released_stale += 1;
        nav__req_free(_N, _s);
    }
}

/// @function nav_stats()
/// @description Shared struct (read-only): counters + rolling frame cost. ms_avg / ms_max / nodes_avg are computed now.
/// @returns {Struct}
function nav_stats() {
    var _N = global.__nav;
    var _S = _N.st;
    var _sum = 0, _mx = 0, _ns = 0;
    for (var _i = 0; _i < NAV_STATS_WIN; _i++) {
        _sum += _N.f_us[_i];
        _ns += _N.f_nodes[_i];
        if (_N.f_us[_i] > _mx) _mx = _N.f_us[_i];
    }
    _S.ms_avg = _sum / NAV_STATS_WIN / 1000;
    _S.ms_max = _mx / 1000;
    _S.nodes_avg = _ns / NAV_STATS_WIN;
    _S.ms_last = _N.last_us / 1000;
    _S.nodes_per_ms = (_S.astar_us > 0) ? _S.nodes_total / (_S.astar_us / 1000) : 0;
    _S.queue = nav_queue_length();
    _S.busy = nav_busy_contexts();
    _S.free_slots = _N.free_n;
    _S.overlay_tiles = ds_map_size(_N.ov_tiles);
    _S.overlay_tokens = ds_map_size(_N.ov_tok);
    _S.overlay_version = _N.ov_ver;
    return _S;
}

/// @function nav_stats_reset_frame_max()
/// @description Resets the all-time worst frame (stress runs measure from here).
function nav_stats_reset_frame_max() {
    var _N = global.__nav;
    _N.st.f_us_max_all = 0;
    _N.st.f_us_over_cap = 0;
}

/// @function nav_cfg()
/// @returns {Struct} Tunables (shared, read-only)
function nav_cfg() {
    return global.__nav.cfg;
}

/// Small integer per map name (cache keys); 0..7, wraps (the cache verifies the map on every hit).
function nav__map_index(_M) {
    var _N = global.__nav;
    var _ix = _N.map_ix[$ _M.name];
    if (_ix == undefined) {
        _ix = _N.map_ix_n & 7;
        _N.map_ix_n += 1;
        _N.map_ix[$ _M.name] = _ix;
    }
    return _ix;
}

// =====================================================================================
// Dynamic obstacle overlay (doors, structures; later fire TODO(step-54))
// =====================================================================================

/// Overlay now belongs to map M (cleared). rebuild = re-add the closed doors of the attached structures.
function nav__overlay_bind(_M, _rebuild) {
    var _N = global.__nav;
    ds_map_clear(_N.ov_tiles);
    ds_map_clear(_N.ov_tok);
    _N.ov_M = _M;
    _N.ov_cnt = (_M == undefined) ? [] : array_create(_M.n, 0);
    _N.ov_n = 0;
    _N.ov_ver += 1;
    if (_rebuild && _M != undefined) nav__overlay_rebuild();
}

/// Re-adds a token per closed / locked door of every intact attached structure (after load / map switch).
function nav__overlay_rebuild() {
    var _N = global.__nav;
    if (_N.ov_M == undefined || !bld_attached()) return;
    var _L = bld_list();
    for (var _i = 0; _i < array_length(_L); _i++) {
        var _I = _L[_i];
        if (_I.state != BLD_INTACT) continue;
        for (var _d = 0; _d < array_length(_I.doors); _d++) {
            if (_I.doors[_d].st == BLD_DOOR_OPEN) continue;
            nav_obstacle_add(nav__door_token(_I.uid, _d), _I.x + _I.C.doors[_d].x, _I.y + _I.C.doors[_d].y);
        }
    }
}

function nav__door_token(_uid, _d) {
    return "door:" + string(_uid) + ":" + string(_d);
}

/// @function nav_obstacle_add(token, x, y)
/// @description Marks tile (x, y) of the overlay map (the active map) blocked for path searches on behalf of
///              `token` (one token may own many tiles; a tile may be owned by many tokens: reference count). Bumps
///              the dynamic-layer version (cached paths are invalidated). Movement collision is not affected.
/// @returns {Bool} False outside the overlay map or when the token already owns the tile
function nav_obstacle_add(_tok, _x, _y) {
    var _N = global.__nav;
    var _M = _N.ov_M;
    if (_M == undefined || _x < 0 || _y < 0 || _x >= _M.w || _y >= _M.h) return false;
    var _k = _y * NAV_KEY_ROW + _x;
    var _keys = _N.ov_tok[? _tok];
    if (_keys == undefined) { _keys = []; ds_map_set(_N.ov_tok, _tok, _keys); }
    if (array_get_index(_keys, _k) >= 0) return false;
    array_push(_keys, _k);
    var _c = _N.ov_tiles[? _k] ?? 0;
    ds_map_set(_N.ov_tiles, _k, _c + 1);
    if (_c == 0) {
        _N.ov_cnt[(_y >> 5) * _M.cw + (_x >> 5)] += 1;
        _N.ov_n += 1;
    }
    _N.ov_ver += 1;
    return true;
}

/// @function nav_obstacle_remove(token)
/// @description Drops every tile of `token` (reference counts; a tile stays blocked while another token holds it).
/// @returns {Real} Tiles released by this token
function nav_obstacle_remove(_tok) {
    var _N = global.__nav;
    var _keys = _N.ov_tok[? _tok];
    if (_keys == undefined) return 0;
    var _M = _N.ov_M;
    var _n = array_length(_keys);
    for (var _i = 0; _i < _n; _i++) {
        var _k = _keys[_i];
        var _c = (_N.ov_tiles[? _k] ?? 1) - 1;
        if (_c <= 0) {
            ds_map_delete(_N.ov_tiles, _k);
            if (_M != undefined) {
                var _x = _k mod NAV_KEY_ROW, _y = _k div NAV_KEY_ROW;
                var _ci = (_y >> 5) * _M.cw + (_x >> 5);
                _N.ov_cnt[_ci] = max(0, _N.ov_cnt[_ci] - 1);
            }
            _N.ov_n = max(0, _N.ov_n - 1);
        } else {
            ds_map_set(_N.ov_tiles, _k, _c);
        }
    }
    ds_map_delete(_N.ov_tok, _tok);
    _N.ov_ver += 1;
    return _n;
}

/// @function nav_obstacle_blocked(x, y)
/// @returns {Bool} The overlay blocks tile (x, y) of the active map
function nav_obstacle_blocked(_x, _y) {
    var _N = global.__nav;
    if (_N.ov_n == 0) return false;
    return ds_map_exists(_N.ov_tiles, _y * NAV_KEY_ROW + _x);
}

/// @function nav_obstacle_version()
/// @returns {Real} Dynamic-layer version (+1 on every overlay change and on structure events)
function nav_obstacle_version() {
    return global.__nav.ov_ver;
}

/// @function nav_obstacle_list()
/// @description Allocates (console): [[token, tiles, first_x, first_y], …] sorted by token.
/// @returns {Array}
function nav_obstacle_list() {
    var _N = global.__nav;
    var _out = [];
    var _k = ds_map_find_first(_N.ov_tok);
    while (_k != undefined) {
        var _keys = _N.ov_tok[? _k];
        var _f = (array_length(_keys) > 0) ? _keys[0] : 0;
        array_push(_out, [_k, array_length(_keys), _f mod NAV_KEY_ROW, _f div NAV_KEY_ROW]);
        _k = ds_map_find_next(_N.ov_tok, _k);
    }
    array_sort(_out, function(_a, _b) { return (_a[0] < _b[0]) ? -1 : ((_a[0] > _b[0]) ? 1 : 0); });
    return _out;
}

/// @function nav_obstacle_tiles_in(x0, y0, x1, y1, out)
/// @description Fills `out` with blocked overlay tiles inside the rect as x, y pairs (dev drawing). Returns pairs written.
/// @returns {Real}
function nav_obstacle_tiles_in(_x0, _y0, _x1, _y1, _out) {
    var _N = global.__nav;
    if (_N.ov_n == 0) return 0;
    var _n = 0;
    var _cap = array_length(_out) div 2;
    var _k = ds_map_find_first(_N.ov_tiles);
    while (_k != undefined && _n < _cap) {
        var _x = _k mod NAV_KEY_ROW, _y = _k div NAV_KEY_ROW;
        if (_x >= _x0 && _y >= _y0 && _x <= _x1 && _y <= _y1) { _out[_n * 2] = _x; _out[_n * 2 + 1] = _y; _n += 1; }
        _k = ds_map_find_next(_N.ov_tiles, _k);
    }
    return _n;
}

// =====================================================================================
// Events
// =====================================================================================

function nav__on_door(_p) {
    var _N = global.__nav;
    _N.st.dyn_events += 1;
    var _I = bld_instance(_p.uid);
    if (_I == undefined || _p.door < 0 || _p.door >= array_length(_I.C.doors)) { _N.ov_ver += 1; return; }
    var _tok = nav__door_token(_p.uid, _p.door);
    if (_p.state == "open") nav_obstacle_remove(_tok);
    else nav_obstacle_add(_tok, _I.x + _I.C.doors[_p.door].x, _I.y + _I.C.doors[_p.door].y);
    _N.ov_ver += 1;
}

function nav__on_structure(_p) {
    var _N = global.__nav;
    _N.st.dyn_events += 1;
    var _I = bld_instance(_p.uid);
    var _nd = (_I == undefined) ? 16 : array_length(_I.doors);
    var _gone = (_I == undefined) || (_I.state != BLD_INTACT);
    if (_gone) for (var _d = 0; _d < _nd; _d++) nav_obstacle_remove(nav__door_token(_p.uid, _d));
    else for (var _e = 0; _e < _nd; _e++) if (_I.doors[_e].st != BLD_DOOR_OPEN)
        nav_obstacle_add(nav__door_token(_p.uid, _e), _I.x + _I.C.doors[_e].x, _I.y + _I.C.doors[_e].y);
    _N.ov_ver += 1;
}

function nav__on_tiles(_p) {
    global.__nav.st.tile_edits += _p.count;      // chunk versions invalidate caches; this only counts (nav stats)
}

function nav__on_load(_p) {
    nav__overlay_bind(map_active(), true);
    nav_cache_clear();
}

/// Requests on the map being left are cancelled (the map is stashed or destroyed); routes keep their next hops.
function nav__on_map_leaving(_p) {                // also behind nav_map_leaving
    var _N = global.__nav;
    var _M = map_active();
    if (_M == undefined) return;
    for (var _s = 0; _s < NAV_REQ_CAP; _s++) if (_N.r_M[_s] == _M) nav__cancel_slot(_N, _s, "map left");
    nav_field_drop_map(_M);
}

/// @function nav_map_leaving()
/// @description Step 40: for an instant map switch that must not emit `map_leaving`: drops the active map's requests.
function nav_map_leaving() { nav__on_map_leaving(undefined); }

/// Clearance of an unloaded chunk is dropped (its buffer id may be reused by the pool).
function nav__on_chunk_unloaded(_p) {
    var _N = global.__nav;
    var _M = _N.clr_M;
    if (_M == undefined || _M != map_active()) return;
    nav__clr_drop(_p.cy * _M.cw + _p.cx);
}
