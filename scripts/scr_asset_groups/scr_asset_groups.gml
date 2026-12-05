// scr_asset_groups (IDE folder Assets) — art groups: preload at boot, lazy loading through the Step 02 job queue
// (one page per frame, never in Draw), ref counts, eviction, `reload art`, stats, F3 overlay lines and the art
// console commands. Owner: Step 05. Docs: docs/systems/art.md.
//
// Group life cycle (lazy groups; preload groups are READY from boot and never evicted):
//   UNLOADED --asset_group_request--> LOADING (pages queued, 1 per frame) --> READY
//   READY with 0 refs --(art.unload_after_min unused game minutes, or over art.max_resident_mib)--> UNLOADED
// Handles never change: an unloaded page makes its frames "pending" (draw nothing) until the group is back.

/// Loads every page of a group synchronously (boot / reload). Marks it READY.
function asset__group_load_sync(_S, _g) {
    var _pages = _S.g_pages[_g];
    for (var _i = 0; _i < array_length(_pages); _i++) {
        var _p = _pages[_i];
        if (!_S.p_loaded[_p] && !_S.p_failed[_p]) asset__page_load(_S, _p);
    }
    _S.g_state[_g] = AssetGroupState.READY;
    _S.g_last[_g] = _S.now_min;
}

/// Loads one page (sprite_add through the loader). Failure -> page marked failed + one WARN line.
function asset__page_load(_S, _p) {
    var _spr = _S.loader.load(data_path(_S.p_file[_p]), _S.p_bytes[_p]);
    _S.loads += 1;
    if (_spr == -1) {
        _S.p_failed[_p] = true;
        log_warn("asset", "page " + _S.p_file[_p] + " missing or sprite_add failed (" + data_path(_S.p_file[_p])
            + ") - its frames draw the placeholder");
        return false;
    }
    _S.p_sprite[_p] = _spr;
    _S.p_loaded[_p] = true;
    _S.gen += 1;
    if (!_S.loader.fake) {
        var _w = sprite_get_width(_spr);
        var _h = sprite_get_height(_spr);
        if (_w != _S.p_w[_p] || _h != _S.p_h[_p]) {
            log_warn("asset", "page " + _S.p_file[_p] + " is " + string(_w) + "x" + string(_h) + ", manifest says "
                + string(_S.p_w[_p]) + "x" + string(_S.p_h[_p]) + " - rebuild: python tools/art/build.py");
        }
    }
    return true;
}

/// Frees one page (if loaded); clears the failed flag so a later load retries.
function asset__page_free(_S, _p) {
    if (_S.p_loaded[_p]) { _S.loader.free(_S.p_sprite[_p], _S.p_bytes[_p]); _S.gen += 1; }
    _S.p_sprite[_p] = -1;
    _S.p_loaded[_p] = false;
    _S.p_failed[_p] = false;
}

/// Frees every loaded page.
function asset__free_all_pages(_S) {
    for (var _p = 0; _p < array_length(_S.p_file); _p++) asset__page_free(_S, _p);
}

/// Ingests the index + manifests, restores refs (struct name -> refs), loads preload groups and the groups named
/// in `resident` synchronously, rebinds handles and animations.
function asset__load_all(_S, _refs, _resident) {
    asset__tables_reset(_S);
    asset__ingest_all(_S);
    for (var _g = 0; _g < array_length(_S.g_name); _g++) {
        var _nm = _S.g_name[_g];
        var _rf = _refs[$ _nm];
        _S.g_refs[_g] = (_rf == undefined) ? 0 : _rf;
        if (_S.g_preload[_g] || variable_struct_exists(_resident, _nm)) asset__group_load_sync(_S, _g);
        else if (_S.g_refs[_g] > 0) asset__group_queue(_S, _g);     // was requested but not resident yet
    }
    asset__rebind_handles(_S, true);
    asset__anims_rebind(_S);
    // count failed pages per set (art list / asset_reloaded payload)
    for (var _p = 0; _p < array_length(_S.p_file); _p++) {
        if (_S.p_failed[_p]) _S.set_info[$ _S.p_set[_p]].failed_pages += 1;
    }
}

// =====================================================================================
// Public group API
// =====================================================================================

/// @function asset_group_request(group)
/// @description Adds a reference to an art group and queues its pages if it is not resident (lazy groups load
///              one page per frame through the job queue). Pair every request with asset_group_release.
///              Preload groups are always resident (the call only counts the reference).
/// @returns {Bool} False if the group is unknown (WARN once)
function asset_group_request(_group) {
    return asset__request_in(global.__asset, _group);
}

function asset__request_in(_S, _group) {
    var _g = _S.g_index[$ _group];
    if (_g == undefined) {
        log_once("asset_group_unknown_" + string(_group), LogLevel.WARN, "asset", "asset_group_request: unknown art group '" + string(_group) + "'");
        return false;
    }
    _S.g_refs[_g] += 1;
    _S.g_last[_g] = _S.now_min;
    if (_S.g_state[_g] == AssetGroupState.UNLOADED) asset__group_queue(_S, _g);
    return true;
}

/// @function asset_group_release(group)
/// @description Drops one reference. A lazy group with 0 references stays resident until it has been unused for
///              art.unload_after_min game minutes (or the resident cap needs the memory); a new request before
///              then revives it without reloading.
/// @returns {Bool} False if the group is unknown or had no references
function asset_group_release(_group) {
    return asset__release_in(global.__asset, _group);
}

function asset__release_in(_S, _group) {
    var _g = _S.g_index[$ _group];
    if (_g == undefined || _S.g_refs[_g] <= 0) return false;
    _S.g_refs[_g] -= 1;
    _S.g_last[_g] = _S.now_min;
    return true;
}

/// @function asset_group_ready(group)
/// @returns {Bool} True when every page of the group is resident (or failed: those frames draw placeholders)
function asset_group_ready(_group) {
    var _S = global.__asset;
    var _g = _S.g_index[$ _group];
    return (_g != undefined) && (_S.g_state[_g] == AssetGroupState.READY);
}

/// @function asset_group_refs(group)
/// @returns {Real} Current reference count (-1 if unknown)
function asset_group_refs(_group) {
    var _S = global.__asset;
    var _g = _S.g_index[$ _group];
    return (_g == undefined) ? -1 : _S.g_refs[_g];
}

/// Queues a group's pages (LOADING) and makes sure the loader job runs.
function asset__group_queue(_S, _g) {
    _S.g_state[_g] = AssetGroupState.LOADING;
    _S.g_req_t[_g] = get_timer();
    var _pages = _S.g_pages[_g];
    for (var _i = 0; _i < array_length(_pages); _i++) {
        var _p = _pages[_i];
        if (!_S.p_loaded[_p] && !_S.p_failed[_p]) array_push(_S.queue, _p);
    }
    asset__group_check_done(_S, _g);
    if (_S.use_jobs && _S.job_id < 0 && array_length(_S.queue) > 0) {
        _S.job_id = sched_job_add("asset_load", {}, 5, "asset");
    }
}

/// LOADING -> READY once no page of the group is left to load; emits asset_group_loaded.
function asset__group_check_done(_S, _g) {
    if (_S.g_state[_g] != AssetGroupState.LOADING) return;
    var _pages = _S.g_pages[_g];
    for (var _i = 0; _i < array_length(_pages); _i++) {
        var _p = _pages[_i];
        if (!_S.p_loaded[_p] && !_S.p_failed[_p]) return;
    }
    _S.g_state[_g] = AssetGroupState.READY;
    _S.g_last[_g] = _S.now_min;
    var _ms = (get_timer() - _S.g_req_t[_g]) / 1000;
    log_info("asset", "group '" + _S.g_name[_g] + "' ready (" + string(array_length(_pages)) + " pages, " + string_format(_ms, 1, 1) + " ms)");
    var _pl = evt_scratch();
    _pl.group = _S.g_name[_g];
    _pl.ms = _ms;
    evt_emit("asset_group_loaded", _pl);
}

/// Unloads a lazy group (frees its pages; queued pages are skipped). Emits asset_group_unloaded.
function asset__group_unload(_S, _g, _why) {
    var _pages = _S.g_pages[_g];
    for (var _i = 0; _i < array_length(_pages); _i++) asset__page_free(_S, _pages[_i]);
    _S.g_state[_g] = AssetGroupState.UNLOADED;
    log_info("asset", "group '" + _S.g_name[_g] + "' unloaded (" + _why + ")");
    var _pl = evt_scratch();
    _pl.group = _S.g_name[_g];
    evt_emit("asset_group_unloaded", _pl);
}

/// Loads at most ONE queued page (never more per frame). Returns true when the queue is empty.
function asset__load_step(_S) {
    while (array_length(_S.queue) > 0) {
        var _p = _S.queue[0];
        array_delete(_S.queue, 0, 1);
        var _g = _S.p_group[_p];
        if (_S.g_state[_g] != AssetGroupState.LOADING || _S.p_loaded[_p] || _S.p_failed[_p]) continue;
        var _t0 = get_timer();
        asset__page_load(_S, _p);
        _S.last_load_ms = (get_timer() - _t0) / 1000;
        if (_S.last_load_ms > _S.load_ms) _S.over_budget_loads += 1;   // sprite_add is synchronous: counted, not split
        asset__group_check_done(_S, _g);
        asset__enforce_cap(_S);
        break;
    }
    return array_length(_S.queue) == 0;
}

/// Job callable (registered as "asset_load"): one page per Step, inside sched_update (Step event, never Draw).
function asset__load_job(_state) {
    var _S = global.__asset;
    var _done = asset__load_step(_S);
    if (_done) _S.job_id = -1;
    return _done;
}

/// Resident bytes of lazy groups.
function asset__lazy_bytes(_S) {
    var _b = 0;
    for (var _p = 0; _p < array_length(_S.p_file); _p++) {
        if (_S.p_loaded[_p] && !_S.g_preload[_S.p_group[_p]]) _b += _S.p_bytes[_p];
    }
    return _b;
}

/// Time-based eviction of unreferenced lazy groups, then the resident cap.
function asset__evict(_S) {
    for (var _g = 0; _g < array_length(_S.g_name); _g++) {
        if (_S.g_preload[_g] || _S.g_refs[_g] > 0 || _S.g_state[_g] == AssetGroupState.UNLOADED) continue;
        if (_S.now_min - _S.g_last[_g] >= _S.unload_after_min) asset__group_unload(_S, _g, "unused " + string_format(_S.now_min - _S.g_last[_g], 1, 1) + " game min");
    }
    asset__enforce_cap(_S);
}

/// Over art.max_resident_mib: unload unreferenced lazy groups oldest-first at once. Referenced groups are never
/// evicted; if they alone exceed the cap: one WARN per episode, over_cap = true (overlay turns red).
function asset__enforce_cap(_S) {
    var _bytes = asset__lazy_bytes(_S);
    while (_bytes > _S.max_resident_bytes) {
        var _best = -1;
        for (var _g = 0; _g < array_length(_S.g_name); _g++) {
            if (_S.g_preload[_g] || _S.g_refs[_g] > 0 || _S.g_state[_g] == AssetGroupState.UNLOADED) continue;
            if (_best < 0 || _S.g_last[_g] < _S.g_last[_best]) _best = _g;
        }
        if (_best < 0) {
            if (!_S.over_cap) {
                log_warn("asset", "resident lazy art " + string_format(_bytes / 1048576, 1, 1) + " MiB > art.max_resident_mib "
                    + string_format(_S.max_resident_bytes / 1048576, 1, 0) + " but every resident group is referenced - kept");
            }
            _S.over_cap = true;
            return;
        }
        asset__group_unload(_S, _best, "resident cap");
        _bytes = asset__lazy_bytes(_S);
    }
    _S.over_cap = false;
}

/// @function asset_update()
/// @description Once per Step (obj_game, after sched_update): game-minute clock for eviction, pending-draw stats,
///              eviction check every 30 Steps. No allocation.
function asset_update() {
    var _S = global.__asset;
    // Step 12: the scheduler's game clock is the world clock (game minutes; stops while paused, jumps with warps).
    _S.now_min = sched_now(SchedClock.GAME);
    _S.tick += 1;
    _S.pending_acc += _S.pending_frame;
    _S.pending_frame = 0;
    if (_S.tick mod 60 == 0) {
        _S.pending_per_s = _S.pending_acc;
        _S.pending_acc = 0;
    }
    if (_S.tick mod 30 == 0) asset__evict(_S);
}

/// @function asset_pending()
/// @returns {Real} Draws of not-yet-loaded (pending) frames during the last second
function asset_pending() {
    return global.__asset.pending_per_s;
}

// =====================================================================================
// Reload
// =====================================================================================

/// @function asset_reload()
/// @description `reload art`: re-reads index.json and every manifest, deletes the old pages, loads preload groups
///              and the lazy groups that were resident, keeps reference counts and active variants. Handles stay
///              valid. Emits asset_reloaded per set. Reads the run copy of datafiles (see docs/systems/art.md).
/// @returns {Struct} {sets, frames, anims, pages, failed_pages, missing_keys, ms}
function asset_reload() {
    return asset__reload_in(global.__asset);
}

/// @function asset_reload_count()
/// @description Step 14: how many `reload art` runs finished this session (0 before the first). Listeners of the
///              per-set event asset_reloaded compare it to react once per reload instead of once per set.
/// @returns {Real}
function asset_reload_count() {
    return global.__asset.reloads;
}

function asset__reload_in(_S) {
    var _t0 = get_timer();
    var _refs = {};
    var _resident = {};
    for (var _g = 0; _g < array_length(_S.g_name); _g++) {
        _refs[$ _S.g_name[_g]] = _S.g_refs[_g];
        if (!_S.g_preload[_g] && _S.g_state[_g] != AssetGroupState.UNLOADED) _resident[$ _S.g_name[_g]] = true;
    }
    asset__free_all_pages(_S);
    if (_S.job_id >= 0) {
        sched_job_cancel(_S.job_id);
        _S.job_id = -1;
    }
    asset__load_all(_S, _refs, _resident);
    _S.reloads += 1;
    var _st = asset__stats(_S);
    _st.ms = (get_timer() - _t0) / 1000;
    _S.last_reload_ms = _st.ms;
    for (var _i = 0; _i < array_length(_S.set_names); _i++) {
        var _nm = _S.set_names[_i];
        var _inf = _S.set_info[$ _nm];
        var _pl = evt_scratch();
        _pl.set = _nm;
        _pl.ms = _st.ms;
        _pl.frames = _inf.frames;
        _pl.missing = _inf.failed_pages;
        evt_emit("asset_reloaded", _pl);
    }
    log_info("asset", "reload art: " + string(_st.sets) + " sets, " + string(_st.frames) + " frames, " + string(_st.pages_loaded)
        + "/" + string(_st.pages) + " pages, " + string(_st.failed_pages) + " failed, " + string_format(_st.ms, 1, 1) + " ms");
    return _st;
}

/// Totals (allocates: console / overlay / logs only).
function asset__stats(_S) {
    var _st = { sets: array_length(_S.set_names), frames: array_length(_S.r_key), anims: 0, pages: array_length(_S.p_file),
                pages_loaded: 0, failed_pages: 0, preload_bytes: 0, lazy_bytes: 0, missing_keys: 0, ms: 0, groups: array_length(_S.g_name),
                groups_ready: 0 };
    _st.anims = array_length(variable_struct_get_names(_S.anim_def));
    for (var _p = 0; _p < _st.pages; _p++) {
        if (_S.p_loaded[_p]) {
            _st.pages_loaded += 1;
            if (_S.g_preload[_S.p_group[_p]]) _st.preload_bytes += _S.p_bytes[_p]; else _st.lazy_bytes += _S.p_bytes[_p];
        }
        if (_S.p_failed[_p]) _st.failed_pages += 1;
    }
    for (var _h = 0; _h < _S.h_count; _h++) if (_S.h_rec[_h] < 0) _st.missing_keys += 1;
    for (var _g = 0; _g < _st.groups; _g++) if (_S.g_state[_g] == AssetGroupState.READY) _st.groups_ready += 1;
    return _st;
}

/// Overlay section (4 Hz, DEBUG): resident MiB (preload / lazy / cap), queue, pending draws per second.
function asset__overlay_lines(_L, _C) {
    if (!variable_global_exists("__asset") || global.__asset == undefined) return;
    var _S = global.__asset;
    var _st = asset__stats(_S);
    array_push(_L, "art: preload " + string_format(_st.preload_bytes / 1048576, 1, 2) + " MiB | lazy "
        + string_format(_st.lazy_bytes / 1048576, 1, 2) + " / cap " + string_format(_S.max_resident_bytes / 1048576, 1, 0)
        + " MiB | groups " + string(_st.groups_ready) + "/" + string(_st.groups) + " ready");
    array_push(_C, _S.over_cap ? c_red : c_white);
    array_push(_L, "art: queue " + string(array_length(_S.queue)) + " pages | pending " + string(_S.pending_per_s)
        + "/s | missing keys " + string(_st.missing_keys) + " | slow loads " + string(_S.over_budget_loads)
        + " (last " + string_format(_S.last_load_ms, 1, 2) + " ms)");
    array_push(_C, (_st.failed_pages > 0) ? c_orange : c_white);
}

// =====================================================================================
// Console commands (registered from asset_init)
// =====================================================================================

/// @function asset_register_commands()
/// @description reload art, art list, art groups, art request, art release, art unload_after, art test, art variant.
function asset_register_commands() {
    con_register("reload art", "re-read art manifests, delete old pages, load new ones (counts + ms)", asset__cmd_reload);
    con_register("art list", "art sets: pages, frames, animations, missing keys", asset__cmd_list);
    con_register("art groups", "art groups: pages, MiB, state, refs, last used", asset__cmd_groups);
    con_register("art request", "add a reference to an art group (lazy groups load)", asset__cmd_request,
        [{ name: "group", type: "string" }]);
    con_register("art release", "drop a reference to an art group", asset__cmd_release,
        [{ name: "group", type: "string" }]);
    con_register("art unload_after", "dev override: unused game minutes before a lazy group unloads", asset__cmd_unload_after,
        [{ name: "minutes", type: "float" }]);
    con_register("art variant", "show variant groups, or set one: art variant season winter", asset__cmd_variant,
        [{ name: "group", type: "string", optional: true, def: "" }, { name: "variant", type: "string", optional: true, def: "" }]);
    con_register("art test", "enter or leave the ART_TEST scene (art test on|off)", asset__cmd_test,
        [{ name: "on", type: "bool", optional: true, def: undefined }]);
}

function asset__cmd_reload(_a) {
    var _spr0 = dev_count_alive(DevRes.SPRITE);
    var _st = asset_reload();
    var _msg = "reload art: " + string(_st.sets) + " sets, " + string(_st.frames) + " frames, " + string(_st.anims) + " anims, "
        + string(_st.pages_loaded) + "/" + string(_st.pages) + " pages loaded, " + string(_st.failed_pages) + " failed, "
        + string_format(_st.ms, 1, 1) + " ms | sprites " + string(_spr0) + " -> " + string(dev_count_alive(DevRes.SPRITE));
    if (_st.failed_pages > 0) con_warn(_msg); else con_ok(_msg);
    con_print("read from " + data_path("art/") + " (the run copy; F5 copies the project's datafiles/ again)", ConLine.DBG);
}

function asset__cmd_list(_a) {
    var _S = global.__asset;
    var _n = array_length(_S.set_names);
    if (_n == 0) { con_warn("no art sets loaded (datafiles/art/index.json missing? python tools/art/build.py)"); return; }
    for (var _i = 0; _i < _n; _i++) {
        var _nm = _S.set_names[_i];
        var _inf = _S.set_info[$ _nm];
        var _line = _nm + ": group " + _inf.group + (_inf.preload ? " (preload)" : " (lazy)") + ", " + string(_inf.pages) + " pages, "
            + string(_inf.frames) + " frames, " + string(_inf.anims) + " animations, " + string(_inf.failed_pages) + " pages missing, "
            + string(_inf.errors) + " errors";
        if (_inf.failed_pages > 0 || _inf.errors > 0) con_warn(_line); else con_print(_line);
    }
    var _miss = [];
    for (var _h = 0; _h < _S.h_count; _h++) if (_S.h_rec[_h] < 0) array_push(_miss, _S.h_key[_h] + (_S.h_var[_h] == "" ? "" : "@" + _S.h_var[_h]));
    con_print("missing keys requested: " + string(array_length(_miss)) + (array_length(_miss) > 0 ? " (" + util_str_join(_miss, ", ") + ")" : ""),
        array_length(_miss) > 0 ? ConLine.WARN : ConLine.INFO);
}

function asset__cmd_groups(_a) {
    var _S = global.__asset;
    var _names = ["unloaded", "loading", "ready"];
    for (var _g = 0; _g < array_length(_S.g_name); _g++) {
        var _b = 0;
        var _loaded = 0;
        var _pages = _S.g_pages[_g];
        for (var _i = 0; _i < array_length(_pages); _i++) {
            _b += _S.p_bytes[_pages[_i]];
            if (_S.p_loaded[_pages[_i]]) _loaded += 1;
        }
        con_print(_S.g_name[_g] + ": " + string(_loaded) + "/" + string(array_length(_pages)) + " pages, "
            + string_format(_b / 1048576, 1, 2) + " MiB, " + _names[_S.g_state[_g]] + (_S.g_preload[_g] ? " (preload)" : " (lazy)")
            + ", refs " + string(_S.g_refs[_g]) + ", last used " + string_format(_S.now_min - _S.g_last[_g], 1, 1) + " game min ago");
    }
    con_print("unload after " + string(_S.unload_after_min) + " game min, cap " + string_format(_S.max_resident_bytes / 1048576, 1, 0)
        + " MiB, queue " + string(array_length(_S.queue)), ConLine.DBG);
}

function asset__cmd_request(_a) {
    if (!asset_group_request(_a.group)) { con_error("art request: unknown group '" + _a.group + "' (art groups)"); return; }
    con_ok("art request " + _a.group + ": refs " + string(asset_group_refs(_a.group)) + (asset_group_ready(_a.group) ? ", ready" : ", loading"));
}

function asset__cmd_release(_a) {
    if (!asset_group_release(_a.group)) { con_error("art release: unknown group or no references: '" + _a.group + "'"); return; }
    con_ok("art release " + _a.group + ": refs " + string(asset_group_refs(_a.group)));
}

function asset__cmd_unload_after(_a) {
    var _S = global.__asset;
    var _old = _S.unload_after_min;
    _S.unload_after_min = max(0, _a.minutes);
    con_ok("art unload_after " + string(_old) + " -> " + string(_S.unload_after_min) + " game min (dev override until restart)");
}

function asset__cmd_variant(_a) {
    var _S = global.__asset;
    if (_a.group == "") {
        var _vg = variable_struct_get_names(_S.vg_variants);
        array_sort(_vg, true);
        if (array_length(_vg) == 0) { con_print("no variant groups"); return; }
        for (var _i = 0; _i < array_length(_vg); _i++) {
            con_print(_vg[_i] + ": " + asset_get_variant(_vg[_i]) + " (of " + util_str_join(asset_variants(_vg[_i]), ", ") + ")");
        }
        return;
    }
    if (_a.variant == "") { con_print(_a.group + ": " + asset_get_variant(_a.group)); return; }
    var _old = asset_get_variant(_a.group);
    if (asset_set_variant(_a.group, _a.variant)) con_ok("variant " + _a.group + ": " + _old + " -> " + _a.variant);
    else if (_old == _a.variant) con_print("variant " + _a.group + " already " + _old);
    else con_error("art variant: unknown variant '" + _a.variant + "' of '" + _a.group + "'");
}

function asset__cmd_test(_a) {
    if (!instance_exists(obj_game)) { con_error("art test: obj_game missing"); return; }
    var _in = (obj_game.state == GameState.ART_TEST);
    var _on = (_a.on == undefined) ? !_in : _a.on;
    if (_on == _in) { con_print("art test already " + (_in ? "on" : "off")); return; }
    with (obj_game) state_change(_on ? GameState.ART_TEST : GameState.MENU);
    con_ok("art test " + (_on ? "on" : "off (state MENU)"));
}
