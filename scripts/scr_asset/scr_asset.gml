// scr_asset (IDE folder Assets) — runtime art: index + manifests -> atlas pages (sprite_add) -> stable integer
// frame handles, variants, draw helpers, anchors, tint. Owner: Step 05.
// Docs: docs/systems/art.md (runtime), docs/schemas/art_manifest.md (files), docs/ART_BIBLE.md (art rules).
// Groups / lazy loading / eviction / reload / console: scr_asset_groups. Animation player: scr_asset_anim.
//
// Indirection (why handles never break): key -> handle (stable for the whole session) -> record (rebuilt by every
// reload) -> page (sprite loaded / pending / failed). Reloads, variant switches and group unloads only re-point
// handle -> record or change page state; callers keep their integer handles.
// Dependency rule: may call util_, log_, assert_, evt_, sched_ (job queue), data_ (JSON loader), dev_ (counters),
// con_ (commands), render_ (pixel sprite for the placeholder).

#macro ASSET_INDEX_FILE   "art/index.json"
#macro ASSET_PH_SIZE      16            // placeholder sprite size (magenta/black checker)
#macro ASSET_EPS          0.000001

/// Load state of a group. Append only.
enum AssetGroupState { UNLOADED, LOADING, READY }

/// @function asset_init(max_resident_mib, load_ms, unload_after_min)
/// @description Boot: creates the module state, the placeholder sprite, the loader job callable, reads
///              datafiles/art/index.json + every manifest, loads the pages of preload groups (synchronously),
///              registers console commands and the overlay section. Never throws; missing art = placeholders.
function asset_init(_max_resident_mib, _load_ms, _unload_after_min) {
    global.__asset = asset__state_create({ load: asset__real_load, free: asset__real_free, fake: false });
    var _S = global.__asset;
    _S.max_resident_bytes = max(1, _max_resident_mib) * 1048576;
    _S.load_ms = max(0.1, _load_ms);
    _S.unload_after_min = max(0, _unload_after_min);
    _S.use_jobs = true;
    _S.placeholder = asset__placeholder_create();
    sched_register("asset_load", asset__load_job);
    sched_set_transient_owner("asset", true);   // Step 06: art loading is runtime state, never saved or replaced by a load
    var _t0 = get_timer();
    asset__load_all(_S, {}, {});
    var _st = asset__stats(_S);
    log_info("asset", "init: " + string(_st.sets) + " sets, " + string(_st.frames) + " frames, " + string(_st.anims)
        + " animations, " + string(_st.pages_loaded) + "/" + string(_st.pages) + " pages loaded, preload "
        + string_format(_st.preload_bytes / 1048576, 1, 2) + " MiB (" + string_format((get_timer() - _t0) / 1000, 1, 1) + " ms)");
    asset_register_commands();
    dev_overlay_add_section("asset", asset__overlay_lines);
}

/// @function asset_shutdown()
/// @description Frees every page sprite and the placeholder (obj_game Clean Up).
function asset_shutdown() {
    if (!variable_global_exists("__asset") || global.__asset == undefined) return;
    var _S = global.__asset;
    asset__free_all_pages(_S);
    if (_S.job_id >= 0) sched_job_cancel(_S.job_id);
    _S.job_id = -1;
    if (_S.placeholder != -1 && sprite_exists(_S.placeholder)) {
        sprite_delete(_S.placeholder);
        dev_count_destroy(DevRes.SPRITE, ASSET_PH_SIZE * ASSET_PH_SIZE * 4);
    }
    _S.placeholder = -1;
    log_info("asset", "shutdown");
}

/// Fresh module state. `loader` = {load(path, bytes) -> sprite or -1, free(sprite, bytes), fake}. Selftests build
/// their own state with a fake loader and in-memory manifests (`fake_index`, `fake_docs`).
function asset__state_create(_loader) {
    return {
        loader: _loader,
        gen: get_timer(),               // Step 15 (asset_draw_gen): bumped on page load / free and handle rebinds; starts at
                                        // the clock so a new state (selftests swap states) never repeats an old value
        fake_index: undefined, fake_docs: undefined,
        use_jobs: false, job_id: -1,
        max_resident_bytes: 256 * 1048576, load_ms: 4, unload_after_min: 10,
        placeholder: -1,
        // sets (rebuilt by reload)
        set_names: [], set_info: {},
        // groups (rebuilt by reload; refs carried over by name)
        g_index: {}, g_name: [], g_preload: [], g_pages: [], g_refs: [], g_state: [], g_last: [], g_req_t: [],
        // pages
        p_file: [], p_w: [], p_h: [], p_group: [], p_set: [], p_sprite: [], p_loaded: [], p_failed: [], p_bytes: [],
        // frame records
        r_key: [], r_page: [], r_x: [], r_y: [], r_w: [], r_h: [], r_oxr: [], r_oy: [], r_flip: [], r_anch: [], r_tint: [],
        r_index: {},                    // "key" (no variant) or "key@variant" -> record
        key_vg: {},                     // key -> its variant group
        vg_variants: {},                // variant group -> [variant names] (first = default)
        vg_active: {},                  // variant group -> active variant (kept across reloads)
        anim_def: {},                   // anim key -> manifest row
        // frame handles (stable for the session)
        h_index: {}, h_key: [], h_var: [], h_rec: [], h_logged: [], h_count: 0,
        // animation handles (stable)
        a_index: {}, a_key: [], a_frames: [], a_fps: [], a_loop: [], a_ev: [], a_ok: [], a_count: 0,
        // loader + stats
        queue: [], now_min: 0, tick: 0,
        pending_frame: 0, pending_acc: 0, pending_per_s: 0,
        loads: 0, over_budget_loads: 0, last_load_ms: 0, over_cap: false, errors: 0,
        reloads: 0, last_reload_ms: 0
    };
}

// =====================================================================================
// Loader (real) + placeholder
// =====================================================================================

/// Real loader: sprite_add with smoothing off; counted as DevRes.SPRITE with the page's w*h*4 bytes.
function asset__real_load(_path, _bytes) {
    if (!file_exists(_path)) return -1;
    var _spr = -1;
    try {
        _spr = sprite_add(_path, 1, false, false, 0, 0);
    } catch (_ex) {
        log_error("asset", "sprite_add threw for " + _path + ": " + log_exception_text(_ex));
        return -1;
    }
    if (_spr == -1 || !sprite_exists(_spr)) return -1;
    dev_count_create(DevRes.SPRITE, _bytes);
    return _spr;
}

/// Real loader: frees a page sprite.
function asset__real_free(_spr, _bytes) {
    if (sprite_exists(_spr)) {
        sprite_delete(_spr);
        dev_count_destroy(DevRes.SPRITE, _bytes);
    }
}

/// 16x16 magenta/black checker (4x4 cells), drawn with the render pixel sprite onto a temporary surface.
function asset__placeholder_create() {
    var _surf = surface_create(ASSET_PH_SIZE, ASSET_PH_SIZE);
    if (!surface_exists(_surf)) return -1;
    dev_count_create(DevRes.SURFACE, ASSET_PH_SIZE * ASSET_PH_SIZE * 4);
    surface_set_target(_surf);
    draw_clear_alpha(c_black, 1);
    for (var _cy = 0; _cy < 4; _cy++) {
        for (var _cx = 0; _cx < 4; _cx++) {
            if ((_cx + _cy) mod 2 == 0) render_rect(_cx * 4, _cy * 4, 4, 4, c_fuchsia, 1);
        }
    }
    surface_reset_target();
    var _spr = sprite_create_from_surface(_surf, 0, 0, ASSET_PH_SIZE, ASSET_PH_SIZE, false, false, 0, 0);
    surface_free(_surf);
    dev_count_destroy(DevRes.SURFACE, ASSET_PH_SIZE * ASSET_PH_SIZE * 4);
    if (_spr == -1 || !sprite_exists(_spr)) {
        log_warn("asset", "placeholder sprite could not be created");
        return -1;
    }
    dev_count_create(DevRes.SPRITE, ASSET_PH_SIZE * ASSET_PH_SIZE * 4);
    return _spr;
}

// =====================================================================================
// Manifest validation (pure; shared by ingest and the selftests)
// =====================================================================================

/// True if v is a whole number.
function asset__is_int(_v) {
    return is_numeric(_v) && (_v == floor(_v));
}

/// "" if the key is category/name/anim_dir (lowercase, digits, _), else a message.
function asset__key_error(_key) {
    if (!is_string(_key) || _key == "") return "key must be a non-empty string";
    var _parts = string_split(_key, "/");
    if (array_length(_parts) != 3) return "key '" + _key + "' must be category/name/anim_dir";
    for (var _i = 0; _i < 3; _i++) {
        var _p = _parts[_i];
        if (_p == "") return "key '" + _key + "' has an empty segment";
        for (var _c = 1; _c <= string_length(_p); _c++) {
            var _ch = ord(string_char_at(_p, _c));
            if (!((_ch >= 97 && _ch <= 122) || (_ch >= 48 && _ch <= 57) || _ch == 95))      // a-z 0-9 _
                return "key '" + _key + "' may only use a-z, 0-9 and _";
        }
    }
    return "";
}

/// Validates one frame row against the manifest's pages. Returns "" or an error message.
function asset__frame_row_error(_row, _pages, _vgroups, _tint_slots) {
    if (!is_struct(_row)) return "frame row is not an object";
    var _ke = asset__key_error(_row[$ "key"]);
    if (_ke != "") return _ke;
    var _fields = ["page", "x", "y", "w", "h", "ox", "oy"];
    for (var _i = 0; _i < array_length(_fields); _i++) {
        if (!asset__is_int(_row[$ _fields[_i]])) return "'" + _fields[_i] + "' must be an integer";
    }
    var _pg = _row.page;
    if (_pg < 0 || _pg >= array_length(_pages)) return "page " + string(_pg) + " does not exist";
    var _P = _pages[_pg];
    if (_row.w < 1 || _row.h < 1 || _row.x < 0 || _row.y < 0 || _row.x + _row.w > _P.w || _row.y + _row.h > _P.h)
        return "rect outside page " + string(_pg);
    if (_row.ox < 0 || _row.ox > _row.w || _row.oy < 0 || _row.oy > _row.h) return "origin outside the frame";
    var _flip = data_get(_row, "flip", false);
    if (!is_bool(_flip)) return "'flip' must be true or false";
    if (_flip && !is_string(_row[$ "mirror_of"])) return "flip frame without mirror_of";
    var _vg = _row[$ "variant_group"];
    var _var = _row[$ "variant"];
    if ((_vg == undefined) != (_var == undefined)) return "variant_group and variant must be given together";
    if (_vg != undefined) {
        var _list = is_struct(_vgroups) ? _vgroups[$ _vg] : undefined;
        if (!is_array(_list) || array_get_index(_list, _var) < 0) return "variant '" + string(_var) + "' not in variant_groups";
    }
    var _tint = _row[$ "tint"];
    if (_tint != undefined && (!is_array(_tint_slots) || array_get_index(_tint_slots, _tint) < 0))
        return "tint slot '" + string(_tint) + "' is not declared";
    var _an = _row[$ "anchors"];
    if (_an != undefined) {
        if (!is_struct(_an)) return "'anchors' must be an object";
        var _names = variable_struct_get_names(_an);
        for (var _a = 0; _a < array_length(_names); _a++) {
            var _v = _an[$ _names[_a]];
            if (!is_array(_v) || array_length(_v) != 2 || !asset__is_int(_v[0]) || !asset__is_int(_v[1]))
                return "anchor '" + _names[_a] + "' must be [dx, dy]";
            var _ax = _row.ox + _v[0];
            var _ay = _row.oy + _v[1];
            if (_ax < 0 || _ax > _row.w || _ay < 0 || _ay > _row.h) return "anchor '" + _names[_a] + "' outside the frame";
        }
    }
    return "";
}

/// Validates one animation row against the set of frame keys (struct key -> true). Returns "" or a message.
function asset__anim_row_error(_row, _keys) {
    if (!is_struct(_row)) return "animation row is not an object";
    var _ke = asset__key_error(_row[$ "key"]);
    if (_ke != "") return _ke;
    var _frs = _row[$ "frames"];
    if (!is_array(_frs) || array_length(_frs) == 0) return "'frames' must be a non-empty list";
    for (var _i = 0; _i < array_length(_frs); _i++) {
        if (!is_string(_frs[_i]) || !variable_struct_exists(_keys, _frs[_i])) return "frame '" + string(_frs[_i]) + "' does not exist";
    }
    var _fps = _row[$ "fps"];
    if (!is_numeric(_fps) || _fps <= 0 || _fps > 60) return "fps must be in (0, 60]";
    if (!is_bool(_row[$ "loop"])) return "'loop' must be true or false";
    var _n = array_length(_frs);
    var _hits = data_get(_row, "hit_frames", []);
    if (!is_array(_hits)) return "'hit_frames' must be a list";
    for (var _h = 0; _h < array_length(_hits); _h++) {
        if (!asset__is_int(_hits[_h]) || _hits[_h] < 0 || _hits[_h] >= _n) return "hit frame " + string(_hits[_h]) + " out of range";
    }
    var _evs = data_get(_row, "events", []);
    if (!is_array(_evs)) return "'events' must be a list";
    for (var _e = 0; _e < array_length(_evs); _e++) {
        var _ev = _evs[_e];
        if (!is_struct(_ev) || !is_string(_ev[$ "name"]) || !asset__is_int(_ev[$ "frame"]) || _ev.frame < 0 || _ev.frame >= _n)
            return "event " + string(_e) + " needs a frame in range and a name";
    }
    return "";
}

/// @function asset_manifest_validate(doc)
/// @description Full validation of a parsed manifest (no files touched). Used by the selftests and ingest.
/// @param {Struct} _doc Parsed <set>_manifest.json
/// @returns {Array<String>} Error lines "key :: message" (empty = valid)
function asset_manifest_validate(_doc) {
    var _errs = [];
    if (!is_struct(_doc)) return ["- :: manifest root must be an object"];
    if (data_get(_doc, "schema", "") != "art_manifest") array_push(_errs, "- :: schema must be 'art_manifest'");
    if (data_get(_doc, "version", -1) != 1) array_push(_errs, "- :: unsupported version (expected 1)");
    var _pages = data_get(_doc, "pages", undefined);
    if (!is_array(_pages) || array_length(_pages) == 0) {
        array_push(_errs, "- :: 'pages' must be a non-empty list");
        return _errs;
    }
    for (var _p = 0; _p < array_length(_pages); _p++) {
        var _P = _pages[_p];
        if (!is_struct(_P) || !is_string(_P[$ "file"]) || !asset__is_int(_P[$ "w"]) || !asset__is_int(_P[$ "h"])
            || _P.w < 1 || _P.h < 1 || _P.w > 2048 || _P.h > 2048) {
            array_push(_errs, "page " + string(_p) + " :: needs file and w, h in 1..2048");
            return _errs;
        }
    }
    var _vg = data_get(_doc, "variant_groups", {});
    var _ts = data_get(_doc, "tint_slots", []);
    var _frames = data_get(_doc, "frames", []);
    var _seen = {};
    var _keys = {};
    var _rows = {};
    if (!is_array(_frames)) { array_push(_errs, "- :: 'frames' must be a list"); _frames = []; }
    for (var _i = 0; _i < array_length(_frames); _i++) {
        var _r = _frames[_i];
        var _e = asset__frame_row_error(_r, _pages, _vg, _ts);
        var _k = is_struct(_r) ? string(_r[$ "key"]) : "?";
        if (_e != "") { array_push(_errs, _k + " :: " + _e); continue; }
        var _sk = (_r[$ "variant"] == undefined) ? _k : (_k + "@" + _r.variant);
        if (variable_struct_exists(_seen, _sk)) { array_push(_errs, _sk + " :: duplicate key"); continue; }
        _seen[$ _sk] = true;
        _keys[$ _k] = true;
        _rows[$ _sk] = _r;
    }
    // mirror sources must exist (same variant), not be mirrored themselves, and share the rect
    var _names = variable_struct_get_names(_rows);
    array_sort(_names, true);
    for (var _j = 0; _j < array_length(_names); _j++) {
        var _m = _rows[$ _names[_j]];
        if (!data_get(_m, "flip", false)) continue;
        var _src_k = (_m[$ "variant"] == undefined) ? _m.mirror_of : (_m.mirror_of + "@" + _m.variant);
        var _src = _rows[$ _src_k];
        if (_src == undefined) array_push(_errs, _names[_j] + " :: mirror_of '" + _m.mirror_of + "' does not exist");
        else if (data_get(_src, "flip", false)) array_push(_errs, _names[_j] + " :: mirror_of points at a mirrored frame");
        else if (_src.page != _m.page || _src.x != _m.x || _src.y != _m.y || _src.w != _m.w || _src.h != _m.h)
            array_push(_errs, _names[_j] + " :: mirror frame rect differs from its source");
    }
    var _anims = data_get(_doc, "animations", []);
    if (!is_array(_anims)) { array_push(_errs, "- :: 'animations' must be a list"); _anims = []; }
    var _aseen = {};
    for (var _a = 0; _a < array_length(_anims); _a++) {
        var _ar = _anims[_a];
        var _ae = asset__anim_row_error(_ar, _keys);
        var _ak = is_struct(_ar) ? string(_ar[$ "key"]) : "?";
        if (_ae != "") { array_push(_errs, "anim " + _ak + " :: " + _ae); continue; }
        if (variable_struct_exists(_aseen, _ak)) array_push(_errs, "anim " + _ak + " :: duplicate animation key");
        _aseen[$ _ak] = true;
    }
    return _errs;
}

// =====================================================================================
// Ingest (index + manifests -> groups, pages, records, animation defs)
// =====================================================================================

/// Clears sets, groups, pages, records and animation definitions (handles and active variants are kept).
function asset__tables_reset(_S) {
    _S.set_names = []; _S.set_info = {};
    _S.g_index = {}; _S.g_name = []; _S.g_preload = []; _S.g_pages = []; _S.g_refs = []; _S.g_state = []; _S.g_last = []; _S.g_req_t = [];
    _S.p_file = []; _S.p_w = []; _S.p_h = []; _S.p_group = []; _S.p_set = []; _S.p_sprite = []; _S.p_loaded = []; _S.p_failed = []; _S.p_bytes = [];
    _S.r_key = []; _S.r_page = []; _S.r_x = []; _S.r_y = []; _S.r_w = []; _S.r_h = []; _S.r_oxr = []; _S.r_oy = []; _S.r_flip = []; _S.r_anch = []; _S.r_tint = [];
    _S.r_index = {}; _S.key_vg = {}; _S.vg_variants = {}; _S.anim_def = {};
    _S.queue = [];
}

/// Reads a JSON file (or the selftest's in-memory copy).
function asset__read_json(_S, _rel) {
    if (_S.fake_docs != undefined) return _S.fake_docs[$ _rel];
    return data_load_json(_rel);
}

/// Group id for a name (created on first use).
function asset__group_get(_S, _name, _preload) {
    var _g = _S.g_index[$ _name];
    if (_g != undefined) return _g;
    _g = array_length(_S.g_name);
    _S.g_index[$ _name] = _g;
    array_push(_S.g_name, _name);
    array_push(_S.g_preload, _preload);
    array_push(_S.g_pages, []);
    array_push(_S.g_refs, 0);
    array_push(_S.g_state, AssetGroupState.UNLOADED);
    array_push(_S.g_last, _S.now_min);
    array_push(_S.g_req_t, 0);
    return _g;
}

/// Reads the index and every manifest into the tables. Logs problems; never throws.
function asset__ingest_all(_S) {
    var _index = (_S.fake_index != undefined) ? _S.fake_index : data_load_json(ASSET_INDEX_FILE);
    if (!is_struct(_index) || data_get(_index, "schema", "") != "art_index") {
        log_warn("asset", ASSET_INDEX_FILE + " missing or invalid - no art (every key draws the placeholder). Build: python tools/art/build.py");
        _S.errors += 1;
        return;
    }
    var _sets = data_get(_index, "sets", []);
    if (!is_array(_sets)) _sets = [];
    for (var _i = 0; _i < array_length(_sets); _i++) {
        var _e = _sets[_i];
        if (!is_struct(_e) || !is_string(_e[$ "set"]) || !is_string(_e[$ "manifest"])) {
            log_error("asset", ASSET_INDEX_FILE + " :: entry " + string(_i) + " :: needs set and manifest");
            _S.errors += 1;
            continue;
        }
        asset__ingest_manifest(_S, _e);
    }
}

/// Adds one manifest (index entry e) to the tables. Invalid rows are skipped with an ERROR line each.
function asset__ingest_manifest(_S, _e) {
    var _rel = _e.manifest;
    var _set = _e.set;
    var _info = { manifest: _rel, group: data_get(_e, "group", _set), preload: data_get(_e, "preload", true),
                  frames: 0, anims: 0, pages: 0, failed_pages: 0, errors: 0 };
    if (variable_struct_exists(_S.set_info, _set)) {
        log_error("asset", ASSET_INDEX_FILE + " :: " + _set + " :: set listed twice - second entry ignored");
        _S.errors += 1;
        return;
    }
    array_push(_S.set_names, _set);
    _S.set_info[$ _set] = _info;
    var _doc = asset__read_json(_S, _rel);
    if (!is_struct(_doc) || data_get(_doc, "schema", "") != "art_manifest" || data_get(_doc, "version", -1) != 1) {
        log_error("asset", _rel + " :: - :: - :: missing, invalid or not an art_manifest v1 - set skipped");
        _info.errors += 1;
        _S.errors += 1;
        return;
    }
    var _g = asset__group_get(_S, _info.group, _info.preload);
    if (_S.g_preload[_g] != _info.preload) log_warn("asset", _rel + " :: group '" + _info.group + "' is both preload and lazy - first set wins");
    // pages
    var _pages = data_get(_doc, "pages", []);
    var _page_ids = [];
    if (!is_array(_pages)) _pages = [];
    for (var _p = 0; _p < array_length(_pages); _p++) {
        var _P = _pages[_p];
        if (!is_struct(_P) || !is_string(_P[$ "file"]) || !asset__is_int(_P[$ "w"]) || !asset__is_int(_P[$ "h"])) {
            log_error("asset", _rel + " :: page " + string(_p) + " :: needs file, w, h - set skipped");
            _info.errors += 1;
            _S.errors += 1;
            return;
        }
        var _pid = array_length(_S.p_file);
        array_push(_S.p_file, _P.file); array_push(_S.p_w, _P.w); array_push(_S.p_h, _P.h);
        array_push(_S.p_group, _g); array_push(_S.p_set, _set); array_push(_S.p_sprite, -1);
        array_push(_S.p_loaded, false); array_push(_S.p_failed, false); array_push(_S.p_bytes, _P.w * _P.h * 4);
        array_push(_S.g_pages[_g], _pid);
        array_push(_page_ids, _pid);
    }
    _info.pages = array_length(_page_ids);
    // variant groups (first listed = default; an active choice survives reloads)
    var _vgs = data_get(_doc, "variant_groups", {});
    if (is_struct(_vgs)) {
        var _vn = variable_struct_get_names(_vgs);
        array_sort(_vn, true);
        for (var _v = 0; _v < array_length(_vn); _v++) {
            var _list = _vgs[$ _vn[_v]];
            if (!is_array(_list) || array_length(_list) == 0) continue;
            if (!variable_struct_exists(_S.vg_variants, _vn[_v])) _S.vg_variants[$ _vn[_v]] = _list;
            if (!variable_struct_exists(_S.vg_active, _vn[_v])) _S.vg_active[$ _vn[_v]] = _list[0];
        }
    }
    // frames
    var _ts = data_get(_doc, "tint_slots", []);
    var _frames = data_get(_doc, "frames", []);
    if (!is_array(_frames)) _frames = [];
    var _keys = {};
    var _src = {};                                   // "key@variant" -> row, for mirror checks
    for (var _i = 0; _i < array_length(_frames); _i++) {
        var _r = _frames[_i];
        var _err = asset__frame_row_error(_r, _pages, _vgs, _ts);
        var _k = is_struct(_r) ? string(_r[$ "key"]) : "?";
        var _sk = _k;                                // "key" or "key@variant" (declared here: used after the if)
        if (_err == "") {
            if (_r[$ "variant"] != undefined) _sk = _k + "@" + _r.variant;
            if (variable_struct_exists(_S.r_index, _sk)) _err = "duplicate key (already loaded by another set or row)";
            else if (data_get(_r, "flip", false)) {
                var _mk = (_r[$ "variant"] == undefined) ? _r.mirror_of : (_r.mirror_of + "@" + _r.variant);
                var _m = _src[$ _mk];
                if (_m == undefined) {
                    // rows are sorted by key, so a source may come later: look it up in the raw rows
                    for (var _q = 0; _q < array_length(_frames); _q++) {
                        var _cand = _frames[_q];
                        if (is_struct(_cand) && _cand[$ "key"] == _r.mirror_of && _cand[$ "variant"] == _r[$ "variant"]) { _m = _cand; break; }
                    }
                }
                if (_m == undefined) _err = "mirror_of '" + _r.mirror_of + "' does not exist";
                else if (data_get(_m, "flip", false)) _err = "mirror_of points at a mirrored frame";
                else if (_m.page != _r.page || _m.x != _r.x || _m.y != _r.y || _m.w != _r.w || _m.h != _r.h) _err = "mirror frame rect differs from its source";
            }
        }
        if (_err != "") {
            log_error("asset", _rel + " :: " + _k + " :: " + _err + " - frame skipped");
            _info.errors += 1;
            _S.errors += 1;
            continue;
        }
        _src[$ _sk] = _r;
        var _rid = array_length(_S.r_key);
        var _flip = data_get(_r, "flip", false);
        array_push(_S.r_key, _k);
        array_push(_S.r_page, _page_ids[_r.page]);
        array_push(_S.r_x, _r.x); array_push(_S.r_y, _r.y); array_push(_S.r_w, _r.w); array_push(_S.r_h, _r.h);
        array_push(_S.r_oxr, _flip ? (_r.w - _r.ox) : _r.ox);      // origin in atlas-rect coordinates
        array_push(_S.r_oy, _r.oy);
        array_push(_S.r_flip, _flip);
        array_push(_S.r_anch, data_get(_r, "anchors", undefined));
        array_push(_S.r_tint, data_get(_r, "tint", ""));
        _S.r_index[$ _sk] = _rid;
        if (_r[$ "variant_group"] != undefined) _S.key_vg[$ _k] = _r.variant_group;
        _keys[$ _k] = true;
        _info.frames += 1;
    }
    // animation definitions (bound to handles in asset__anims_rebind)
    var _anims = data_get(_doc, "animations", []);
    if (!is_array(_anims)) _anims = [];
    for (var _a = 0; _a < array_length(_anims); _a++) {
        var _ar = _anims[_a];
        var _ae = asset__anim_row_error(_ar, _keys);
        var _ak = is_struct(_ar) ? string(_ar[$ "key"]) : "?";
        if (_ae == "" && variable_struct_exists(_S.anim_def, _ak)) _ae = "duplicate animation key";
        if (_ae != "") {
            log_error("asset", _rel + " :: anim " + _ak + " :: " + _ae + " - animation skipped");
            _info.errors += 1;
            _S.errors += 1;
            continue;
        }
        _S.anim_def[$ _ak] = _ar;
        _info.anims += 1;
    }
}

// =====================================================================================
// Frame handles and variants
// =====================================================================================

/// Record for (key, explicit variant or "" = follow the active variant of the key's group), or -1.
function asset__resolve(_S, _key, _var) {
    var _r;
    if (_var != "") {
        _r = _S.r_index[$ _key + "@" + _var];
        return (_r == undefined) ? -1 : _r;
    }
    var _vg = _S.key_vg[$ _key];
    if (_vg != undefined) {
        _r = _S.r_index[$ _key + "@" + string(_S.vg_active[$ _vg])];
        if (_r == undefined) {
            var _list = _S.vg_variants[$ _vg];
            if (is_array(_list) && array_length(_list) > 0) _r = _S.r_index[$ _key + "@" + _list[0]];
        }
        return (_r == undefined) ? -1 : _r;
    }
    _r = _S.r_index[$ _key];
    return (_r == undefined) ? -1 : _r;
}

/// Handle for a lookup string (created on first use; logs a missing key once).
function asset__frame_in(_S, _key, _var) {
    var _lk = (_var == "") ? _key : (_key + "@" + _var);
    var _h = _S.h_index[$ _lk];
    if (_h != undefined) return _h;
    _h = _S.h_count;
    _S.h_count += 1;
    _S.h_index[$ _lk] = _h;
    array_push(_S.h_key, _key);
    array_push(_S.h_var, _var);
    array_push(_S.h_rec, asset__resolve(_S, _key, _var));
    array_push(_S.h_logged, false);
    if (_S.h_rec[_h] < 0) asset__log_missing(_S, _h);
    return _h;
}

/// One log line per missing handle (reset by every reload).
function asset__log_missing(_S, _h) {
    if (_S.h_logged[_h]) return;
    _S.h_logged[_h] = true;
    var _r = _S.h_rec[_h];
    var _lk = _S.h_key[_h] + (_S.h_var[_h] == "" ? "" : "@" + _S.h_var[_h]);
    if (_r < 0) log_warn("asset", "missing art '" + _lk + "' (no such key) - magenta placeholder");
    else log_warn("asset", "missing art '" + _lk + "' (page " + _S.p_file[_S.r_page[_r]] + " not loaded) - magenta placeholder");
}

/// Re-points every handle after a reload or variant change; clears the logged flags (reload only).
function asset__rebind_handles(_S, _clear_logged) {
    _S.gen += 1;
    for (var _h = 0; _h < _S.h_count; _h++) {
        _S.h_rec[_h] = asset__resolve(_S, _S.h_key[_h], _S.h_var[_h]);
        if (_clear_logged) _S.h_logged[_h] = false;
    }
}

/// @function asset_frame(key)
/// @description Resolves a frame key once to a stable integer handle (O(1) struct lookup). Keep the handle and
///              use it in hot paths. A key that does not exist returns a handle that draws the magenta
///              placeholder (logged once); if a later `reload art` adds the key, the same handle starts working.
///              Variant keys follow the active variant of their group (asset_set_variant).
/// @param {String} _key "category/name/anim_dir"
/// @returns {Real} Frame handle
function asset_frame(_key) {
    return asset__frame_in(global.__asset, _key, "");
}

/// @function asset_frame_variant(key, variant)
/// @description Like asset_frame, but pinned to one variant (ignores the active variant).
/// @returns {Real} Frame handle
function asset_frame_variant(_key, _variant) {
    return asset__frame_in(global.__asset, _key, _variant);
}

/// @function asset_frame_pinned(key, variant)
/// @description Step 12: pinned to `variant` when the key belongs to a variant group that has that variant (e.g. a
///              season tile for "winter"); otherwise the ordinary handle (keys without variants, unknown variant names).
///              Lets a renderer ask "this key in season X" for any key without knowing which keys are seasonal.
/// @returns {Real} Frame handle
function asset_frame_pinned(_key, _variant) {
    var _S = global.__asset;
    var _vg = _S.key_vg[$ _key];
    if (_vg == undefined || _variant == "") return asset__frame_in(_S, _key, "");
    var _list = _S.vg_variants[$ _vg];
    if (!is_array(_list) || array_get_index(_list, _variant) < 0) return asset__frame_in(_S, _key, "");
    return asset__frame_in(_S, _key, _variant);
}

/// @function asset_frame_exists(key)
/// @description True if the key is loaded from a manifest (creates no handle, logs nothing).
/// @returns {Bool}
function asset_frame_exists(_key) {
    var _S = global.__asset;
    return variable_struct_exists(_S.r_index, _key) || variable_struct_exists(_S.key_vg, _key);
}

/// @function asset_keys(prefix)
/// @description Step 30: every frame key that starts with the prefix, sorted (allocates: tools and menus only).
/// @param {String} _prefix e.g. "icons/item/"
/// @returns {Array<String>}
function asset_keys(_prefix) {
    var _S = global.__asset;
    var _seen = {};
    var _out = [];
    for (var _i = 0; _i < array_length(_S.r_key); _i++) {
        var _k = _S.r_key[_i];
        if (string_pos(_prefix, _k) != 1 || variable_struct_exists(_seen, _k)) continue;
        _seen[$ _k] = true;
        array_push(_out, _k);
    }
    array_sort(_out, true);
    return _out;
}

/// @function asset_frame_key(h)
/// @returns {String} The key a handle was created for ("" if the handle is invalid)
function asset_frame_key(_h) {
    var _S = global.__asset;
    return (_h >= 0 && _h < _S.h_count) ? _S.h_key[_h] : "";
}

/// Draw status of a handle: 0 ready, 1 pending (lazy page not loaded yet), 2 missing (placeholder).
function asset__frame_status(_S, _h) {
    if (_h < 0 || _h >= _S.h_count) return 2;
    var _r = _S.h_rec[_h];
    if (_r < 0) return 2;
    var _p = _S.r_page[_r];
    if (_S.p_loaded[_p]) return 0;
    return _S.p_failed[_p] ? 2 : 1;
}

/// @function asset_frame_status(h)
/// @returns {Real} 0 ready, 1 pending (lazy group not loaded yet: draws nothing), 2 missing (draws the placeholder)
function asset_frame_status(_h) {
    return asset__frame_status(global.__asset, _h);
}

/// @function asset_set_variant(group, variant)
/// @description Makes `variant` the active variant of a variant group (e.g. "season", "winter"). Handles stay
///              valid; they re-point to the new variant's frames. Unknown names are refused (WARN).
/// @returns {Bool} True if the variant changed
function asset_set_variant(_group, _variant) {
    var _S = global.__asset;
    var _changed = asset__set_variant_in(_S, _group, _variant);
    if (_changed) {
        // Step 08: renderers that bake art (chunk surfaces) re-bake; handles already point at the new variant.
        var _pl = evt_scratch();
        _pl.group = _group;
        _pl.variant = _variant;
        evt_emit("asset_variant_changed", _pl);
    }
    return _changed;
}

function asset__set_variant_in(_S, _group, _variant) {
    var _list = _S.vg_variants[$ _group];
    if (!is_array(_list) || array_get_index(_list, _variant) < 0) {
        log_warn("asset", "asset_set_variant: unknown variant '" + string(_variant) + "' of group '" + string(_group) + "'");
        return false;
    }
    if (_S.vg_active[$ _group] == _variant) return false;
    _S.vg_active[$ _group] = _variant;
    asset__rebind_handles(_S, false);
    return true;
}

/// @function asset_get_variant(group)
/// @returns {String} Active variant of a variant group ("" if unknown)
function asset_get_variant(_group) {
    var _v = global.__asset.vg_active[$ _group];
    return (_v == undefined) ? "" : _v;
}

/// @function asset_variants(group)
/// @returns {Array<String>} Variants of a group in manifest order (shared array: do not modify), [] if unknown
function asset_variants(_group) {
    var _v = global.__asset.vg_variants[$ _group];
    return is_array(_v) ? _v : [];
}

// =====================================================================================
// Draw helpers, frame size, anchors, tint
// =====================================================================================

/// @function asset_draw_ext(h, x, y, angle, xscale, yscale, colour, alpha)
/// @description Step 23: a frame rotated / stretched around its origin (spell effects, beams). No allocation.
function asset_draw_ext(_h, _x, _y, _ang, _xs, _ys, _col, _alpha) {
    var _S = global.__asset;
    var _r = (_h >= 0 && _h < _S.h_count) ? _S.h_rec[_h] : -1;
    if (_r < 0 || !_S.p_loaded[_S.r_page[_r]]) {
        asset_draw(_h, _x, _y, false, _col, _alpha, 1);          // missing / pending: the usual handling
        return;
    }
    var _p = _S.r_page[_r];
    _S.g_last[_S.p_group[_p]] = _S.now_min;
    var _ox = _S.r_oxr[_r] * _xs, _oy = _S.r_oy[_r] * _ys;
    var _c = dcos(_ang), _s = dsin(_ang);
    draw_sprite_general(_S.p_sprite[_p], 0, _S.r_x[_r], _S.r_y[_r], _S.r_w[_r], _S.r_h[_r],
        _x - _ox * _c - _oy * _s, _y + _ox * _s - _oy * _c, _xs, _ys, _ang, _col, _col, _col, _col, _alpha);
}

/// @function asset_draw(h, x, y, [flip], [colour], [alpha], [scale])
/// @description Draws a frame with its origin at (x, y) (rounded to whole pixels). flip = mirror around the
///              origin (left = mirrored right). colour multiplies the pixels (tint: white = full colour).
///              One draw call. Missing -> magenta placeholder (logged once); pending lazy page -> nothing.
///              Draw events only; allocates nothing.
function asset_draw(_h, _x, _y, _flip = false, _col = c_white, _alpha = 1, _scale = 1) {
    var _S = global.__asset;
    if (_h < 0 || _h >= _S.h_count) { asset__draw_placeholder(_S, -1, _x, _y, _scale, _alpha); return; }
    var _r = _S.h_rec[_h];
    if (_r < 0) {
        if (!_S.h_logged[_h]) asset__log_missing(_S, _h);
        asset__draw_placeholder(_S, -1, _x, _y, _scale, _alpha);
        return;
    }
    var _p = _S.r_page[_r];
    if (!_S.p_loaded[_p]) {
        if (_S.p_failed[_p]) {
            if (!_S.h_logged[_h]) asset__log_missing(_S, _h);
            asset__draw_placeholder(_S, _r, _x, _y, _scale, _alpha);
        } else {
            _S.pending_frame += 1;                  // lazy group not loaded yet: draw nothing, log nothing
        }
        return;
    }
    _S.g_last[_S.p_group[_p]] = _S.now_min;
    var _xx = floor(_x + 0.5);
    var _yy = floor(_y + 0.5) - _S.r_oy[_r] * _scale;
    if (_S.r_flip[_r] != _flip) {
        draw_sprite_part_ext(_S.p_sprite[_p], 0, _S.r_x[_r], _S.r_y[_r], _S.r_w[_r], _S.r_h[_r],
            _xx + _S.r_oxr[_r] * _scale, _yy, -_scale, _scale, _col, _alpha);
    } else {
        draw_sprite_part_ext(_S.p_sprite[_p], 0, _S.r_x[_r], _S.r_y[_r], _S.r_w[_r], _S.r_h[_r],
            _xx - _S.r_oxr[_r] * _scale, _yy, _scale, _scale, _col, _alpha);
    }
}

/// @function asset_draw_gen()
/// @description Step 15: changes whenever a page sprite is loaded or freed or handles are re-pointed (variant change,
///              `reload art`). Renderers that cache asset_frame_part results compare it each frame and rebuild when
///              it moved; while it is unchanged the cached sprites and rects stay valid.
/// @returns {Real}
function asset_draw_gen() {
    return global.__asset.gen;
}

/// @function asset_frame_part(h, out)
/// @description For renderers that batch or bake (Step 08 chunk baker): fills out[0..7] with the atlas page sprite,
///              rect x, y, w, h, origin ox, oy (unmirrored) and flip flag, to draw with draw_sprite_part at
///              (x - ox, y - oy). Missing -> the magenta placeholder (sprite, 0, 0, 16, 16, origin 0, 0). Pending lazy
///              page -> out unchanged. Counts as a use of the frame's group. No allocation. Re-read after a variant
///              change or `reload art` (pages are replaced): never keep the sprite across those.
/// @param {Real} _h Frame handle
/// @param {Array} _out Array of at least 8 slots
/// @returns {Real} 0 ready, 1 pending (out unchanged), 2 missing (placeholder written)
function asset_frame_part(_h, _out) {
    var _S = global.__asset;
    var _st = asset__frame_status(_S, _h);
    if (_st == 1) return 1;
    if (_st == 2) {
        if (_h >= 0 && _h < _S.h_count && !_S.h_logged[_h]) asset__log_missing(_S, _h);
        _out[@ 0] = _S.placeholder; _out[@ 1] = 0; _out[@ 2] = 0; _out[@ 3] = ASSET_PH_SIZE; _out[@ 4] = ASSET_PH_SIZE;
        _out[@ 5] = 0; _out[@ 6] = 0; _out[@ 7] = false;
        return 2;
    }
    var _r = _S.h_rec[_h];
    var _p = _S.r_page[_r];
    _S.g_last[_S.p_group[_p]] = _S.now_min;
    _out[@ 0] = _S.p_sprite[_p];
    _out[@ 1] = _S.r_x[_r];
    _out[@ 2] = _S.r_y[_r];
    _out[@ 3] = _S.r_w[_r];
    _out[@ 4] = _S.r_h[_r];
    _out[@ 5] = _S.r_flip[_r] ? (_S.r_w[_r] - _S.r_oxr[_r]) : _S.r_oxr[_r];
    _out[@ 6] = _S.r_oy[_r];
    _out[@ 7] = _S.r_flip[_r];
    return 0;
}

/// Placeholder: the record's size and origin when known, else 16x16 with the origin at (8, 15).
function asset__draw_placeholder(_S, _r, _x, _y, _scale, _alpha) {
    var _ph = _S.placeholder;
    if (_ph == -1) return;
    var _xx = floor(_x + 0.5);
    var _yy = floor(_y + 0.5);
    if (_r < 0) {
        draw_sprite_ext(_ph, 0, _xx - 8 * _scale, _yy - 15 * _scale, _scale, _scale, 0, c_white, _alpha);
        return;
    }
    var _ox = _S.r_flip[_r] ? (_S.r_w[_r] - _S.r_oxr[_r]) : _S.r_oxr[_r];
    draw_sprite_ext(_ph, 0, _xx - _ox * _scale, _yy - _S.r_oy[_r] * _scale,
        _S.r_w[_r] / ASSET_PH_SIZE * _scale, _S.r_h[_r] / ASSET_PH_SIZE * _scale, 0, c_white, _alpha);
}

/// @function asset_frame_w(h)
/// @returns {Real} Frame width in px (16 for missing frames)
function asset_frame_w(_h) {
    var _S = global.__asset;
    if (_h < 0 || _h >= _S.h_count || _S.h_rec[_h] < 0) return ASSET_PH_SIZE;
    return _S.r_w[_S.h_rec[_h]];
}

/// @function asset_frame_h(h)
/// @returns {Real} Frame height in px (16 for missing frames)
function asset_frame_h(_h) {
    var _S = global.__asset;
    if (_h < 0 || _h >= _S.h_count || _S.h_rec[_h] < 0) return ASSET_PH_SIZE;
    return _S.r_h[_S.h_rec[_h]];
}

/// @function asset_anchor_dx(h, name, [flip])
/// @description Anchor x offset from the origin (mirrored when flip). 0 if the frame or anchor is missing.
/// @returns {Real}
function asset_anchor_dx(_h, _name, _flip = false) {
    var _S = global.__asset;
    if (_h < 0 || _h >= _S.h_count || _S.h_rec[_h] < 0) return 0;
    var _a = _S.r_anch[_S.h_rec[_h]];
    if (_a == undefined) return 0;
    var _v = _a[$ _name];
    if (_v == undefined) return 0;
    return _flip ? -_v[0] : _v[0];
}

/// @function asset_anchor_dy(h, name)
/// @description Anchor y offset from the origin (negative = above the feet). 0 if missing.
/// @returns {Real}
function asset_anchor_dy(_h, _name) {
    var _S = global.__asset;
    if (_h < 0 || _h >= _S.h_count || _S.h_rec[_h] < 0) return 0;
    var _a = _S.r_anch[_S.h_rec[_h]];
    if (_a == undefined) return 0;
    var _v = _a[$ _name];
    return (_v == undefined) ? 0 : _v[1];
}

/// @function asset_frame_tint(h)
/// @returns {String} The frame's tint slot ("" = not a tint layer)
function asset_frame_tint(_h) {
    var _S = global.__asset;
    if (_h < 0 || _h >= _S.h_count || _S.h_rec[_h] < 0) return "";
    return _S.r_tint[_S.h_rec[_h]];
}

/// @function asset_tint_colour(hex)
/// @description "#rrggbb" (or "rrggbb") -> GameMaker colour for asset_draw's colour argument. Bad input -> c_white.
///              Parse once (data load), never per frame.
/// @returns {Real}
function asset_tint_colour(_hex) {
    if (!is_string(_hex)) return c_white;
    var _s = string_lower(string_replace(_hex, "#", ""));
    if (string_length(_s) != 6) return c_white;
    var _v = [0, 0, 0];
    for (var _i = 0; _i < 6; _i++) {
        var _ch = ord(string_char_at(_s, _i + 1));
        var _d;
        if (_ch >= 48 && _ch <= 57) _d = _ch - 48;
        else if (_ch >= 97 && _ch <= 102) _d = _ch - 87;
        else return c_white;
        _v[_i div 2] = _v[_i div 2] * 16 + _d;
    }
    return make_colour_rgb(_v[0], _v[1], _v[2]);
}
