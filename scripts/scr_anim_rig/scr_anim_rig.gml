// scr_anim_rig (IDE folder Assets) — Step 14 layered rig animation: reads the rig files listed in art/index.json
// `rigs` (datafiles/art/rig_<rig>.json, schema art_rig, written by tools/art/gen_hero.py), resolves every layer frame
// once to an asset handle, and draws a *look* (a list of layer ids + tint colours) in the rig's draw order.
// Docs: docs/systems/rig.md (contract, budgets), docs/schemas/art_manifest.md (rig file), docs/ART_BIBLE.md
// (section "Rig & humanoid layers"). Dev viewer: scr_dev_anim_test (GameState.ANIM_TEST, console `animtest`).
//
// Model (same rules as tools/art/rig/look.py, so the previews show what the game draws):
//   1. slots in the direction's order (left uses right's order: left frames are mirror frames); inside a slot,
//      layers by `sub`, then by layer id;
//   2. a z slot (main_hand, off_hand) whose frame flag is 1 (behind) is drawn just before the body slot, 2 (front)
//      after every other layer;
//   3. a slot listed in the `hides` of a visible layer is skipped (the hood hides hair);
//   4. tint layers are drawn with their own colour when the look's tints name the layer id (worn gear, Step 33), else
//      with their slot colour (asset_draw colour = multiply; white = full colour).
// The timeline is the rig file's clip table (frames, fps, loop, hold, hit-frames, events with extra fields such as
// `foot`); the art checks prove it equals the body layer's manifest animations.
// Hot path: anim_draw / anim_player_update / anim_player_draw take explicit look / player structs (no hidden
// "current" state), use integer clip / direction indices, and allocate nothing. A look recompiles itself (allocates)
// only after `reload art` replaced its rig, or when its layer list changes (anim_look_set_layer, from Step code).
// Dependency rule: may call util_, log_, assert_, evt_, data_, asset_.

#macro ANIM_OWNER        "anim"
#macro ANIM_INDEX_FILE   "art/index.json"
#macro ANIM_Z_NONE       0
#macro ANIM_Z_BEHIND     1
#macro ANIM_Z_FRONT      2
#macro ANIM_MAX_LOOK     64       // layers per look (sort key packing)
#macro ANIM_PART_STRIDE  9        // Step 15: slots per layer in anim_draw_parts output

/// @function anim_init()
/// @description Boot (after asset_init): loads every rig file of art/index.json `rigs`. Rigs hold asset frame
///              handles, which belong to one asset state: anim__rig() recompiles lazily when the asset state struct
///              or its reload count changed since the compile (`reload art`; asset selftests that swap in a fake
///              state and back never trigger a compile, because nothing draws meanwhile). Missing / broken rig
///              files are logged and skipped; looks of a missing rig draw nothing (one log line).
function anim_init() {
    global.__anim = { rigs: {}, ids: [], asset_state: undefined, loaded_reload: -1, loads: 0 };
    anim__load_all(global.__anim);
}

/// @function anim_shutdown()
/// @description obj_game Clean Up. Frame handles belong to the asset module (nothing to free here).
function anim_shutdown() {
    if (!variable_global_exists("__anim") || global.__anim == undefined) return;
    global.__anim = undefined;
}

/// Reads index.json `rigs` and compiles each rig file. Replaces rig structs (looks notice and recompile).
function anim__load_all(_A) {
    _A.asset_state = global.__asset;                 // the handles below belong to this state + reload
    _A.loaded_reload = asset_reload_count();
    var _idx = data_load_json(ANIM_INDEX_FILE);
    var _rigs = is_struct(_idx) ? data_get(_idx, "rigs", []) : [];
    if (!is_array(_rigs)) _rigs = [];
    var _new = {};
    var _ids = [];
    for (var _i = 0; _i < array_length(_rigs); _i++) {
        var _rel = _rigs[_i];
        if (!is_string(_rel)) continue;
        var _doc = data_load_json(_rel);
        var _res = anim__compile_rig(_doc, _rel);
        if (_res.err != "") {
            log_error("anim", _rel + " :: - :: - :: " + _res.err + " (rig skipped)");
            continue;
        }
        _new[$ _res.R.id] = _res.R;
        array_push(_ids, _res.R.id);
    }
    _A.rigs = _new;
    _A.ids = _ids;
    _A.loads += 1;
    var _msg = "rigs loaded: " + string(array_length(_ids));
    for (var _j = 0; _j < array_length(_ids); _j++) {
        var _R = _new[$ _ids[_j]];
        _msg += " | " + _R.id + ": " + string(_R.nlayers) + " layers, " + string(_R.nclips) + " clips, " + string(_R.nhandles) + " frames";
    }
    log_info("anim", _msg);
}


/// Validates a parsed rig file and builds the runtime tables. Returns {R, err} (err "" = ok). resolve false = no
/// asset handles (selftests: frame handles stay -1).
function anim__compile_rig(_doc, _rel, _resolve = true) {
    var _out = { R: undefined, err: "" };
    if (!is_struct(_doc)) { _out.err = "missing or not JSON"; return _out; }
    if (data_get(_doc, "schema", "") != "art_rig" || data_get(_doc, "version", 0) != 1) { _out.err = "schema must be art_rig version 1"; return _out; }
    var _dirs = data_get(_doc, "directions", undefined);
    var _slots = data_get(_doc, "slots", undefined);
    var _clips = data_get(_doc, "clips", undefined);
    var _layers = data_get(_doc, "layers", undefined);
    var _order = data_get(_doc, "order", undefined);
    if (!is_array(_dirs) || array_length(_dirs) == 0) { _out.err = "directions missing"; return _out; }
    if (!is_array(_slots) || array_length(_slots) == 0) { _out.err = "slots missing"; return _out; }
    if (!is_struct(_clips) || !is_struct(_layers) || !is_struct(_order)) { _out.err = "clips / layers / order missing"; return _out; }
    var _cat = data_get(_doc, "category", "");
    var _tl_id = data_get(_doc, "timeline_layer", "");
    var _R = {
        id: data_get(_doc, "rig", ""), rel: _rel, category: _cat,
        fw: 0, fh: 0, fox: 0, foy: 0,         // frame size + origin (h is the handle table below)
        dirs: [], dir_idx: {}, ndirs: 0,
        clips: [], clip_idx: {}, nclips: 0, c_frames: [], c_fps: [], c_loop: [], c_hold: [], c_hit: [], c_ev: [],
        slots: [], slot_idx: {}, nslots: 0, body_slot: -1, s_z: [], fz: [], order: [], order_pos: [],
        layers: [], layer_idx: {}, nlayers: 0, l_slot: [], l_sub: [], l_tint: [], l_clip: [], l_hides: [],
        tl: -1, anchors: [], h: [], nhandles: 0
    };
    if (!is_string(_R.id) || _R.id == "") { _out.err = "rig id missing"; return _out; }
    var _fr = data_get(_doc, "frame", [16, 24]);
    var _or = data_get(_doc, "origin", [8, 23]);
    if (!is_array(_fr) || array_length(_fr) != 2 || !is_array(_or) || array_length(_or) != 2) { _out.err = "frame / origin must be [w, h] / [x, y]"; return _out; }
    _R.fw = _fr[0]; _R.fh = _fr[1]; _R.fox = _or[0]; _R.foy = _or[1];
    // directions
    _R.ndirs = array_length(_dirs);
    for (var _d = 0; _d < _R.ndirs; _d++) {
        array_push(_R.dirs, string(_dirs[_d]));
        _R.dir_idx[$ _R.dirs[_d]] = _d;
    }
    // slots
    _R.nslots = array_length(_slots);
    var _zs = data_get(_doc, "z_slots", []);
    var _fz_doc = data_get(_doc, "frame_z", {});
    for (var _s = 0; _s < _R.nslots; _s++) {
        array_push(_R.slots, string(_slots[_s]));
        _R.slot_idx[$ _R.slots[_s]] = _s;
        array_push(_R.s_z, is_array(_zs) && array_get_index(_zs, _R.slots[_s]) >= 0);
    }
    _R.body_slot = data_get(_R.slot_idx, "body", -1);
    // clips (sorted by name: indices are stable for a given rig file)
    var _cn = variable_struct_get_names(_clips);
    array_sort(_cn, true);
    _R.nclips = array_length(_cn);
    if (_R.nclips == 0) { _out.err = "no clips"; return _out; }
    for (var _c = 0; _c < _R.nclips; _c++) {
        var _cd = _clips[$ _cn[_c]];
        var _n = floor(data_get(_cd, "frames", 0));
        if (_n < 1) { _out.err = "clip '" + _cn[_c] + "': frames must be >= 1"; return _out; }
        array_push(_R.clips, _cn[_c]);
        _R.clip_idx[$ _cn[_c]] = _c;
        array_push(_R.c_frames, _n);
        array_push(_R.c_fps, max(0.001, data_get(_cd, "fps", 1)));
        array_push(_R.c_loop, data_get(_cd, "loop", false) == true);
        array_push(_R.c_hold, data_get(_cd, "hold", false) == true);
        var _hits = data_get(_cd, "hit_frames", []);
        array_push(_R.c_hit, is_array(_hits) ? _hits : []);
        // events per frame: arrays of event structs (the rig file's own struct: name + extra fields), hit = {name:"hit"}
        var _ev = array_create(_n, undefined);
        var _evs = data_get(_cd, "events", []);
        if (is_array(_evs)) {
            for (var _e = 0; _e < array_length(_evs); _e++) {
                var _f = floor(data_get(_evs[_e], "frame", -1));
                if (_f < 0 || _f >= _n || !is_string(data_get(_evs[_e], "name", undefined))) {
                    _out.err = "clip '" + _cn[_c] + "': bad event " + string(_e); return _out;
                }
                if (_ev[_f] == undefined) _ev[_f] = [];
                array_push(_ev[_f], _evs[_e]);
            }
        }
        if (is_array(_hits)) {
            for (var _k = 0; _k < array_length(_hits); _k++) {
                var _hf = floor(_hits[_k]);
                if (_hf < 0 || _hf >= _n) { _out.err = "clip '" + _cn[_c] + "': hit frame " + string(_hf) + " outside the clip"; return _out; }
                if (_ev[_hf] == undefined) _ev[_hf] = [];
                array_push(_ev[_hf], { name: "hit", frame: _hf });
            }
        }
        array_push(_R.c_ev, _ev);
    }
    // per-slot frame z tables: fz[slot][clip][dir] = array of codes or undefined
    for (var _s2 = 0; _s2 < _R.nslots; _s2++) {
        var _per_clip = array_create(_R.nclips, undefined);
        var _tab = _R.s_z[_s2] ? data_get(_fz_doc, _R.slots[_s2], undefined) : undefined;
        for (var _c2 = 0; _c2 < _R.nclips; _c2++) {
            var _per_dir = array_create(_R.ndirs, undefined);
            if (is_struct(_tab)) {
                for (var _d2 = 0; _d2 < _R.ndirs; _d2++) {
                    var _codes = _tab[$ _R.clips[_c2] + "_" + _R.dirs[_d2]];
                    if (is_array(_codes)) {
                        if (array_length(_codes) != _R.c_frames[_c2]) { _out.err = "frame_z " + _R.slots[_s2] + " " + _R.clips[_c2] + "_" + _R.dirs[_d2] + ": wrong length"; return _out; }
                        _per_dir[_d2] = _codes;
                    }
                }
            }
            _per_clip[_c2] = _per_dir;
        }
        array_push(_R.fz, _per_clip);
    }
    // draw order per direction (slot indices) + slot position per direction (sort keys)
    for (var _d3 = 0; _d3 < _R.ndirs; _d3++) {
        var _ol = _order[$ _R.dirs[_d3]];
        if (!is_array(_ol) || array_length(_ol) != _R.nslots) { _out.err = "order['" + _R.dirs[_d3] + "'] must list every slot once"; return _out; }
        var _os = array_create(_R.nslots, -1);
        var _pos = array_create(_R.nslots, -1);
        for (var _i = 0; _i < _R.nslots; _i++) {
            var _si = data_get(_R.slot_idx, _ol[_i], -1);
            if (_si < 0 || _pos[_si] >= 0) { _out.err = "order['" + _R.dirs[_d3] + "']: unknown or repeated slot '" + string(_ol[_i]) + "'"; return _out; }
            _os[_i] = _si;
            _pos[_si] = _i;
        }
        array_push(_R.order, _os);
        array_push(_R.order_pos, _pos);
    }
    // layers (sorted by id) + frame handles h[layer][clip][dir][frame] (undefined where the layer skips the clip)
    var _ln = variable_struct_get_names(_layers);
    array_sort(_ln, true);
    _R.nlayers = array_length(_ln);
    for (var _l = 0; _l < _R.nlayers; _l++) {
        var _ld = _layers[$ _ln[_l]];
        var _sl = data_get(_R.slot_idx, data_get(_ld, "slot", ""), -1);
        if (_sl < 0) { _out.err = "layer '" + _ln[_l] + "': unknown slot"; return _out; }
        array_push(_R.layers, _ln[_l]);
        _R.layer_idx[$ _ln[_l]] = _l;
        array_push(_R.l_slot, _sl);
        array_push(_R.l_sub, clamp(floor(data_get(_ld, "sub", 0)), 0, 999));
        var _tint = data_get(_ld, "tint", "none");
        array_push(_R.l_tint, (_tint == "none") ? "" : _tint);
        var _lc = array_create(_R.nclips, false);
        var _clist = data_get(_ld, "clips", []);
        for (var _q = 0; _q < array_length(_clist); _q++) {
            var _ci = data_get(_R.clip_idx, _clist[_q], -1);
            if (_ci < 0) { _out.err = "layer '" + _ln[_l] + "': unknown clip '" + string(_clist[_q]) + "'"; return _out; }
            _lc[_ci] = true;
        }
        array_push(_R.l_clip, _lc);
        var _hd = data_get(_ld, "hides", []);
        var _hs = [];
        for (var _q2 = 0; _q2 < array_length(_hd); _q2++) {
            var _hi = data_get(_R.slot_idx, _hd[_q2], -1);
            if (_hi < 0) { _out.err = "layer '" + _ln[_l] + "': hides unknown slot '" + string(_hd[_q2]) + "'"; return _out; }
            array_push(_hs, _hi);
        }
        array_push(_R.l_hides, _hs);
        var _hl = array_create(_R.nclips, undefined);
        for (var _c3 = 0; _c3 < _R.nclips; _c3++) {
            if (!_lc[_c3]) continue;
            var _hdir = array_create(_R.ndirs, undefined);
            for (var _d4 = 0; _d4 < _R.ndirs; _d4++) {
                var _nf = _R.c_frames[_c3];
                var _hf2 = array_create(_nf, -1);
                var _base = _cat + "/" + _ln[_l] + "/" + _R.clips[_c3] + "_" + _R.dirs[_d4] + "_";
                if (_resolve) for (var _f2 = 0; _f2 < _nf; _f2++) _hf2[_f2] = asset_frame(_base + string(_f2));
                _R.nhandles += _nf;
                _hdir[_d4] = _hf2;
            }
            _hl[_c3] = _hdir;
        }
        array_push(_R.h, _hl);
    }
    _R.tl = data_get(_R.layer_idx, _tl_id, -1);
    if (_R.tl < 0) { _out.err = "timeline_layer '" + string(_tl_id) + "' is not a layer"; return _out; }
    var _an = data_get(_doc, "anchors", []);
    _R.anchors = is_array(_an) ? _an : [];
    _out.R = _R;
    return _out;
}

/// Rig struct by id (undefined if not loaded).
function anim__rig(_rig_id) {
    var _A = global.__anim;
    if (_A == undefined) return undefined;
    if (_A.asset_state != global.__asset || _A.loaded_reload != asset_reload_count()) anim__load_all(_A);
    return _A.rigs[$ _rig_id];
}

// =====================================================================================
// Lookups (resolve names once; keep the integer indices)
// =====================================================================================

/// @function anim_rig_exists(rig_id)
/// @returns {Bool} True if the rig file loaded
function anim_rig_exists(_rig_id) { return anim__rig(_rig_id) != undefined; }

/// @function anim_rig_ids()
/// @returns {Array<String>} Loaded rig ids (a copy)
function anim_rig_ids() {
    var _A = global.__anim;
    if (_A == undefined) return [];
    var _o = [];
    array_copy(_o, 0, _A.ids, 0, array_length(_A.ids));
    return _o;
}

/// @function anim_clip(rig_id, name)
/// @returns {Real} Clip index, or -1 if the rig or clip is unknown
function anim_clip(_rig_id, _name) {
    var _R = anim__rig(_rig_id);
    return (_R == undefined) ? -1 : data_get(_R.clip_idx, _name, -1);
}

/// @function anim_dir(rig_id, name)
/// @returns {Real} Direction index ("down", "up", "right", "left"), or -1
function anim_dir(_rig_id, _name) {
    var _R = anim__rig(_rig_id);
    return (_R == undefined) ? -1 : data_get(_R.dir_idx, _name, -1);
}

/// @function anim_clip_count(rig_id)
/// @returns {Real}
function anim_clip_count(_rig_id) { var _R = anim__rig(_rig_id); return (_R == undefined) ? 0 : _R.nclips; }

/// @function anim_dir_count(rig_id)
/// @returns {Real}
function anim_dir_count(_rig_id) { var _R = anim__rig(_rig_id); return (_R == undefined) ? 0 : _R.ndirs; }

/// @function anim_clip_name(rig_id, clip)
/// @returns {String} "" if out of range
function anim_clip_name(_rig_id, _ci) {
    var _R = anim__rig(_rig_id);
    return (_R == undefined || _ci < 0 || _ci >= _R.nclips) ? "" : _R.clips[_ci];
}

/// @function anim_dir_name(rig_id, dir)
/// @returns {String} "" if out of range
function anim_dir_name(_rig_id, _di) {
    var _R = anim__rig(_rig_id);
    return (_R == undefined || _di < 0 || _di >= _R.ndirs) ? "" : _R.dirs[_di];
}

/// @function anim_clip_frames(rig_id, clip)
/// @returns {Real} Frame count (0 if unknown)
function anim_clip_frames(_rig_id, _ci) {
    var _R = anim__rig(_rig_id);
    return (_R == undefined || _ci < 0 || _ci >= _R.nclips) ? 0 : _R.c_frames[_ci];
}

/// @function anim_clip_fps(rig_id, clip)
/// @returns {Real} Frames per second (0 if unknown)
function anim_clip_fps(_rig_id, _ci) {
    var _R = anim__rig(_rig_id);
    return (_R == undefined || _ci < 0 || _ci >= _R.nclips) ? 0 : _R.c_fps[_ci];
}

/// @function anim_clip_loop(rig_id, clip)
/// @returns {Bool}
function anim_clip_loop(_rig_id, _ci) {
    var _R = anim__rig(_rig_id);
    return (_R != undefined && _ci >= 0 && _ci < _R.nclips) && _R.c_loop[_ci];
}

/// @function anim_rig_layers(rig_id)
/// @returns {Array<String>} Layer ids of the rig (a copy, sorted)
function anim_rig_layers(_rig_id) {
    var _R = anim__rig(_rig_id);
    if (_R == undefined) return [];
    var _o = [];
    array_copy(_o, 0, _R.layers, 0, _R.nlayers);
    return _o;
}

/// @function anim_rig_anchors(rig_id)
/// @returns {Array<String>} Anchor names (a copy)
function anim_rig_anchors(_rig_id) {
    var _R = anim__rig(_rig_id);
    if (_R == undefined) return [];
    var _o = [];
    array_copy(_o, 0, _R.anchors, 0, array_length(_R.anchors));
    return _o;
}

/// @function anim_layer_supports(rig_id, layer_id, clip)
/// @returns {Bool} True if the layer has frames for the clip (e.g. the fishing rod only in fishing clips)
function anim_layer_supports(_rig_id, _lid, _ci) {
    var _R = anim__rig(_rig_id);
    if (_R == undefined || _ci < 0 || _ci >= _R.nclips) return false;
    var _li = data_get(_R.layer_idx, _lid, -1);
    return _li >= 0 && _R.l_clip[_li][_ci];
}

// =====================================================================================
// Looks
// =====================================================================================

/// @function anim_look_create(rig_id, layer_ids, tints)
/// @description A look = the layers one character wears + its tint colours. Create once per character (and again
///              only when the outfit changes). Layers that do not exist in the rig are logged once and skipped.
/// @param {String} _rig_id "humanoid"
/// @param {Array<String>} _layer_ids e.g. ["body", "body_smallclothes", "outfit_robe", "hair_shoulder"]
/// @param {Struct} _tints {skin: colour, hair: colour, dye_a: colour, dye_b: colour} (asset_tint_colour values;
///        a missing slot draws white = the grey ramp)
/// @returns {Struct} Look
function anim_look_create(_rig_id, _layer_ids, _tints) {
    var _n = min(ANIM_MAX_LOOK, is_array(_layer_ids) ? array_length(_layer_ids) : 0);
    var _L = { rig_id: _rig_id, ids: array_create(_n, ""), on: array_create(_n, true), tints: {}, R: undefined,
               li: [], col: [], list: [], hidden: [], buf: [], warned: [], rev: 0 };      // rev: Step 15 (anim_draw_parts caches)
    for (var _i = 0; _i < _n; _i++) _L.ids[_i] = _layer_ids[_i];
    if (is_struct(_tints)) {
        var _k = variable_struct_get_names(_tints);
        for (var _j = 0; _j < array_length(_k); _j++) _L.tints[$ _k[_j]] = _tints[$ _k[_j]];
    }
    var _R = anim__rig(_rig_id);
    if (_R != undefined) anim__look_compile(_L, _R);
    else log_once("anim.no_rig." + string(_rig_id), LogLevel.WARN, "anim", "look for rig '" + string(_rig_id) + "': rig not loaded (draws nothing)");
    return _L;
}

/// @function anim_look_set_layer(look, layer_id, on)
/// @description Shows / hides a layer of the look (adds it when it is not in the look yet). Recompiles the look
///              (allocates): call from Step code on outfit changes, not every frame.
function anim_look_set_layer(_L, _lid, _on) {
    var _i = array_get_index(_L.ids, _lid);
    if (_i < 0) {
        if (!_on || array_length(_L.ids) >= ANIM_MAX_LOOK) return;
        array_push(_L.ids, _lid);
        array_push(_L.on, true);
    } else {
        _L.on[_i] = _on;
    }
    var _R = anim__rig(_L.rig_id);
    if (_R != undefined) anim__look_compile(_L, _R);
}

/// @function anim_look_has_layer(look, layer_id)
/// @returns {Bool} True if the layer is in the look and switched on
function anim_look_has_layer(_L, _lid) {
    var _i = array_get_index(_L.ids, _lid);
    return _i >= 0 && _L.on[_i];
}

/// @function anim_look_set_tint(look, slot, colour)
/// @description Sets one tint slot colour ("skin", "hair", "dye_a", "dye_b", "dye_c"). No allocation after the first call
///              for a slot.
function anim_look_set_tint(_L, _slot, _col) {
    _L.tints[$ _slot] = _col;
    _L.rev += 1;
    var _R = _L.R;
    if (_R == undefined) return;
    for (var _e = 0; _e < array_length(_L.ids); _e++) {
        var _li = _L.li[_e];
        if (_li >= 0 && _R.l_tint[_li] == _slot && _L.tints[$ _L.ids[_e]] == undefined) _L.col[_e] = _col;
    }
}

/// Builds the per-direction sorted entry lists, per-clip hidden slots, colours and the scratch buffer.
function anim__look_compile(_L, _R) {
    _L.R = _R;
    _L.rev += 1;
    var _n = array_length(_L.ids);
    _L.li = array_create(_n, -1);
    _L.col = array_create(_n, c_white);
    _L.warned = array_create(_n, false);
    _L.buf = array_create(_n + 1, 0);
    for (var _e = 0; _e < _n; _e++) {
        var _li = data_get(_R.layer_idx, _L.ids[_e], -1);
        _L.li[_e] = _li;
        if (_li < 0) {
            log_once("anim.look_layer." + _R.id + "." + string(_L.ids[_e]), LogLevel.WARN, "anim",
                "look: layer '" + string(_L.ids[_e]) + "' is not in rig '" + _R.id + "' (skipped)");
            continue;
        }
        var _t = _R.l_tint[_li];
        if (_t != "") _L.col[_e] = _L.tints[$ _L.ids[_e]] ?? data_get(_L.tints, _t, c_white);
    }
    // sorted lists per direction: key = ((slot position * 1000 + sub) * 1000 + rig layer index) * 100 + entry
    _L.list = array_create(_R.ndirs, undefined);
    for (var _d = 0; _d < _R.ndirs; _d++) {
        var _keys = [];
        for (var _e2 = 0; _e2 < _n; _e2++) {
            var _l2 = _L.li[_e2];
            if (_l2 < 0 || !_L.on[_e2]) continue;
            array_push(_keys, ((_R.order_pos[_d][_R.l_slot[_l2]] * 1000 + _R.l_sub[_l2]) * 1000 + _l2) * 100 + _e2);
        }
        array_sort(_keys, true);
        for (var _k = 0; _k < array_length(_keys); _k++) _keys[_k] = _keys[_k] mod 100;
        _L.list[_d] = _keys;
    }
    // hidden slots per clip (a layer hides only in the clips it is drawn in)
    _L.hidden = array_create(_R.nclips, undefined);
    for (var _c = 0; _c < _R.nclips; _c++) {
        var _hid = array_create(_R.nslots, false);
        for (var _e3 = 0; _e3 < _n; _e3++) {
            var _l3 = _L.li[_e3];
            if (_l3 < 0 || !_L.on[_e3] || !_R.l_clip[_l3][_c]) continue;
            var _hs = _R.l_hides[_l3];
            for (var _q = 0; _q < array_length(_hs); _q++) _hid[_hs[_q]] = true;
        }
        _L.hidden[_c] = _hid;
    }
}

/// Rig of a look, recompiling the look when `reload art` replaced the rig (rare; allocates only then).
function anim__look_rig(_L) {
    var _R = anim__rig(_L.rig_id);
    if (_R == undefined) {
        log_once("anim.no_rig." + string(_L.rig_id), LogLevel.WARN, "anim", "rig '" + string(_L.rig_id) + "' not loaded (looks draw nothing)");
        return undefined;
    }
    if (_L.R != _R) anim__look_compile(_L, _R);
    return _R;
}

/// z code of a slot in one frame (0 none, 1 behind, 2 front).
function anim__z(_R, _s, _ci, _di, _f) {
    if (!_R.s_z[_s]) return ANIM_Z_NONE;
    var _t = _R.fz[_s][_ci][_di];
    return (_t == undefined) ? ANIM_Z_NONE : _t[_f];
}

/// Appends the visible entries whose z code is `code` to look.buf from position k. Returns the new count.
function anim__push_z(_L, _R, _ci, _di, _f, _code, _k) {
    var _list = _L.list[_di];
    var _hid = _L.hidden[_ci];
    var _buf = _L.buf;
    for (var _i = 0; _i < array_length(_list); _i++) {
        var _e = _list[_i];
        var _li = _L.li[_e];
        if (!_R.l_clip[_li][_ci]) continue;
        var _s = _R.l_slot[_li];
        if (_hid[_s] || anim__z(_R, _s, _ci, _di, _f) != _code) continue;
        _buf[@ _k] = _e;
        _k += 1;
    }
    return _k;
}

/// Fills look.buf with the look's entries in draw order for one frame (rules 1-3). Returns the count. No allocation.
function anim__order(_L, _R, _ci, _di, _f) {
    var _list = _L.list[_di];
    var _hid = _L.hidden[_ci];
    var _buf = _L.buf;
    var _n = array_length(_list);
    var _body = _R.body_slot;
    var _has_body = false;
    for (var _i = 0; _i < _n; _i++) {
        var _li0 = _L.li[_list[_i]];
        var _s0 = _R.l_slot[_li0];
        if (_s0 == _body && _R.l_clip[_li0][_ci] && !_hid[_s0]) { _has_body = true; break; }
    }
    var _k = 0;
    if (!_has_body) _k = anim__push_z(_L, _R, _ci, _di, _f, ANIM_Z_BEHIND, _k);
    var _before_done = !_has_body;
    for (var _j = 0; _j < _n; _j++) {
        var _e = _list[_j];
        var _li = _L.li[_e];
        if (!_R.l_clip[_li][_ci]) continue;
        var _s = _R.l_slot[_li];
        if (_hid[_s] || anim__z(_R, _s, _ci, _di, _f) != ANIM_Z_NONE) continue;
        if (!_before_done && _s == _body) {
            _k = anim__push_z(_L, _R, _ci, _di, _f, ANIM_Z_BEHIND, _k);
            _before_done = true;
        }
        _buf[@ _k] = _e;
        _k += 1;
    }
    return anim__push_z(_L, _R, _ci, _di, _f, ANIM_Z_FRONT, _k);
}

/// @function anim_look_order(look, clip, dir, frame, out)
/// @description Layer ids of the look in draw order for one frame, written into `out` (cleared first). For tests,
///              tools and the viewer; allocates strings into `out`.
/// @returns {Real} Count
function anim_look_order(_L, _ci, _di, _f, _out) {
    array_resize(_out, 0);
    var _R = anim__look_rig(_L);
    if (_R == undefined || _ci < 0 || _ci >= _R.nclips || _di < 0 || _di >= _R.ndirs) return 0;
    var _fr = clamp(floor(_f), 0, _R.c_frames[_ci] - 1);
    var _k = anim__order(_L, _R, _ci, _di, _fr);
    for (var _i = 0; _i < _k; _i++) array_push(_out, _L.ids[_L.buf[_i]]);
    return _k;
}

// =====================================================================================
// Drawing + anchors
// =====================================================================================

/// @function anim_draw(look, clip, dir, frame, x, y, [alpha], [scale])
/// @description Draws one frame of a look with its feet at (x, y) (Draw events only). One asset_draw per visible
///              layer, no allocation. A layer whose frame is missing draws the magenta placeholder and logs one
///              line per layer (not per frame).
function anim_draw(_L, _ci, _di, _f, _x, _y, _alpha = 1, _scale = 1) {
    var _R = anim__look_rig(_L);
    if (_R == undefined || _ci < 0 || _ci >= _R.nclips || _di < 0 || _di >= _R.ndirs) return;
    var _fr = clamp(floor(_f), 0, _R.c_frames[_ci] - 1);
    var _k = anim__order(_L, _R, _ci, _di, _fr);
    for (var _i = 0; _i < _k; _i++) {
        var _e = _L.buf[_i];
        var _li = _L.li[_e];
        var _h = _R.h[_li][_ci][_di][_fr];
        if (asset_frame_status(_h) == 2) {
            if (!_L.warned[_e]) {
                _L.warned[@ _e] = true;
                log_once("anim.missing." + _R.id + "." + _R.layers[_li], LogLevel.WARN, "anim",
                    "layer '" + _R.layers[_li] + "' has missing frames (first: " + asset_frame_key(_h) + "); drawing placeholders");
            }
            asset_draw(-1, _x, _y, false, c_white, _alpha, _scale);
            continue;
        }
        asset_draw(_h, _x, _y, false, _L.col[_e], _alpha, _scale);
    }
}

/// @function anim_draw_parts(look, clip, dir, frame, out)
/// @description Step 15: the draw calls anim_draw would make for one frame, resolved into `out` (ANIM_PART_STRIDE
///              slots per layer: page sprite, rect x, y, w, h, dx, dy (offsets from the feet), xscale (-1 =
///              mirrored), colour), so a renderer can cache them and replay them with draw_sprite_part_ext(spr, 0,
///              rx, ry, w, h, x + dx, y + dy, xscale, 1, col, 1) until the frame, the look (`look.rev`) or
///              asset_draw_gen() changes. Identical pixels to anim_draw at alpha 1, scale 1. out grows if too small.
///              No allocation once out is big enough.
/// @returns {Real} Layer count, or -1 when a frame is missing or pending (use anim_draw for that frame)
function anim_draw_parts(_L, _ci, _di, _f, _out) {
    static _tmp = array_create(8, 0);
    var _R = anim__look_rig(_L);
    if (_R == undefined || _ci < 0 || _ci >= _R.nclips || _di < 0 || _di >= _R.ndirs) return 0;
    var _fr = clamp(floor(_f), 0, _R.c_frames[_ci] - 1);
    var _k = anim__order(_L, _R, _ci, _di, _fr);
    if (array_length(_out) < _k * ANIM_PART_STRIDE) array_resize(_out, _k * ANIM_PART_STRIDE);
    for (var _i = 0; _i < _k; _i++) {
        var _e = _L.buf[_i];
        if (asset_frame_part(_R.h[_L.li[_e]][_ci][_di][_fr], _tmp) != 0) return -1;
        var _o = _i * ANIM_PART_STRIDE;
        _out[@ _o] = _tmp[0];
        _out[@ _o + 1] = _tmp[1];
        _out[@ _o + 2] = _tmp[2];
        _out[@ _o + 3] = _tmp[3];
        _out[@ _o + 4] = _tmp[4];
        // asset_draw: mirrored records draw at x + oxr with xscale -1 (frame_part gives ox = w - oxr), else x - ox
        _out[@ _o + 5] = _tmp[7] ? (_tmp[3] - _tmp[5]) : -_tmp[5];
        _out[@ _o + 6] = -_tmp[6];
        _out[@ _o + 7] = _tmp[7] ? -1 : 1;
        _out[@ _o + 8] = _L.col[_e];
    }
    return _k;
}

/// @function anim_anchor_x(look, clip, dir, frame, name)
/// @description Anchor x offset from the feet (hand_r, hand_l, head, feet, cast_origin), read from the timeline
///              (body) frame; left frames are already mirrored. 0 if unknown.
/// @returns {Real}
function anim_anchor_x(_L, _ci, _di, _f, _name) {
    var _R = anim__look_rig(_L);
    if (_R == undefined || _ci < 0 || _ci >= _R.nclips || _di < 0 || _di >= _R.ndirs) return 0;
    var _hd = _R.h[_R.tl][_ci];
    if (_hd == undefined) return 0;
    return asset_anchor_dx(_hd[_di][clamp(floor(_f), 0, _R.c_frames[_ci] - 1)], _name);
}

/// @function anim_anchor_y(look, clip, dir, frame, name)
/// @returns {Real} Anchor y offset from the feet (negative = above). 0 if unknown.
function anim_anchor_y(_L, _ci, _di, _f, _name) {
    var _R = anim__look_rig(_L);
    if (_R == undefined || _ci < 0 || _ci >= _R.nclips || _di < 0 || _di >= _R.ndirs) return 0;
    var _hd = _R.h[_R.tl][_ci];
    if (_hd == undefined) return 0;
    return asset_anchor_dy(_hd[_di][clamp(floor(_f), 0, _R.c_frames[_ci] - 1)], _name);
}

// =====================================================================================
// Player (timeline of one character)
// =====================================================================================

/// @function anim_player_create(look)
/// @description One per character. Set `on_event` once to fn(name, frame, ev): ev is the rig file's event struct
///              (e.g. {name: "footstep", frame: 0, foot: "r"}; hit-frames arrive as {name: "hit"}). Events fire
///              exactly once per pass, also when a Step skips frames (same timing rules as AnimPlayer).
/// @returns {Struct} Player
function anim_player_create(_L) {
    return { look: _L, clip: 0, dir: 0, ticks: 0, rate: 1, frame: 0, last_abs: -1, finished: false, looping: true,
             on_event: undefined };
}

/// @function anim_player_play(player, clip, [restart])
/// @description Starts a clip (index from anim_clip). restart false keeps the time when the clip already plays.
function anim_player_play(_P, _ci, _restart = true) {
    if (!_restart && _P.clip == _ci && !_P.finished) return;
    var _R = anim__look_rig(_P.look);
    _P.clip = _ci;
    _P.ticks = 0;
    _P.last_abs = -1;
    _P.frame = 0;
    _P.finished = false;
    _P.looping = (_R != undefined && _ci >= 0 && _ci < _R.nclips) ? _R.c_loop[_ci] : true;
}

/// @function anim_player_set_dir(player, dir)
/// @description Changes the facing; time and events continue.
function anim_player_set_dir(_P, _di) { _P.dir = _di; }

/// @function anim_player_update(player)
/// @description One Step of playback (DT x rate). No allocation.
function anim_player_update(_P) { anim_player_advance(_P, _P.rate); }

/// @function anim_player_advance(player, steps)
/// @description Advances by a number of Steps (may be fractional or 0). Fires the events of every frame entered.
function anim_player_advance(_P, _steps) {
    if (_P.finished) return;
    var _R = anim__look_rig(_P.look);
    if (_R == undefined || _P.clip < 0 || _P.clip >= _R.nclips) return;
    var _ci = _P.clip;
    var _n = _R.c_frames[_ci];
    _P.ticks += _steps;
    var _abs = floor(_P.ticks * _R.c_fps[_ci] * DT + ASSET_EPS);
    if (_abs == _P.last_abs) return;
    var _k0 = max(_P.last_abs + 1, _abs - _n + 1);
    _P.last_abs = _abs;
    var _evs = _R.c_ev[_ci];
    for (var _k = _k0; _k <= _abs; _k++) {
        if (!_P.looping && _k >= _n) { _P.finished = true; break; }
        var _i = _P.looping ? (_k mod _n) : _k;
        var _list = _evs[_i];
        if (is_array(_list) && _P.on_event != undefined) {
            for (var _e = 0; _e < array_length(_list); _e++) _P.on_event(_list[_e].name, _i, _list[_e]);
        }
    }
    _P.frame = _P.looping ? (_abs mod _n) : min(_abs, _n - 1);
}

/// @function anim_player_seek(player, frame, [fire_events])
/// @description Jumps to a frame (the viewer's frame step). fire_events true fires that frame's events.
function anim_player_seek(_P, _f, _fire = true) {
    var _R = anim__look_rig(_P.look);
    if (_R == undefined || _P.clip < 0 || _P.clip >= _R.nclips) return;
    var _n = _R.c_frames[_P.clip];
    var _fr = ((floor(_f) mod _n) + _n) mod _n;
    _P.finished = false;
    _P.ticks = (_fr + 0.001) / (_R.c_fps[_P.clip] * DT);
    _P.last_abs = _fire ? _fr - 1 : _fr;
    _P.frame = _fr;
    if (_fire) anim_player_advance(_P, 0);
}

/// @function anim_player_draw(player, x, y, [alpha], [scale])
/// @description Draws the player's look at its current clip / direction / frame (Draw events only).
function anim_player_draw(_P, _x, _y, _alpha = 1, _scale = 1) {
    anim_draw(_P.look, _P.clip, _P.dir, _P.frame, _x, _y, _alpha, _scale);
}
